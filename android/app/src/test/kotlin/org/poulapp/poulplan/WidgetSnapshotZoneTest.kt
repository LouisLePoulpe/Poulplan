package org.poulapp.poulplan

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

/** Widgets after a flight: times recomputed in the device's new zone. */
class WidgetSnapshotZoneTest {
    private val paris = ZoneId.of("Europe/Paris")
    private val newYork = ZoneId.of("America/New_York")

    private fun timed(id: String, start: String, end: String) = WidgetEntry(
        id = id, title = id,
        start = Instant.parse(start).toEpochMilli(), end = Instant.parse(end).toEpochMilli(),
        allDay = false, localDay = LocalDate.MIN, time = null, endTime = null,
        color = 0, location = null, openable = true,
    ).inZone(paris)

    private val holiday = WidgetEntry(
        id = "ferie", title = "Férié",
        start = Instant.parse("2026-11-25T00:00:00Z").toEpochMilli(),
        end = Instant.parse("2026-11-26T00:00:00Z").toEpochMilli(),
        allDay = true, localDay = LocalDate.of(2026, 11, 25), time = null, endTime = null,
        color = 0, location = null, openable = false,
    )

    // 09:00–10:00 in Paris = 03:00–04:00 in New York, same day.
    private val meeting = timed("reunion", "2026-11-25T08:00:00Z", "2026-11-25T09:00:00Z")
    // 01:30 in Paris on the 26th = 19:30 in New York on the 25th.
    private val night = timed("nuit", "2026-11-26T00:30:00Z", "2026-11-26T01:00:00Z")

    private val snapshot = WidgetSnapshot(
        firstDayOfWeek = 1,
        upcoming = listOf(meeting, night),
        busyDays = emptyMap(),
        agenda = mapOf(
            LocalDate.of(2026, 11, 25) to listOf(holiday, meeting),
            LocalDate.of(2026, 11, 26) to listOf(night),
        ),
        zone = "Europe/Paris",
    )

    @Test
    fun `a task has no end and a meal says midi or soir`() {
        val timed = meeting.copy(time = "15:00", endTime = "15:45")
        assertEquals("15:00–15:45", timed.times("–"))
        assertEquals("15:00", timed.copy(label = "15:00").times("–"))
        assertEquals("Repas de midi", timed.copy(label = "Repas de midi").inZone(paris).times("–"))
        assertEquals(null, timed.poulpe)
        assertEquals(R.drawable.poulpe_points, timed.copy(from = "points").poulpe)
        assertEquals(R.drawable.poulpe_pitance, timed.copy(from = "pitance").poulpe)
    }

    @Test fun sameZoneKeepsTheSnapshot() {
        assertSame(snapshot, snapshot.inZone(paris))
        assertEquals("09:00", meeting.time)
        assertEquals("01:30", night.time)
    }

    @Test fun olderSnapshotWithoutZoneIsKept() {
        val old = WidgetSnapshot(1, snapshot.upcoming, emptyMap(), snapshot.agenda)
        assertSame(old, old.inZone(newYork))
    }

    @Test fun timesAndDaysFollowTheNewZone() {
        val here = snapshot.inZone(newYork)
        assertEquals("America/New_York", here.zone)
        val upcoming = here.upcoming.associateBy { it.id }
        assertEquals("03:00", upcoming.getValue("reunion").time)
        assertEquals("04:00", upcoming.getValue("reunion").endTime)
        assertEquals("19:30", upcoming.getValue("nuit").time)
        assertEquals(LocalDate.of(2026, 11, 25), upcoming.getValue("nuit").localDay)
        // Agenda of the 25th: the all-day holiday first, then by start time.
        assertEquals(
            listOf("ferie", "reunion", "nuit"),
            here.agenda.getValue(LocalDate.of(2026, 11, 25)).map { it.id },
        )
        assertEquals(null, here.agenda[LocalDate.of(2026, 11, 26)])
    }

    @Test fun eventSpanningMidnightCoversBothDays() {
        // 22:00–02:00 in Paris = 16:00–20:00 in New York: one day only there.
        val late = timed("soiree", "2026-11-25T21:00:00Z", "2026-11-26T01:00:00Z")
        val snap = WidgetSnapshot(1, listOf(late), emptyMap(), mapOf(
            LocalDate.of(2026, 11, 25) to listOf(late),
            LocalDate.of(2026, 11, 26) to listOf(late),
        ), "Europe/Paris")
        val here = snap.inZone(newYork)
        assertEquals(listOf("soiree"), here.agenda.getValue(LocalDate.of(2026, 11, 25)).map { it.id })
        assertEquals(null, here.agenda[LocalDate.of(2026, 11, 26)])
        val back = snap.inZone(ZoneId.of("Asia/Tokyo")) // 06:00–10:00 on the 26th
        assertEquals(listOf("soiree"), back.agenda.getValue(LocalDate.of(2026, 11, 26)).map { it.id })
    }

    @Test fun localTimeEventKeepsItsTime() {
        // Médicament at 09:00 in local time, exported in Paris.
        val pills = timed("medicament", "2026-11-25T08:00:00Z", "2026-11-25T08:15:00Z")
            .copy(floating = true)
        val snap = WidgetSnapshot(1, listOf(pills), emptyMap(), mapOf(
            LocalDate.of(2026, 11, 25) to listOf(pills),
        ), "Europe/Paris")
        val here = snap.inZone(newYork)
        val entry = here.upcoming.single()
        assertEquals("09:00", entry.time)
        assertEquals("09:15", entry.endTime)
        assertEquals(LocalDate.of(2026, 11, 25), entry.localDay)
        // 09:00 in New York = 14:00 UTC: « not over yet » follows local time.
        assertEquals(Instant.parse("2026-11-25T14:00:00Z").toEpochMilli(), entry.start)
        assertEquals(Instant.parse("2026-11-25T14:15:00Z").toEpochMilli(), entry.end)
        assertEquals(listOf("medicament"), here.agenda.getValue(LocalDate.of(2026, 11, 25)).map { it.id })
    }
}
