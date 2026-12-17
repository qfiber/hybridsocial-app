package com.qfiber.hybridsocial

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.audiofx.NoiseSuppressor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hybridsocial/sound").setMethodCallHandler { call, result ->
            if (call.method == "canReduceNoise") return@setMethodCallHandler result.success(NoiseSuppressor.isAvailable())
            val path = call.argument<String>("path")
            if (call.method != "levels" || path == null) return@setMethodCallHandler result.notImplemented()
            worker.execute {
                val levels = runCatching { levels(path) }.getOrNull()
                runOnUiThread { result.success(levels) }
            }
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    /** How loud each 20 ms of an audio file is: the mean height of its samples, 0 to 32767. */
    private fun levels(path: String): IntArray {
        val file = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            file.setDataSource(path)
            val track = (0 until file.trackCount).first { file.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/") }
            file.selectTrack(track)
            val format = file.getTrackFormat(track)
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!).also { codec = it }
            decoder.configure(format, null, null, 0)
            decoder.start()

            val out = ArrayList<Int>()
            val info = MediaCodec.BufferInfo()
            var step = 0
            var float = false
            var sum = 0L
            var count = 0
            var fed = false
            var idle = 0
            fun add(height: Int) {
                sum += height
                if (++count < step) return
                out.add((sum / count).toInt())
                sum = 0
                count = 0
            }
            // Half an hour is plenty, and 5 seconds without progress is a stuck decoder.
            while (out.size < 90_000 && idle < 500) {
                if (!fed) {
                    val i = decoder.dequeueInputBuffer(0)
                    if (i >= 0) {
                        val n = file.readSampleData(decoder.getInputBuffer(i)!!, 0)
                        fed = n < 0
                        decoder.queueInputBuffer(i, 0, maxOf(n, 0), maxOf(file.sampleTime, 0), if (fed) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                        file.advance()
                    }
                }
                val i = decoder.dequeueOutputBuffer(info, 10_000)
                if (i < 0 && i != MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    idle++
                    continue
                }
                idle = 0
                if (step == 0 || i < 0) {
                    // Only the decoder knows: some files say half the real rate.
                    val f = decoder.outputFormat
                    step = maxOf(1, f.getInteger(MediaFormat.KEY_SAMPLE_RATE) * f.getInteger(MediaFormat.KEY_CHANNEL_COUNT) / 50)
                    float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                }
                if (i < 0) continue
                val sound = decoder.getOutputBuffer(i)!!
                sound.position(info.offset).limit(info.offset + info.size)
                sound.order(ByteOrder.nativeOrder())
                if (float) {
                    val s = sound.asFloatBuffer()
                    while (s.hasRemaining()) add((abs(s.get()).coerceAtMost(1f) * 32767).toInt())
                } else {
                    val s = sound.asShortBuffer()
                    while (s.hasRemaining()) add(abs(s.get().toInt()))
                }
                decoder.releaseOutputBuffer(i, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
            return out.toIntArray()
        } finally {
            runCatching { codec?.stop() }
            codec?.release()
            file.release()
        }
    }
}
