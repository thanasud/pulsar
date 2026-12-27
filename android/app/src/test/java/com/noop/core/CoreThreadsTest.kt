package com.noop.core

import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** The data layer keeps answering while every thread of `Dispatchers.IO` waits for it ([CoreThreads]). */
class CoreThreadsTest {
    /**
     * The callers run outside the test's own scope and the test waits on a latch: without the separate threads they
     * block for good, and a coroutine timeout around them would wait with them instead of failing.
     */
    @OptIn(DelicateCoroutinesApi::class)
    @Test fun blockingCallersOnEveryIoThreadStillGetTheirAnswer() {
        val callers = 64
        val allThreadsTaken = CountDownLatch(callers)
        val answered = CountDownLatch(callers)
        repeat(callers) {
            GlobalScope.launch(Dispatchers.IO) {
                allThreadsTaken.countDown()
                allThreadsTaken.await(10, TimeUnit.SECONDS)
                runBlocking { withContext(CoreThreads.inputs) { withContext(CoreThreads.store) { } } }
                answered.countDown()
            }
        }
        assertTrue("callers still waiting: ${answered.count}", answered.await(20, TimeUnit.SECONDS))
    }

    /** What a blocking adapter waits for must not ask for a thread of the pool its callers stand on. */
    @Test fun theStoreAndTheInputsDoNotAskForTheSharedPool() {
        for (name in listOf("CoreDb", "CoreUserInputs")) {
            val source = File("src/main/java/com/noop/core/$name.kt").readText()
            assertFalse("$name.kt runs on Dispatchers.IO; use CoreThreads", "withContext(Dispatchers.IO)" in source)
        }
    }
}
