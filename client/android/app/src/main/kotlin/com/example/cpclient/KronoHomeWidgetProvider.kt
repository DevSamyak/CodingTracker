package com.example.cpclient

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

class KronoHomeWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.krono_home_widget).apply {
                val pendingIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java
                )
                setOnClickPendingIntent(R.id.widget_root, pendingIntent)

                val platform = widgetData.getString("next_contest_platform", "CODLY") ?: "CODLY"
                val title = widgetData.getString("next_contest_title", "All caught up") ?: "All caught up"
                val countdown = widgetData.getString("next_contest_countdown", "No contests") ?: "No contests"
                val streakDays = widgetData.getInt("streak_days", 0)
                val todaySolved = widgetData.getInt("streak_today_solved", 0)
                val goal = widgetData.getInt("streak_daily_goal", 2)

                setTextViewText(R.id.widget_platform_badge, platform)
                setTextViewText(R.id.widget_contest_title, title)
                setTextViewText(R.id.widget_countdown, countdown)
                setTextViewText(
                    R.id.widget_streak_label,
                    "🔥 ${streakDays}d streak · $todaySolved/$goal today"
                )
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
