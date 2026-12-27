package com.noop.notif

import android.content.Context
import com.noop.core.CoreRhythm
import com.noop.ui.InactivityPrefs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.util.Calendar
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Goal notices keep their own schedule and deduplication, independently of wrist quiet hours.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class GoalNoticePassTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @After fun tearDown() {
        NotifPrefs.setBool(context, NotifPrefs.QUIET, false)
    }

    @Test fun overlappingPassesPostANoticeOnce() {
        var stored: String? = null
        val posted = AtomicInteger(0)
        val start = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(8)
        repeat(8) {
            pool.execute {
                start.await()
                GoalNoticeNotifier.serializedPass(
                    read = { stored },
                    // The core posts "reached" once and counts it in the state it hands back.
                    compute = { state ->
                        Thread.sleep(5)
                        if (state == "reached-posted") "reached-posted" to emptyList()
                        else "reached-posted" to listOf("Goal reached")
                    },
                    write = { stored = it },
                    deliver = { messages -> posted.addAndGet(messages.size) },
                )
            }
        }
        start.countDown()
        pool.shutdown()
        assertTrue(pool.awaitTermination(10, TimeUnit.SECONDS))
        assertEquals(1, posted.get())
    }

    @Test fun snoozeKeepsTheEveningCutoffAndTheQuietHoursAtItsFireTime() {
        // Whether the fire time is quiet is the core's answer (`QuietHours.isAlertQuiet`); the snooze only obeys it.
        assertFalse(GoalNoticeNotifier.snoozeMayFire(19 * 60 + 30, quietAtFire = true))
        assertTrue(GoalNoticeNotifier.snoozeMayFire(20 * 60 + 30, quietAtFire = false))
        assertFalse("never past 21:00", GoalNoticeNotifier.snoozeMayFire(21 * 60, quietAtFire = false))
    }

    @Test fun onlyWristDeliveryReceivesTheQuietWindow() {
        NotifPrefs.setBool(context, NotifPrefs.QUIET, true)
        NotifPrefs.setInt(context, NotifPrefs.QUIET_START, 18 * 60)
        NotifPrefs.setInt(context, NotifPrefs.QUIET_END, 22 * 60)
        val wrist = CoreRhythm.wristArgs(context)
        assertFalse(wrist.has("ledger"))
        assertFalse(wrist.has("mode"))
        assertTrue(wrist.getBoolean("quietEnabled"))
        assertEquals(18 * 60, wrist.getInt("quietStart"))
        assertEquals(22 * 60, wrist.getInt("quietEnd"))
        val phone = CoreRhythm.notificationArgs(context)
        assertFalse(phone.has("quietEnabled"))
        assertFalse(phone.has("quietStart"))
        assertFalse(phone.has("quietEnd"))
        assertFalse(InactivityPrefs.config(context).quietHoursEnabled)
    }
}
