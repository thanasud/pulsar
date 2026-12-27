package com.noop.ui.forge

import org.junit.Assert.assertEquals
import org.junit.Test

/** When a tab opened again reads a figure it already holds (issue 119): `ForgeTabCache.waitBeforeReading`. */
class ForgeTabCacheTest {
    private val key = "test.reopen"

    private fun wait(keys: List<Any?> = listOf(1), revision: Long = 7, nowMs: Long) =
        ForgeTabCache.waitBeforeReading(key, keys, revision, nowMs)

    @Test fun aFigureNeverReadIsReadAtOnce() {
        assertEquals(0L, ForgeTabCache.waitBeforeReading("test.never", listOf(1), 7, 1_000))
    }

    @Test fun anUnchangedFigureWaitsForWhatIsLeftOfTenSeconds() {
        ForgeTabCache.noteReading(key, listOf(1), 7, atMs = 1_000, answered = true)
        assertEquals(10_000L, wait(nowMs = 1_000))
        assertEquals(6_000L, wait(nowMs = 5_000))
        assertEquals(0L, wait(nowMs = 11_000))
        assertEquals(0L, wait(nowMs = 60_000))
    }

    @Test fun aChangeInTheStoreOrInItsKeysReadsAtOnce() {
        ForgeTabCache.noteReading(key, listOf(1, "a"), 7, atMs = 1_000, answered = true)
        assertEquals(0L, wait(listOf(1, "a"), revision = 8, nowMs = 1_500))
        assertEquals(0L, wait(listOf(1, "b"), nowMs = 1_500))
    }

    @Test fun aReadThatAnsweredNothingIsTriedAgainAtOnce() {
        ForgeTabCache.noteReading(key, listOf(1), 7, atMs = 1_000, answered = true)
        ForgeTabCache.noteReading(key, listOf(1), 7, atMs = 2_000, answered = false)
        assertEquals(0L, wait(nowMs = 2_100))
    }

    @Test fun anotherStrapForgetsWhatWasRead() {
        ForgeTabCache.belongTo("strap-a")
        ForgeTabCache.noteReading(key, listOf(1), 7, atMs = 1_000, answered = true)
        ForgeTabCache.belongTo("strap-b")
        assertEquals(0L, wait(nowMs = 1_100))
        ForgeTabCache.belongTo(null)
    }
}
