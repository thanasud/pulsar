package com.noop.analytics

import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * Faithful Kotlin port of
 * Packages/StrandAnalytics/Tests/StrandAnalyticsTests/RD2SpineTests.swift (RD2, PR #469).
 *
 * The readiness HRV/RHR baselines are folded through the shared Winsorized-EWMA spine
 * (Baselines.foldHistory) instead of a naive mean + sample SD, in the WINDOW-FOLD mode
 * (rejectHardOutliers = false). Hard-outlier rejection is right for RecoveryScorer's incremental
 * nightly fold but WRONG for a re-folded trailing window, where a recent sustained shift lands past
 * the young grace period and would be rejected as a run of "outliers". Winsorization (kept) still
 * damps single freak nights. Same fixtures and thresholds as the Swift test.
 */
class RD2SpineTest {
    // The spine capability itself: reject on (incremental) vs off (window-fold) -------------------

    @Test
    fun windowFoldAdaptsToSustainedShiftThatIncrementalRejects() {
        // 20 settled nights at 140 ms, then 10 recent nights at 85 ms (a real sustained shift). The
        // incremental fold (reject on) discards the recent block as >5σ outliers and stays anchored
        // high; the window fold (reject off) follows the shift down. This is the exact readiness
        // failure mode (device swap / supplement onset) the mode switch fixes.
        val vals: List<Double?> = List(20) { 140.0 } + List(10) { 85.0 }
        val rejectOn = Baselines.foldHistory(vals, Baselines.hrvCfg, rejectHardOutliers = true)
        val rejectOff = Baselines.foldHistory(vals, Baselines.hrvCfg, rejectHardOutliers = false)
        assertTrue("hard-reject keeps the stale high baseline", rejectOn.baseline > 130)
        assertTrue(
            "window-fold adapts meaningfully toward the recent sustained level",
            rejectOff.baseline < rejectOn.baseline - 10,
        )
    }

    @Test
    fun singleFreakNightIsDampedNotRejectedInWindowFold() {
        // One freak sensor night in an otherwise stable baseline. With reject OFF the freak is not
        // discarded — but Winsorization still CLAMPS it, so it barely moves the center. (Contrast the
        // sustained block above, which the same mode follows: single spike damped, sustained shift
        // adapted — the whole point of Winsor-without-reject.)
        val stable: List<Double?> = List(29) { 90.0 }
        val withFreak: List<Double?> = stable + listOf(180.0)
        val base0 = Baselines.foldHistory(stable, Baselines.hrvCfg, rejectHardOutliers = false)
        val base1 = Baselines.foldHistory(withFreak, Baselines.hrvCfg, rejectHardOutliers = false)
        assertTrue(
            "a single 2× freak night must be Winsor-damped, not swing the baseline",
            abs(base1.baseline - base0.baseline) < 8,
        )
    }

    // Readiness end-to-end (ln-space HRV, reject off) ---------------------------------------------
}
