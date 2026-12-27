package com.noop.alarm

import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Test

/** The bedtime the Sleep page and the Tonight widget name counts back from the next morning's own wake time. */
class PlannedNightTest {
    private val zone = ZoneId.of("Europe/Berlin")
    // A Tuesday: the night ends on Wednesday, `Calendar.DAY_OF_WEEK` 4.
    private val tuesday = LocalDate.of(2026, 12, 22)

    @Test fun theNightEndsAtTheNextMorningsWakeTime() {
        val wake = PlannedNight.wake(tuesday, 7 * 60, emptyMap(), zone)
        assertEquals(ZonedDateTime.of(2026, 12, 23, 7, 0, 0, 0, zone), wake)
        assertEquals(ZonedDateTime.of(2026, 12, 22, 22, 45, 0, 0, zone), PlannedNight.bedtime(wake, 8 * 60 + 15))
    }

    @Test fun aDayWithItsOwnTimeUsesIt() {
        val overrides = mapOf(3 to 9 * 60, 4 to 5 * 60)
        assertEquals(ZonedDateTime.of(2026, 12, 23, 5, 0, 0, 0, zone), PlannedNight.wake(tuesday, 7 * 60, overrides, zone))
    }
}
