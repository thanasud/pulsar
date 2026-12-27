package com.noop.notif

import android.app.Application
import com.noop.ui.BiofeedbackPrefs
import com.noop.ui.HapticPrefs
import java.util.Calendar
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class WristCueTest {
    private val context get() = RuntimeEnvironment.getApplication()

    @Test
    fun targetZoneIsIndependentOfWorkoutCues() {
        assertTrue(HapticPrefs.enabled(context, HapticPrefs.TARGET_ZONE))
        HapticPrefs.setEnabled(context, HapticPrefs.WORKOUT, true)
        HapticPrefs.setEnabled(context, HapticPrefs.TARGET_ZONE, false)
        assertFalse(HapticPrefs.enabled(context, HapticPrefs.TARGET_ZONE))
        assertTrue(HapticPrefs.enabled(context, HapticPrefs.WORKOUT))
        HapticPrefs.setEnabled(context, HapticPrefs.TARGET_ZONE, true)
    }

    @Test
    fun automaticStressNotificationsAreIndependentOfWristSettings() {
        HapticPrefs.setEnabled(context, HapticPrefs.BREATHING, false)
        HapticPrefs.setEnabled(context, HapticPrefs.INTERVALS, true)
        val id = StressCheckInNotifier.CHANNEL_ID
        assertFalse(NotifPrefs.channelEnabled(context, context.packageName, id))
        BiofeedbackPrefs.setCheckInEnabled(context, true)
        assertTrue(id in NoopWristChannels.hidden(context))
        BiofeedbackPrefs.setAutoNudge(context, true)
        assertFalse(id in NoopWristChannels.hidden(context))
        assertFalse(NotifPrefs.channelEnabled(context, context.packageName, id))
        for (master in listOf(false, true)) {
            NotifPrefs.setBool(context, NotifPrefs.MASTER, master)
            NotifPrefs.setBool(context, NotifPrefs.QUIET, true)
            val config = BiofeedbackPrefs.stressConfig(context)
            assertTrue(config.enabled)
            assertTrue(config.autoNudge)
            assertFalse(config.quietHoursEnabled)
        }
        BiofeedbackPrefs.setCheckInEnabled(context, false)
        assertFalse(BiofeedbackPrefs.autoNudge(context))
        assertTrue(id in NoopWristChannels.hidden(context))
        assertFalse(HapticPrefs.enabled(context, HapticPrefs.BREATHING))
        assertTrue(HapticPrefs.enabled(context, HapticPrefs.INTERVALS))
    }

    // Which cue may buzz (master, wear, quiet hours and the in-session cues they never hold back) is the core's
    // `WristAlertPolicy.decide`, pinned in StrandAnalytics' `WristAlertsTests` and NoopCore's `CoreWristTests`.
}
