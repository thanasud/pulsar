package com.noop.ui

import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class TimelineDayTest {
    @Test fun stepperAndPanEdgesStayAtLocalMidnight() {
        for ((name, date, minutes) in listOf(
            Triple("America/New_York", "2026-03-08", 1380),
            Triple("America/New_York", "2026-11-01", 1500),
            Triple("Australia/Lord_Howe", "2026-04-05", 1470),
            Triple("Australia/Lord_Howe", "2026-10-04", 1410),
            Triple("Asia/Qatar", "2026-12-31", 1440),
        )) {
            val zone = ZoneId.of(name)
            val day = LocalDate.parse(date)
            val start = day.atStartOfDay(zone).toEpochSecond()
            val next = timelineDayStart(start, 1, zone)
            assertEquals(minutes * 60L, next - start)
            assertEquals(start, timelineDayStart(next, -1, zone))
            assertEquals(day.minusDays(1).atStartOfDay(zone).toEpochSecond(), timelineDayStart(next, -2, zone))
        }
    }

    /** Santiago changes at midnight: 6 Sep 2026 starts at 01:00, 4 Apr 2026 runs 25 h (as the Swift test). */
    @Test fun aZoneWhoseMidnightIsSkippedOrRepeated() {
        val zone = ZoneId.of("America/Santiago")
        for (starts in listOf(listOf(1_788_580_800L, 1_788_667_200L, 1_788_750_000L),
                              listOf(1_775_271_600L, 1_775_361_600L, 1_775_448_000L))) {
            assertEquals(starts[1], timelineDayStart(starts[0], 1, zone))
            assertEquals(starts[2], timelineDayStart(starts[1], 1, zone))
            assertEquals(starts[1], timelineDayStart(starts[2], -1, zone))
            assertEquals(starts[0], timelineDayStart(starts[2], -2, zone))
        }
    }

    /** Flying from Doha to New York keeps the shown date and moves its edges to the new zone's midnights. */
    @Test fun aNewTimeZoneKeepsTheShownDate() {
        val doha = ZoneId.of("Asia/Qatar")
        val newYork = ZoneId.of("America/New_York")
        val day = LocalDate.parse("2026-12-20")
        val today = LocalDate.parse("2026-12-22").atStartOfDay(newYork).toEpochSecond()
        val shown = timelineDayInZone(day.atStartOfDay(doha).toEpochSecond(), from = doha, to = newYork, todayStart = today)
        assertEquals(day.atStartOfDay(newYork).toEpochSecond(), shown)
        assertEquals(day.plusDays(1).atStartOfDay(newYork).toEpochSecond(), timelineDayStart(shown, 1, newYork))
        assertEquals(shown, timelineDayInZone(shown, from = newYork, to = newYork, todayStart = today))
    }

    /** At 05:00 on the 23rd in Doha it is 21:00 on the 22nd in New York: the 23rd is not there yet. */
    @Test fun aFlightWestNeverShowsTomorrow() {
        val doha = ZoneId.of("Asia/Qatar")
        val newYork = ZoneId.of("America/New_York")
        val now = LocalDate.parse("2026-12-23").atTime(5, 0).atZone(doha).toEpochSecond()
        val today = timelineDayStart(now, 0, newYork)
        assertEquals(LocalDate.parse("2026-12-22").atStartOfDay(newYork).toEpochSecond(), today)
        assertEquals(today, timelineDayInZone(timelineDayStart(now, 0, doha), from = doha, to = newYork, todayStart = today))
    }
}
