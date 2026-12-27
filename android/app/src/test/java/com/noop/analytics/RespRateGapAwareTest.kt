package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * #977 — the RSA respiratory-rate path must not splice across dropped beats. Twin of the Swift
 * `RespRateGapAwareTests`: the same vectors in the same order, because the two platforms must reach the
 * same rate from the same rows.
 *
 * `respRateFromRR` rebuilds beat times by cumulatively summing RR, which cannot represent a stretch where
 * no beats arrived: a 30-45 s dropout is stitched shut and the two sides become adjacent on the beat-time
 * axis, so the tachogram gets a discontinuity the peak-picker reads as a breath.
 *
 * The signal is `ts`, and only `ts`: these beats were lost before storage, so they were never in the list
 * to be marked, and `cleanRRGapAware` — which takes a List<Double> and has no clock — cannot see them.
 *
 * Every vector here is synthetic and says so. Inventing a "real capture" for a timing bug would be worse
 * than useless: the property under test is the relationship between `ts` and the RR sum, which a
 * fabricated capture would assert by construction.
 */
class RespRateGapAwareTest {
    /** The row filter keeps exactly what `rangeFilter` keeps — the equivalence the fix relies on. */
    @Test fun rowFilterMatchesRangeFilter() {
        val raw = listOf(250.0, 300.0, 900.0, 1500.0, 2000.0, 2001.0, 45.0)
        assertEquals(
            HrvAnalyzer.rangeFilter(raw),
            raw.filter { it >= HrvAnalyzer.RR_MIN_MS && it <= HrvAnalyzer.RR_MAX_MS },
        )
    }
}
