package org.poulapp.poulplan

import android.app.ActivityOptions
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViews.RemoteCollectionItems
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/**
 * « Journée »: today as a scrolling time line (24 hours, events where they
 * are, a line for the current time) on Android 12+, a list on older versions.
 */
class DayWidgetProvider : ClockAwareWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val snapshot = WidgetSnapshot.read(widgetData)
        for (id in appWidgetIds) render(context, appWidgetManager, id, snapshot)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        render(context, appWidgetManager, appWidgetId, WidgetSnapshot.read(prefs))
    }

    private fun render(context: Context, manager: AppWidgetManager, id: Int, snapshot: WidgetSnapshot?) {
        val zone = ZoneId.systemDefault()
        val now = Instant.now()
        val today = now.atZone(zone).toLocalDate()
        val entries = snapshot?.agenda?.get(today).orEmpty()
        val date = today.format(DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.FRENCH))
            .replaceFirstChar { it.titlecase(Locale.FRENCH) }
        var scrollTarget: Int? = null
        val views = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val listDp = listHeightDp(context, manager, id, entries.any { it.allDay })
            val nowMinute = now.atZone(zone).toLocalTime().let { it.hour * 60 + it.minute }
            scrollTarget = centeredScrollTarget(nowMinute, listDp, hourDp(context))
            timeline(context, entries, now, zone, listDp, nextViewTypeCount(context, id))
        } else {
            DayListRenderer.render(context, entries, now)
        }
        views.setTextViewText(R.id.day_date, date)
        views.setOnClickPendingIntent(R.id.day_header, launchIntent(context, "open"))
        views.setOnClickPendingIntent(R.id.widget_open, launchIntent(context, "open"))
        views.setOnClickPendingIntent(R.id.widget_add, launchIntent(context, "new"))
        manager.updateAppWidget(id, views)
        scrollTarget?.let { rescroll(context, manager, id, it) }
    }

    /**
     * Estimated height of the time line in dp: the widget's height (portrait
     * or landscape size, as reported by the launcher) minus the padding, the
     * header and, when there are any, the all-day chips.
     */
    private fun hourDp(context: Context) =
        context.resources.getDimension(R.dimen.widget_hour_height) /
            context.resources.displayMetrics.density

    /**
     * The launcher builds a new list at each full update and applies the
     * scroll before the list has its rows, which Android ignores (the list
     * stayed on 00:00). The scroll is sent again once the list is displayed,
     * as a partial update that keeps the views.
     */
    private fun rescroll(context: Context, manager: AppWidgetManager, id: Int, target: Int) {
        val main = Handler(Looper.getMainLooper())
        for (delay in longArrayOf(700, 2000)) {
            main.postDelayed({
                val partial = RemoteViews(context.packageName, R.layout.widget_day)
                partial.setScrollPosition(R.id.day_list, target)
                manager.partiallyUpdateAppWidget(id, partial)
            }, delay)
        }
    }

    /**
     * 1, then 2, then 1… for each update of widget [id]. The launcher keeps
     * the list's adapter, and its scroll position, while the number of view
     * types stays the same: changing it gives a new adapter, so the list
     * starts again from the top and [centeredScrollTarget] (which scrolls
     * down from the top) always lands the « now » line in the middle,
     * wherever the list was before.
     */
    private fun nextViewTypeCount(context: Context, id: Int): Int {
        val prefs = context.getSharedPreferences("PoulplanDayWidget", Context.MODE_PRIVATE)
        val next = if (prefs.getInt("view_types_$id", 1) == 1) 2 else 1
        prefs.edit().putInt("view_types_$id", next).apply()
        return next
    }

    private fun listHeightDp(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        hasAllDay: Boolean,
    ): Float {
        val options = manager.getAppWidgetOptions(id)
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val key = if (landscape) {
            AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
        } else {
            AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT
        }
        val heightDp = options.getInt(key, 0).takeIf { it > 0 }?.toFloat() ?: DEFAULT_HEIGHT_DP
        return max(0f, heightDp - CHROME_DP - (if (hasAllDay) ALL_DAY_ROW_DP else 0f))
    }

    private fun target(entry: WidgetEntry) =
        if (entry.openable) "event/${Uri.encode(entry.id)}" else "open"

    private fun minutes(time: String?): Int? = time?.let {
        val t = LocalTime.parse(it)
        t.hour * 60 + t.minute
    }

    private fun timeline(
        context: Context,
        entries: List<WidgetEntry>,
        now: Instant,
        zone: ZoneId,
        listDp: Float,
        viewTypeCount: Int,
    ): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_day)
        val nowMinute = now.atZone(zone).toLocalTime().let { it.hour * 60 + it.minute }

        // All-day events: up to two chips above the time line.
        val allDay = entries.filter { it.allDay }
        val allDayViews = listOf(R.id.tl_allday_0, R.id.tl_allday_1)
        views.setViewVisibility(R.id.tl_allday_row, if (allDay.isEmpty()) View.GONE else View.VISIBLE)
        allDayViews.forEachIndexed { i, viewId ->
            val entry = allDay.getOrNull(i)
            if (entry == null) {
                views.setViewVisibility(viewId, View.GONE)
                return@forEachIndexed
            }
            views.setViewVisibility(viewId, View.VISIBLE)
            val more = if (i == allDayViews.lastIndex && allDay.size > allDayViews.size) {
                " (+${allDay.size - allDayViews.size})"
            } else ""
            views.setTextViewText(viewId, entry.title + more)
            views.setInt(viewId, "setBackgroundColor", entry.color or 0xFF000000.toInt())
            views.setOnClickPendingIntent(viewId, launchIntent(context, target(entry)))
        }

        val placed = layoutDay(entries.filter { !it.allDay }, now.atZone(zone).toLocalDate(), zone)
        val hourDp = context.resources.getDimension(R.dimen.widget_hour_height) /
            context.resources.displayMetrics.density
        val items = RemoteCollectionItems.Builder().setHasStableIds(true)
            .setViewTypeCount(viewTypeCount)
        for (hour in 0 until 24) {
            items.addItem(hour.toLong(), hourItem(context, hour, hourDp, placed, now, nowMinute))
        }
        views.setRemoteAdapter(R.id.day_list, items.build())
        views.setPendingIntentTemplate(R.id.day_list, templateIntent(context))
        views.setScrollPosition(R.id.day_list, centeredScrollTarget(nowMinute, listDp, hourDp))
        return views
    }

    /** An event of the day, in minutes since midnight, and its column. */
    private class Placed(
        val entry: WidgetEntry,
        val start: Int,
        val end: Int,
        val column: Int,
        val columns: Int,
        /** Travel time before or after the event, rather than the event. */
        val travel: Boolean = false,
        /** Over at that instant: shown fainter. */
        val over: Long = entry.end,
        /** The box goes on right above or below (event and its travel time). */
        val joinTop: Boolean = false,
        val joinBottom: Boolean = false,
    ) {
        /** Title in the hour that shows the biggest part of it. */
        val titleHour: Int = (start / 60..min(23, (end - 1) / 60)).maxByOrNull { h ->
            min(end, h * 60 + 60) - max(start, h * 60)
        } ?: (start / 60)
    }

    /**
     * Same placement as the app's day view ([DayLayout], ported from the
     * app): minutes from the real start and end (a night from the day before
     * covers the morning), columns per overlap group.
     */
    private fun layoutDay(timed: List<WidgetEntry>, day: LocalDate, zone: ZoneId): List<Placed> {
        val byId = timed.associateBy { it.id }
        return DayLayout.layout(
            timed.map { DayLayout.Timed(it.id, it.start, it.end, it.travel) }, day, zone,
        ).flatMap { slot ->
            val entry = byId[slot.id] ?: return@flatMap emptyList()
            val column = min(slot.column, SLOTS - 1)
            val columns = min(SLOTS, slot.columns)
            buildList {
                add(
                    Placed(
                        entry, slot.start, slot.end, column, columns,
                        joinTop = slot.blockStart < slot.start, joinBottom = slot.blockEnd > slot.end,
                    ),
                )
                if (slot.blockStart < slot.start) {
                    add(
                        Placed(
                            entry, slot.blockStart, slot.start, column, columns, true,
                            entry.start, joinBottom = true,
                        ),
                    )
                }
                if (slot.blockEnd > slot.end) {
                    add(
                        Placed(
                            entry, slot.end, slot.blockEnd, column, columns, true,
                            entry.end + entry.travel * 60_000L, joinTop = true,
                        ),
                    )
                }
            }
        }
    }

    private fun hourItem(
        context: Context,
        hour: Int,
        hourDp: Float,
        placed: List<Placed>,
        now: Instant,
        nowMinute: Int,
    ): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_day_hour)
        views.setTextViewText(R.id.tl_hour, String.format(Locale.FRENCH, "%02d:00", hour))
        val from = hour * 60
        val to = from + 60
        val dpPerMinute = hourDp / 60f
        // Events first: they keep their lane if an hour is ever too busy.
        val slices = placed.filter { it.start < to && it.end > from }
            .sortedWith(compareBy({ it.travel }, { it.column }))
        LANES.forEachIndexed { i, (lane, slots) ->
            val p = slices.getOrNull(i)
            if (p == null) {
                views.setViewVisibility(lane, View.GONE)
                return@forEachIndexed
            }
            // One box over the hours and with its travel time; a small gap and
            // rounded corners only at its real ends.
            val openTop = p.start < from || p.joinTop
            val openBottom = p.end > to || p.joinBottom
            val top = (max(p.start, from) - from) * dpPerMinute + (if (openTop) 0f else 1f)
            val bottom = (min(p.end, to) - from) * dpPerMinute - (if (openBottom) 0f else 1f)
            val background = when {
                openTop && openBottom -> R.drawable.widget_event_background_middle
                openTop -> R.drawable.widget_event_background_bottom
                openBottom -> R.drawable.widget_event_background_top
                else -> R.drawable.widget_event_background
            }
            views.setViewVisibility(lane, View.VISIBLE)
            views.setViewLayoutMargin(lane, RemoteViews.MARGIN_TOP, top, TypedValue.COMPLEX_UNIT_DIP)
            views.setViewLayoutHeight(lane, max(1f, bottom - top), TypedValue.COMPLEX_UNIT_DIP)
            slots.forEachIndexed { c, slot ->
                when {
                    c >= p.columns -> views.setViewVisibility(slot.box, View.GONE)
                    c != p.column -> views.setViewVisibility(slot.box, View.INVISIBLE)
                    else -> {
                        views.setViewVisibility(slot.box, View.VISIBLE)
                        // Same look as the app (EventStyle): event colour at
                        // 25 % behind the text, full colour in the bar;
                        // finished events fainter.
                        // Travel time: the same colour, paler.
                        val finished = p.over <= now.toEpochMilli()
                        val rgb = p.entry.color and 0xFFFFFF
                        val tintAlpha = when {
                            p.travel -> if (finished) 0x0F else 0x1C
                            else -> if (finished) 0x1A else 0x40
                        }
                        val barAlpha = if (finished) 0x80 else 0xFF
                        val tint = tintAlpha shl 24 or rgb
                        views.setInt(slot.box, "setBackgroundResource", background)
                        views.setColorStateList(
                            slot.box, "setBackgroundTintList", ColorStateList.valueOf(tint),
                        )
                        views.setInt(
                            slot.bar, "setBackgroundColor",
                            barAlpha shl 24 or rgb,
                        )
                        if (finished || p.travel) {
                            views.setColorInt(
                                slot.text, "setTextColor",
                                context.themedColor(R.color.widget_text_dim, night = false),
                                context.themedColor(R.color.widget_text_dim, night = true),
                            )
                        }
                        // Title and times on two lines when they fit, else
                        // « title · start » on one line, smaller in a short box
                        // (a 20 min event is not as tall as a 12 sp line).
                        val height = bottom - top
                        val lines = max(1, ((height - 2f) / LINE_DP).toInt())
                        val text = when {
                            hour != p.titleHour -> ""
                            // Under about 15 minutes, the block alone.
                            p.travel -> if (height < 12f) "" else "Trajet · ${p.entry.travel} min"
                            lines == 1 -> "${p.entry.title} · ${p.entry.time ?: ""}"
                            else -> "${p.entry.title}\n${p.entry.time}–${p.entry.endTime ?: ""}"
                        }
                        views.setTextViewTextSize(
                            slot.text, TypedValue.COMPLEX_UNIT_SP, if (height < LINE_DP + 2f) 10f else 12f,
                        )
                        views.setInt(slot.text, "setMaxLines", lines)
                        views.setTextViewText(slot.text, text)
                        views.setOnClickFillInIntent(
                            slot.box, Intent().setData(Uri.parse("poulplan://${target(p.entry)}")),
                        )
                    }
                }
            }
        }
        val showNow = nowMinute in from until to
        views.setViewVisibility(R.id.tl_now, if (showNow) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.tl_now_dot, if (showNow) View.VISIBLE else View.GONE)
        if (showNow) {
            val y = (nowMinute - from) * dpPerMinute
            views.setViewLayoutMargin(R.id.tl_now, RemoteViews.MARGIN_TOP, max(0f, y - 1f), TypedValue.COMPLEX_UNIT_DIP)
            views.setViewLayoutMargin(R.id.tl_now_dot, RemoteViews.MARGIN_TOP, max(0f, y - 4f), TypedValue.COMPLEX_UNIT_DIP)
        }
        return views
    }

    /** Opens the app; each event box fills in its poulplan:// link. */
    private fun templateIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return PendingIntent.getActivity(context, 1, intent, flags)
        }
        val options = ActivityOptions.makeBasic()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            options.setPendingIntentCreatorBackgroundActivityStartMode(
                ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED,
            )
        } else {
            @Suppress("DEPRECATION")
            options.pendingIntentBackgroundActivityStartMode =
                ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
        }
        return PendingIntent.getActivity(context, 1, intent, flags, options.toBundle())
    }

    /** An event box: tinted container, colour bar, text. */
    private data class Slot(val box: Int, val bar: Int, val text: Int)

    private companion object {
        const val SLOTS = 4

        /** Height of a 12 sp line in the event boxes. */
        const val LINE_DP = 15f
        /** Used when the launcher does not report the widget's height. */
        const val DEFAULT_HEIGHT_DP = 250f
        /** Padding (2 × 12 dp) + header row (36 dp + 6 dp). */
        const val CHROME_DP = 24f + 42f
        /** All-day chips row (22 dp + 4 dp). */
        const val ALL_DAY_ROW_DP = 26f
        val LANES = listOf(
            R.id.tl_lane_0 to listOf(
                Slot(R.id.tl_lane_0_0, R.id.tl_lane_0_0_bar, R.id.tl_lane_0_0_text),
                Slot(R.id.tl_lane_0_1, R.id.tl_lane_0_1_bar, R.id.tl_lane_0_1_text),
                Slot(R.id.tl_lane_0_2, R.id.tl_lane_0_2_bar, R.id.tl_lane_0_2_text),
                Slot(R.id.tl_lane_0_3, R.id.tl_lane_0_3_bar, R.id.tl_lane_0_3_text),
            ),
            R.id.tl_lane_1 to listOf(
                Slot(R.id.tl_lane_1_0, R.id.tl_lane_1_0_bar, R.id.tl_lane_1_0_text),
                Slot(R.id.tl_lane_1_1, R.id.tl_lane_1_1_bar, R.id.tl_lane_1_1_text),
                Slot(R.id.tl_lane_1_2, R.id.tl_lane_1_2_bar, R.id.tl_lane_1_2_text),
                Slot(R.id.tl_lane_1_3, R.id.tl_lane_1_3_bar, R.id.tl_lane_1_3_text),
            ),
            R.id.tl_lane_2 to listOf(
                Slot(R.id.tl_lane_2_0, R.id.tl_lane_2_0_bar, R.id.tl_lane_2_0_text),
                Slot(R.id.tl_lane_2_1, R.id.tl_lane_2_1_bar, R.id.tl_lane_2_1_text),
                Slot(R.id.tl_lane_2_2, R.id.tl_lane_2_2_bar, R.id.tl_lane_2_2_text),
                Slot(R.id.tl_lane_2_3, R.id.tl_lane_2_3_bar, R.id.tl_lane_2_3_text),
            ),
            R.id.tl_lane_3 to listOf(
                Slot(R.id.tl_lane_3_0, R.id.tl_lane_3_0_bar, R.id.tl_lane_3_0_text),
                Slot(R.id.tl_lane_3_1, R.id.tl_lane_3_1_bar, R.id.tl_lane_3_1_text),
                Slot(R.id.tl_lane_3_2, R.id.tl_lane_3_2_bar, R.id.tl_lane_3_2_text),
                Slot(R.id.tl_lane_3_3, R.id.tl_lane_3_3_bar, R.id.tl_lane_3_3_text),
            ),
            R.id.tl_lane_4 to listOf(
                Slot(R.id.tl_lane_4_0, R.id.tl_lane_4_0_bar, R.id.tl_lane_4_0_text),
                Slot(R.id.tl_lane_4_1, R.id.tl_lane_4_1_bar, R.id.tl_lane_4_1_text),
                Slot(R.id.tl_lane_4_2, R.id.tl_lane_4_2_bar, R.id.tl_lane_4_2_text),
                Slot(R.id.tl_lane_4_3, R.id.tl_lane_4_3_bar, R.id.tl_lane_4_3_text),
            ),
            R.id.tl_lane_5 to listOf(
                Slot(R.id.tl_lane_5_0, R.id.tl_lane_5_0_bar, R.id.tl_lane_5_0_text),
                Slot(R.id.tl_lane_5_1, R.id.tl_lane_5_1_bar, R.id.tl_lane_5_1_text),
                Slot(R.id.tl_lane_5_2, R.id.tl_lane_5_2_bar, R.id.tl_lane_5_2_text),
                Slot(R.id.tl_lane_5_3, R.id.tl_lane_5_3_bar, R.id.tl_lane_5_3_text),
            ),
        )
    }
}

