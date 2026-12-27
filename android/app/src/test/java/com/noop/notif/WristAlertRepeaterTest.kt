package com.noop.notif

import android.app.Application
import android.app.Notification
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.time.Duration
import java.util.concurrent.Executor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
@LooperMode(LooperMode.Mode.PAUSED)
class WristAlertRepeaterTest {
    private val main = Looper.getMainLooper()
    private val bursts = mutableListOf<Int>()
    // The repeats' questions run inline, so the paused main looper alone drives the timers.
    private val timer = WristAlertRepeater(Handler(main), { bursts.add(it) }, rules = FakeRepeatRules,
                                           work = Executor(Runnable::run))
    private fun key(id: String) = AlertKey(AlertSource.External, id)
    private fun post(
        id: String, pattern: BuzzPattern, channel: String = "messages", dismiss: (() -> Unit)? = null,
    ) = timer.play(key(id), channel, dismiss = dismiss) { pattern }

    private fun direct(resolve: () -> BuzzPattern?) =
        timer.play(AlertKey(AlertSource.Direct, "direct"), "direct", resolve = resolve)


    @Test
    fun callAlertsRequireAnExplicitIncomingType() {
        val notification = Notification().apply {
            category = Notification.CATEGORY_CALL
            extras = Bundle()
        }
        assertEquals(CallNotification.OTHER_CALL, callNotification(notification))

        notification.extras.putInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_ONGOING)
        assertEquals(CallNotification.OTHER_CALL, callNotification(notification))

