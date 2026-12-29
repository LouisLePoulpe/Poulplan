package org.poulapp.poulplan

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.max
import kotlin.math.min

/**
 * Port of `layoutTimedEvents` (lib/domain/calendar/day_layout.dart): the
 * « Journée » widget places events exactly like the app's day view. Checked
 * against the app's reference cases (test/fixtures/day_layout_cases.json).
 */
object DayLayout {
    const val MINUTES_PER_DAY = 24 * 60

    /** An event on the day's grid, in wall-clock minutes after midnight. */
    data class Slot(
        val id: String,
        val start: Int,
        val end: Int,
        val column: Int,
        val columns: Int,
        /** [start] and [end] with the travel time, clipped to the day. */
        val blockStart: Int = start,
        val blockEnd: Int = end,
    )

    /** A timed event: instants in epoch milliseconds. */
    data class Timed(val id: String, val start: Long, val end: Long, val travel: Int = 0)

    private fun wallMinutes(epochMilli: Long, zone: ZoneId) =
        Instant.ofEpochMilli(epochMilli).atZone(zone)

    fun layout(
        events: List<Timed>,
        day: LocalDate,
        zone: ZoneId,
        minMinutes: Int = 15,
    ): List<Slot> {
        data class Item(val id: String, val start: Int, val end: Int, val blockStart: Int, val blockEnd: Int)

        val items = mutableListOf<Item>()
        for (e in events) {
            val localStart = wallMinutes(e.start, zone)
            val localEnd = wallMinutes(e.end, zone)
            // Same span as eventDaySpan: an event ending at midnight stays
            // on its own day.
            val firstDay = localStart.toLocalDate()
            val lastDay = wallMinutes(if (e.end > e.start) e.end - 1 else e.start, zone).toLocalDate()
            if (day.isBefore(firstDay) || day.isAfter(lastDay)) continue
            var start = if (firstDay == day) localStart.hour * 60 + localStart.minute else 0
            var end = if (localEnd.toLocalDate() == day) {
                localEnd.hour * 60 + localEnd.minute
            } else {
                MINUTES_PER_DAY
            }
            end = max(end, start)
            if (end - start < minMinutes) {
                end = min(start + minMinutes, MINUTES_PER_DAY)
                start = min(start, end - minMinutes)
            }
            // No trip on the side where the event continues on another day.
            val blockStart = if (firstDay == day) max(0, start - e.travel) else start
            val blockEnd = if (localEnd.toLocalDate() == day) min(MINUTES_PER_DAY, end + e.travel) else end
            items.add(Item(e.id, start, end, blockStart, blockEnd))
        }
        items.sortWith(compareBy<Item>({ it.blockStart }, { -it.blockEnd }, { it.id }))

        val result = mutableListOf<Slot>()
        var cluster = mutableListOf<Pair<Item, Int>>()
        val columnEnds = mutableListOf<Int>()
        var clusterEnd = -1
        fun flush() {
            for ((item, column) in cluster) {
                result.add(
                    Slot(
                        item.id, item.start, item.end, column, columnEnds.size,
                        item.blockStart, item.blockEnd,
                    ),
                )
            }
            cluster = mutableListOf()
            columnEnds.clear()
        }
        for (item in items) {
            if (item.blockStart >= clusterEnd) flush()
            var column = columnEnds.indexOfFirst { it <= item.blockStart }
            if (column == -1) {
                column = columnEnds.size
                columnEnds.add(item.blockEnd)
            } else {
                columnEnds[column] = item.blockEnd
            }
            cluster.add(item to column)
            clusterEnd = max(clusterEnd, item.blockEnd)
        }
        flush()
        return result
    }
}
