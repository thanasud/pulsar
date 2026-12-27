package com.noop.notif

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The battery checks run on a change and after a failure, never once a second on a settled reading. */
class BatteryCheckGateTest {
    private fun key(percent: Int?, charging: Boolean? = null, alerts: Boolean = true) =
        BatteryCheckKey(percent, charging, alerts)

    /** Feeds one reading a second and counts the runs. */
    private fun runs(gate: BatteryCheckGate<BatteryCheckKey>, keys: List<BatteryCheckKey>, ok: (Int) -> Boolean = { true }): Int {
        var runs = 0
        keys.forEachIndexed { second, key ->
            val now = second * 1_000L
            if (gate.due(key, now)) {
                gate.ran(key, ok(runs), now)
                runs++
            }
        }
        return runs
    }

    @Test
    fun anUnchangedReadingIsCheckedOnce() {
        assertEquals(1, runs(BatteryCheckGate(), List(600) { key(42, false) }))
    }

    @Test
    fun everyGenuineChangeIsChecked() {
        val keys = listOf(key(null), key(16), key(15), key(15, true), key(15), key(14), key(14, alerts = false), key(14), key(100))
        assertEquals(keys.size, runs(BatteryCheckGate(), keys))
    }

    @Test
    fun aFailedCheckIsAskedAgainAfterTheWaitAndThenSettles() {
        // The first run gets no answer; the reading does not move for five minutes.
        assertEquals(2, runs(BatteryCheckGate(retryAfterMs = 60_000L), List(300) { key(12) }) { it > 0 })
    }

    @Test
    fun aFailedCheckDoesNotHoldUpAChange() {
        val gate = BatteryCheckGate<BatteryCheckKey>()
        gate.ran(key(12), ok = false, nowMs = 0)
        assertFalse(gate.due(key(12), 1_000))
        assertTrue(gate.due(key(11), 1_000))
    }

    @Test
    fun goingBackToTheReadingBeforeAFailureIsAChange() {
        val gate = BatteryCheckGate<BatteryCheckKey>()
        gate.ran(key(16), ok = true, nowMs = 0)
        gate.ran(key(15), ok = false, nowMs = 1_000)
        assertTrue(gate.due(key(16), 2_000))
    }
}