        notification.extras.putInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_INCOMING)
        notification.flags = Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE
        assertEquals(CallNotification.INCOMING, callNotification(notification))

        notification.flags = Notification.FLAG_GROUP_SUMMARY
        assertEquals(CallNotification.OTHER_CALL, callNotification(notification))
    }

    @Test
    fun channelsKeepIndependentCountsDeadlinesAndDismissalChoices() {
        val dismissed = mutableListOf<String>()
        val a = BuzzPattern.UntilTapped.copy(loops = 8, delaySeconds = 2, timeoutSeconds = 5, dismiss = false)
        val b = BuzzPattern.UntilDismissed.copy(loops = 2, dismiss = true)
        for (pattern in listOf(a, b)) assertEquals(pattern, BuzzPattern.fromStored(pattern.encoded))
        fun update() = post("a", a)
        update()
        post("b", b) { dismissed.add("b") }
        shadowOf(main).idleFor(Duration.ofSeconds(3))
        update()
        shadowOf(main).idleFor(Duration.ofSeconds(3))
        update()
        assertEquals(listOf(8, 2, 8, 2, 8), bursts)
        assertTrue(timer.onDoubleTap())
        shadowOf(main).idle()
        assertEquals(listOf("b"), dismissed)
        timer.clear()
    }

    @Test
    fun defaultsStopBeforeThirtySeconds() {
        val pattern = BuzzPattern.fromStored(null)
        assertEquals(BuzzPattern.Single, pattern)
        post("a", BuzzPattern.UntilTapped)
        shadowOf(main).idleFor(Duration.ofSeconds(32))
        assertEquals(List(8) { 1 }, bursts)
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun importedCallsUseThirtySecondsAndCustomTimeoutsCanExceedOneMinute() {
        val preset = BuzzPattern.UntilDismissed
        post("ring", preset)
        shadowOf(main).idleFor(Duration.ofSeconds(32))
        assertEquals(List(8) { 3 }, bursts)
        bursts.clear()
        val custom = preset.copy(timeoutSeconds = 65, delaySeconds = 16)
        post("long", custom)
        shadowOf(main).idleFor(Duration.ofSeconds(80))
        assertEquals(List(5) { 3 }, bursts)
    }

    @Test
    fun untilDismissedKeepsBuzzingWhenAndroidLeavesTheNotificationInPlace() {
        val dismissed = mutableListOf<String>()
        post("call", BuzzPattern.UntilDismissed.copy(dismiss = true)) { dismissed.add("call") }
        assertTrue(timer.onDoubleTap())
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(3, 3), bursts)
        assertEquals(listOf("call"), dismissed)
        timer.remove(key("call"))
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(3, 3), bursts)
    }

    @Test
    fun strapTapDismissesTheNotificationDrivingUntilTapped() {
        val dismissed = mutableListOf<String>()
        post("current", BuzzPattern.UntilTapped.copy(dismiss = true)) { dismissed.add("current") }
        assertTrue(timer.onDoubleTap())
        assertFalse(timer.onDoubleTap())
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf("current"), dismissed)
        assertEquals(listOf(1), bursts)
    }

    @Test
    fun untilTappedStopsEvenWhenAndroidDismissalIsOff() {
        val pattern = BuzzPattern.fromStored("v2:UntilTapped:1:4:30:null")
        assertFalse(pattern.dismiss)
        post("message", pattern) { error("Dismissal is off") }
        assertTrue(timer.onDoubleTap())
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1), bursts)
    }

    // A late callback keeps the original rhythm (`WristAlertRepeat.nextPulseAt`): pinned in the core's WristAlertsTests.

    @Test
    fun changingPatternStopsTheTimerWithoutPlayingTheNewPattern() {
        var pattern: BuzzPattern = BuzzPattern.UntilTapped
        direct { pattern }
        pattern = BuzzPattern.Triple
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1), bursts)
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun otherChannelsCanPlayOnceWithoutReplacingTheRepeatingSource() {
        direct { BuzzPattern.UntilTapped }
        timer.play(key("missing"), "other") { null }
        post("other", BuzzPattern(loops = 8))
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1, 8, 1), bursts)
        assertTrue(timer.onDoubleTap())
    }

    @Test
    fun updatesShareOneTimerAndOnlyTheFirstTapIsConsumed() {
        assertFalse(timer.onDoubleTap())
        direct { BuzzPattern.UntilTapped }
        direct { BuzzPattern.UntilTapped }
        assertEquals(listOf(1), bursts)
        shadowOf(main).idleFor(Duration.ofMillis(3_999))
        assertEquals(listOf(1), bursts)
        shadowOf(main).idleFor(Duration.ofMillis(1))
        assertEquals(listOf(1, 1), bursts)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1, 1, 1), bursts)
        assertTrue(timer.onDoubleTap())
        assertFalse(timer.onDoubleTap())
        shadowOf(main).idleFor(Duration.ofSeconds(12))
        assertEquals(listOf(1, 1, 1), bursts)
    }

    @Test
    fun checksEligibilityOncePerPulse() {
        var checks = 0
        direct { if (++checks <= 2) BuzzPattern.UntilTapped else null }
        assertEquals(1, checks)
        shadowOf(main).idleFor(Duration.ofSeconds(9))
        assertEquals(3, checks)
        assertEquals(listOf(1, 1), bursts)
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun losingEligibilityStopsPulsesAndDoesNotRestartOnReconnect() {
        var allowed = false
        direct { if (allowed) BuzzPattern.UntilTapped else null }
        assertTrue(bursts.isEmpty())
        allowed = true
        direct { if (allowed) BuzzPattern.UntilTapped else null }
        assertEquals(listOf(1), bursts)
        allowed = false
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        allowed = true
        shadowOf(main).idleFor(Duration.ofSeconds(9))
        assertEquals(listOf(1), bursts)
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun sameKeyNewChannelReplacesActiveAndSilencedAlerts() {
        val dismissed = mutableListOf<String>()
        val pattern = BuzzPattern.UntilTapped.copy(dismiss = true)
        post("id", pattern, "old") { dismissed.add("old") }
        post("id", pattern, "new") { dismissed.add("new") }
        assertTrue(timer.onDoubleTap())
        shadowOf(main).idle()
        assertEquals(listOf("new"), dismissed)
        post("id", pattern, "new")
        post("id", pattern, "third")
        assertEquals(listOf(1, 1, 1), bursts)
    }

    @Test
    fun freshReminderCanReuseSilencedIdAndOldTapCannotDismissIt() {
        val id = AlertKey(AlertSource.Own, "4203")
        val pattern = BuzzPattern.UntilTapped.copy(dismiss = true)
        fun remind() = timer.play(id, "nudge", fresh = true, dismiss = { error("stale tap") }) { pattern }
        remind()
        assertTrue(timer.onDoubleTap())
        remind()
        shadowOf(main).idle()
        assertEquals(listOf(1, 1), bursts)
        timer.clear()
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun overlappingTapsQueueOneDismissalPerLivePost() {
        val dismissed = mutableListOf<String>()
        val pattern = BuzzPattern.UntilDismissed.copy(dismiss = true)
        for (id in listOf("a", "b", "c")) post(id, pattern) { dismissed.add(id) }
        assertTrue(timer.onDoubleTap())
        assertTrue(timer.onDoubleTap())
        timer.remove(key("b"))
        shadowOf(main).idle()
        assertEquals(listOf("a", "c"), dismissed)
        timer.clear()
    }

    @Test
    fun removalAllowsSameKeyAfterTimeoutWithoutRecheckingOldPosts() {
        var checks = 0
        repeat(10) { id ->
            timer.play(key(id.toString()), "chat") {
                checks++
                BuzzPattern.UntilTapped.copy(timeoutSeconds = 1)
            }
        }
        shadowOf(main).idleFor(Duration.ofSeconds(1))
        assertEquals(10, checks)
        post("new", BuzzPattern.UntilTapped)
        assertEquals(10, checks)
        val expired = BuzzPattern.UntilTapped.copy(timeoutSeconds = 1)
        post("0", expired, "chat")
        assertEquals(11, bursts.size)
        timer.remove(key("0"))
        post("0", expired, "chat")
        assertEquals(12, bursts.size)
        timer.clear()
    }

    @Test
    fun staleAlertCannotConsumeTapBeforeNextPulse() {
        var present = true
        timer.play(key("post"), "chat", present = { present }) { BuzzPattern.UntilTapped }
        present = false
        assertFalse(timer.onDoubleTap())
        shadowOf(main).idleFor(Duration.ofSeconds(5))
        assertEquals(listOf(1), bursts)
    }

    @Test
    fun disconnectAndListenerShutdownStopOnlyTheirOwnSources() {
        post("chat", BuzzPattern.UntilTapped)
        direct { BuzzPattern.UntilTapped }
        timer.clear(AlertSource.External)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1, 1, 1), bursts)
        timer.clear()
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(listOf(1, 1, 1), bursts)
        assertFalse(timer.onDoubleTap())
    }

    @Test
    fun aRepeatAnsweredAfterAStopDoesNotBuzz() {
        // The repeat's question waits on the worker until the test answers it.
        val questions = mutableListOf<Runnable>()
        val held = WristAlertRepeater(Handler(main), { bursts.add(it) }, rules = FakeRepeatRules,
                                      work = Executor { questions.add(it) })
        held.play(key("held"), "chat") { BuzzPattern.UntilTapped }
        assertEquals(listOf(1), bursts)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(1, questions.size)
        assertEquals(listOf(1), bursts)
        questions.removeAt(0).run()
        assertEquals(listOf(1, 1), bursts)
        shadowOf(main).idleFor(Duration.ofSeconds(4))
        assertEquals(1, questions.size)
        held.remove(key("held"))
        questions.removeAt(0).run()
        shadowOf(main).idleFor(Duration.ofSeconds(8))
        assertEquals(listOf(1, 1), bursts)
        assertTrue(questions.isEmpty())
    }

    @Test
    fun untilDismissedPreviewPlaysOnlyOneBurst() {
        timer.play(AlertKey(AlertSource.Test, "channel"), "channel") { BuzzPattern.UntilDismissed }
        shadowOf(main).idleFor(Duration.ofSeconds(8))
        assertEquals(listOf(3), bursts)
    }

    @Test
    fun tapOnFreshReminderClearsOnlyItsOwnNotification() {
        val id = AlertKey(AlertSource.Own, "123")
        var cleared = 0
        timer.play(id, "nudge", fresh = true, dismiss = { cleared++ }) {
            BuzzPattern.UntilTapped.copy(dismiss = true)
        }
        assertTrue(timer.onDoubleTap())
        shadowOf(main).idle()
        assertEquals(1, cleared)
        assertFalse(timer.onDoubleTap())
    }
}
