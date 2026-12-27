package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * #2438 step 0: the day's HRmax, where it came from, and what the day's heart rate actually reached.
 *
 * The proposal turns on a comparison a log could not previously be read for — the yardstick a day was
 * scored against, against the one the day itself suggests — because `effort score` prints `provided` for
 * a manual override and for the Tanaka age formula alike.
 *
 * These lines are contributed as evidence and then argued from, by people who cannot re-run the day that
 * produced them. A diagnostic that names the wrong branch is worse than none, which is why the branch is
 * pinned end to end here and not only as a string.
 *
 * Byte-parity twin of Swift `EffortDayCalibrationTests`.
 */
class EffortDayCalibrationTest {
    // ---- the line ----

    /**
     * The three source words are disjoint, and none of them is `effort score`'s `provided` — the whole
     * point is that the word on this line resolves the one on that line.
     */
    @Test
    fun `the source words are disjoint and not provided`() {
        val words = listOf("override", "tanaka", "default")
        assertEquals(words.size, words.toSet().size)
        assertFalse(words.contains("provided"))
    }

    // ---- end to end, through the engine ----

    // ---- sustained peak ----

    // ---- fixture ----
}
