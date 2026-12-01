package org.poulapp.poulplan

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Widget redrawn when the device's clock or time zone changes (arrival after a
 * flight, manual change), without waiting for the app to export again: the
 * widgets then show the times of the new zone (see WidgetSnapshot.inZone).
 */
abstract class ClockAwareWidgetProvider : HomeWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == Intent.ACTION_TIMEZONE_CHANGED || intent.action == Intent.ACTION_TIME_CHANGED) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, javaClass))
            if (ids.isNotEmpty()) onUpdate(context, manager, ids)
        }
    }
}
