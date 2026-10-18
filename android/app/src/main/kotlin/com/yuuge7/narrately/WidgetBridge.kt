package com.yuuge7.narrately

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import io.flutter.plugin.common.MethodChannel

/**
 * What the home screen widget shows, and the way back to the app's Dart
 * side for its buttons.
 *
 * The app pushes a snapshot whenever playback changes; it is kept in shared
 * preferences so the widget can redraw after a reboot or a launcher restart
 * without the app running.
 */
object WidgetBridge {
    const val CHANNEL = "narrately/widget"
    private const val PREFS = "narrately_widget"

    /** Set while the Dart side is running and listening for widget actions. */
    var channel: MethodChannel? = null
    var dartReady = false

    /** An action that arrived before the Dart side was ready to take it. */
    var pendingAction: String? = null

    fun save(context: Context, values: Map<*, *>) {
        val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        editor.clear()
        for ((key, value) in values) {
            val name = key as? String ?: continue
            when (value) {
                is String -> editor.putString(name, value)
                is Boolean -> editor.putBoolean(name, value)
                is Int -> editor.putInt(name, value)
                is Long -> editor.putLong(name, value)
                is Double -> editor.putFloat(name, value.toFloat())
            }
        }
        editor.apply()
    }

    fun load(context: Context): WidgetState {
        val values = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all
        // Dart sends a small number as an Int and a large one as a Long, so
        // numbers are read as whichever arrived.
        fun number(key: String) = (values[key] as? Number)?.toLong() ?: 0L
        fun text(key: String) = values[key] as? String
        fun flag(key: String) = values[key] as? Boolean ?: false
        return WidgetState(
            hasBook = flag("hasBook"),
            title = text("title") ?: "",
            author = text("author") ?: "",
            chapter = text("chapter") ?: "",
            timeLeft = text("timeLeft") ?: "",
            progress = number("progress").toInt(),
            playing = flag("playing"),
            coverPath = text("coverPath"),
            sleepEndsAt = number("sleepEndsAt"),
            sleepAtChapterEnd = flag("sleepAtChapterEnd"),
        )
    }

    fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, NarratelyWidgetProvider::class.java))
        if (ids.isNotEmpty()) NarratelyWidgetProvider.render(context, manager, ids)
    }
}

data class WidgetState(
    val hasBook: Boolean,
    val title: String,
    val author: String,
    val chapter: String,
    val timeLeft: String,
    val progress: Int,
    val playing: Boolean,
    val coverPath: String?,
    val sleepEndsAt: Long,
    val sleepAtChapterEnd: Boolean,
)
