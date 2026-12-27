package com.noop.analytics

import com.noop.data.GravitySample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Mirror of the Swift StepsEstimateEngineTests — same numbers, same expectations. */
class StepsEstimateEngineTest {
    private fun g(ts: Long, x: Double, y: Double, z: Double) = GravitySample("t", ts, x, y, z)

    @Test fun motionIntensitySumsDeltas() {
        val grav = listOf(g(0, 0.0, 0.0, 1.0), g(1, 0.3, 0.0, 1.0), g(2, 0.3, 0.4, 1.0)) // 0.3 + 0.4
        assertEquals(0.7, StepsEstimateEngine.dayMotionIntensity(grav), 1e-9)
    }

    @Test fun motionIntensityEmptyAndSingle() {
        assertEquals(0.0, StepsEstimateEngine.dayMotionIntensity(emptyList()), 1e-9)
        assertEquals(0.0, StepsEstimateEngine.dayMotionIntensity(listOf(g(0, 0.0, 0.0, 1.0))), 1e-9)
    }

    @Test fun estimateAppliesCoefficient() {
        val cal = StepsEstimateEngine.Calibration(100.0, 5, 0.8, false)
        assertEquals(8700, StepsEstimateEngine.estimate(87.0, cal))
    }

    @Test fun estimateNullBelowMinMotion() {
        val cal = StepsEstimateEngine.Calibration(100.0, 5, 0.8, false)
        assertNull(StepsEstimateEngine.estimate(0.5, cal))
    }

    @Test fun estimateClampsAbsurd() {
        val cal = StepsEstimateEngine.Calibration(1_000_000.0, 5, 0.1, false)
        assertEquals(StepsEstimateEngine.MAX_DAILY_STEPS, StepsEstimateEngine.estimate(100.0, cal))
    }

    // calibration status (#589 — explain a blank tile instead of going silent)

    // calibration STATUS surfaced on the tile (#760/#792 - k / days / confidence self-explain). Mirrors Swift.

    @Test fun confidenceTierThresholds() {
        assertEquals(StepsEstimateEngine.ConfidenceTier.LOW, StepsEstimateEngine.ConfidenceTier.from(0.0))
        assertEquals(StepsEstimateEngine.ConfidenceTier.LOW, StepsEstimateEngine.ConfidenceTier.from(0.33))
        assertEquals(StepsEstimateEngine.ConfidenceTier.MEDIUM, StepsEstimateEngine.ConfidenceTier.from(0.34))
        assertEquals(StepsEstimateEngine.ConfidenceTier.MEDIUM, StepsEstimateEngine.ConfidenceTier.from(0.66))
        assertEquals(StepsEstimateEngine.ConfidenceTier.HIGH, StepsEstimateEngine.ConfidenceTier.from(0.67))
        assertEquals(StepsEstimateEngine.ConfidenceTier.HIGH, StepsEstimateEngine.ConfidenceTier.from(1.0))
    }

    @Test fun statusDetailCalibratedSurfacesKDaysAndConfidence() {
        val status = StepsEstimateEngine.CalibrationStatus.Calibrated(
            coefficient = 12.34, sampleDays = 6, confidence = 0.2,
        )
        assertEquals(StepsEstimateEngine.ConfidenceTier.LOW, status.confidenceTier)
        assertEquals(12.34, status.coefficientOrNull, 1e-9)
        assertEquals(
            StepsEstimateEngine.CalibrationStatus.Detail.Calibrated(12.34, 6, StepsEstimateEngine.ConfidenceTier.LOW),
            status.detail,
        )
        val one = StepsEstimateEngine.CalibrationStatus.Calibrated(
            coefficient = 5.0, sampleDays = 1, confidence = 0.8,
        )
        assertEquals(StepsEstimateEngine.ConfidenceTier.HIGH, one.confidenceTier)
        assertEquals(
            StepsEstimateEngine.CalibrationStatus.Detail.Calibrated(5.0, 1, StepsEstimateEngine.ConfidenceTier.HIGH),
            one.detail,
        )
    }

    @Test fun statusDetailManualAndNeedsMoreDays() {
        val manual = StepsEstimateEngine.CalibrationStatus.Manual(coefficient = 9.5, sampleDays = 0)
        assertEquals(StepsEstimateEngine.ConfidenceTier.HIGH, manual.confidenceTier)
        assertEquals(9.5, manual.coefficientOrNull, 1e-9)
        assertEquals(StepsEstimateEngine.CalibrationStatus.Detail.Manual(9.5), manual.detail)
        val needs = StepsEstimateEngine.CalibrationStatus.NeedsMoreDays(have = 1, need = 3)
        assertEquals(StepsEstimateEngine.ConfidenceTier.LOW, needs.confidenceTier)
        assertNull(needs.coefficientOrNull)
        assertEquals(StepsEstimateEngine.CalibrationStatus.Detail.Calibrating(1, 3), needs.detail)
        val over = StepsEstimateEngine.CalibrationStatus.NeedsMoreDays(have = 9, need = 3)
        assertEquals(StepsEstimateEngine.CalibrationStatus.Detail.Calibrating(3, 3), over.detail)
    }
}
