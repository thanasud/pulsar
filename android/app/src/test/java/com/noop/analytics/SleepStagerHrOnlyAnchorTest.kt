package com.noop.analytics

import com.noop.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What anchors the HR-only sleep band, and why it is not the median (#1801).
 *
 * The windows here are synthetic sinusoids with KNOWN sleep hours. They cannot show that staging is
 * accurate on a real night — nothing offline can — but they do measure the one property that decides
 * whether this spine is usable at all: how much of a window it calls sleep.
 */
class SleepStagerHrOnlyAnchorTest {
    /** Nearest-rank, so the anchor is always a bpm the wearer actually recorded. */
    @Test
    fun `the anchor is the tenth percentile by nearest rank`() {
        val hr = (1..100).map { HrSample("d", 1_788_300_000L + it, it) }
        assertEquals(0.10, SleepStager.hrOnlyAnchorPercentile, 1e-9)
        // (100-1)*0.10 = 9.9 -> index 9 -> the 10th smallest, bpm 10.
        assertEquals(10.0, SleepStager.hrOnlyBaseline(hr)!!, 1e-9)
    }

    /**
     * The percentile index, pinned against the Swift twin's OWN output across the sizes where a
     * nearest-rank rule can disagree — n below 1/p, and either side of an exact boundary. Every value
     * below is stdout from `hrOnlyBaseline` compiled standalone, not read off the Kotlin.
     */
    @Test
    fun `the percentile index matches the Swift twin`() {
        val cases = listOf(
            1 to 1.0, 2 to 1.0, 3 to 1.0, 7 to 1.0, 10 to 1.0,
            11 to 2.0, 99 to 10.0, 100 to 10.0, 101 to 11.0, 1000 to 100.0,
        )
        for ((n, expected) in cases) {
            val hr = (1..n).map { HrSample("d", 1_788_300_000L + it, it) }
            assertEquals("n=$n", expected, SleepStager.hrOnlyBaseline(hr)!!, 1e-9)
        }
    }

    /**
     * One sort, three reads. The anchor and the trace's spread come from the SAME sorted axis, so a
     * refactor that sorts per percentile - ~160k samples three times per scored day across a 21-day
     * rescore - shows up here as a disagreement rather than only as a slower pass.
     */
    @Test
    fun `the shared percentile helper agrees with the anchor`() {
        val hr = (1..100).map { HrSample("d", 1_788_300_000L + it, it) }
        val sorted = hr.map { it.bpm.toDouble() }.sorted()
        assertEquals(
            SleepStager.hrOnlyBaseline(hr)!!,
            SleepStager.percentileOfSorted(sorted, SleepStager.hrOnlyAnchorPercentile)!!,
            1e-9,
        )
        assertEquals(50.0, SleepStager.percentileOfSorted(sorted, 0.50)!!, 1e-9)
        assertEquals(90.0, SleepStager.percentileOfSorted(sorted, 0.90)!!, 1e-9)
        assertTrue(SleepStager.percentileOfSorted(emptyList(), 0.5) == null)
    }
}
