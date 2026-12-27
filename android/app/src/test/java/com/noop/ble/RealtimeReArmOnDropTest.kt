package com.noop.ble

import com.noop.protocol.CommandNumber
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #312: when the GATT write queue drops a frame after MAX_WRITE_RETRIES busy-retries, only a dropped
 * TOGGLE_REALTIME_HR should clear the realtime latch so the keep-alive re-arms live R-R (→ HRV / Autonomic).
 * A 5/MG whose toggle lost a write race would otherwise stream plain HR forever while HRV stayed dark.
 *
 * Pins the pure decision [WhoopBleClient.shouldReArmRealtimeAfterDrop] — the full drop→re-arm behaviour
 * needs a live GATT stack the unit harness can't fake (no Robolectric; see GattCrashSafetyTest's INFRA NOTE),
 * so, matching that file's pattern, this pins the predicate the drop path is built on.
 */
class RealtimeReArmOnDropTest {

    @Test
    fun `dropped realtime toggle re-arms`() {
        assertTrue(WhoopBleClient.shouldReArmRealtimeAfterDrop(CommandNumber.TOGGLE_REALTIME_HR))
    }

    @Test
    fun `other dropped commands never poke the realtime latch`() {
        // Each has its own recovery; clearing realtimeArmed for them would spuriously re-send the toggle.
        for (cmd in listOf(
            CommandNumber.RUN_HAPTICS_PATTERN,
            CommandNumber.SEND_HISTORICAL_DATA,
            CommandNumber.HISTORICAL_DATA_RESULT,
            CommandNumber.SET_CLOCK,
            CommandNumber.SET_ALARM_TIME,
            CommandNumber.GET_BATTERY_LEVEL,
        )) {
            assertFalse("$cmd must not re-arm realtime", WhoopBleClient.shouldReArmRealtimeAfterDrop(cmd))
        }
    }

    @Test
    fun `an untagged (null-command) dropped frame does not re-arm`() {
        assertFalse(WhoopBleClient.shouldReArmRealtimeAfterDrop(null))
    }

    @Test
    fun `a dropped alarm write reconciles again, three times a link at most`() {
        for (cmd in listOf(CommandNumber.DISABLE_ALARM, CommandNumber.SET_ALARM_TIME)) {
            assertTrue(WhoopBleClient.shouldReconcileAlarmAfterDrop(cmd, redoneThisLink = 0))
            assertTrue(WhoopBleClient.shouldReconcileAlarmAfterDrop(cmd, redoneThisLink = 2))
            assertFalse(WhoopBleClient.shouldReconcileAlarmAfterDrop(cmd, redoneThisLink = 3))
        }
        assertFalse(WhoopBleClient.shouldReconcileAlarmAfterDrop(CommandNumber.TOGGLE_REALTIME_HR, 0))
        assertFalse(WhoopBleClient.shouldReconcileAlarmAfterDrop(null, 0))
    }

    @Test
    fun `a second disarm within five seconds is the same one`() {
        assertTrue(WhoopBleClient.isDuplicateDisarm(0))
        assertTrue(WhoopBleClient.isDuplicateDisarm(4_999))
        assertFalse(WhoopBleClient.isDuplicateDisarm(5_000))
        assertFalse(WhoopBleClient.isDuplicateDisarm(null))
        assertFalse("a clock that went backwards is not a duplicate", WhoopBleClient.isDuplicateDisarm(-1))
    }

    /** The strap rings, the next day's time is refused: nothing is cleared while it may still buzz. */
    @Test
    fun aRepeatStaysBackWhileTheStrapMayStillBeRinging() {
        val rang = 1_798_059_600L
        assertTrue(WhoopBleClient.alarmRepeatHoldSeconds(rang, rang) == 180L)
        assertTrue(WhoopBleClient.alarmRepeatHoldSeconds(rang, rang + 179) == 1L)
        assertTrue(WhoopBleClient.alarmRepeatHoldSeconds(rang, rang + 180) == 0L)
        assertTrue(WhoopBleClient.alarmRepeatHoldSeconds(rang, rang - 60) == 0L)
        assertTrue(WhoopBleClient.alarmRepeatHoldSeconds(0, 20) == 0L)
    }

    /** DX23876/noop_forge#165: 07:00 sent, the strap still names 11:00, so it is cleared and sent again. */
    @Test
    fun anArmTheStrapDidNotKeepIsSentAgainAFewTimes() {
        val now = 1_798_037_365L
        val seven = 1_798_059_600L
        val kept = com.noop.analytics.AlarmReadback.verdict(seven, 1_798_074_000L, "whoop-a", "whoop-a")
        for (refusal in listOf(kept, com.noop.analytics.AlarmReadback.Verdict.REPORTS_NO_ALARM)) {
            assertTrue(WhoopBleClient.shouldRepeatAlarmArm(refusal, seven, now, repeats = 0))
            assertTrue(WhoopBleClient.shouldRepeatAlarmArm(refusal, seven, now, repeats = 1))
            assertFalse(WhoopBleClient.shouldRepeatAlarmArm(refusal, seven, now, repeats = 2))
            assertFalse(WhoopBleClient.shouldRepeatAlarmArm(refusal, seven, seven, repeats = 0))
        }
        assertFalse(WhoopBleClient.shouldRepeatAlarmArm(com.noop.analytics.AlarmReadback.Verdict.MATCHES, seven, now, 0))
        assertFalse(WhoopBleClient.shouldRepeatAlarmArm(com.noop.analytics.AlarmReadback.Verdict.DIFFERENT_STRAP, seven, now, 0))
    }
}
