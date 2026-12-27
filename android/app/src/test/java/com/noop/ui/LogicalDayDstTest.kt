package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * The 04:00 boundary of [logicalDay] across daylight-saving changes (twin of the core's `LogicalDayDSTTests`).
 * Transitions (2026): New York 8 Mar / 1 Nov, London 29 Mar / 25 Oct, Lord Howe 4 Oct / 5 Apr (30 minutes).
 * Qatar has no daylight saving. Only wall-clock times that exist exactly once are used.
 */
class LogicalDayDstTest {

    private val dstZones = listOf(
        Triple("America/New_York", LocalDate.of(2026, 3, 8), LocalDate.of(2026, 11, 1)),
        Triple("Europe/London", LocalDate.of(2026, 3, 29), LocalDate.of(2026, 10, 25)),
        Triple("Australia/Lord_Howe", LocalDate.of(2026, 10, 4), LocalDate.of(2026, 4, 5)),
    )

    private fun at(zone: String, day: LocalDate, hour: Int, minute: Int = 0): ZonedDateTime =
        LocalDateTime.of(day.year, day.month, day.dayOfMonth, hour, minute).atZone(ZoneId.of(zone))

    @Test
    fun onASpringForwardDayTheDayStillRollsAt0400() {
        for ((zone, spring, _) in dstZones) {
            assertEquals("$zone 03:59", spring.minusDays(1), logicalDay(at(zone, spring, 3, 59)))
            for ((h, m) in listOf(4 to 0, 4 to 1, 4 to 30, 4 to 59, 5 to 0, 23 to 59)) {
                assertEquals("$zone $h:$m", spring, logicalDay(at(zone, spring, h, m)))
            }
        }
    }

    @Test
    fun onAFallBackDayTheDayStillRollsAt0400() {
        for ((zone, _, fall) in dstZones) {
            for ((h, m) in listOf(3 to 0, 3 to 30, 3 to 59)) {
                assertEquals("$zone $h:$m", fall.minusDays(1), logicalDay(at(zone, fall, h, m)))
            }
            for ((h, m) in listOf(4 to 0, 4 to 1, 5 to 0, 23 to 59)) {
                assertEquals("$zone $h:$m", fall, logicalDay(at(zone, fall, h, m)))
            }
        }
    }

    @Test
    fun aZoneWithoutDaylightSavingIsUnchanged() {
        val day = LocalDate.of(2026, 3, 8)
        assertEquals(day.minusDays(1), logicalDay(at("Asia/Qatar", day, 3, 59)))
        assertEquals(day, logicalDay(at("Asia/Qatar", day, 4, 0)))
        // The old rule (four real hours back) gives the same date on every minute of a day without a change.
        var t = at("Asia/Qatar", day, 0, 0)
        while (t.toLocalDate() == day) {
            assertEquals(t.minusHours(4).toLocalDate(), logicalDay(t))
            t = t.plusMinutes(10)
        }
    }

    @Test
    fun theYearBoundary() {
        for (zone in listOf("America/New_York", "Europe/London", "Asia/Qatar", "Australia/Lord_Howe")) {
            val newYear = LocalDate.of(2027, 1, 1)
            assertEquals(zone, LocalDate.of(2026, 12, 31), logicalDay(at(zone, newYear, 3, 59)))
            assertEquals(zone, newYear, logicalDay(at(zone, newYear, 4, 0)))
        }
    }

    /** The Today rail (ForgeTodayTimeline): today is [logicalDayNow], yesterday the calendar day before it. */
    @Test
    fun theTimelinesTodayAndYesterdayAcrossNewYorkChanges() {
        val ny = "America/New_York"
        val cases = listOf(
            Triple(at(ny, LocalDate.of(2026, 3, 8), 4, 30), "2026-03-08", "2026-03-07"),
            Triple(at(ny, LocalDate.of(2026, 11, 1), 3, 30), "2026-10-31", "2026-10-30"),
            Triple(at(ny, LocalDate.of(2026, 3, 8), 3, 30), "2026-03-07", "2026-03-06"),
            Triple(at(ny, LocalDate.of(2026, 11, 1), 4, 0), "2026-11-01", "2026-10-31"),
        )
        for ((now, today, yesterday) in cases) {
            val t = logicalDay(now)
            assertEquals("$now", today, t.toString())
            assertEquals("$now", yesterday, t.minusDays(1).toString())
            assertEquals("$now", listOf(yesterday, today), logicalDayKeysEndingAt(now, 2))
        }
    }

    @Test
    fun sevenDayWindowsAcrossTransitionsHaveNoRepeatedOrMissingDates() {
        val qatar = Triple("Asia/Qatar", LocalDate.of(2026, 3, 8), LocalDate.of(2026, 11, 1))
        for ((zone, spring, fall) in dstZones + qatar) {
            for (day in listOf(spring, fall)) {
                val centre = at(zone, day, 12).toInstant()
                var t = centre.minusSeconds(8 * 86_400L)
                while (t < centre.plusSeconds(8 * 86_400L)) {
                    val now = t.atZone(ZoneId.of(zone))
                    val keys = logicalDayKeysEndingAt(now, 7)
                    // The wall-clock rule written out, independent of the code under test.
                    val today = if (now.hour < 4) now.toLocalDate().minusDays(1) else now.toLocalDate()
                    val expected = (6 downTo 0).map { today.minusDays(it.toLong()).toString() }
                    assertEquals("$zone $now", expected, keys)
                    t = t.plusSeconds(600)
                }
            }
        }
    }
}
