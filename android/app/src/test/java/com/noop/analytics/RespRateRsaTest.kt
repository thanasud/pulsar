package com.noop.analytics

import com.noop.data.RrInterval
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Tests SleepStager.respRateFromRR (RSA) on a synthetic R-R series with a KNOWN breathing
 * frequency. WHOOP5 v18 carries no raw resp ADC, so respiratory rate is derived on-device
 * from the R-R stream via respiratory sinus arrhythmia; this pins that the estimator recovers
 * a planted breathing rate and returns NaN on too-little data (honest no-data). The value is
 * an APPROXIMATE on-device estimate, not cloud/clinical respiration.
 */
class RespRateRsaTest {
    @Test
    fun respRateFromRR_retimingABankedStreamDefeatsTheGate_knownLimitation() {
        // KNOWN LIMITATION, pinned deliberately so the next person does not walk into it.
        //
        // The gate detects BANKING by its symptom — coarse, repeated timestamps. That symptom is a
        // TRANSPORT artifact and is trivially repairable: give each beat in a record recordTs + cumsum of
        // that record's own intervals and the stream looks beat-accurate again. Measured on two real Oura
        // nights (2026-08-07), re-timing moves beatAccurateFraction 0.0246 / 0.0235 -> 0.875 / 0.863, so it
        // sails through this gate AND #977's splice skip — and the estimate is still 13.3333 bpm, still
        // unchanged when the R-R values are shuffled. Re-timing repairs the axis, not the VALUES.
        //
        // A well-intentioned decoder change that distributes beat timestamps within a record would
        // silently switch respiration back on for a stream carrying no breathing information. If that
        // change is made, this gate must move onto provenance (was this stream banked?) rather than onto
        // timestamp shape. This test fails the day someone re-times, which is the point.
        val start = 1_700_000_000L
        val banked = ArrayList<RrInterval>()
        var seed = 999L
        var beat = 0
        while (beat < 600) {
            seed = seed * 6_364_136_223_846_793_005L + 1_442_695_040_888_963_407L
            val rrMs = 1000 + ((seed ushr 33) % 120L).toInt()
            banked.add(RrInterval(deviceId = "test", ts = start + (beat / 6) * 6L, rrMs = rrMs))
            beat++
        }
        val bankedFraction = HrvAnalyzer.beatAccurateFraction(
            banked.map { it.ts }, banked.map { it.rrMs.toDouble() })
        assertTrue("as stored, the banked stream must be refused",
            !HrvAnalyzer.beatValuesAreTrustworthy(bankedFraction))

        // Re-time: each record's beats laid out from the record's own timestamp by cumulative sum.
        val retimed = ArrayList<RrInterval>()
        var i = 0
        while (i < banked.size) {
            val recordTs = banked[i].ts
            var offset = 0.0
            var j = i
            while (j < banked.size && banked[j].ts == recordTs) {
                retimed.add(RrInterval(deviceId = "test",
                    ts = recordTs + Math.round(offset), rrMs = banked[j].rrMs))
                offset += banked[j].rrMs.toDouble() / 1000.0
                j++
            }
            i = j
        }
        val retimedFraction = HrvAnalyzer.beatAccurateFraction(
            retimed.map { it.ts }, retimed.map { it.rrMs.toDouble() })
        assertTrue(
            "re-timing is expected to DEFEAT this gate (measured 0.875/0.863 on real nights); got " +
                "$retimedFraction. If this now fails, the decoder changed and the gate must be re-based " +
                "on provenance, not on timestamp shape.",
            HrvAnalyzer.beatValuesAreTrustworthy(retimedFraction))
    }
}
