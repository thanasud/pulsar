package com.noop.analytics

import com.noop.data.HrSample
import com.noop.data.SkinTempSample
import com.noop.protocol.DeviceFamily
import com.noop.protocol.Whoop4SkinTemp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the WHOOP 5.0/MG skin-temperature pipeline added in AnalyticsEngine/IntelligenceEngine.
 *
 * Two parts, mirroring the codebase's "test the building block" convention (see BaselineSeedingTest):
 *  1. [AnalyticsEngine.wornNightlySkinTempC] — the new wear-gated nightly-mean logic (the part that
 *     turns raw skin_temp_raw@73 samples into a trustworthy per-night value).
 *  2. The seed→deviation flow over [Baselines.foldHistory]/[Baselines.deviation] with the standard
 *     `skin_temp` config — pinning the honest cold-start gate (<4 nights ⇒ no skinTempDevC) and that a
 *     real elevation surfaces as a positive deviation once seeded. All values APPROXIMATE.
 *
 * Skin-temp raw is u16 centi-°C (°C = raw/100); worn nightly values seen on real hardware were ~33–35 °C,
 * off-wrist/charging ~22–27 °C — which is exactly the contamination the wear-gate excludes.
 */
class SkinTempAnalyticsTest {
    private val dev = "my-whoop"

    private fun session(start: Long, durSec: Long) = DetectedSleep(
        start = start, end = start + durSec, efficiency = 0.9,
        stages = emptyList(), restingHR = 50, avgHRV = 60.0,
    )

    private fun hr(ts: Long, bpm: Int = 55) = HrSample(deviceId = dev, ts = ts, bpm = bpm)
    private fun skin(ts: Long, rawCentiC: Int) = SkinTempSample(deviceId = dev, ts = ts, raw = rawCentiC)

    // ── wornNightlySkinTempC ────────────────────────────────────────────────

    // ── worn-gate timestamp tolerance (#1467) ───────────────────────────────
    //
    // Ground truth: an Oura ring's HR and skin-temp channels are independently clocked (dense HR,
    // ~1/min skin-temp), so an exact-second "worn" match only ever caught ~40-55% of real worn
    // samples — 7 straight real nights landed just under MIN_SKIN_TEMP_SAMPLES_INLINE despite hundreds
    // of raw skin-temp samples and thousands of valid HR samples each night. wornToleranceSec lets a
    // caller widen the match to "some valid HR within N seconds"; default 0 keeps the exact-match
    // behavior above byte-identical. These four tests space skin-temp samples 60 s apart with exactly
    // ONE HR sample per skin-temp sample (not a dense per-second stream), so an intentional offset
    // creates a REAL gap rather than incidentally overlapping a neighboring sample's own HR window.

