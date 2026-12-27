package com.noop.analytics

import com.noop.data.SleepSession
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #899: an unstable strap clock re-banks the SAME night under a shifted timebase, so the store
 * accumulates two (or more) OVERLAPPING sleep sessions with different timestamps. The exact
 * (deviceId, startTs) primary-key upsert cannot catch them, day assignment then keys the stale
 * duplicate to the wrong day, and Charge/Rest pin to the old night. [SleepSessionDedup] is the
 * overlap-aware collapse applied before day assignment / scoring: overlapping copies of one night
 * resolve to a single canonical survivor, while genuinely distinct sessions (two real nights, a nap
 * grazing a night) are untouched. Mirrors the Swift SleepSessionDedupTests case-for-case.
 */
class SleepSessionDedupTest {
    private fun session(start: Long, end: Long, edited: Boolean = false, startAdjusted: Long? = null) =
        SleepSession(deviceId = "my-whoop-noop", startTs = start, endTs = end,
            userEdited = edited, startTsAdjusted = startAdjusted)

    /** A UTC midnight well inside a day so hour offsets stay on predictable day keys. */
    private val midnight = 1_750_032_000L // divisible by 86_400

    // ── Failing case (#899): shifted-timebase duplicates of one night ────────────────────────────

    // ── Non-overlap control: two real distinct nights both survive ────────────────────────────────

    // ── Nap-vs-night control: a short graze below both thresholds keeps both ─────────────────────

    // ── Canonical-survivor rules ──────────────────────────────────────────────────────────────────

    // ── Heal witness: the computed bank-recency witness must not reach a provided device's rows ──

    // ── #1284 residual 3: a non-overlapping pre-onset fragment collapses; a real nap does not ────────

    // ── #1284 residual 3 (cont.): the overlap==0 cliff, and the adjacent-nap guard ───────────────

    // ── #1284 residual 3: survivor selection (mode-2 partial drain · mode-1 identical re-anchors) ──

    // ── #1284 residual 3: generation-side onset keying (keyedStart · planBank) ────────────────────

    @Test
    fun keyedStart_collapsesOnsetJitterToOneBucket() {
        val a = SleepSessionDedup.keyedStart(midnight + 55L)
        val b = SleepSessionDedup.keyedStart(midnight + 76L) // +21 s
        assertEquals(a, b)
        assertEquals(0L, a % SleepSessionDedup.ONSET_KEY_GRID_SECONDS)
    }

    @Test
    fun planBank_supersedesAShorterStoredCopy() {
        val candidate = session(midnight, midnight + 494 * 60L)
        val stored = session(midnight + 60L, midnight + 60L + 234 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(stored))
        assertTrue(plan.bank)
        assertEquals(listOf(stored.startTs), plan.supersededStarts)
    }

    @Test
    fun planBank_suppressesAPartialAgainstAFullerStoredNight() {
        val stored = session(midnight, midnight + 494 * 60L)
        val candidate = session(midnight + 60L, midnight + 60L + 234 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(stored))
        assertTrue(!plan.bank)
        assertTrue(plan.supersededStarts.isEmpty())
    }

    @Test
    fun planBank_laterWakingReAnchorSupersedesTheEarlier() {
        val stored = session(midnight, midnight + 368 * 60L)
        val candidate = session(midnight + 15 * 60L, midnight + 15 * 60L + 368 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(stored))
        assertTrue(plan.bank)
        assertEquals(listOf(stored.startTs), plan.supersededStarts)
    }

    @Test
    fun planBank_freshNightWithNoStoredMatchBanksClean() {
        val candidate = session(midnight, midnight + 400 * 60L)
        val lastNight = session(midnight - 24 * 3600L, midnight - 16 * 3600L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(lastNight))
        assertTrue(plan.bank)
        assertTrue(plan.supersededStarts.isEmpty())
    }

    @Test
    fun planBank_identicalReserveIsANoOp() {
        val stored = session(midnight, midnight + 400 * 60L)
        val candidate = session(midnight, midnight + 400 * 60L)
        assertTrue(!SleepSessionDedup.planBank(candidate, listOf(stored)).bank)
    }

    @Test
    fun keyedStart_roundsHalfUpAndClampsGrid() {
        assertEquals(1020L, SleepSessionDedup.keyedStart(1000L, 60L))
        assertEquals(1020L, SleepSessionDedup.keyedStart(990L, 60L))   // +30 rounds up
        assertEquals(960L, SleepSessionDedup.keyedStart(989L, 60L))    // just under → down
        assertEquals(1234L, SleepSessionDedup.keyedStart(1234L, 0L))   // grid clamp >=1 = identity
    }

