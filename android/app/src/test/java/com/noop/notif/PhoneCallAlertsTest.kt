package com.noop.notif

import android.Manifest
import android.app.Application
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager
import com.noop.ble.LiveState
import com.noop.core.CoreWrist
import java.time.Duration
import java.util.concurrent.Executor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
@LooperMode(LooperMode.Mode.PAUSED)
class PhoneCallAlertsTest {
    private val app = RuntimeEnvironment.getApplication()
    private val main = Looper.getMainLooper()
    private val pulses = mutableListOf<Int>()
    // The repeats' questions run inline, so the paused main looper alone drives the timers.
    private val alerts = WristAlertRepeater(Handler(main), { pulses.add(it) }, rules = FakeRepeatRules,
                                            work = Executor(Runnable::run))
    @Before fun useTheCoresRules() { WristAlertPolicy.decider = FakeWristDecider }
    @After fun restoreTheCore() { WristAlertPolicy.decider = CoreWrist::decide }

    private fun state(value: String) = PhoneCallAlerts.update(app, value, alerts) {
        LiveState(connected = true, bonded = true, worn = true)
    }

    @Test
    fun phonePermissionAndChoiceAreBothRequired() {
        shadowOf(app).denyPermissions(Manifest.permission.READ_PHONE_STATE)
        app.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("notif.calls.masterEnabled", true)
            .putBoolean("notif.calls.phoneEnabled", true).apply()
        assertTrue(NotifPrefs.getBool(app, NotifPrefs.PHONE_CALLS, false))
        assertFalse(PhoneCallAlerts.enabled(app))
        shadowOf(app).grantPermissions(Manifest.permission.READ_PHONE_STATE)
        assertTrue(PhoneCallAlerts.enabled(app))
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, false)
        assertFalse(PhoneCallAlerts.enabled(app))
    }

    @Test
    fun ringingRepeatsUntilAnsweredRejectedDisabledOrTimedOut() {
        shadowOf(app).grantPermissions(Manifest.permission.READ_PHONE_STATE)
        assertFalse(PhoneCallAlerts.enabled(app))
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, true)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        assertTrue(pulses.isEmpty())
        NotifPrefs.setBool(app, NotifPrefs.MASTER, true)
        state(TelephonyManager.EXTRA_STATE_OFFHOOK)
        assertTrue(pulses.isEmpty())
        state(TelephonyManager.EXTRA_STATE_RINGING)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(3, 3), pulses)
        state(TelephonyManager.EXTRA_STATE_OFFHOOK)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(2, pulses.size)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        state(TelephonyManager.EXTRA_STATE_IDLE)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(3, pulses.size)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, false)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(4, pulses.size)
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, true)
        pulses.clear()
        state(TelephonyManager.EXTRA_STATE_RINGING)
        shadowOf(main).idleFor(Duration.ofSeconds(35))
        assertEquals(8, pulses.size)
    }

    @Test
    fun savedPatternsHandleDuplicateRingingAndDoubleTaps() {
        shadowOf(app).grantPermissions(Manifest.permission.READ_PHONE_STATE)
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, true)
        NotifPrefs.setBool(app, NotifPrefs.MASTER, true)
        NotifPrefs.prefs(app).edit().putString("notif.calls.pattern", "Long").apply()
        assertEquals(BuzzPattern.UntilDismissed.copy(loops = 5), PhoneCallAlerts.pattern(app))
        PhoneCallAlerts.setPattern(app, BuzzPattern.Double)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        state(TelephonyManager.EXTRA_STATE_RINGING)
        state(TelephonyManager.EXTRA_STATE_IDLE)
        assertEquals(listOf(2), pulses)
        for (type in listOf(BuzzType.UntilTapped, BuzzType.UntilDismissed)) {
            pulses.clear()
            val pattern = BuzzPattern(type, 8, 2, 7, dismiss = type == BuzzType.UntilDismissed)
            PhoneCallAlerts.setPattern(app, pattern)
            assertEquals(pattern, PhoneCallAlerts.pattern(app))
            state(TelephonyManager.EXTRA_STATE_RINGING)
            shadowOf(main).idleFor(Duration.ofSeconds(2))
            assertEquals(type == BuzzType.UntilTapped, alerts.onDoubleTap())
            state(TelephonyManager.EXTRA_STATE_RINGING)
            shadowOf(main).idleFor(Duration.ofSeconds(8))
            assertEquals(List(if (type == BuzzType.UntilTapped) 2 else 4) { 8 }, pulses)
            state(TelephonyManager.EXTRA_STATE_IDLE)
        }
    }

    @Test
    fun nativeRingingWinsInEitherOrderAndOngoingUpdatesStillPlay() {
        shadowOf(app).grantPermissions(Manifest.permission.READ_PHONE_STATE)
        NotifPrefs.setBool(app, NotifPrefs.PHONE_CALLS, true)
        NotifPrefs.setBool(app, NotifPrefs.MASTER, true)
        val priority = PhoneCallAlerts.priority
        priority.post("first", true) { pulses.add(1) }
        state(TelephonyManager.EXTRA_STATE_RINGING)
        priority.post("second", true) { pulses.add(1) }
        shadowOf(main).idleFor(Duration.ofSeconds(1))
        assertEquals(listOf(3), pulses)
        state(TelephonyManager.EXTRA_STATE_OFFHOOK)
        priority.post("first", false) { pulses.add(2) }
        assertEquals(listOf(3, 2), pulses)
    }

    @Test
    fun missingBroadcastUsesLatestNotificationUnlessRemoved() {
        val priority = CallAlertPriority()
        priority.post("removed", true) { pulses.add(1) }
        priority.cancel("removed")
        priority.post("call", true) { pulses.add(2) }
        shadowOf(main).idleFor(Duration.ofMillis(300))
        priority.post("call", true) { pulses.add(3) }
        assertTrue(pulses.isEmpty())
        shadowOf(main).idleFor(Duration.ofMillis(200))
        assertEquals(listOf(3), pulses)
        priority.post("update", true) { pulses.add(4) }
        priority.post("update", false) { pulses.add(5) }
        shadowOf(main).idleFor(Duration.ofSeconds(1))
        assertEquals(listOf(3, 5), pulses)
    }
}
