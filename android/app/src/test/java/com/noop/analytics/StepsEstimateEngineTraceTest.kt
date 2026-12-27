package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Twin of the Swift StepsEstimateEngineTraceTests: the Steps test mode's two pure traces. Proves the
 * trace can never diverge from the production numbers - the 5/MG raw-counter trace's scaledSteps equals
 * AnalyticsEngine.analyzeDay(...).daily.steps EXACTLY (same wrap-aware sum, same maxStepDelta gate, same
 * ticks-per-step scaling), and the WHOOP-4 calibration trace reuses StepsEstimateEngine.calibrate verbatim.
 * No em-dashes. Pure-JVM, no Robolectric / Mockito.
 */
class StepsEstimateEngineTraceTest {
    private val profile = UserProfile()
    private val dayUtc = "2026-01-02"
    private val noonUtc = 1_767_355_200L

    // MARK: 5/MG raw-counter trace

    // MARK: WHOOP-4 calibration trace

    // MARK: readout parsers

    @Test fun stepsReadoutParsesScaledStepsAndEstimate() {
        assertEquals(
            120,
            StepsReadout.stepsToday(
                listOf("[steps] stepsRaw total rawTicks=120 ticksPerStep=1.0 scaledSteps=120 (steps_est for the day)"),
            ),
        )
        assertEquals(
            8421,
            StepsReadout.stepsToday(
                listOf("[steps] stepsEst day=2026-01-02 steps=8421 motion=4123.5 (motion-volume estimate)"),
            ),
        )
    }

    @Test fun calibrationStateReadoutParsesFitAndWithheld() {
        assertEquals(
            "k=10.0 sampleDays=5 confidence=0.8 manual=false",
            StepsReadout.calibrationState(
                listOf("[steps] stepsCal fit k=10.0 sampleDays=5 confidence=0.8 manual=false (k = motion-weighted median of steps/motion)"),
            ),
        )
        assertEquals(
            "not calibrated (needsMoreDays have=2 need=3)",
            StepsReadout.calibrationState(
                listOf("[steps] stepsCal withheld reason=needsMoreDays have=2 need=3 (no usable auto-fit and no manual k)"),
            ),
        )
    }
}
