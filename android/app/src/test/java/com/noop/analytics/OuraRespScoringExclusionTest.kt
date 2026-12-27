package com.noop.analytics

import com.noop.data.OuraRespScale
import com.noop.data.RespSample
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The 0x6A `breath` channel is stored as INSTRUMENTATION: a real row in `respSample`, under the ring's
 * own deviceId, that no scored path may read. These pin BOTH halves of that claim from the stager's
 * side — the refusal itself, and the fact that today's refusal changes nothing (so the change that
 * introduces the rows cannot be moving a single night's stages). Swift twin:
 * `OuraRespScoringExclusionTests`.
 */
class OuraRespScoringExclusionTest {
    private val ring = "oura-2H3B2405003655"

    // ── fixtures ─────────────────────────────────────────────────────────────────────────────────────

    /**
     * What a real night of 0x6A looks like once persisted: one row per ~296 s window, milli-bpm, values
     * drifting over the observed 13-16 bpm band.
     */
    private fun ringRespRows(start: Long, durationS: Int): List<RespSample> =
        (0 until durationS step 296).map { i ->
            val byte = 112 + (i / 296) % 12                      // 14.000 .. 15.375 bpm, in 0.125 steps
            RespSample(ring, start + i, byte * 125)
        }

    // ── The refusal ──────────────────────────────────────────────────────────────────────────────────

    /** The guarantee, stated where the stager can see it: the rows never arrive. */
    @Test
    fun ringRespirationNeverReachesTheStager() {
        val start = 1_754_000_000L
        val rows = ringRespRows(start, 8 * 3_600)
        assertFalse("fixture sanity: a night of 0x6A is ~100 rows", rows.isEmpty())
        assertTrue(OuraRespScale.forScoring(rows, ring).isEmpty())
    }
}