    @Test
    fun funnelToleranceMovesSamplesFromNotWornToKept() {
        // The funnel's bucket accounting must still sum to totalSamples, and the rescued samples move
        // specifically from droppedNotWorn into kept — not from any other bucket.
        val start = 6_500_000L
        val n = 400
        val sess = listOf(session(start, n * 60L))
        val temps = (0 until n).map { skin(start + it * 60L, 3400) }
        val hrs = (0 until n).map { hr(start + it * 60L + 3) }
        val exact = AnalyticsEngine.skinTempFunnel(sess, hrs, temps)
        assertEquals(n, exact.droppedNotWorn)
        assertEquals(0, exact.kept)
        val tolerant = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, wornToleranceSec = 5)
        assertEquals(0, tolerant.droppedNotWorn)
        assertEquals(n, tolerant.kept)
        assertEquals(exact.totalSamples, tolerant.totalSamples)
    }

    // ── skin-temp funnel diagnostic (#752) ──────────────────────────────────

    /** 4.0-style "skin temp absent": samples exist but NONE are worn → all loss to droppedNotWorn, mean
     *  absent. Mirrors Swift testFunnelAllNotWornExplainsAbsence. */
    @Test
    fun funnelAllNotWornExplainsAbsence() {
        val start = 7_000_000L
        val sess = listOf(session(start, 600))
        val temps = (0 until 600).map { skin(start + it, 3400) }
        val f = AnalyticsEngine.skinTempFunnel(sess, emptyList(), temps)
        assertEquals(600, f.totalSamples)
        assertEquals(600, f.droppedNotWorn)
        assertEquals(0, f.kept)
        assertTrue(f.isAbsent)
        assertTrue("the summary names the dominant gate: ${f.summary}", f.summary.contains("notWorn=600"))
    }

    /** Worn + in-window samples that drift to ambient (~22 °C) fail the worn-range gate → droppedOutOfRange.
     *  Mirrors Swift testFunnelOutOfRangeIsAttributedToRangeGate. */
    @Test
    fun funnelOutOfRangeIsAttributedToRangeGate() {
        val start = 8_000_000L
        val sess = listOf(session(start, 600))
        val hrs = (0 until 600).map { hr(start + it) }
        val temps = (0 until 600).map { skin(start + it, 2200) } // 22 °C ambient
        val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps)
        assertEquals(600, f.droppedOutOfRange)
        assertEquals(0, f.droppedNotWorn)
        assertEquals(0, f.kept)
        assertTrue(f.isAbsent)
    }

    /** Worn samples outside every in-bed span → droppedOutOfWindow; with NO session, every sample is out of
     *  window (legacy early-return parity). Mirrors Swift testFunnelOutOfWindowAndNoSession. */
    @Test
    fun funnelOutOfWindowAndNoSession() {
        val start = 9_000_000L
        val sess = listOf(session(start, 600))
        val hrs = (0 until 600).map { hr(start + 100_000 + it) }
        val temps = (0 until 600).map { skin(start + 100_000 + it, 3400) }
        val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps)
        assertEquals(600, f.droppedOutOfWindow)
        assertEquals(0, f.kept)
        assertTrue(f.isAbsent)
        val none = AnalyticsEngine.skinTempFunnel(emptyList(), hrs, temps)
        assertEquals(600, none.droppedOutOfWindow)
        assertTrue(none.isAbsent)
    }

    /** Below the min-samples floor: every sample kept but the mean is still absent (last gate); kept reports
     *  the survivor count. Mirrors Swift testFunnelBelowMinSamplesKeepsButMeanAbsent. */
    @Test
    fun funnelBelowMinSamplesKeepsButMeanAbsent() {
        val start = 10_000_000L
        val sess = listOf(session(start, 100))
        val hrs = (0 until 100).map { hr(start + it) }
        val temps = (0 until 100).map { skin(start + it, 3400) } // 100 < MIN_SKIN_TEMP_SAMPLES
        val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps)
        assertEquals(100, f.kept)
        assertTrue(f.minSamples > 100)
        assertTrue("kept < minSamples → no trusted mean", f.isAbsent)
    }

    // ── device-family-aware conversion (#938) ───────────────────────────────

    /** Mirrors Swift testFunnelFamilyAwareAttribution. */
    @Test
    fun funnelFamilyAwareAttribution() {
        val start = 13_000_000L
        val sess = listOf(session(start, 600))
        val hrs = (0 until 600).map { hr(start + it) }
        val temps = (0 until 600).map { skin(start + it, 338) }
        val w5 = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP5)
        assertEquals(600, w5.droppedOutOfRange)
        assertTrue(w5.isAbsent)
        val w4 = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4)
        assertEquals(600, w4.kept)
        assertFalse(w4.isAbsent)
    }

    // ── samples banked under the old @72 mapping ────────────────────────────

    /** Old `@72` counts lie above the `@76` band: a night made only of them has no mean, whatever anchor is
     *  passed. Mirrors Swift testOldFrame72NightHasNoMean. */
    @Test
    fun oldFrame72NightHasNoMean() {
        val start = 20_000_000L
        val sess = listOf(session(start, 600))
        val hrs = (0 until 600).map { hr(start + it) }
        for (raws in listOf(listOf(826, 840, 859), listOf(1250, 1290, 1329))) {
            val temps = (0 until 600).map { skin(start + it, raws[it % raws.size]) }
            for (anchor in listOf(null, 826.0, 1290.0)) {
                val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4, anchor)
                assertEquals(600, f.droppedOutOfRange)
                assertEquals(0, f.kept)
                assertNull(f.mean)
            }
        }
    }

    /** Mirrors Swift testMixedOldAndNewNightAveragesOnlyFrame76. */
    @Test
    fun mixedOldAndNewNightAveragesOnlyFrame76() {
        val start = 21_000_000L
        val sess = listOf(session(start, 1200))
        val hrs = (0 until 1200).map { hr(start + it) }
        val temps = (0 until 600).map { skin(start + it, 1290) } + (600 until 1200).map { skin(start + it, 338) }
        val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4)
        assertEquals(600, f.droppedOutOfRange)
        assertEquals(600, f.kept)
        assertEquals(33.8, f.mean!!, 1e-9)
    }

    // ── anchor no longer moves a 4.0 night ──────────────────────────────────

    /** Mirrors Swift testWhoop4OutOfBandCountAsOutOfRange. */
    @Test
    fun whoop4OutOfBandCountAsOutOfRangeAndBucketsSum() {
        val start = 25_000_000L
        val sess = listOf(session(start, 900))
        val hrs = (0 until 900).map { hr(start + it) }
        val temps = (0 until 600).map { skin(start + it, 338) } +
            (600 until 750).map { skin(start + it, 150) } +
            (750 until 900).map { skin(start + it, 2047) }
        val f = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4)
        assertEquals(900, f.totalSamples)
        assertEquals(300, f.droppedOutOfRange)
        assertEquals(600, f.kept)
        assertEquals(f.totalSamples, f.droppedNotWorn + f.droppedOutOfWindow + f.droppedOutOfRange + f.kept)
    }

    // ── seed → deviation (skin_temp baseline) ───────────────────────────────

    private val skinCfg = Baselines.metricCfg.getValue("skin_temp")

    @Test
    fun coldStart_belowSeed_baselineNotUsable() {
        // 3 nightly means (< minNightsSeed = 4): still CALIBRATING → skinTempDevC stays null.
        val nights: List<Double?> = listOf(33.5, 33.6, 33.4)
        assertFalse(Baselines.foldHistory(nights, skinCfg).usable)
    }

    @Test
    fun atSeed_usable_elevationShowsPositiveDeviation() {
        // 4 baseline nights ~33.5 °C; a +0.8 °C night surfaces as a clearly positive deviation —
        // the signal IllnessWatch reads as its skin-temp flag (fires at ≥ +0.6 °C).
        val nights: List<Double?> = listOf(33.5, 33.4, 33.6, 33.5)
        val base = Baselines.foldHistory(nights, skinCfg)
        assertTrue("4 valid nights must seed a usable skin-temp baseline", base.usable)
        val dev = Baselines.deviation(34.3, base).delta
        assertTrue("a +0.8 °C night must read as a clear positive deviation, was $dev", dev > 0.5)
    }

    /** #skin-diag: WHOOP 4.0 raw-band + resolved-anchor visibility. The funnel still reports the raw band and
     *  which anchor resolved; the anchor no longer changes the mapped median (raw/10). Mirrors the Swift twin. */
    @Test
    fun funnelSurfacesRawBandAndResolvedAnchorWhoop4() {
        val start = 10_000_000L
        val sess = listOf(session(start, 600))
        val hrs = (0 until 600).map { hr(start + it) }
        val temps = (0 until 600).map { skin(start + it, 338) }

        val g = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4)
        assertEquals(338, g.rawMin)
        assertEquals(338, g.rawMedian)
        assertEquals(338, g.rawMax)
        assertEquals(600, g.inBandCount)
        assertEquals(Whoop4SkinTemp.ANCHOR_RAW, g.resolvedAnchorRaw!!, 1e-9)
        assertEquals(33.8, g.medianMappedC!!, 1e-9)
        assertEquals(600, g.kept)
        assertFalse(g.isAbsent)
        assertTrue("summary carries the raw line: ${g.summary}",
            g.summary.contains("skin-temp-raw: raw[min=338 p50=338 max=338]"))

        val d = AnalyticsEngine.skinTempFunnel(sess, hrs, temps, DeviceFamily.WHOOP4, 1290.0)
        assertEquals(1290.0, d.resolvedAnchorRaw!!, 1e-9)
        assertEquals(33.8, d.medianMappedC!!, 1e-9)
        assertEquals(600, d.kept)
        assertEquals(g.mean!!, d.mean!!, 0.0)
    }
}
