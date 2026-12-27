package com.noop.ui

import com.noop.core.CoreCoach.ModelAction
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelRequestsTest {
    @Test fun pickerEditsLeaveTheRefreshRunning() = runTest {
        val requests = ModelRequests(this)
        val reply = CompletableDeferred<Unit>()
        val events = mutableListOf<String>()
        requests.launch(ModelAction.REFRESH) { reply.await(); events += "result" }
        requests.launch(ModelAction.SELECT) { events += "select" }
        requests.launch(ModelAction.DISMISS) { events += "dismiss" }
        requests.launch(ModelAction.CHECK) { events += "extra check" }
        yield()
        assertTrue(requests.refreshing.first())
        assertEquals(listOf("select", "dismiss"), events)
        reply.complete(Unit)
        yield()
        assertEquals("result", events.last())
        assertFalse(requests.refreshing.first())
    }

    @Test fun dismissalDoesNotHideARefreshFailure() = runTest {
        val requests = ModelRequests(this)
        val reply = CompletableDeferred<String>()
        var error: String? = null
        requests.launch(ModelAction.REFRESH) {
            error = runCatching { reply.await() }.exceptionOrNull()?.message
        }
        yield()
        requests.launch(ModelAction.DISMISS) {}
        reply.completeExceptionally(IllegalStateException("offline"))
        testScheduler.advanceUntilIdle()
        assertEquals("offline", error)
        assertFalse(requests.refreshing.first())
    }

    @Test fun switchingProviderAllowsANewCheckAndDropsTheOldReply() = runTest {
        val requests = ModelRequests(this)
        val reply = CompletableDeferred<Unit>()
        val events = mutableListOf<String>()
        requests.launch(ModelAction.REFRESH) { reply.await(); events += "old" }
        yield()
        requests.invalidate()
        requests.launch(ModelAction.CHECK) { events += "new" }
        reply.complete(Unit)
        yield()
        assertEquals(listOf("new"), events)
    }

    @Test fun connectWaitsForCredentialReset() = runTest {
        val requests = ModelRequests(this)
        val cleared = CompletableDeferred<Unit>()
        var connected = false
        requests.launch(ModelAction.RESET) { cleared.await() }
        requests.launch(ModelAction.REFRESH) { connected = true }
        yield()
        assertFalse(connected)
        cleared.complete(Unit)
        testScheduler.advanceUntilIdle()
        assertTrue(connected)
    }
}
