package com.noop.notif

import android.app.Application
import android.app.Notification
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.service.notification.StatusBarNotification
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
class OwnNotificationIndexTest {
    private val main = Looper.getMainLooper()
    private val index = OwnNotificationIndex(Handler(main))
    private var reads = 0
    private var active = emptyArray<StatusBarNotification>()

    @Suppress("DEPRECATION")
    private fun post(tag: String, time: Long = 1L): StatusBarNotification {
        val ctx = RuntimeEnvironment.getApplication()
        return StatusBarNotification(ctx.packageName, ctx.packageName, 1, tag, 10001, 0, 0,
            Notification.Builder(ctx, "channel").build(), Process.myUserHandle(), time)
    }

    private fun find(tag: String) = index.find(AlertKey(AlertSource.Own, "1", tag)) {
        reads++
        active
    }

    @Test
    fun fallbackSharesOneReadAcrossPostsAndExpiresBeforeAnotherBatch() {
        active = arrayOf(post("a"), post("b"))
        assertEquals(1L, find("a")?.postedAt)
        assertNull(find("absent"))
        index.invalidate(active.first().ownKey())
        assertNull(find("a"))
        assertEquals(1L, find("b")?.postedAt)
        assertEquals(1, reads)
        shadowOf(main).idle()
        active = emptyArray()
        assertNull(find("b"))
        assertEquals(2, reads)
    }

    @Test
    fun listenerTracksReplacementsWithoutPollingAndDisconnectRestoresFallback() {
        val old = post("same")
        val replacement = post("same", 2L)
        index.listenerConnected(true)
        index.posted(old)
        index.posted(replacement)
        assertFalse(index.removed(old))
        repeat(5) {
            shadowOf(main).idle()
            assertEquals(2L, find("same")?.postedAt)
        }
        assertEquals(0, reads)
        index.listenerConnected(false)
        assertNull(find("same"))
        assertEquals(1, reads)
    }

    @Test
    fun removalAndReuseInvalidateSharedSnapshot() {
        val first = post("reminder")
        active = arrayOf(first)
        assertEquals(1L, find("reminder")?.postedAt)
        assertTrue(index.removed(first))
        assertNull(find("reminder"))
        index.invalidate(first.ownKey(), replacing = true)
        active = arrayOf(post("reminder", 3L))
        assertEquals(3L, find("reminder")?.postedAt)
        assertEquals(2, reads)
    }
}
