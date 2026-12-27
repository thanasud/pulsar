package com.noop.notif

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class JournalReminderTest {
    private fun quiet(savedOn: String?, aheadDay: String?, hasRows: Boolean) =
        JournalReminder.quiet("2026-12-03", savedOn, aheadDay, hasRows)

    @Test fun anEntryMadeTodayKeepsTonightQuiet() = assertTrue(quiet("2026-12-03", "2026-12-04", false))

    /** Filled in yesterday evening for today: tonight still has nothing. */
    @Test fun aDayAnsweredAheadDoesNot() = assertFalse(quiet("2026-12-02", "2026-12-03", true))

    @Test fun rowsTheCoachWroteCount() = assertTrue(quiet(null, null, true))

    /** As iOS `JournalReminder.day(askedAt:)`: before noon it is yesterday's evening that is asked about. */
    @Test fun aReminderBeforeNoonAsksAboutYesterday() {
        org.junit.Assert.assertEquals("2026-12-02", JournalReminder.dayAskedAt(java.time.LocalDateTime.of(2026, 12, 3, 8, 0)))
        org.junit.Assert.assertEquals("2026-12-02", JournalReminder.dayAskedAt(java.time.LocalDateTime.of(2026, 12, 3, 0, 10)))
        org.junit.Assert.assertEquals("2026-12-03", JournalReminder.dayAskedAt(java.time.LocalDateTime.of(2026, 12, 3, 21, 0)))
    }

    @Test fun anEmptyDayIsReminded() = assertFalse(quiet(null, null, false))
}
