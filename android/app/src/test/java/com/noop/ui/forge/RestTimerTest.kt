package com.noop.ui.forge

import com.noop.notif.NotifPrefs
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import com.noop.notif.NoopWristChannels
import com.noop.ui.NoopPrefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * The rest timer's notification follows the vibration setting after a change (a channel keeps the vibration it was
 * created with), and a running rest survives an activity recreation with its alarm.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class RestTimerTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val manager get() = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    @Test fun earlyReminderMovesOnlyTheAlertDeadline() {
        assertTrue(RestTimerPrefs.early(context))
        NoopPrefs.of(context).edit().putBoolean(RestTimerPrefs.EARLY, false).apply()
        assertFalse(RestTimerPrefs.early(context))
        assertEquals(60_000L, RestNotification.alertTime(60_000L, early = false))
        assertEquals(55_000L, RestNotification.alertTime(60_000L, early = true))
    }

    @Test fun openWorkoutUsesTheSelectedChannelOnceWithoutAPhoneNotification() {
        NoopPrefs.of(context).edit().putBoolean(RestTimerPrefs.FEEDBACK, false)
            .putBoolean(RestTimerPrefs.SOUND, false).putBoolean(RestTimerPrefs.HAPTICS, true).apply()
        val id = RestNotification.channelId(sound = false, haptics = true)
        assertFalse(NoopWristChannels.isHidden(context, id))
        assertTrue(NoopWristChannels.isHidden(context, RestNotification.channelId(true, true)))
        val end = System.currentTimeMillis() + 60_000L
        val played = mutableListOf<String>()
        fun fire(time: Long) = RestNotification.deliver(context, time) { played.add(it) }
        RestNotification.loggerOnScreen = true
        try {
            NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
            NotifPrefs.setChannelEnabled(context, context.packageName, id, false)
            RestNotification.schedule(context, end, end)
            fire(end)
            assertTrue(played.isEmpty())
            NotifPrefs.setChannelEnabled(context, context.packageName, id, true)
            val next = end + 60_000L
            RestNotification.schedule(context, next, next - 5_000L)
            fire(next)
            fire(next)
            // Recreating the workout in the last five seconds must not replay the reminder.
            RestNotification.schedule(context, next, next - 5_000L)
            fire(next)
            assertEquals(listOf(id), played)
            NotifPrefs.setBool(context, NotifPrefs.MASTER, false)
            RestNotification.schedule(context, next + 1, next + 1)
            fire(next + 1)
            assertEquals(listOf(id), played)
        } finally {
            RestNotification.loggerOnScreen = false
            RestNotification.cancel(context)
        }
    }

    @Test fun replacedCancelledAndBackgroundTimersDoNotPlayDirectly() {
        val end = System.currentTimeMillis() + 60_000L
        val id = RestNotification.activeChannel(context)
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        NotifPrefs.setChannelEnabled(context, context.packageName, id, true)
        NoopPrefs.of(context).edit().putBoolean(RestTimerPrefs.FEEDBACK, false).apply()
        fun fire(time: Long) = RestNotification.deliver(context, time) { error("Unexpected direct buzz") }
        RestNotification.loggerOnScreen = true
        try {
            RestNotification.schedule(context, end, end)
            RestNotification.schedule(context, end + 1, end + 1)
            fire(end)
            RestNotification.cancel(context)
            fire(end + 1)
        } finally {
            RestNotification.loggerOnScreen = false
        }
        RestNotification.schedule(context, end, end)
        fire(end)
        RestNotification.cancel(context)
    }

    /** A timed set shares the rest's alarm: said by the page while it is seen, and withdrawn without touching a rest. */
    @Test fun aTimedSetIsSilentOnThePageAndItsCancelLeavesARestAlone() {
        val end = System.currentTimeMillis() + 60_000L
        val id = RestNotification.activeChannel(context)
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        NotifPrefs.setChannelEnabled(context, context.packageName, id, true)
        val played = mutableListOf<String>()
        fun fire(time: Long) = RestNotification.deliver(context, time) { played.add(it) }
        RestNotification.loggerOnScreen = true
        try {
            RestNotification.scheduleTimedSet(context, end)
            fire(end)
            assertTrue(played.isEmpty())
            RestNotification.schedule(context, end + 1_000, end + 1_000)
            RestNotification.cancelTimedSet(context)
            fire(end + 1_000)
            assertEquals(listOf(id), played)
            RestNotification.scheduleTimedSet(context, end + 2_000)
            RestNotification.cancelTimedSet(context)
            RestNotification.loggerOnScreen = false
            fire(end + 2_000)
            assertEquals(listOf(id), played)
            assertTrue(manager.activeNotifications.isEmpty())
        } finally {
            RestNotification.loggerOnScreen = false
            RestNotification.cancel(context)
        }
    }

    @Test fun eachSoundAndVibrationCombinationHasItsOwnChannel() {
        val ids = listOf(true, false).flatMap { s -> listOf(true, false).map { h -> RestNotification.channelId(s, h) } }
        assertEquals(4, ids.toSet().size)
        RestNotification.LEGACY_CHANNEL_IDS.forEach { assertFalse(it in ids) }
    }

    @Test fun aHapticsChangeReachesTheNextNotification() {
        // A channel made before the split, with vibration on.
        manager.createNotificationChannel(NotificationChannel("training_rest", "Rest", NotificationManager.IMPORTANCE_HIGH)
            .apply { enableVibration(true) })
        val on = RestNotification.ensureChannel(context, sound = true, haptics = true) { "Rest" }
        assertNull("the pre-split channel is gone", manager.getNotificationChannel("training_rest"))
        assertTrue(manager.getNotificationChannel(on).shouldVibrate())
        val off = RestNotification.ensureChannel(context, sound = true, haptics = false) { "Rest" }
        assertNotEquals(on, off)
        assertFalse("vibration off in Settings reaches the notification", manager.getNotificationChannel(off).shouldVibrate())
        val silent = RestNotification.ensureChannel(context, sound = false, haptics = false) { "Rest" }
        assertNull(manager.getNotificationChannel(silent).sound)
    }

    @Test fun aRunningRestRoundTripsThroughTheSavedState() {
        val running = RunningRest("set-1", endsAtMs = 2_000_000L, startedAtMs = 1_900_000L)
        assertEquals(running, RunningRest.fromSaved(RunningRest.toSaved(running)))
        val paused = running.copy(pausedLeftMs = 42_000L)
        assertEquals(paused, RunningRest.fromSaved(RunningRest.toSaved(paused)))
        assertNull(RunningRest.fromSaved(null))
    }

    @Test fun aRecreationKeepsTheAlarmWhileSkippingWithdrawsIt() {
        assertFalse(restDisposeCancels(changingConfigurations = true, paused = false, nowMs = 0, endsAtMs = 60_000))
        assertTrue(restDisposeCancels(changingConfigurations = false, paused = false, nowMs = 0, endsAtMs = 60_000))
        assertFalse("a rest that ran out keeps its alarm, which fires now",
                    restDisposeCancels(changingConfigurations = false, paused = false, nowMs = 60_000, endsAtMs = 60_000))
    }
}
