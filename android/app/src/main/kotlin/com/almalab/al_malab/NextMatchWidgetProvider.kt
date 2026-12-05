package com.almalab.al_malab

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * The home-screen widget: the member's next match, written by the app
 * (lib/core/home_widget_sync.dart). A tap opens that match, or the app when
 * there is none. A match that has ended is no longer shown, even before the
 * app writes again.
 */
class NextMatchWidgetProvider : HomeWidgetProvider() {

  override fun onUpdate(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetIds: IntArray,
      widgetData: SharedPreferences,
  ) {
    val id = widgetData.getString("match_id", null)
    val ends = widgetData.getString("match_ends", null)?.toLongOrNull() ?: 0L
    val upcoming = id != null && ends > System.currentTimeMillis()

    appWidgetIds.forEach { widgetId ->
      val views =
          RemoteViews(context.packageName, R.layout.next_match_widget).apply {
            if (upcoming) {
              setViewVisibility(R.id.widget_match, View.VISIBLE)
              setViewVisibility(R.id.widget_empty, View.GONE)
              setTextViewText(R.id.widget_title, widgetData.getString("match_title", ""))
              setTextViewText(
                  R.id.widget_when,
                  listOfNotNull(
                          widgetData.getString("match_date", null),
                          widgetData.getString("match_time", null),
                      )
                      .joinToString(" · "),
              )
              val place = widgetData.getString("match_place", null).orEmpty()
              setTextViewText(R.id.widget_place, place)
              setViewVisibility(R.id.widget_place, if (place.isEmpty()) View.GONE else View.VISIBLE)
              setTextViewText(R.id.widget_players, widgetData.getString("match_players", ""))
            } else {
              setViewVisibility(R.id.widget_match, View.GONE)
              setViewVisibility(R.id.widget_empty, View.VISIBLE)
            }
            val link =
                if (upcoming) Uri.parse("almalab://match?id=${Uri.encode(id)}&homeWidget")
                else Uri.parse("almalab://home?homeWidget")
            setOnClickPendingIntent(
                R.id.widget_root,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, link),
            )
          }
      appWidgetManager.updateAppWidget(widgetId, views)
    }
  }
}
