package com.yuuge7.narrately

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import java.io.File
import java.util.Date
import kotlin.math.max
import kotlin.math.min

/**
 * The home screen widget: the book being listened to, how far in, and
 * rewind, play/pause and fast forward.
 */
class NarratelyWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
    }

    companion object {
        const val ACTION_TOGGLE = "com.yuuge7.narrately.widget.TOGGLE"
        const val ACTION_REWIND = "com.yuuge7.narrately.widget.REWIND"
        const val ACTION_FORWARD = "com.yuuge7.narrately.widget.FORWARD"

        /** Widget covers are drawn at this size; anything larger is wasted. */
        private const val COVER_PX = 256

        fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val state = WidgetBridge.load(context)
            val views = RemoteViews(context.packageName, R.layout.narrately_widget)

            views.setOnClickPendingIntent(R.id.widget_root, openApp(context))

            if (!state.hasBook) {
                views.setTextViewText(R.id.widget_title, context.getString(R.string.widget_empty_title))
                views.setTextViewText(R.id.widget_status, context.getString(R.string.widget_empty_status))
                views.setViewVisibility(R.id.widget_progress_block, View.GONE)
                views.setViewVisibility(R.id.widget_controls, View.GONE)
                views.setViewVisibility(R.id.widget_cover, View.GONE)
                manager.updateAppWidget(ids, views)
                return
            }

            views.setViewVisibility(R.id.widget_progress_block, View.VISIBLE)
            views.setViewVisibility(R.id.widget_controls, View.VISIBLE)
            views.setTextViewText(R.id.widget_title, state.title)
            views.setTextViewText(R.id.widget_status, statusLine(context, state))
            views.setTextViewText(R.id.widget_chapter, state.chapter)
            views.setTextViewText(R.id.widget_time_left, state.timeLeft)
            views.setProgressBar(R.id.widget_progress, 1000, state.progress, false)
            views.setImageViewResource(
                R.id.widget_play,
                if (state.playing) R.drawable.ic_widget_pause else R.drawable.ic_widget_play,
            )
            views.setContentDescription(
                R.id.widget_play,
                context.getString(if (state.playing) R.string.widget_pause else R.string.widget_play),
            )

            val cover = state.coverPath?.let { loadCover(it) }
            if (cover != null) {
                views.setImageViewBitmap(R.id.widget_cover, cover)
                views.setViewVisibility(R.id.widget_cover, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.widget_cover, View.GONE)
            }

            views.setOnClickPendingIntent(R.id.widget_play, action(context, ACTION_TOGGLE, 1))
            views.setOnClickPendingIntent(R.id.widget_rewind, action(context, ACTION_REWIND, 2))
            views.setOnClickPendingIntent(R.id.widget_forward, action(context, ACTION_FORWARD, 3))

            manager.updateAppWidget(ids, views)
        }

        private fun statusLine(context: Context, state: WidgetState): String {
            if (state.sleepEndsAt > System.currentTimeMillis()) {
                val time = DateFormat.getTimeFormat(context).format(Date(state.sleepEndsAt))
                return context.getString(R.string.widget_stops_at, time)
            }
            if (state.sleepAtChapterEnd) return context.getString(R.string.widget_stops_chapter_end)
            return state.author
        }

        private fun openApp(context: Context): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun action(context: Context, name: String, requestCode: Int): PendingIntent {
            val intent = Intent(context, WidgetActionReceiver::class.java).setAction(name)
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /** The cover, cropped square and with rounded corners, or null. */
        private fun loadCover(path: String): Bitmap? {
            val file = File(path)
            if (!file.exists()) return null

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sample = 1
            while (min(bounds.outWidth, bounds.outHeight) / (sample * 2) >= COVER_PX) sample *= 2
            val decoded = BitmapFactory.decodeFile(
                path,
                BitmapFactory.Options().apply { inSampleSize = sample },
            ) ?: return null

            val side = min(decoded.width, decoded.height)
            val scale = COVER_PX.toFloat() / side
            val matrix = Matrix().apply {
                setScale(scale, scale)
                postTranslate(
                    (COVER_PX - decoded.width * scale) / 2f,
                    (COVER_PX - decoded.height * scale) / 2f,
                )
            }
            val shader = BitmapShader(decoded, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            shader.setLocalMatrix(matrix)

            val output = Bitmap.createBitmap(COVER_PX, COVER_PX, Bitmap.Config.ARGB_8888)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.shader = shader }
            val radius = max(COVER_PX / 6f, 1f)
            Canvas(output).drawRoundRect(
                RectF(0f, 0f, COVER_PX.toFloat(), COVER_PX.toFloat()),
                radius,
                radius,
                paint,
            )
            decoded.recycle()
            return output
        }
    }
}
