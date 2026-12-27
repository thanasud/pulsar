package com.noop.ui

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import com.noop.core.CoreMessages
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Today's bell reads [UpdateStore.unreadCount] as state, so every change of either list has to reach it. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class UnreadCountTest {
    private fun message(id: String, read: Boolean = false) =
        CoreMessages.Row(id, "", "", "", "", "info", null, read, 0L)

    @Test
    fun theCountFollowsBothLists() = runBlocking {
        UpdateStore.prepare(RuntimeEnvironment.getApplication())
        val store = UpdateStore.from(RuntimeEnvironment.getApplication())
        store.show(emptyList())
        val start = store.unreadCount
        val count = derivedStateOf { store.unreadCount }
        val seen = Channel<Int>(Channel.UNLIMITED)
        val job = launch(start = CoroutineStart.UNDISPATCHED) { snapshotFlow { count.value }.collect { seen.send(it) } }
        suspend fun expect(more: Int) {
            Snapshot.sendApplyNotifications()
            assertEquals(start + more, withTimeout(3_000L) { seen.receive() })
        }
        val item = UpdateItem(kind = UpdateKind.STRAP_ALERT, title = "Test", message = "")
        try {
            expect(0)
            store.post(item)
            expect(1)
            store.show(listOf(message("a"), message("b"), message("c", read = true)))
            expect(3)
            store.markRead(item.id)
            expect(2)
            store.show(listOf(message("a", read = true)))
            expect(0)
        } finally {
            job.cancel()
            store.remove(item.id)
            store.show(emptyList())
        }
    }
}
