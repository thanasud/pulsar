package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirror of the Swift VitalityEngineTests — identical inputs + expected numbers (parity guard). */
class VitalityEngineTest {
    @Test fun rmssdNormByAge() {
        assertEquals(47.0, VitalityEngine.rmssdNorm(20.0), 0.01)
        assertEquals(33.0, VitalityEngine.rmssdNorm(40.0), 0.01)
        assertEquals(31.0, VitalityEngine.rmssdNorm(45.0), 0.01)
        assertEquals(20.0, VitalityEngine.rmssdNorm(90.0), 0.01)
    }

    @Test fun sleepConsistencyTest() {
        assertEquals(1.0, VitalityEngine.sleepConsistency(listOf(7.0, 7.0, 7.0, 7.0))!!, 1e-9)
        assertEquals(0.857, VitalityEngine.sleepConsistency(listOf(6.0, 8.0, 6.0, 8.0))!!, 0.005)
        assertNull(VitalityEngine.sleepConsistency(listOf(7.0, 7.0)))
    }

    @Test fun contributionSigns() {
        val low = VitalityEngine.contributions(VitalityEngine.Inputs(chronoAge = 40.0, restingHR = 50.0))
            .first { it.key == "rhr" }
        assertTrue(low.lnHazard < 0)
        val high = VitalityEngine.contributions(VitalityEngine.Inputs(chronoAge = 40.0, restingHR = 85.0))
            .first { it.key == "rhr" }
        assertTrue(high.lnHazard > 0)
    }
}
