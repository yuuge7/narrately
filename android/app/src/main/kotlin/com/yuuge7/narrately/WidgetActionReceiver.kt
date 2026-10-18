package com.yuuge7.narrately

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Takes the widget's button presses to the Dart side, which owns playback.
 *
 * The Flutter engine outlives the activity, so while the app is in memory
 * the press is handled in the background. When it is not, the app is opened
 * and the press is handed over once it has started.
 */
class WidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = when (intent.action) {
            NarratelyWidgetProvider.ACTION_TOGGLE -> "toggle"
            NarratelyWidgetProvider.ACTION_REWIND -> "rewind"
            NarratelyWidgetProvider.ACTION_FORWARD -> "forward"
            else -> return
        }

        val channel = WidgetBridge.channel
        if (channel != null && WidgetBridge.dartReady) {
            channel.invokeMethod("action", action)
            return
        }

        // Only play/pause is worth opening the app for: rewinding a book
        // that is not loaded would do nothing.
        if (action != "toggle") return
        WidgetBridge.pendingAction = action
        context.startActivity(
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
    }
}
