package com.qfiber.hybridsocial

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import org.unifiedpush.flutter.connector.Plugin
import org.unifiedpush.flutter.connector.UnifiedPushService

/**
 * The plugin starts Dart in the background only for a process's first push.
 * Once the app's screen has closed and the process lives on, nothing would
 * show a push until the app is opened again: this starts Dart then too.
 */
class PushReceiver : UnifiedPushService() {
    override fun onCreate() {
        if (Plugin.count > 0 && Plugin.calls.subscriptionCount.value == 0) getEngine(this)
        super.onCreate()
    }

    override fun getEngine(context: Context): FlutterEngine {
        engine?.destroy()
        return super.getEngine(context).also { engine = it }
    }

    private companion object {
        var engine: FlutterEngine? = null
    }
}