/** List version of « Journée » for Android < 12 (no layout changes from code). */
object DayListRenderer {
    private val rows = listOf(
        listOf(R.id.day_row_0, R.id.day_row_0_time, R.id.day_row_0_bar, R.id.day_row_0_title, R.id.day_row_0_place),
        listOf(R.id.day_row_1, R.id.day_row_1_time, R.id.day_row_1_bar, R.id.day_row_1_title, R.id.day_row_1_place),
        listOf(R.id.day_row_2, R.id.day_row_2_time, R.id.day_row_2_bar, R.id.day_row_2_title, R.id.day_row_2_place),
        listOf(R.id.day_row_3, R.id.day_row_3_time, R.id.day_row_3_bar, R.id.day_row_3_title, R.id.day_row_3_place),
        listOf(R.id.day_row_4, R.id.day_row_4_time, R.id.day_row_4_bar, R.id.day_row_4_title, R.id.day_row_4_place),
        listOf(R.id.day_row_5, R.id.day_row_5_time, R.id.day_row_5_bar, R.id.day_row_5_title, R.id.day_row_5_place),
        listOf(R.id.day_row_6, R.id.day_row_6_time, R.id.day_row_6_bar, R.id.day_row_6_title, R.id.day_row_6_place),
        listOf(R.id.day_row_7, R.id.day_row_7_time, R.id.day_row_7_bar, R.id.day_row_7_title, R.id.day_row_7_place),
    )

