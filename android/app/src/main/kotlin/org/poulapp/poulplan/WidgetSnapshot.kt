package org.poulapp.poulplan

import android.content.SharedPreferences
import android.text.SpannableString
import android.text.Spanned
import android.text.style.StrikethroughSpan
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.min
import kotlin.math.roundToInt
import org.json.JSONObject

/** One upcoming event, as exported by the app (lib/domain/widgets). */
data class WidgetEntry(
    val id: String,
    val title: String,
    val start: Long,
    val end: Long,
    val allDay: Boolean,
    val localDay: LocalDate,
    val time: String?,
    val endTime: String?,
    val color: Int,
    val location: String?,
    val openable: Boolean,
    /** In local time: same wall-clock time in every zone. */
    val floating: Boolean = false,
    /** Travel time shown before and after the event, in minutes. */
    val travel: Int = 0,
    /** App of the family it comes from (`points`, `pitance`); null: this one. */
    val from: String? = null,
    /** Shown in place of the times: a task has no end, a meal is « midi ». */
    val label: String? = null,
    /** A task done or a meal cooked: crossed out. */
    val done: Boolean = false,
) {
    /** « 14:00–15:00 », or what is said in its place. */
    fun times(separator: String): String =
        label ?: listOfNotNull(time, endTime).joinToString(separator)

    /** The octopus of the app it comes from. */
    val poulpe: Int?
        get() = when (from) {
            "points" -> R.drawable.poulpe_points
            "pitance" -> R.drawable.poulpe_pitance
            else -> null
        }

    /** Its title, crossed out once done. */
    fun titleText(text: String = title): CharSequence =
        if (!done) text
        else SpannableString(text).apply {
            setSpan(StrikethroughSpan(), 0, min(title.length, length), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }

    /**
     * Day and times of a timed event seen from [zone]. All-day dates and
     * events in local time keep their day and times; the instants of the
     * latter move to the same wall-clock time in [zone].
     */
    fun inZone(zone: ZoneId): WidgetEntry {
        if (allDay) return this
        if (floating) {
            val clock = time?.let { runCatching { LocalTime.parse(it) }.getOrNull() } ?: return this
            val newStart = localDay.atTime(clock).atZone(zone).toInstant().toEpochMilli()
            return copy(start = newStart, end = newStart + (end - start))
        }
        val startAt = Instant.ofEpochMilli(start).atZone(zone)
        return copy(
            localDay = startAt.toLocalDate(),
            time = CLOCK.format(startAt),
            endTime = CLOCK.format(Instant.ofEpochMilli(end).atZone(zone)),
        )
    }

    /** Last day (inclusive) covered in [zone]; an event ending at midnight does not spill over. */
    fun lastDayIn(zone: ZoneId): LocalDate =
        if (allDay) {
            Instant.ofEpochMilli(end).atZone(ZoneOffset.UTC).toLocalDate().minusDays(1).let {
                if (it.isBefore(localDay)) localDay else it
            }
        } else {
            Instant.ofEpochMilli(if (end > start) end - 1 else start).atZone(zone).toLocalDate()
        }

    companion object {
        private val CLOCK: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

        /** Order of a day's events: all-day first, then by start, then by title. */
        val DAY_ORDER: Comparator<WidgetEntry> =
            compareBy<WidgetEntry>({ !it.allDay }, { it.start }, { it.title })
    }
}

/** Snapshot written by the app; the widgets re-read it on every update. */
class WidgetSnapshot(
    val firstDayOfWeek: Int,
    val upcoming: List<WidgetEntry>,
    val busyDays: Map<LocalDate, List<Int>>,
    /** All the events of each day of the coming week (« Journée » widget). */
    val agenda: Map<LocalDate, List<WidgetEntry>>,
    /** IANA zone the app computed the days and times in (null: older app). */
    val zone: String? = null,
) {
    /**
     * The snapshot seen from [zone]. Unchanged when the app built it in that
     * zone; otherwise (the device changed time zone since the app last
     * exported, e.g. after a flight) the times and days of timed events are
     * recomputed so the widgets show local times right away.
     */
    fun inZone(zone: ZoneId): WidgetSnapshot {
        if (this.zone == null || this.zone == zone.id) return this
        val upcomingHere = upcoming.map { it.inZone(zone) }
            .sortedWith(compareBy<WidgetEntry> { it.localDay }.then(WidgetEntry.DAY_ORDER))
        val first = agenda.keys.minOrNull()?.minusDays(1)
        val last = agenda.keys.maxOrNull()?.plusDays(1)
        val days = mutableMapOf<LocalDate, MutableList<WidgetEntry>>()
        for ((day, list) in agenda) {
            for (e in list) if (e.allDay) days.getOrPut(day) { mutableListOf() }.add(e)
        }
        if (first != null && last != null) {
            val timed = agenda.values.flatten().filter { !it.allDay }
                .distinctBy { it.id to it.start }.map { it.inZone(zone) }
            for (e in timed) {
                var day = e.localDay
                val lastDay = e.lastDayIn(zone)
                while (!day.isAfter(lastDay)) {
                    if (!day.isBefore(first) && !day.isAfter(last)) {
                        days.getOrPut(day) { mutableListOf() }.add(e)
                    }
                    day = day.plusDays(1)
                }
            }
        }
        return WidgetSnapshot(
            firstDayOfWeek,
            upcomingHere,
            busyDays,
            days.mapValues { (_, list) -> list.sortedWith(WidgetEntry.DAY_ORDER) },
            zone.id,
        )
    }

    /** Events not over yet at [now] (the snapshot may be a few hours old). */
    fun upcomingAt(now: Instant, zone: ZoneId): List<WidgetEntry> {
        val today = now.atZone(zone).toLocalDate()
        return upcoming.filter { e ->
            if (e.allDay) {
                // End is the UTC midnight of the (exclusive) end date.
                Instant.ofEpochMilli(e.end).atZone(ZoneOffset.UTC).toLocalDate().isAfter(today)
            } else {
                e.end > now.toEpochMilli()
            }
        }
    }

    companion object {
        const val KEY = "snapshot"

        fun read(prefs: SharedPreferences): WidgetSnapshot? {
            val raw = prefs.getString(KEY, null) ?: return null
            return try {
                parse(JSONObject(raw)).inZone(ZoneId.systemDefault())
            } catch (e: Exception) {
                null
            }
        }

        private fun entry(o: JSONObject) = WidgetEntry(
            id = o.getString("id"),
            title = o.getString("title"),
            start = o.optLong("start", o.getLong("end")),
            end = o.getLong("end"),
            allDay = o.getBoolean("allDay"),
            localDay = LocalDate.parse(o.getString("localDay")),
            time = if (o.isNull("time")) null else o.getString("time"),
            endTime = if (o.isNull("endTime")) null else o.optString("endTime"),
            color = o.getLong("color").toInt(),
            location = if (o.isNull("location")) null else o.getString("location"),
            openable = o.optBoolean("openable", true),
            floating = o.optBoolean("floating", false),
            travel = o.optInt("travel", 0),
            from = if (o.isNull("from")) null else o.getString("from"),
            label = if (o.isNull("label")) null else o.getString("label"),
            done = o.optBoolean("done", false),
        )

        private fun parse(json: JSONObject): WidgetSnapshot {
            val list = json.getJSONArray("upcoming")
            val entries = (0 until list.length()).map { entry(list.getJSONObject(it)) }
            val busy = json.getJSONObject("busyDays")
            val days = mutableMapOf<LocalDate, List<Int>>()
            for (key in busy.keys()) {
                val colors = busy.getJSONArray(key)
                days[LocalDate.parse(key)] = (0 until colors.length()).map {
                    colors.getLong(it).toInt()
                }
            }
            val agendaJson = json.optJSONObject("agenda") ?: JSONObject()
            val agenda = mutableMapOf<LocalDate, List<WidgetEntry>>()
            for (key in agendaJson.keys()) {
                val items = agendaJson.getJSONArray(key)
                agenda[LocalDate.parse(key)] =
                    (0 until items.length()).map { entry(items.getJSONObject(it)) }
            }
            val zone = json.optString("zone").takeIf { it.isNotEmpty() }
            return WidgetSnapshot(json.optInt("firstDayOfWeek", 1), entries, days, agenda, zone)
        }
    }
}

/** Opens the app on a given screen ([path]: open, new, event/<id>). */
fun launchIntent(context: android.content.Context, path: String): android.app.PendingIntent =
    es.antonborri.home_widget.HomeWidgetLaunchIntent.getActivity(
        context, MainActivity::class.java, android.net.Uri.parse("poulplan://$path"),
    )

/** « Aujourd'hui », « Demain » or « mar. 5 nov. ». */
fun dayLabel(day: LocalDate, today: LocalDate): String = when (day) {
    today -> "Aujourd'hui"
    today.plusDays(1) -> "Demain"
    else -> day.format(DateTimeFormatter.ofPattern("EEE d MMM", Locale.FRENCH))
        .replaceFirstChar { it.titlecase(Locale.FRENCH) }
}

/** Extra scroll Android adds when it scrolls an item into view (fading edge length). */
private const val FADING_EDGE_DP = 12f

/**
 * Adapter position to hand to `smoothScrollToPosition` so that the red line
 * (the current time) ends up in the middle of the time line.
 *
 * Scrolling down to a position that is not visible yet brings that item to
 * the bottom of the list, [FADING_EDGE_DP] short of the edge (the list's
 * extra scroll). The line is then `(position + 1 - nowHours)` hours above
 * that bottom, so the position that puts it at half the height is
 * `nowHours - 1 + (listDp / 2 - edge) / hourDp`, rounded to the nearest hour
 * (precision: half an hour). Early in the morning the target is already on
 * screen and nothing scrolls; late in the evening the list stops at 23:00.
 */
fun centeredScrollTarget(nowMinute: Int, listDp: Float, hourDp: Float): Int {
    val nowHours = nowMinute / 60f
    val target = nowHours - 1f + (listDp / 2f - FADING_EDGE_DP) / hourDp
    return target.roundToInt().coerceIn(0, 23)
}

/** A colour resource resolved for the light or the dark theme, whatever the system's. */
fun android.content.Context.themedColor(id: Int, night: Boolean): Int {
    val config = android.content.res.Configuration(resources.configuration)
    val mode = if (night) {
        android.content.res.Configuration.UI_MODE_NIGHT_YES
    } else {
        android.content.res.Configuration.UI_MODE_NIGHT_NO
    }
    config.uiMode = (config.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK.inv()) or mode
    return createConfigurationContext(config).getColor(id)
}
