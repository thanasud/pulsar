package com.noop.widget

import com.noop.ui.logicalDay
import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The day widgets keep the app's day, which rolls at 04:00, and read what an older version stored. */
class DayWidgetsTest {
    private fun day(month: Int, day: Int, hour: Int) =
        logicalDay(ZonedDateTime.of(2026, month, day, hour, 0, 0, 0, ZoneId.of("Europe/Berlin"))).toString()

    private val food = """{"day":"2026-12-22","eaten":1850,"protein":120,"carbs":180,"fat":60,"goal":2300}"""

    @Test fun foodLoggedInTheEveningStaysUntilFour() {
        assertEquals(1850.0, DayWidgets.parseFood(food, day(12, 22, 23))!!.eaten, 0.0)
        assertEquals(1850.0, DayWidgets.parseFood(food, day(12, 23, 0))!!.eaten, 0.0)
        assertEquals(450.0, DayWidgets.parseFood(food, day(12, 23, 3))!!.left!!, 0.0)
        assertNull(DayWidgets.parseFood(food, day(12, 23, 4)))
    }

    /** A brief is today's until the app's day rolls; afterwards it may not pass for today's. */
    @Test fun aBriefIsTodaysUntilFourTheNextMorning() {
        val zone = ZoneId.of("Europe/Berlin")
        fun at(day: Int, hour: Int) = ZonedDateTime.of(2026, 12, day, hour, 0, 0, 0, zone)
        val brief = StoredCoachBrief("**Easy day.** Walk a little.", at(22, 7).toInstant().toEpochMilli())
        assertTrue(brief.isToday(at(22, 20)))
        assertTrue(brief.isToday(at(23, 2)))
        assertFalse(brief.isToday(at(23, 7)))
        assertFalse(StoredCoachBrief("No moment", 0L).isToday(at(22, 20)))
        assertEquals("Easy day.", brief.firstSentence)
    }

    /** The stored series ends on the day it was written: the next day its last figure is yesterday's. */
    @Test fun theLastDayOfAnOldSeriesIsNotToday() {
        val days = listOf("2026-12-21", "2026-12-22")
        assertEquals(LatestDay(9000.0, true, "2026-12-22"), latestDay(listOf(4000.0, 9000.0), days, "2026-12-22"))
        assertEquals(LatestDay(9000.0, false, "2026-12-22"), latestDay(listOf(4000.0, 9000.0), days, "2026-12-23"))
        assertEquals(LatestDay(4000.0, false, "2026-12-21"), latestDay(listOf(4000.0, null), days, "2026-12-22"))
        // At 03:00 with the new night banked the series already ends on the new calendar day: that is today.
        assertEquals(LatestDay(9000.0, true, "2026-12-22"), latestDay(listOf(4000.0, 9000.0), days, "2026-12-21"))
        assertNull(latestDay(listOf(null, null), days, "2026-12-22"))
    }

    /** The first nights: named only without a Charge, and only on the day they were counted. */
    @Test fun theNightsLeftAreNamedOnlyForTheDayTheyWereCounted() {
        assertEquals(2, WidgetSnapshotStore.nightsLeftToShow(null, 2, countedOn = 20_000, today = 20_000))
        assertNull(WidgetSnapshotStore.nightsLeftToShow(61, 2, countedOn = 20_000, today = 20_000))
        assertNull(WidgetSnapshotStore.nightsLeftToShow(null, 2, countedOn = 20_000, today = 20_001))
        assertNull(WidgetSnapshotStore.nightsLeftToShow(null, -1, countedOn = 20_000, today = 20_000))
    }

    /** The core's answer, with the field and from a core without it. */
    @Test fun theCoresNightsLeftAreRead() {
        val base = "\"day\":\"2026-12-22\",\"isToday\":true,\"chargeState\":\"calibrating\",\"calibratingNights\":2"
        assertEquals(2, com.noop.core.CoreTodaySnapshot.parse("{$base,\"nightsLeft\":2}")!!.nightsLeft)
        assertNull(com.noop.core.CoreTodaySnapshot.parse("{$base}")!!.nightsLeft)
    }

    @Test fun anUnreadableStoredFoodIsNothing() {
        assertNull(DayWidgets.parseFood("not json", "2026-12-22"))
        assertNull(DayWidgets.parseFood("""{"eaten":1}""", "2026-12-22"))
    }
}