    fun render(context: Context, entries: List<WidgetEntry>, now: Instant): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_day_list)
        views.setViewVisibility(R.id.day_empty, if (entries.isEmpty()) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.day_more, if (entries.size > rows.size) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.day_more, "+ ${entries.size - rows.size}")
        rows.forEachIndexed { i, (row, time, bar, title, place) ->
            val entry = entries.getOrNull(i)
            if (entry == null) {
                views.setViewVisibility(row, View.GONE)
                return@forEachIndexed
            }
            val finished = !entry.allDay && entry.end <= now.toEpochMilli()
            views.setViewVisibility(row, View.VISIBLE)
            views.setTextViewText(time, if (entry.allDay) "Journée" else "${entry.time}\n${entry.endTime ?: ""}")
            views.setTextViewText(title, entry.title)
            val location = entry.location?.takeIf { it.isNotBlank() }
            views.setViewVisibility(place, if (location == null) View.GONE else View.VISIBLE)
            views.setTextViewText(place, location ?: "")
            views.setInt(bar, "setBackgroundColor", entry.color)
            val alpha = if (finished) 0x66 else 0xFF
            val textColor = (alpha shl 24) or (context.getColor(R.color.widget_text) and 0xFFFFFF)
            views.setTextColor(title, textColor)
            views.setTextColor(time, textColor)
            val target = if (entry.openable) "event/${Uri.encode(entry.id)}" else "open"
            views.setOnClickPendingIntent(row, launchIntent(context, target))
        }
        return views
    }
}
