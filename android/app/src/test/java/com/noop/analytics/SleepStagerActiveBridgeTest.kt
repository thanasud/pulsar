package com.noop.analytics

import com.noop.data.HrSample
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #1657: the sparse-gravity bridge could only ever join sleep runs already adjacent in its own output,
 * so ANY active run between two sleep runs blocked the merge permanently. A field trace found it merging
 * nothing on 14 of 14 sparse nights for exactly that reason — and since a bathroom trip is definitionally
 * an active run, the rescue built for fragmentation was unavailable in the case that needs it most.
 *
 * The pieces then died at the 60-minute session floor, which is how a 6h40m night scored 150 minutes.
 */
class SleepStagerActiveBridgeTest {
    private fun sleep(start: Long, end: Long) = SleepStager.Period("sleep", start, end)
    private fun active(start: Long, end: Long) = SleepStager.Period("active", start, end)

    /** Flat HR well under the band, so the HR gate is never the thing under test. */
    private fun calmHr(from: Long, to: Long, bpm: Int = 50): List<HrSample> =
        (from..to step 60).map { HrSample(deviceId = "dev", ts = it, bpm = bpm) }

    private val baseline = 60.0

    /**
     * THE reported shape: asleep, a short trip, asleep again. Each piece is under the 60-minute session
     * floor on its own; together they are a night.
     */
    @Test
    fun `a short active interruption between two sleep runs is absorbed`() {
        val periods = listOf(sleep(0, 3000), active(3000, 3900), sleep(3900, 9000))
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(1, out.size)
        assertEquals("sleep", out[0].stage)
        assertEquals(0L, out[0].start)
        assertEquals(9000L, out[0].end)
    }

    /**
     * The guard that keeps this honest. A long active run is a real break in the night, not a stir, and
     * absorbing it would score wakefulness as sleep — wrong in a new direction and harder to notice than
     * the truncation being fixed.
     */
    @Test
    fun `an active run longer than the bound is left alone`() {
        // Repinned, same shape: with calm HR the applicable bound is the IN-BAND one, so "longer than
        // the bound" has to be measured against that. Using the 30-minute figure here would now be
        // asserting the old behaviour rather than the invariant, which is still "past the bound, no merge".
        val tooLong = (SleepStager.sparseBridgeActiveMaxInBandMin * 60L) + 60L
        val periods = listOf(sleep(0, 3000), active(3000, 3000 + tooLong), sleep(3000 + tooLong, 9000))
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(3, out.size)
    }

