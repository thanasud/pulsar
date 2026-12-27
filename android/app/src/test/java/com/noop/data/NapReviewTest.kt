package com.noop.data

import android.app.Application
import com.noop.analytics.NapCandidate
import kotlinx.coroutines.flow.produceIn
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class NapReviewTest {
    @Test
    fun openReviewReflectsDetectionAndDismissal() = runBlocking {
        val context = RuntimeEnvironment.getApplication()
        val now = System.currentTimeMillis() / 1000L
        val nap = NapCandidate(start = now - 1200, end = now, meanHr = 55, confidence = 0.8)
        withTimeout(5000) {
            val queue = NapStore.observePending(context).produceIn(this)
            try {
                assertTrue(queue.receive().isEmpty())
                assertTrue(NapStore.enqueue(context, nap))
                assertEquals(listOf(nap), queue.receive())
                NapStore.dismiss(context, NapStore.idFor(nap))
                assertTrue(queue.receive().isEmpty())
            } finally {
                queue.cancel()
            }
        }
    }
}
