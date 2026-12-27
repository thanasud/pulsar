package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test

/** Mirror of the Swift FitnessAgeEngineTests — identical inputs and expected numbers (parity guard). */
class FitnessAgeEngineTest {
    @Test fun bmiHelper() =
        assertEquals(25.249, FitnessAgeEngine.bmi(80.0, 178.0), 1e-3)

    @Test fun readinessMissingRhrIsNotReady() {
        val r = FitnessAgeEngine.assessReadiness(true, true, 0, 7, true, true)
        assertEquals(FitnessAgeConfidence.NOT_READY, r.confidence)
        assertFalse(r.canCompute)
        assertEquals(FitnessReadinessStatus.MISSING, r.items.first { it.key == "rhr" }.status)
    }

    @Test fun readinessPartialIsEstimate() {
        val r = FitnessAgeEngine.assessReadiness(true, true, 5, 3, false, false)
        assertEquals(FitnessAgeConfidence.ESTIMATE, r.confidence)
        assertTrue(r.canCompute)
        val body = r.items.first { it.key == "bodyMetrics" }
        assertEquals(FitnessReadinessStatus.MISSING, body.status)
        assertEquals(FitnessReadinessRole.UNLOCKS_VO2MAX, body.role)
        assertFalse(body.required)
    }

    @Test fun readinessMissingAgeIsNotReady() {
        assertEquals(FitnessAgeConfidence.NOT_READY,
            FitnessAgeEngine.assessReadiness(false, true, 7, 7, true, true).confidence)
    }

    @Test fun readinessNoBodyMetricsStillReady() {
        assertEquals(FitnessAgeConfidence.READY,
            FitnessAgeEngine.assessReadiness(true, true, 7, 6, false, false).confidence)
    }
}
