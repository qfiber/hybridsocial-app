package com.qfiber.hybridsocial

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Makes files fit for uploading (lib/core/upload.dart): pictures and videos that
 * are too large get smaller, and videos in a format that browsers don't all play
 * become MP4 with H.264 and AAC.
 */
@UnstableApi
class MediaFitter(private val context: Context, messenger: BinaryMessenger) {
    private class Job(val id: Long, val path: String, val out: String, val maxBytes: Long, val result: MethodChannel.Result) {
        var transformer: Transformer? = null
        var ended = false
    }

    /** What is known of a video: zeros where the system can't tell. */
    private class Video(val seconds: Double, val width: Int, val height: Int, val hasAudio: Boolean)

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val jobs = HashMap<Long, Job>()
    private val channel = MethodChannel(messenger, "hybridsocial/media")

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Number>("id")?.toLong() ?: 0
            when (call.method) {
                "frame" -> {
                    val path = call.argument<String>("path")!!
                    worker.execute {
                        val picture = attempt { frame(path) }
                        main.post { result.success(picture) }
                    }
                }
                "fit" -> {
                    val job = Job(id, call.argument("path")!!, call.argument("out")!!, call.argument<Number>("maxBytes")?.toLong() ?: Long.MAX_VALUE, result)
                    jobs[id] = job
                    val image = call.argument<Boolean>("image") == true
                    worker.execute {
                        if (image) {
                            val ok = attempt { shrinkImage(job) } == true
                            main.post { end(job, ok) }
                        } else {
                            val video = attempt { look(job) }
                            main.post { if (video == null) end(job, false) else convert(job, video, null, 1) }
                        }
                    }
                }
                "cancel" -> {
                    jobs[id]?.let { end(it, false) }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        jobs.values.toList().forEach { end(it, false) }
        worker.shutdown()
    }

    /** Null on any failure: the file then goes as it is, or is refused as too large. */
    private fun <T> attempt(work: () -> T): T? = try {
        work()
    } catch (e: Exception) {
        Log.w("MediaFitter", e)
        null
    } catch (e: OutOfMemoryError) {
        Log.w("MediaFitter", e)
        null
    }

    private fun end(job: Job, ok: Boolean) {
        if (job.ended) return
        job.ended = true
        jobs.remove(job.id)
        attempt { job.transformer?.cancel() }
        job.result.success(ok)
    }

    // ---- Videos -------------------------------------------------------------

    /** Null when the video is fine as it is, or is none. */
    private fun look(job: Job): Video? {
        val file = File(job.path)
        val head = ByteArray(12)
        file.inputStream().use { it.read(head) }
        val mp4 = String(head, 4, 4, Charsets.ISO_8859_1) == "ftyp"
        val webm = head[0] == 0x1A.toByte() && head[1] == 0x45.toByte()

        var video: String? = null
        var audio: String? = null
        val tracks = MediaExtractor()
        val readable = try {
            tracks.setDataSource(job.path)
            for (i in 0 until tracks.trackCount) {
                val mime = tracks.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/")) video = video ?: mime
                if (mime.startsWith("audio/")) audio = audio ?: mime
            }
            true
        } catch (e: java.io.IOException) {
            false // Media3 may still know the format
        } finally {
            tracks.release()
        }
        if (readable && video == null) return null

        val plays = when {
            mp4 -> video in setOf("video/avc", "video/x-vnd.on2.vp9", "video/av01") && audio in setOf(null, "audio/mp4a-latm", "audio/mpeg", "audio/opus")
            webm -> video in setOf("video/x-vnd.on2.vp8", "video/x-vnd.on2.vp9", "video/av01") && audio in setOf(null, "audio/opus", "audio/vorbis")
            else -> false
        }
        if (plays && file.length() <= job.maxBytes) return null

        val facts = MediaMetadataRetriever()
        try {
            facts.setDataSource(job.path)
            fun number(key: Int) = facts.extractMetadata(key)?.toLongOrNull() ?: 0
            val turned = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0L
            val w = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toInt()
            val h = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toInt()
            return Video(number(MediaMetadataRetriever.METADATA_KEY_DURATION) / 1000.0, if (turned) h else w, if (turned) w else h, audio != null || !readable)
        } catch (e: RuntimeException) {
            return Video(0.0, 0, 0, true)
        } finally {
            facts.release()
        }
    }

    /**
     * One pass over the video. Without a [bitrate] it is chosen here: what fills
     * the limit when the file is above it, else the encoder's own. Encoders don't
     * keep to it exactly, so a result that is still too large gets another pass.
     */
    private fun convert(job: Job, video: Video, bitrate: Int?, pass: Int) {
        if (job.ended) return
        var rate = bitrate
        if (rate == null && File(job.path).length() > job.maxBytes && video.seconds > 0) {
            rate = minOf(job.maxBytes * 8 * 0.93 / video.seconds - (if (video.hasAudio) 131_072 else 0), 8_000_000.0).toInt()
        }
        if (rate != null && rate < 200_000) return end(job, false) // nothing would be recognized

        val encoders = DefaultEncoderFactory.Builder(context)
        val effects = ArrayList<androidx.media3.common.Effect>()
        if (rate != null) {
            encoders.setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(rate).build())
            val short = minOf(video.width, video.height)
            val best = if (rate >= 2_200_000) 1080 else if (rate >= 1_000_000) 720 else if (rate >= 500_000) 480 else 360
            if (short > best) {
                fun even(side: Int) = (side.toLong() * best / short / 2 * 2).toInt()
                effects.add(Presentation.createForWidthAndHeight(even(video.width), even(video.height), Presentation.LAYOUT_SCALE_TO_FIT))
            }
        }
        val started = attempt {
            val transformer = Transformer.Builder(context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoders.build())
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        job.transformer = null
                        val size = File(job.out).length()
                        if (size <= job.maxBytes) return end(job, true)
                        val was = rate ?: if (video.seconds > 0) (size * 8 / video.seconds).toInt() else 0
                        val next = (was * 0.9 * job.maxBytes / size).toInt()
                        if (pass == 3) end(job, false) else convert(job, video, next, pass + 1)
                    }

                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        Log.w("MediaFitter", exportException)
                        job.transformer = null
                        end(job, false)
                    }
                })
                .build()
            job.transformer = transformer
            val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(job.path)))).setEffects(Effects(emptyList(), effects)).build()
            transformer.start(item, job.out)
        }
        if (started == null) return end(job, false)
        follow(job)
    }

    private fun follow(job: Job) {
        val transformer = job.transformer ?: return
        val holder = ProgressHolder()
        if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
            channel.invokeMethod("progress", mapOf("id" to job.id, "percent" to holder.progress))
        }
        main.postDelayed({ if (!job.ended && job.transformer === transformer) follow(job) }, 400)
    }

    /** A small JPEG from near the start of a video: the first frame is often black. */
    private fun frame(path: String): ByteArray? {
        val file = MediaMetadataRetriever()
        try {
            file.setDataSource(path)
            val full = file.getFrameAtTime(1_000_000) ?: file.getFrameAtTime(0) ?: return null
            val scale = minOf(1f, 400f / minOf(full.width, full.height))
            val small = Bitmap.createScaledBitmap(full, maxOf(1, (full.width * scale).toInt()), maxOf(1, (full.height * scale).toInt()), true)
            return ByteArrayOutputStream().also { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
        } finally {
            file.release()
        }
    }

    // ---- Pictures -----------------------------------------------------------

    /** Lowers the quality first, then the size, until the picture fits. */
    private fun shrinkImage(job: Job): Boolean {
        if (Build.VERSION.SDK_INT < 28) return false
        var moves = false
        // The decoder turns the picture the way its camera was held.
        var picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(job.path))) { decoder, info, _ ->
            moves = info.isAnimated
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val long = maxOf(info.size.width, info.size.height)
            if (long > 4096) decoder.setTargetSize(maxOf(1, info.size.width * 4096 / long), maxOf(1, info.size.height * 4096 / long))
        }
        if (moves) return false
        @Suppress("DEPRECATION")
        val format = if (picture.hasAlpha()) Bitmap.CompressFormat.WEBP else Bitmap.CompressFormat.JPEG
        val out = File(job.out)
        while (minOf(picture.width, picture.height) >= 200) {
            for (quality in intArrayOf(92, 85, 75)) {
                if (job.ended) return false
                out.outputStream().use { picture.compress(format, quality, it) }
                if (out.length() <= job.maxBytes) return true
            }
            picture = Bitmap.createScaledBitmap(picture, picture.width * 3 / 4, picture.height * 3 / 4, true)
        }
        return false
    }
}