    // Item 22, 2026-09-12: a real captured negative-duration nap. Two written codes span
    // 14:24:17->14:26:17 (mapped), but the closest-matched 0x49 window's onset landed at ~14:41:xx —
    // ~16 min AFTER mapped.endTs — because codesWithTimes's own clip-would-empty fallback had
    // silently returned the unclipped burst. The unguarded keyedStart call rounded that onset to
    // exactly 14:42:00 and wrote it as startTs, 943 s after endTs. safeKeyedStart must refuse the
    // rekey here and return null (keep mapped.startTs unchanged).
    @Test
    fun safeKeyedStart_refusesTheItem22NegativeDurationRegression() {
        val mappedStart = 1_789_215_857L   // 14:24:17 local — matches the captured stagesJSON
        val mappedEnd = 1_789_215_977L     // 14:26:17 local
        val mismatchedOnset = 1_789_216_910L   // ~14:41:50 — the mis-paired window's onset, after endTs
        assertEquals(null, SleepSessionDedup.safeKeyedStart(mismatchedOnset, mappedStart, mappedEnd))
    }

    // The ordinary, intended case: the assembler's clip genuinely bound, so the onset sits at or just
    // before the first surviving code — safeKeyedStart should key startTs to the rounded onset.
    @Test
    fun safeKeyedStart_appliesTheRekeyWhenTheClipGenuinelyBound() {
        val onset = 1_789_215_800L   // precedes mapped.startTs, as a bound clip guarantees
        val mappedStart = 1_789_215_857L
        val mappedEnd = 1_789_215_977L
        val keyed = SleepSessionDedup.safeKeyedStart(onset, mappedStart, mappedEnd)
        assertEquals(SleepSessionDedup.keyedStart(onset), keyed)
        assertTrue(keyed!! < mappedEnd)
    }

    // A second, smaller-magnitude failure mode safeKeyedStart also has to catch: the onset passes the
    // first guard (onset <= mappedStartTs, so the clip genuinely bound), but 30 s grid-rounding pushes
    // it to or past endTs on a very short (20 s) session — refuse rather than mint a
    // zero/negative-duration session.
    @Test
    fun safeKeyedStart_refusesWhenRoundingWouldReachOrPassEndTs() {
        val mappedStart = 1_000_000L
        val mappedEnd = 1_000_020L   // 20 s session
        val onset = 999_995L   // <= mappedStart (clip bound), but keyedStart(999_995, 60) = 1_000_020 == endTs
        assertEquals(mappedEnd, SleepSessionDedup.keyedStart(onset))
        assertEquals(null, SleepSessionDedup.safeKeyedStart(onset, mappedStart, mappedEnd))
    }

    @Test
    fun planBank_sameBucketFullerStoredRow_suppressesAPartialReserve() {
        // F1 regression: a partial re-drain at the SAME keyed PK as a fuller banked night must be suppressed.
        val fuller = session(midnight, midnight + 494 * 60L)
        val partial = session(midnight, midnight + 234 * 60L)
        assertTrue(!SleepSessionDedup.planBank(partial, listOf(fuller)).bank)
    }

    @Test
    fun planBank_sameBucketFullerCandidate_banksWithoutSelfDeleting() {
        val stored = session(midnight, midnight + 234 * 60L)
        val candidate = session(midnight, midnight + 494 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(stored))
        assertTrue(plan.bank)
        assertTrue(plan.supersededStarts.isEmpty())
    }

    @Test
    fun planBank_supersedesOtherKeyRowsButNotItsOwn() {
        val candidate = session(midnight, midnight + 494 * 60L)
        val sameKeyPartial = session(midnight, midnight + 200 * 60L)
        val otherKeyFrag = session(midnight - 120L, midnight - 120L + 180 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(sameKeyPartial, otherKeyFrag))
        assertTrue(plan.bank)
        assertEquals(listOf(otherKeyFrag.startTs), plan.supersededStarts)
    }

    @Test
    fun planBank_neverClobbersAUserEditedNight() {
        // Data safety: a hand-corrected night outranks any fresh ring persist (even a fuller one), so the
        // candidate is suppressed and the edited row is never replaced OR deleted.
        val edited = session(midnight, midnight + 400 * 60L, edited = true)
        val candidate = session(midnight + 30L, midnight + 30L + 420 * 60L)
        val plan = SleepSessionDedup.planBank(candidate, listOf(edited))
        assertTrue(!plan.bank)
        assertTrue(plan.supersededStarts.isEmpty())
    }
}
