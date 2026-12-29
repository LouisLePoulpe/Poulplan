package org.poulapp.poulplan

import java.io.File
import java.time.LocalDate
import java.time.ZoneId
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test

/** The widget lays out the app's reference cases exactly like the app. */
class DayLayoutTest {
    @Test
    fun matchesTheAppReferenceCases() {
        val file = File("../../test/fixtures/day_layout_cases.json")
        val cases = JSONArray(file.readText())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val events = c.getJSONArray("events").let { a ->
                (0 until a.length()).map { j ->
                    val e = a.getJSONObject(j)
                    DayLayout.Timed(
                        e.getString("id"), e.getLong("start"), e.getLong("end"), e.optInt("travel", 0),
                    )
                }
            }
            val expected = c.getJSONArray("expected").let { a ->
                (0 until a.length()).map { j ->
                    val e = a.getJSONObject(j)
                    DayLayout.Slot(
                        e.getString("id"), e.getInt("start"), e.getInt("end"),
                        e.getInt("column"), e.getInt("columns"),
                        e.getInt("blockStart"), e.getInt("blockEnd"),
                    )
                }
            }
            val actual = DayLayout.layout(
                events, LocalDate.parse(c.getString("day")), ZoneId.of(c.getString("zone")),
            )
            assertEquals(c.getString("name"), expected, actual)
        }
    }
}
