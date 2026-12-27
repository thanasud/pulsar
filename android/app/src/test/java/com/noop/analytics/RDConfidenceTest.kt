package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Faithful Kotlin port of
 * Packages/StrandAnalytics/Tests/StrandAnalyticsTests/RDConfidenceTests.swift (Wave 0 · RD-confidence,
 * PR #456).
 *
 * The readiness read now carries a [ScoreConfidence] from its baseline density, so the card can say
 * calibrating / building / solid instead of a confident number off a 7-night baseline (Charge already
 * does this; readiness didn't). Same fixtures and assertions as the Swift test.
 */
class RDConfidenceTest {
    @Test
    fun readinessConfidenceTiers() {
        assertEquals(
            ScoreConfidence.CALIBRATING,
            ScoreConfidence.readiness(hasRead = false, baselineNights = 40, fullWindow = 30),
        )
        assertEquals(
            ScoreConfidence.BUILDING,
            ScoreConfidence.readiness(hasRead = true, baselineNights = 12, fullWindow = 30),
        )
        assertEquals(
            ScoreConfidence.SOLID,
            ScoreConfidence.readiness(hasRead = true, baselineNights = 30, fullWindow = 30),
        )
    }
}
