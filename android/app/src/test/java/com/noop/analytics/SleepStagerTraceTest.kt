package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SleepStagerTraceTest {
    private val dev = "test"
    private val refMidnight = 1_749_513_600L

    @Test fun flipLineFormat() {
        val line = SleepStagerTrace.flipLine(14, "wake", "sleep", "hrMult=1.05 bpm=49 baseline=52")
        assertEquals("epoch=14 flip wake->sleep threshold=hrMult=1.05 bpm=49 baseline=52", line)
    }

    @Test fun restSubScoreLine() {
        val line = RestScorer.subScoreLine(
            tstSeconds = 8.0 * 3600, inBedSeconds = 8.0 * 3600 / 0.92, efficiency = 0.92,
            restorativeSeconds = 4.0 * 3600, needHours = 8.0, consistency = null,
            deepSeconds = 1.0 * 3600, groupFragments = 1, groupInBedSeconds = 8.0 * 3600 / 0.92)
        assertTrue(line.startsWith("rest "))
        assertTrue(line.contains("wDur=0.5"))
        assertTrue(line.contains("wEff=0.2"))
        assertTrue(line.contains("wRestor=0.2"))
        assertTrue(line.contains("wConsist=0.1"))
        assertTrue(line.contains("group=1"))
        assertFalse(line.contains("\u2014"))
    }
}
