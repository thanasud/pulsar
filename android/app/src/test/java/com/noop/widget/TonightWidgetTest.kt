package com.noop.widget

import com.noop.ui.resolveStrapAlarm
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What the Tonight widget reads from storage with the app closed. */
class TonightWidgetTest {
    @Test fun theLearnedNightIsReadOnceADay() {
        assertEquals(12_600 to 7.5, TonightWidget.parseLearned("2026-12-22|12600|7.5", "2026-12-22"))
        assertNull(TonightWidget.parseLearned("2026-12-22|12600|7.5", "2026-12-23"))
        assertNull(TonightWidget.parseLearned("2026-12-22|x|7.5", "2026-12-22"))
        assertNull(TonightWidget.parseLearned(null, "2026-12-22"))
    }

    /** A switched-off strap alarm has no next buzz, so the widget has none to name. */
    @Test fun aSwitchedOffStrapAlarmNeverRings() {
        assertNull(resolveStrapAlarm(enabled = false, follows = false, minutes = 420, weekdays = emptySet(),
                                     overrides = emptyMap(), followedPhoneSec = null, nowMs = 1_800_000_000_000).fireEpochSec)
    }
}
