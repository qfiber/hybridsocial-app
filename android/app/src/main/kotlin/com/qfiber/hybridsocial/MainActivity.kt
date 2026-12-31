package com.qfiber.hybridsocial

import android.content.Intent
import android.media.AudioFormat
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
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
import kotlinx.coroutines.ExperimentalCoroutinesApi
import org.unifiedpush.flutter.connector.Plugin

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var shareChannel: MethodChannel? = null
    private var fitter: MediaFitter? = null
    private var updater: AppUpdater? = null

    /** What another app shared or opened here, until Dart asks for it. */
    private var pending: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hybridsocial/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        result.success(pending)
                        pending = null
                    }
                    "peek" -> result.success(pending != null)
                    else -> result.notImplemented()
                }
            }
        }
        received(intent)
        fitter = MediaFitter(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        updater = AppUpdater(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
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

    /**
     * The push plugin keeps the last 20 messages for whoever listens next. This
     * screen has had them: the next one would show them all again.
     */
    @OptIn(ExperimentalCoroutinesApi::class)
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        Plugin.calls.resetReplayCache()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        received(intent)
    }

    /**
     * Shared text, links and media, and links opened with the app. Files are
     * copied into the app's cache: the other app's permission to read them
     * ends with this activity.
     */
    private fun received(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE && action != Intent.ACTION_VIEW) return
        intent.action = null // a rotation or a return to the app mustn't deliver it again
        val link = if (action == Intent.ACTION_VIEW) intent.dataString else null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        @Suppress("DEPRECATION")
        val uris: List<Uri> = when (action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
            else -> emptyList()
        }
        worker.execute {
            val files = uris.take(10).mapNotNull { runCatching { copy(it) }.getOrNull() }
            val item = mapOf("link" to link, "text" to text, "subject" to subject, "files" to files)
            runOnUiThread {
                // Kept until the app takes it: signed out, it waits for the sign-in.
                pending = item
                shareChannel?.invokeMethod("received", item, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (result == true && pending === item) pending = null
                    }
                    override fun error(code: String, message: String?, details: Any?) {}
                    override fun notImplemented() {}
                })
            }
        }
    }

    private fun copy(uri: Uri): String {
        var name = "shared"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        val dir = File(cacheDir, "shared").apply { mkdirs() }
        val out = File(dir, "${System.currentTimeMillis()}-${name.replace(Regex("[^\\w.-]"), "_").takeLast(80)}")
        contentResolver.openInputStream(uri)!!.use { input -> out.outputStream().use { input.copyTo(it) } }
        return out.path
    }

    override fun onDestroy() {
        fitter?.close()
        updater?.close()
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