    /**
     * HR is the real gate, not the duration bound. A wearer who is genuinely up keeps HR elevated for the
     * whole interruption, and that must still block the merge even when it is short.
     */
    @Test
    fun `a short interruption with elevated HR is not absorbed`() {
        val periods = listOf(sleep(0, 3000), active(3000, 3900), sleep(3900, 9000))
        val hot = calmHr(0, 3000) + calmHr(3001, 3900, bpm = 110) + calmHr(3901, 9000)
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = hot, baseline = baseline)
        assertEquals(3, out.size)
    }

    /**
     * Two consecutive active runs are a night with structure in it, not one interruption. Only a single
     * intervening run is absorbed, or the bridge would walk across an arbitrarily fragmented evening.
     */
    @Test
    fun `two consecutive active runs are not absorbed`() {
        val periods = listOf(
            sleep(0, 3000), active(3000, 3300), active(3300, 3900), sleep(3900, 9000),
        )
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(4, out.size)
    }

    /** A dense 4.0 night must be byte-identical: the bridge is sparse-only and always has been. */
    @Test
    fun `a dense night is untouched`() {
        val periods = listOf(sleep(0, 3000), active(3000, 3900), sleep(3900, 9000))
        val out = SleepStager.bridgeSparseSleep(periods, sparse = false, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(periods, out)
    }

    /** The pre-existing behaviour — a bare gap between two sleep runs — still merges. */
    @Test
    fun `the original adjacent-pair merge still works`() {
        val periods = listOf(sleep(0, 3000), sleep(3600, 9000))
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(1, out.size)
        assertEquals(9000L, out[0].end)
    }

    /**
     * The trace has to say WHY, and the blocking length is the number a reader needs. The old trace could
     * only report runsBefore == runsAfter, which says the bridge did nothing and not what stopped it.
     */
    @Test
    fun `a blocked pair reports the bound that blocked it, with the active length`() {
        // Repinned past the IN-BAND bound: this HR is calm, so that is the bound in force. Same
        // invariant — a pair blocked on length says so and reports the length — measured against the
        // rule that actually applied rather than the one that used to.
        val tooLong = (SleepStager.sparseBridgeActiveMaxInBandMin * 60L) + 60L
        val periods = listOf(sleep(0, 3000), active(3000, 3000 + tooLong), sleep(3000 + tooLong, 9000))
        val (_, attempts) = SleepStager.bridgeSparseSleepTraced(
            periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline,
        )
        assertEquals(1, attempts.size)
        assertEquals("activeTooLong", attempts[0].reason)
        assertFalse(attempts[0].bridged)
        assertEquals(SleepStager.sparseBridgeActiveMaxInBandMin + 1L, attempts[0].activeMin)
        // And it names WHICH bound, or the same activeMin looks blocked in one log and merged in another.
        assertEquals(SleepStager.sparseBridgeActiveMaxInBandMin.toLong(), attempts[0].activeCapMin)
    }

    /**
     * The tracer and the merge are ONE pass. Swift kept a shadow copy of the loop purely to trace it,
     * which has to be edited in step with the real one — a trace that quietly disagrees with the
     * behaviour it describes is worse than no trace at all.
     */
    @Test
    fun `the traced pass returns exactly what the plain one does`() {
        val periods = listOf(sleep(0, 3000), active(3000, 3900), sleep(3900, 9000))
        val hr = calmHr(0, 9000)
        assertEquals(
            SleepStager.bridgeSparseSleep(periods, sparse = true, hr = hr, baseline = baseline),
            SleepStager.bridgeSparseSleepTraced(periods, sparse = true, hr = hr, baseline = baseline).first,
        )
    }

    /**
     * #1657, the other half: hrSleepBandAcross judged on the MEAN, which a single arousal spike drags out
     * of band — the exact statistic confirmSleepWithHR documents as wrong for this, and uses the median
     * for instead. A sustained elevation must still be rejected, or the gate stops discriminating.
     */
    @Test
    fun `a brief spike no longer puts the whole interval out of band, a sustained one still does`() {
        val spiky = calmHr(0, 3540) + calmHr(3541, 3660, bpm = 190)
        assertTrue(SleepStager.hrSleepBandAcross(0, 3660, spiky, baseline))
        val sustained = calmHr(0, 3660, bpm = 110)
        assertFalse(SleepStager.hrSleepBandAcross(0, 3660, sustained, baseline))
    }

    // ── End to end, through detectSleep ──────────────────────────────────────────────────────────
    //
    // The unit cases above pin the bridge. These pin the thing the reporter actually saw: a night with
    // one interruption in it arriving as ONE session instead of a truncated fragment.

    private val dev = "test"
    /** 2025-06-10 00:00:00 UTC. */
    private val refMidnight = 1_749_513_600L

    /** Still gravity at 1/min — constant orientation, so every delta is 0. */
    private fun still(from: Long, toExclusive: Long) =
        (from until toExclusive step 60).map {
            com.noop.data.GravitySample(deviceId = dev, ts = it, x = 0.0, y = 0.0, z = 1.0)
        }

    /**
     * The change this constant exists for. A 45-minute interruption sits between the two bounds: over the
     * 30-minute default, under the 60-minute in-band one. With HR in the sleep band the whole way it is
     * now absorbed, where before the minute bound vetoed before HR was ever consulted.
     *
     * Field shape, not invented: log 260901-1022 had a 42-minute active run with hrInSleepBand=true
     * dropped as activeTooLong, and the 52-minute sleep run it would have joined then died on the
     * 60-minute minimum. One threshold stood between a staged night and No Data.
     */
    @Test
    fun `an active run past the default bound is absorbed when HR stays in the sleep band`() {
        val mid = (SleepStager.sparseBridgeActiveMaxMin * 60L) + (15 * 60L)   // 45 min
        val periods = listOf(sleep(0, 3000), active(3000, 3000 + mid), sleep(3000 + mid, 9000))
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = calmHr(0, 9000), baseline = baseline)
        assertEquals(1, out.size)
        assertEquals("sleep", out[0].stage)
        assertEquals(0L, out[0].start)
        assertEquals(9000L, out[0].end)
    }

    /**
     * ...and the widened bound is not a licence. The same 45 minutes with the wearer plainly up still
     * fails, because in-band is the CONDITION for the wider bound, not a separate escape from it.
     */
    @Test
    fun `the wider bound does not apply when HR is elevated`() {
        val mid = (SleepStager.sparseBridgeActiveMaxMin * 60L) + (15 * 60L)
        val periods = listOf(sleep(0, 3000), active(3000, 3000 + mid), sleep(3000 + mid, 9000))
        val hot = calmHr(0, 3000) + calmHr(3001, 3000 + mid, bpm = 110) + calmHr(3001 + mid, 9000)
        val out = SleepStager.bridgeSparseSleep(periods, sparse = true, hr = hot, baseline = baseline)
        assertEquals(3, out.size)
    }

    /**
     * Case 1 (two adjacent sleep runs, nothing between) has NO active run, so the bound it reports must
     * be 0 on both platforms — not the in-band 60. Swift computed the cap from a captured local rather
     * than a parameter, which made it report 60 here for the identical decision: same behaviour, divergent
     * trace, defeating the byte-for-byte comparison these lines exist to allow.
     */
    @Test
    fun `an adjacent-pair merge reports no active bound`() {
        val (_, attempts) = SleepStager.bridgeSparseSleepTraced(
            listOf(sleep(0, 3000), sleep(3600, 9000)),
            sparse = true, hr = calmHr(0, 9000), baseline = baseline,
        )
        assertEquals(1, attempts.size)
        assertEquals("bridged", attempts[0].reason)
        assertEquals(0L, attempts[0].activeMin)
        assertEquals(0L, attempts[0].activeCapMin)
    }
}
