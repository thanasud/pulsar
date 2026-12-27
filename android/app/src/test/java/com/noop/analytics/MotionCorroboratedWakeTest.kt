package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

/**
 * Motion-corroborated wake (elevated-but-flat-HR nights, #462). Android twin of the Swift
 * `MotionCorroboratedWakeTests`. Both stagers and the HR-led session confirmation call "wake" primarily off
 * HR / HR-variability; on a night whose resting HR is held elevated WITHOUT the wearer getting up (a
 * supplement protocol, a fever, a hot room, alcohol) that logic misreads hot-but-motionless sleep as wake.
 * These fixtures replicate the two confirmed mis-scored nights and pin the rule: elevated-HR ALONE cannot
 * call wake when the wrist is at the night's quiescent motion floor with unchanged posture, while genuine
 * out-of-bed motion still breaks sleep.
 */
class MotionCorroboratedWakeTest {
    private val dev = "test"

    // ── fixtures ───────────────────────────────────────────────────────────────────────────────────────

    // ── V2 stage level: the primary default-path fix ─────────────────────────────────────────────────────

    // ── the motion-quiescent predicate ───────────────────────────────────────────────────────────────────

    // ── detection level: confirmSleepWithHR motion corroboration ─────────────────────────────────────────

    // ── adaptive overnight HR baseline (directive b) ─────────────────────────────────────────────────────

    @Test
    fun adaptiveOvernightHRBaseline() {
        // Self-calibrates to recent overnight medians (a supplement era's ~58 vs a fixed day-median).
        val era = SleepStager.adaptiveOvernightHRBaseline(listOf(56.0, 58.0, 60.0, 57.0, 59.0))
        assertNotNull(era)
        assertEquals(58.0, era!!, 1e-9)
        // Floor holds so a wakeful era can't collapse the band.
        val floored = SleepStager.adaptiveOvernightHRBaseline(listOf(30.0, 32.0, 31.0))
        assertNotNull(floored)
        assertEquals(SleepStager.adaptiveBaselineFloor, floored!!, 1e-9)
        // No history → null (caller keeps the day-median).
        assertEquals(null, SleepStager.adaptiveOvernightHRBaseline(emptyList()))
    }
}
