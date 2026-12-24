package com.furkanvarol.koridor

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodCall

/// Widget'ta gösterilen değerler (Flutter tarafı: home_widget.dart).
/// [avg] null ise takip açık ama koridorda değil.
data class WidgetState(
    val avg: Int?,
    val limit: Int = 0,
    val level: String = "ok",
    val name: String = "",
    val max: Int = -1,
    val km: String = "",
    val progress: Int = 0,
) {
    companion object {
        /// Takip kapalıysa null.
        fun from(call: MethodCall): WidgetState? = when (call.argument<String>("state")) {
            "active" -> WidgetState(
                avg = call.argument<Int>("avg") ?: 0,
                limit = call.argument<Int>("limit") ?: 0,
                level = call.argument<String>("level") ?: "ok",
                name = call.argument<String>("name") ?: "",
                max = call.argument<Int>("max") ?: -1,
                km = call.argument<String>("km") ?: "",
                progress = call.argument<Int>("progress") ?: 0,
            )
            "idle" -> WidgetState(avg = null)
            else -> null
        }
    }
}

/// Ortalama hız widget'ı. Android Auto'nun araç widget'ları telefondaki
/// widget'ları gösterdiği için araç ekranına özel ayrı bir kod yoktur.
class CorridorWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        // Uygulama süreci öldüyse state null'dır: "Takip kapalı" gösterilir.
        ids.forEach { manager.updateAppWidget(it, render(context, manager, it, fresh())) }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle,
    ) = manager.updateAppWidget(id, render(context, manager, id, fresh()))

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_CHECK) return super.onReceive(context, intent)
        // Haber sürüyorsa sıradaki güncelleme alarmı yeniden kurar.
        if (fresh() == null) show(context, null)
    }

    companion object {
        private const val ACTION_CHECK = "com.furkanvarol.koridor.WIDGET_CHECK"
        private const val STALE_MS = 90_000L
        private const val REARM_MS = 30_000L

        private var state: WidgetState? = null
        private var updatedAt = 0L
        private var armedAt = 0L

        private fun fresh(): WidgetState? =
            state.takeIf { SystemClock.elapsedRealtime() - updatedAt < STALE_MS }

        /// Bütün widget'ları günceller; [s] null ise "Takip kapalı".
        fun show(context: Context, s: WidgetState?) {
            state = s
            updatedAt = SystemClock.elapsedRealtime()
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, CorridorWidget::class.java))
            if (ids.isEmpty()) return
            ids.forEach { manager.updateAppWidget(it, render(context, manager, it, s)) }
            armCheck(context, s != null)
        }

        /// Süreç aniden ölürse ekranda eski ortalama kalmasın diye alarm kurar.
        private fun armCheck(context: Context, on: Boolean) {
            val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pi = PendingIntent.getBroadcast(
                context, 0,
                Intent(context, CorridorWidget::class.java).setAction(ACTION_CHECK),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val now = SystemClock.elapsedRealtime()
            if (!on) {
                alarms.cancel(pi)
                armedAt = 0
            } else if (armedAt == 0L || now - armedAt >= REARM_MS) {
                alarms.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, now + STALE_MS + REARM_MS, pi)
                armedAt = now
            }
        }

        private fun render(
            context: Context, manager: AppWidgetManager, id: Int, s: WidgetState?,
        ): RemoteViews {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                return RemoteViews(
                    mapOf(
                        SizeF(100f, 40f) to views(context, R.layout.widget_tiny, s),
                        SizeF(100f, 100f) to views(context, R.layout.widget_small, s),
                        SizeF(220f, 140f) to views(context, R.layout.widget_wide, s),
                    )
                )
            }
            val o = manager.getAppWidgetOptions(id)
            val w = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 220)
            val h = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 140)
            val layout = when {
                h < 100 -> R.layout.widget_tiny
                w < 220 || h < 140 -> R.layout.widget_small
                else -> R.layout.widget_wide
            }
            return views(context, layout, s)
        }

        internal fun views(context: Context, layout: Int, s: WidgetState?): RemoteViews {
            val v = RemoteViews(context.packageName, layout)
            val avg = s?.avg
            val active = s != null && avg != null
            val over = active && s?.level == "over"

            v.setInt(
                android.R.id.background, "setBackgroundResource",
                if (over) R.drawable.widget_bg_over else R.drawable.widget_bg,
            )
            v.setTextViewText(R.id.widget_avg, avg?.toString() ?: "—")
            color(
                context, v, R.id.widget_avg,
                when {
                    over -> R.color.widget_over_text
                    !active -> R.color.widget_muted
                    s?.level == "near" -> R.color.widget_near
                    else -> R.color.widget_ok
                },
            )
            v.setTextViewText(R.id.widget_limit, s?.limit?.toString() ?: "")
            v.setViewVisibility(R.id.widget_limit, if (active) View.VISIBLE else View.GONE)
            v.setTextViewText(R.id.widget_name, if (active) s?.name else context.getString(R.string.widget_app))
            v.setTextViewText(
                R.id.widget_max,
                when {
                    s == null -> context.getString(R.string.widget_off)
                    !active -> context.getString(R.string.widget_idle)
                    s.max < 0 -> ""
                    s.max == 0 -> context.getString(R.string.widget_slow_down)
                    else -> context.getString(R.string.widget_max, s.max)
                },
            )
            v.setTextViewText(
                R.id.widget_km,
                if (active) context.getString(R.string.widget_remaining, s?.km) else "",
            )
            v.setViewVisibility(R.id.widget_progress, if (active) View.VISIBLE else View.INVISIBLE)
            v.setProgressBar(R.id.widget_progress, 1000, s?.progress ?: 0, false)

            val text = if (over) R.color.widget_over_text else R.color.widget_text
            val muted = if (over) R.color.widget_over_text else R.color.widget_muted
            color(context, v, R.id.widget_max, text)
            color(context, v, R.id.widget_name, muted)
            color(context, v, R.id.widget_km, muted)

            if (over && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                v.setColorStateList(R.id.widget_progress, "setProgressTintList", R.color.widget_over_text)
            }

            v.setOnClickPendingIntent(
                android.R.id.background,
                PendingIntent.getActivity(
                    context, 1,
                    Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
            return v
        }

        /// Rengi, varsa widget'ı gösteren ekranın temasına göre çözer (araç
        /// ekranı gece, telefon gündüz modunda olabilir).
        private fun color(context: Context, v: RemoteViews, id: Int, res: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                v.setColor(id, "setTextColor", res)
            } else {
                @Suppress("DEPRECATION")
                v.setTextColor(id, context.resources.getColor(res))
            }
        }
    }
}
