package com.noop.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** Several cards asking the same thing cost one core read, and nobody gets an answer from before a change. */
class CoreSharedReadsTest {
    private val pool = Executors.newCachedThreadPool { r -> Thread(r).apply { isDaemon = true } }

    /** Starts a read that answers [answer] once [release] opens; returns when it is running. */
    private fun CoreSharedReads.slowRead(asked: AtomicInteger, release: CountDownLatch, answer: String, args: String = "{}") =
        CountDownLatch(1).let { running ->
            pool.submit<String?> {
                call("food.day", args) { asked.incrementAndGet(); running.countDown(); release.await(10, TimeUnit.SECONDS); answer }
            }.also { assertTrue(running.await(10, TimeUnit.SECONDS)) }
        }

    @Test fun theSameQuestionAtTheSameTimeIsAskedOnce() {
        val reads = CoreSharedReads { 0 }
        val asked = AtomicInteger(); val release = CountDownLatch(1)
        val first = reads.slowRead(asked, release, "one")
        val others = (1..10).map { pool.submit<String?> { reads.call("food.day", "{}") { asked.incrementAndGet(); "own" } } }
        Thread.sleep(200)
        release.countDown()
        assertEquals("one", first.get(10, TimeUnit.SECONDS))
        others.forEach { assertEquals("one", it.get(10, TimeUnit.SECONDS)) }
        assertEquals(1, asked.get())
    }

    @Test fun aLaterQuestionIsAskedAgain() {
        val reads = CoreSharedReads { 0 }
        assertEquals("a", reads.call("food.day", "{}") { "a" })
        assertEquals("b", reads.call("food.day", "{}") { "b" })
    }

    @Test fun otherArgumentsAreAnotherQuestion() {
        val reads = CoreSharedReads { 0 }
        val release = CountDownLatch(1)
        val first = reads.slowRead(AtomicInteger(), release, "monday", """{"day":"mon"}""")
        assertEquals("tuesday", reads.call("food.day", """{"day":"tue"}""") { "tuesday" })
        release.countDown(); first.get(10, TimeUnit.SECONDS)
    }

    @Test fun aReadAfterAChangeNeverGetsTheAnswerFromBeforeIt() {
        val reads = CoreSharedReads { 0 }
        val release = CountDownLatch(1)
        val before = reads.slowRead(AtomicInteger(), release, "before")
        reads.call("food.add", "{}") { "ok" }
        assertEquals("after", reads.call("food.day", "{}") { "after" })
        release.countDown()
        assertEquals("before", before.get(10, TimeUnit.SECONDS))
    }

    @Test fun aReadStartedDuringAChangeIsNotSharedOnceTheChangeIsDone() {
        val reads = CoreSharedReads { 0 }
        val release = CountDownLatch(1)
        lateinit var during: java.util.concurrent.Future<String?>
        reads.call("food.add", "{}") { during = reads.slowRead(AtomicInteger(), release, "half"); "ok" }
        assertEquals("after", reads.call("food.day", "{}") { "after" })
        release.countDown(); during.get(10, TimeUnit.SECONDS)
    }

    @Test fun aDataRevisionSeparatesReadsToo() {
        var revision = 1L
        val reads = CoreSharedReads { revision }
        val release = CountDownLatch(1)
        val before = reads.slowRead(AtomicInteger(), release, "before")
        revision = 2
        assertEquals("after", reads.call("food.day", "{}") { "after" })
        release.countDown(); before.get(10, TimeUnit.SECONDS)
    }

    @Test fun aFailedFirstCallerDoesNotFailTheOthers() {
        val reads = CoreSharedReads { 0 }
        val running = CountDownLatch(1); val release = CountDownLatch(1)
        val first = pool.submit<String?> {
            reads.call("food.day", "{}") { running.countDown(); release.await(10, TimeUnit.SECONDS); throw IllegalStateException("no") }
        }
        assertTrue(running.await(10, TimeUnit.SECONDS))
        val second = pool.submit<String?> { reads.call("food.day", "{}") { "own" } }
        Thread.sleep(200); release.countDown()
        assertEquals("own", second.get(10, TimeUnit.SECONDS))
        assertTrue(runCatching { first.get(10, TimeUnit.SECONDS) }.isFailure)
    }
}
