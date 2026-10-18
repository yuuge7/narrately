package com.yuuge7.narrately

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // The application context, not this activity: the engine, and the
        // handlers registered on it, outlive the activity.
        val appContext = applicationContext

        val widget = MethodChannel(messenger, WidgetBridge.CHANNEL)
        widget.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val values = call.arguments as? Map<*, *>
                    if (values == null) {
                        result.error("bad_args", "Expected a map", null)
                    } else {
                        WidgetBridge.save(appContext, values)
                        WidgetBridge.refreshAll(appContext)
                        result.success(null)
                    }
                }
                "ready" -> {
                    WidgetBridge.dartReady = true
                    val pending = WidgetBridge.pendingAction
                    WidgetBridge.pendingAction = null
                    result.success(pending)
                }
                else -> result.notImplemented()
            }
        }
        WidgetBridge.channel = widget

        val shakeDetector = ShakeDetector(appContext)
        EventChannel(messenger, "narrately/shake").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    shakeDetector.start { events.success(null) }
                }

                override fun onCancel(arguments: Any?) {
                    shakeDetector.stop()
                }
            },
        )
    }
}
