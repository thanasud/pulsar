package com.noop.alarm

import com.noop.ui.ActiveWorkoutTargetZoneTest.FakeSharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** The wake time nobody has set yet: 07:00 as on the iPhone, without moving an alarm that already rings. */
class SmartAlarmDefaultWakeTest {
    @Test fun anUntouchedWakeTimeIsSeven() {
        val store = SmartAlarmStore(FakeSharedPreferences())
        assertEquals(7 * 60, store.targetMinutes)
        assertFalse(store.hasSetWakeTime)
    }

    @Test fun anAlarmAlreadyOnWithTheOldDefaultKeepsRingingThen() {
        val prefs = FakeSharedPreferences()
        prefs.edit().putBoolean("alarm.enabled", true).apply()
        assertEquals(6 * 60 + 30, SmartAlarmStore(prefs).targetMinutes)
    }

    @Test fun switchingItOnKeepsTheTimeOnScreen() {
        val prefs = FakeSharedPreferences()
        SmartAlarmStore(prefs).enabled = true
        assertEquals(7 * 60, SmartAlarmStore(prefs).targetMinutes)
    }

    @Test fun aChosenTimeStays() {
        val prefs = FakeSharedPreferences()
        SmartAlarmStore(prefs).targetMinutes = 5 * 60
        SmartAlarmStore(prefs).enabled = true
        assertEquals(5 * 60, SmartAlarmStore(prefs).targetMinutes)
    }
}
