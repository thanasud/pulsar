package com.noop.analytics

import com.noop.data.GravitySample
import com.noop.data.HrSample
import com.noop.data.RespSample
import com.noop.data.RrInterval
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt

/*
 * SleepStager.kt — sleep/wake detection + APPROXIMATE 4-class staging.
 *
 * Faithful Kotlin port of StrandAnalytics/SleepStager.swift (verified on macOS),
 * itself ported from server/ingest/app/analysis/sleep.py and sleep_features.py.
 *
 * HONEST HEDGING: these stages are APPROXIMATIONS, not PSG-validated, not medical
 * advice. No four-class ceiling is quoted here, and the reason is a correction (#2835): this line used to
 * cite "~65–73% epoch agreement (Walch 2019)" for one, but Walch et al. (2019) report a THREE-class task
 * (wake/NREM/REM, about 72%) and a separate two-class sleep/wake result near 90%, attempting no
 * light/deep separation at all. The four classes staged below are a harder problem than the three that
 * number came from, so it is an upper bound from an easier task rather than a ceiling for this one.
 * Light/deep separation is the weakest link — deep-minute estimates are the least
 * reliable output.
 *
 * Pipeline (30 s epochs):
 *   Stage 0  gravity-stillness sleep/wake spine → in-bed sessions. Cole–Kripke
 *            (te Lindert 30 s) computed as a citable cross-check; HR confirms runs.
 *   Stage 1  per-epoch cardiorespiratory features over a rolling 5-min window
 *            (mean HR, DoG-HR variability, RMSSD/SDNN from RR, resp rate + RRV).
 *   Stage 2  transparent percentile-band classifier → {wake, light, deep, rem}.
 *   Stage 3  median smoothing + physiology re-imposition (no early REM, deep in
 *            the first third of the night).
 *
 * NOTE: frequency-domain HRV features (HF, LF/HF) are omitted (no neurokit2/scipy
 * on-device); the parasympathetic-tone signal is RMSSD only. Respiration rate +
 * RRV are derived from the raw 1 Hz resp channel with a simple peak detector. The
 * classifier seam, percentile bands, smoothing, and physiology rules are
 * reproduced exactly.
 *
 * Types:
 *   - The detected-sleep type is [DetectedSleep] (AnalyticsModels.kt), NOT a Room
 *     entity. Stage segments are [StageSegment] (AnalyticsModels.kt, fields var).
 *   - [HypnogramMetrics] (AnalyticsModels.kt) is returned by [hypnogramMetrics].
 *
 * All `ts` / `start` / `end` are wall-clock unix SECONDS (Long); the Swift source
 * uses Int seconds. Math is done in Double throughout, matching the Swift port.
 */
object SleepStager {
    // ── #1943: RHR bin-gate thresholds (shared by sessionRestingHR and rhrBinGateLogLine) ──────
    // One constant per threshold, read by both the gate and its conformance check, so a drift
    // between the two is structurally impossible rather than merely documented.

    // ── Stage 0 constants (sleep.py) ─────────────────────────────────────────

    // ── Daytime false-sleep guard (#90) ──────────────────────────────────────
    //
    // A long, still, sedentary daytime stretch (reading, a desk, a sofa) is gravity-
    // indistinguishable from a real nap, so the gravity spine alone misclassifies it as
    // sleep. The fix is NOT to drop daytime sleep — real naps are legitimate sessions —
    // but to hold a window whose CENTER falls in the local daytime band to a stricter bar:
    // it must be long enough to be a real nap AND show a genuine cardiac dip (a sedentary
    // stretch keeps a near-baseline HR). Overnight windows are UNCHANGED. Mirrors Swift.

    // ── H7 morning-stillness nap suppression (#531) ───────────────────────────
    //
    // After a real overnight wake the wrist is often still (sitting with coffee, back in bed scrolling, a
    // sofa) for a stretch that the gravity spine reads as a fresh "nap" — #531's 9 am phantom nap right after
    // the night ended. It is NOT a night-tail continuation (handled by nightContinuationGapMin and exempted),
    // and it can clear the ordinary daytime guard (long + the post-wake HR is still low), so it slipped
    // through. H7 holds a daytime block that BEGINS within morningStillnessWindowMin of the just-detected
    // overnight wake to a STRONGER bar: it must show a genuine SUSTAINED re-onset — a real second sleep dips
    // clearly below the day median, not merely near it. Mirrors Swift.

    /** A run is HR-confirmed only if mean HR ≤ baseline × this. */
    const val hrSleepBaselineMult: Double = 1.05

    // ── Motion-corroborated wake (elevated-but-flat-HR nights, #462) ───────────
    //
    // Both stagers call "wake" primarily off HR / HR-variability, and the HR-led session confirmation
    // ([confirmSleepWithHR]) rejects a still run whose median HR sits above the sleep band. On a night with
    // pharmacologically- or metabolically-elevated resting HR that keeps HR up WITHOUT the wearer getting up
    // (a supplement protocol, a fever, a hot room, alcohol), that HR-led logic misreads hot-but-motionless
    // sleep as wake. The corroboration rule is: elevated-HR ALONE is insufficient — a run/epoch at the night's
    // quiescent MOTION floor with UNCHANGED posture cannot be called wake on cardiac evidence alone. The
    // per-epoch half lives in the stagers ([SleepStagerV2.motionQuiescent]); this is the session-detection half.

    /** Floor (bpm) under [adaptiveOvernightHRBaseline] so a genuinely wakeful era cannot collapse the sleep
     *  band and score wakefulness asleep. Mirrors Swift `adaptiveBaselineFloor`. */
    const val adaptiveBaselineFloor: Double = 40.0

    /** Consecutive sleep epochs required to declare onset. */
    const val onsetPersistEpochs: Int = 3

    // ── Off-wrist backstop (#500) ─────────────────────────────────────────────
    //
    // A wrist-OFF stretch reads as perfectly still gravity with no contrary motion, so the
    // gravity spine classifies it as sleep — and because the off-wrist epochs carry zero/missing
    // HR the daytime guard treats them as "missing data" and lets them through (a daytime desk-off
    // strap logged a phantom sleep). The backstop measures OFF-WRIST COVERAGE: while worn the strap
    // emits ~1 Hz HR, so a long CONTIGUOUS gap in the HR samples spanning part of a candidate sleep
    // run is a strong off-wrist proxy that works even when explicit WRIST_OFF events are absent;
    // explicit WRIST_OFF→WRIST_ON intervals (when the store surfaces them) sharpen it. A run is dropped
    // only when that coverage reaches maxOffWristSleepFraction of its duration (the FRACTIONAL rule from
    // j0b-dev's #504), so a real night that over-extends into a SHORT off-wrist tail survives. Independent
    // of the daytime band — off-wrist is off-wrist day OR night, and a night-tail continuation does NOT
    // exempt it. Mirrors Swift.

    // ── Sparse-gravity robustness (#308) ──────────────────────────────────────
    //
    // On an un-unlocked WHOOP 5.0 the strap backfills mostly v18/v26 records where gravity is
    // sparse/clumped (~25% coverage), so the gravity-only Stage-0 spine fragments the night at
    // every >maxGapMin gravity gap and detectSleep drops every <minSleepMin fragment — collapsing
    // a ~6 h night to ~1 h. The fix derives the in-bed spine from a sustained low-HR stretch and
    // uses gravity stillness only to REFINE it, but is GATED ENTIRELY behind a "gravity is sparse"
    // condition so dense WHOOP-4.0 nights stay BYTE-IDENTICAL (a 4.0 regression is unacceptable).
    // Mirrors Swift.

    /**
     * When sparse, HR drives the in-bed spine: an HR sample is "sleep-band" when its bpm ≤
     * baseline × this. Reuses the overnight HR-confirmation multiplier so the band is the same one
     * detectSleep already trusts to confirm a run.
     */
    const val hrSleepBandMult: Double = hrSleepBaselineMult

    /**
     * When sparse, two adjacent sleep runs separated ONLY by a gravity gap up to this many minutes
     * are merged if the intervening HR stays in the sleep band — so a real night is not shredded
     * into sub-minSleepMin fragments by gravity dropouts. Sized at the daytime-nap floor (a real
     * continuous night never has a true >90 min wake bridge mid-sleep).
     */
    const val sparseBridgeGapMin: Int = 90

    /**
     * A single intervening ACTIVE run up to this long may be absorbed when bridging two sleep runs
     * (#1657).
     *
     * This started as [maxGapMin] (20), on the reasoning that the file already had a threshold for
     * "a discontinuity this long is decisive". An end-to-end test through [detectSleep] showed that was
     * too tight to reach the case the issue is about: a FIFTEEN-minute interruption produced a
     * TWENTY-ONE-minute active run, because [classifyStill] smears the still/moving boundary by roughly
     * its rolling window and [buildRuns] closes runs at sample edges. The detected run is systematically
     * longer than the interruption it represents, so a bound set from the interruption's true length
     * rejects it.
     *
     * 30 is a judgement, and stated as one rather than dressed up as derived: a realistic trip out of
     * bed of up to about a quarter of an hour, plus the ~6 minutes of smear that measurement showed,
     * with a little headroom. It is deliberately well under [minSleepMin] — an interruption long enough
     * to be a session in its own right is a genuine awakening and should split the night.
     *
     * The bound is the cheap half of the guard. The real one is the HR band across the whole span: a
     * wearer who is actually up keeps HR elevated for the duration and fails it, while a brief stir does
     * not. [mergeMin] (15) already absorbs shorter active runs upstream in [mergePeriods].
     */
    const val sparseBridgeActiveMaxMin: Int = 30

    /**
     * The same bound when HR across the whole span stays in the sleep band.
     *
     * [sparseBridgeActiveMaxMin]'s own doc calls the minute bound "the cheap half of the guard" and the HR
     * band "the real one" — but the check order meant the cheap half vetoed first, so the real one never
     * got to speak for a run over 30 minutes. A 42-minute active run with sleep-band HR was rejected
     * identically to one with a wearer plainly up and about.
     *
     * That is the wrong way round on a strap whose "active" verdict comes from MOTION, which is the sparse
     * and unreliable signal on the hardware this fires for (field log 260901-1022: 20,647 gravity samples
     * across a 54-hour window, against 109,868 HR). HR is the better witness there, and it is already
     * computed. 60 rather than something larger because it is [minSleepMin]: an interruption long enough
     * to be a session in its own right is a genuine awakening whatever HR says, and must still split.
     *
     * Applied as a MAXIMUM against [sparseBridgeActiveMaxMin], never a replacement, so the in-band path
     * can only ever be more permissive — an out-of-band span keeps the 30-minute bound exactly.
     */
    const val sparseBridgeActiveMaxInBandMin: Int = 60

    // ── Stage 1–3 constants (sleep_features.py) ──────────────────────────────

    const val epochS: Double = 30.0
    const val featureWindowS: Double = 5 * 60.0
    const val ckCountDivisor: Double = 100.0
    const val ckCountClip: Double = 300.0
    const val moveDeltaThresholdG: Double = 0.01
    const val hrDogSigma1S: Double = 120.0
    const val hrDogSigma2S: Double = 600.0

    const val stageHRLowPct: Double = 25.0
    const val stageHRHighPct: Double = 70.0
    const val stageHRVHighPct: Double = 70.0
    const val stageHRVarHighPct: Double = 65.0
    const val stageRRVHighPct: Double = 65.0
    const val stageRRVLowPct: Double = 50.0
    const val stageWakeMoveFrac: Double = 0.15
    const val stageStillMoveFrac: Double = 0.10

    /**
     * Fraction of sleep-period epochs that must carry a MISSING per-epoch RMSSD (sparse R-R) for the
     * session's cardiac signal to count as PPG-DERIVED / sparse-cardiac. On a WHOOP 5/MG the PPG-derived
     * HR feeds a noisier per-epoch HR-variance, which inflates `hrVar` on otherwise still, low-HR sleep
     * epochs and was tripping the Stage-2 WAKE rule (which keys on the `hrvarHigh` percentile), so a
     * whole night over-reported WAKE. We already trust `!rmssd.isFinite()` as a PPG/sparse tell for the
     * pro-deep RMSSD handling (#127/#129); at this share across the night it also down-weights the
     * HR-variance half of the WAKE rule. ~50% keeps a real worn 4.0 night (dense R-R) on the strict
     * path and only relaxes nights whose cardiac signal is genuinely sparse/derived. (#705)
     */
    const val cardiacSparseEpochFrac: Double = 0.5

    const val smoothEpochs: Int = 5
    const val noREMAfterOnsetMin: Double = 15.0
    const val deepFirstFraction: Double = 1.0 / 3.0

    /** te Lindert 30 s Cole–Kripke weights [A₋₄..A₊₂]. SI = 0.001·Σ wᵢ·Aᵢ; sleep iff SI<1. */
    val ckWeights: List<Double> = listOf(106.0, 54.0, 58.0, 76.0, 230.0, 74.0, 67.0)
    const val ckScale: Double = 0.001
    const val ckBack: Int = 4
    const val ckFwd: Int = 2

    // ── Gravity deltas ───────────────────────────────────────────────────────

    /**
     * Per-record movement proxy = L2 magnitude of the gravity change vs the
     * previous record. First record → 0. (No dropout sentinel needed: GravitySample
     * always carries finite x/y/z.)
     */
    internal fun gravityDeltas(grav: List<GravitySample>): List<Double> {
        val deltas = ArrayList<Double>(grav.size)
        var prev: GravitySample? = null
        for ((i, r) in grav.withIndex()) {
            if (i == 0) {
                deltas.add(0.0)
            } else {
                val p = prev
                if (p != null) {
                    val dx = p.x - r.x
                    val dy = p.y - r.y
                    val dz = p.z - r.z
                    deltas.add(sqrt(dx * dx + dy * dy + dz * dz))
                } else {
                    deltas.add(0.0)
                }
            }
            prev = r
        }
        return deltas
    }

    // ── Sparse-gravity gate (#308) ─────────────────────────────────────────────

    /**
     * True when HR stays in the sleep band (≤ baseline × hrSleepBandMult) across (a, b], used to
     * decide whether a pure gravity gap is a real wake or just a dropout. With no baseline or no HR
     * in the interval, the answer is false (cannot vouch for the gap → treat as a real break).
     */
    internal fun hrSleepBandAcross(a: Long, b: Long, hr: List<HrSample>, baseline: Double?): Boolean {
        if (baseline == null) return false
        val seg = hr.filter { it.ts > a && it.ts <= b }
        if (seg.isEmpty()) return false
        // MEDIAN, not mean (#1657). [confirmSleepWithHR] twelve lines below already documents why the
        // mean is the wrong statistic here — "a real sleep night carries brief arousal / wake HR spikes
        // (observed to ~190 bpm)" that drag it above the band — and uses the median for exactly that
        // reason. This gate answers the same question over a SHORTER window, where a single spike
        // dominates the mean even harder: a two-minute stir inside a fifteen-minute interval can put the
        // mean out of band while the wearer was asleep for thirteen of those minutes. The median rejects
        // a SUSTAINED elevation just as firmly, which is the discrimination this gate exists to make.
        val medianHR = HrvAnalyzer.median(seg.map { it.bpm.toDouble() })
        return medianHR <= baseline * hrSleepBandMult
    }

    /**
     * Percentile of the window's bpm that anchors the HR-only sleep band.
     *
     * NOT [hrBaseline]. That is the window MEDIAN, and it is the right anchor where it is used — as a
     * CONFIRMATION gate on a run gravity stillness already found, where being permissive is deliberate.
     * As a PRIMARY threshold it is disqualified by arithmetic rather than by tuning: a median splits the
     * samples in half by definition, so a band of `median * 1.05` admits strictly more than half of any
     * window whatever the data. Measured on a realistic 24 h (16 h awake 74-96, 8 h night 59-70) it
     * called 14.4 hours sleep against a truth of 8.
     *
     * A tenth percentile sits in the night's trough instead, which is what a sleep band should be
     * anchored to, and cannot admit half the window however the day is shaped.
     */
    const val hrOnlyAnchorPercentile: Double = 0.10

    /**
     * The [hrOnlyAnchorPercentile] of `hr` by bpm, or null when empty. Nearest-rank (no interpolation), so
     * the value is always one the wearer actually recorded and the two platforms cannot disagree on a
     * rounding rule.
     */
    internal fun hrOnlyBaseline(hr: List<HrSample>): Double? = hrPercentile(hr, hrOnlyAnchorPercentile)

    /**
     * The `p` percentile of `hr` by bpm, nearest-rank. Shared with [hrOnlyBaseline] so the spread the
     * trace reports is measured by the SAME rule as the anchor it is meant to be judged against — a
     * diagnostic computed a different way would invite exactly the wrong conclusion.
     */
    internal fun hrPercentile(hr: List<HrSample>, p: Double): Double? =
        percentileOfSorted(hr.map { it.bpm.toDouble() }.sorted(), p)

    /**
     * The `p` percentile of an ALREADY-SORTED bpm list, nearest-rank.
     *
     * Split out because the caller needs three percentiles from the same window, and the obvious
     * spelling sorts once per percentile. On a 5/MG day that is ~160k samples sorted three times, on
     * every scored day, across the 21-day rescore window - a cost this file has been burned by before
     * (#836, #841). One sort, three reads.
     */
    internal fun percentileOfSorted(sorted: List<Double>, p: Double): Double? {
        if (sorted.isEmpty()) return null
        val idx = ((sorted.size - 1) * p).toInt().coerceIn(0, sorted.size - 1)
        return sorted[idx]
    }

    /** A contiguous sleep/active run. `stage` ∈ {"sleep", "active"}. */
    internal data class Period(val stage: String, val start: Long, val end: Long)

    /**
     * Sparse-gravity bridge (#308): merge two SLEEP runs when the intervening HR stays in the sleep
     * band — so a real night fragmented by gravity dropouts is re-stitched into one continuous in-bed
     * span BEFORE the minSleepMin gate drops the pieces. A no-op when [sparse] == false, so the dense
     * 4.0 path is unchanged. Mirrors Swift.
     *
     * What sits between the two runs may be a bare gap (up to [sparseBridgeGapMin]) or ONE active run
     * (additionally up to [sparseBridgeActiveMaxMin]). Over-threshold gaps, longer active runs and two
     * consecutive active runs are all left untouched.
     *
     * The previous wording here — "Active runs … are left untouched; the span between two bridged sleep
     * runs (an "active"/gap run, if present) is absorbed" — read as though an intervening active run was
     * already handled. It was not: only a bare gap was, and that sentence is a large part of why #1657
     * went unnoticed. Kept in the history rather than quietly deleted, because the next person to widen
     * this function will read this comment first.
     */
    internal fun bridgeSparseSleep(
        periods: List<Period>, sparse: Boolean, hr: List<HrSample>, baseline: Double?,
    ): List<Period> = bridgeSparseSleepTraced(periods, sparse, hr, baseline).first

    /**
     * One pair the bridge looked at, for the Sleep & Rest trace. Kept beside the merge itself rather
     * than recomputed by a shadow pass: a second implementation of this loop would have to be edited in
     * step with the first, and a trace that silently disagrees with the behaviour it describes is worse
     * than no trace. Mirrors Swift `SparseBridgeAttempt`.
     */
    internal data class SparseBridgeAttempt(
        /** Gap between the two sleep runs, whole minutes (negative when they overlap). */
        val gapMin: Long,
        /** Minutes of intervening ACTIVE run, or 0 when the pair was only separated by a gap. */
        val activeMin: Long,
        /** The bound this pair was actually judged against — 30, or 60 when HR stayed in the sleep band. */
        val activeCapMin: Long,
        /** Whether the intervening HR stayed in the sleep band. */
        val hrInSleepBand: Boolean,
        /** Whether this pair was merged. */
        val bridged: Boolean,
        /** Stable token: bridged / gapTooLong / hrOutOfBand / overlap / activeTooLong. */
        val reason: String,
    )

    /**
     * The bridge, plus what it considered. See [bridgeSparseSleep] for the merge rule.
     *
     * #1657: an intervening ACTIVE run no longer blocks the merge permanently. The original loop could
     * only join runs already adjacent in its own output, so any active run between two sleep runs was
     * appended first and made the next pair unreachable — and a field trace found the bridge merging
     * NOTHING on 14 of 14 sparse nights for exactly that reason. Since a bathroom trip is definitionally
     * an active run, the rescue built for fragmentation was unavailable in the case that needs it most.
     *
     * A single active run up to [sparseBridgeActiveMaxMin] is now absorbed, with the whole span still
     * subject to [sparseBridgeGapMin] and to the HR band. Two or more consecutive active runs are not:
     * that is a night with real structure in it, not one interruption.
     */
    internal fun bridgeSparseSleepTraced(
        periods: List<Period>, sparse: Boolean, hr: List<HrSample>, baseline: Double?,
    ): Pair<List<Period>, List<SparseBridgeAttempt>> {
        if (!sparse || periods.isEmpty()) return periods to emptyList()
        val bridgeGapS = (sparseBridgeGapMin * 60).toLong()
        val activeMaxS = (sparseBridgeActiveMaxMin * 60).toLong()
        val activeMaxInBandS = (sparseBridgeActiveMaxInBandMin * 60).toLong()
        val out = ArrayList<Period>()
        val attempts = ArrayList<SparseBridgeAttempt>()
        for (p in periods) {
            if (p.stage == "sleep") {
                val last = out.lastOrNull()
                // Case 1: the previous run is sleep — the original adjacent-pair merge.
                if (last != null && last.stage == "sleep") {
                    if (considerBridge(out, attempts, last, p, activeS = 0L, bridgeGapS, hr, baseline)) continue
                }
                // Case 2: exactly one active run sits between two sleep runs. Absorbed when short
                // enough, which is the #1657 case the original loop could never reach.
                val prev = if (out.size >= 2) out[out.size - 2] else null
                if (last != null && last.stage == "active" && prev != null && prev.stage == "sleep") {
                    val activeS = last.end - last.start
                    if (considerBridge(out, attempts, prev, p, activeS, bridgeGapS, hr, baseline,
                                       dropTrailing = true, activeMaxS = activeMaxS,
                                       activeMaxInBandS = activeMaxInBandS)) continue
                }
            }
            out.add(p)
        }
        return out to attempts
    }

    /**
     * Judge one candidate pair, record it, and merge when it passes. Returns true when [p] was absorbed.
     *
     * [dropTrailing] removes the intervening active run from [out] before merging — the whole point of
     * case 2. The order of the checks fixes which reason a failing pair reports, and it is deliberate:
     * overlap and gap are properties of the pair, activeTooLong is a property of what sits between them,
     * and hrOutOfBand is last because it is the only one that needed the HR series to decide.
     */
    private fun considerBridge(
        out: ArrayList<Period>, attempts: ArrayList<SparseBridgeAttempt>,
        left: Period, right: Period, activeS: Long, bridgeGapS: Long,
        hr: List<HrSample>, baseline: Double?,
        dropTrailing: Boolean = false, activeMaxS: Long = 0L, activeMaxInBandS: Long = 0L,
    ): Boolean {
        val gap = right.start - left.end
        val inBand = hrSleepBandAcross(left.end, right.start, hr, baseline)
        // The HR band is the real guard, so let it widen the minute bound rather than be vetoed by it.
        // maxOf, not a swap: in-band can only ever be MORE permissive, and case 1 (activeMaxS = 0, no
        // intervening run) is untouched because activeS is 0 there too.
        val activeCapS = if (inBand) maxOf(activeMaxS, activeMaxInBandS) else activeMaxS
        val reason = when {
            gap < 0 -> "overlap"
            gap > bridgeGapS -> "gapTooLong"
            activeS > activeCapS -> "activeTooLong"
            !inBand -> "hrOutOfBand"
            else -> "bridged"
        }
        val bridged = reason == "bridged"
        attempts.add(SparseBridgeAttempt(gapMin = gap / 60, activeMin = activeS / 60,
                                         activeCapMin = activeCapS / 60,
                                         hrInSleepBand = inBand, bridged = bridged, reason = reason))
        if (!bridged) return false
        if (dropTrailing) out.removeAt(out.size - 1)
        out[out.size - 1] = Period(stage = "sleep", start = left.start, end = right.end)
        return true
    }

    // ── HR refinement ────────────────────────────────────────────────────────

    private inline fun <T> rowsBetween(rows: List<T>, start: Long, end: Long, ts: (T) -> Long): List<T> =
        rows.filter { ts(it) in start..end }

    /**
     * Personalised overnight HR baseline (directive b): the median of recent nights' overnight median HRs, so
     * the sleep band self-calibrates to the wearer's current era (a supplement protocol, a fitness change)
     * instead of a fixed day-median that a sustained shift silently drifts against. Returns null with no history
     * (the caller keeps the day-median). A FLOOR keeps the band from collapsing so a genuinely wakeful era is
     * not scored asleep: the returned value is never below [adaptiveBaselineFloor] bpm. Pure + deterministic.
     * Mirrors Swift `adaptiveOvernightHRBaseline`.
     */
    fun adaptiveOvernightHRBaseline(recentOvernightMedians: List<Double>): Double? {
        val vals = recentOvernightMedians.filter { it.isFinite() && it > 0 }
        if (vals.isEmpty()) return null
        return maxOf(adaptiveBaselineFloor, HrvAnalyzer.median(vals))
    }

    // ── Band sleep_state WAKE-veto (recover strap-disputed false wakes) ───────
    //
    // NOOP's cardiorespiratory stager is known to OVER-CALL wake: an EEG-free stager reads a still, low-HR
    // but not-quite-asleep epoch as wake far more often than the wearer was actually awake. WHOOP's OWN
    // per-second sleep-state band (the persisted v18 @81 high-nibble `(sb>>4)&3`: 0 wake/1 still/2 asleep/
    // 3 up — banked as `sleepStateJSON`, gridded by [sessionEpochSleepState]) is an INDEPENDENT scored
    // signal, not a re-derivation of ours. On real banded nights the strap scores "asleep"
    // ([bandStateAsleep]) across ~two-thirds of the epochs NOOP calls wake, while the reverse disagreement
    // (NOOP asleep, strap wake) is an order of magnitude smaller. So letting the strap's OWN "asleep"
    // verdict VETO an INTERIOR wake call recovers most of the spurious wake with near-zero downside.
    // Unlike the H8 consume confirm (which only ever KEEPS a whole borderline re-onset session), this
    // operates per EPOCH on the final hypnogram and only ever turns wake INTO sleep.

    // ── detectSleep (public) ──────────────────────────────────────────────────

    // ── Stage 1–3: staging over a 30 s epoch grid ────────────────────────────

    /** First persistent-sleep epoch (onset) and last sleep epoch (final wake). */
    internal fun onsetAndFinalWake(ckFlags: List<Boolean>): Pair<Int, Int> {
        val n = ckFlags.size
        if (n == 0) return Pair(0, 0)
        var onset: Int? = null
        var run = 0
        for ((i, s) in ckFlags.withIndex()) {
            run = if (s) run + 1 else 0
            if (run >= onsetPersistEpochs) {
                onset = i - onsetPersistEpochs + 1
                break
            }
        }
        var final: Int? = null
        for (i in n - 1 downTo 0) {
            if (ckFlags[i]) {
                final = i
                break
            }
        }
        val o = onset ?: 0
        var f = final ?: (n - 1)
        if (f < o) f = n - 1
        return Pair(o, f)
    }

    // ── Per-epoch motion (H8 — persisted beside stagesJSON) ───────────────────

    // ── Epoch grid ────────────────────────────────────────────────────────────

    internal class EpochGrid(
        val start: Double,
        val end: Double,
        val edges: List<Double>,
        /** per-epoch summed |Δgravity| (raw, pre-rescale). */
        val counts: List<Double>,
        /** scale-robust per-epoch moving-sample fraction. */
        val moveFrac: List<Double>,
        /** per-epoch mean HR (bpm) or NaN. */
        val hr: List<Double>,
        /** per-epoch RR intervals (ms). */
        val rr: List<List<Double>>,
        /** per-epoch raw respiration samples. */
        val resp: List<List<Double>>,
    ) {
        val nEpochs: Int get() = counts.size
        fun epochMid(i: Int): Double = edges[i] + epochS / 2.0
    }

    internal fun buildEpochGrid(
        start: Double, end: Double,
        gravTimes: List<Long>, gravDeltas: List<Double>,
        hr: List<HrSample>, rr: List<RrInterval>, resp: List<RespSample>,
    ): EpochGrid {
        if (end <= start) {
            return EpochGrid(
                start = start, end = end, edges = listOf(start), counts = emptyList(),
                moveFrac = emptyList(), hr = emptyList(), rr = emptyList(), resp = emptyList(),
            )
        }
        val nEpochs = maxOf(1, ceil((end - start) / epochS).toInt())
        val edges = DoubleArray(nEpochs + 1) { start + it.toDouble() * epochS }
        edges[nEpochs] = maxOf(edges[nEpochs], end)

        val counts = DoubleArray(nEpochs)
        val moveN = IntArray(nEpochs)
        val gravN = IntArray(nEpochs)
        val hrSum = DoubleArray(nEpochs)
        val hrCnt = IntArray(nEpochs)
        val rrBuckets = Array(nEpochs) { ArrayList<Double>() }
        val respBuckets = Array(nEpochs) { ArrayList<Double>() }

        fun idx(ts: Double): Int? {
            if (ts < start || ts >= end) {
                if (ts == end) return nEpochs - 1
                return null
            }
            val i = ((ts - start) / epochS).toInt()
            return minOf(i, nEpochs - 1)
        }

        for (k in gravTimes.indices) {
            val i = idx(gravTimes[k].toDouble()) ?: continue
            counts[i] += gravDeltas[k]
            gravN[i] += 1
            if (gravDeltas[k] >= moveDeltaThresholdG) moveN[i] += 1
        }
        for (r in hr) {
            val i = idx(r.ts.toDouble()) ?: continue
            hrSum[i] += r.bpm.toDouble()
            hrCnt[i] += 1
        }
        for (r in rr) {
            val i = idx(r.ts.toDouble()) ?: continue
            rrBuckets[i].add(r.rrMs.toDouble())
        }
        for (r in resp) {
            val i = idx(r.ts.toDouble()) ?: continue
            respBuckets[i].add(r.raw.toDouble())
        }

        val hrMean = List(nEpochs) { if (hrCnt[it] > 0) hrSum[it] / hrCnt[it].toDouble() else Double.NaN }
        // No gravity coverage → 1.0 (treat as moving; conservative).
        val moveFrac = List(nEpochs) { if (gravN[it] > 0) moveN[it].toDouble() / gravN[it].toDouble() else 1.0 }

        return EpochGrid(
            start = start, end = end, edges = edges.toList(), counts = counts.toList(),
            moveFrac = moveFrac, hr = hrMean,
            rr = rrBuckets.map { it.toList() }, resp = respBuckets.map { it.toList() },
        )
    }

    // ── Cole–Kripke ────────────────────────────────────────────────────────────

    internal fun rescaleCounts(counts: List<Double>): List<Double> =
        counts.map { minOf(it / ckCountDivisor, ckCountClip) }

    internal fun coleKripke(rescaled: List<Double>): List<Boolean> {
        val n = rescaled.size
        val flags = ArrayList<Boolean>(n)
        for (i in 0 until n) {
            var si = 0.0
            for ((k, w) in ckWeights.withIndex()) {
                val j = i - ckBack + k
                val a = if (j in 0 until n) rescaled[j] else 0.0
                si += w * a
            }
            si *= ckScale
            flags.add(si < 1.0)
        }
        return flags
    }

    // ── Walch difference-of-Gaussians HR variability ─────────────────────────

    internal fun gaussianKernel(sigmaS: Double, dtS: Double = epochS): List<Double> {
        val sigma = maxOf(sigmaS / dtS, 1e-6) // σ in epochs
        val radius = maxOf(1, ceil(3 * sigma).toInt())
        val k = ArrayList<Double>(2 * radius + 1)
        for (x in -radius..radius) {
            k.add(exp(-0.5 * (x.toDouble() / sigma).pow(2)))
        }
        val sum = k.sum()
        return k.map { it / sum }
    }

    /** Same-length convolution with reflect padding (edge-stable). */
    internal fun convolveReflect(x: List<Double>, kernel: List<Double>): List<Double> {
        val r = kernel.size / 2
        // A signal shorter than the kernel radius can't be reflect-padded (the mirror reads x[r]
        // and x[x.size-2-i]) — return it unchanged rather than indexing out of bounds. In practice
        // the only caller is gated by the 60-min session floor, so this is defensive.
        if (r == 0 || x.size <= r) return x
        // Reflect padding: numpy 'reflect' mirrors WITHOUT repeating the edge sample.
        val padded = ArrayList<Double>(x.size + 2 * r)
        for (i in 0 until r) padded.add(x[r - i]) // x[r], x[r-1], ... x[1]
        padded.addAll(x)
        for (i in 0 until r) padded.add(x[x.size - 2 - i]) // x[n-2], x[n-3], ...
        // Valid convolution, then take the first x.count outputs.
        val out = ArrayList<Double>(x.size)
        val m = kernel.size
        // np.convolve(padded, kernel, 'valid') has length padded.count - m + 1.
        for (i in 0..(padded.size - m)) {
            var acc = 0.0
            for (j in 0 until m) acc += padded[i + j] * kernel[m - 1 - j]
            out.add(acc)
            if (out.size == x.size) break
        }
        return out
    }

    /**
     * DoG-filtered HR (σ1=120 s minus σ2=600 s). NaNs linearly interpolated first;
     * all-NaN → zeros.
     */
    internal fun dogHRVariability(hrPerEpoch: List<Double>): List<Double> {
        val n = hrPerEpoch.size
        if (n == 0) return emptyList()
        val maskIdx = (0 until n).filter { !hrPerEpoch[it].isNaN() }
        if (maskIdx.isEmpty()) return List(n) { 0.0 }

        // Linear interpolation over the grid (numpy.interp semantics: clamp at edges).
        val filled = DoubleArray(n)
        val first = maskIdx.first()
        val last = maskIdx.last()
        for (i in 0 until n) {
            if (!hrPerEpoch[i].isNaN()) {
                filled[i] = hrPerEpoch[i]
                continue
            }
            // find surrounding known points
            if (i <= first) {
                filled[i] = hrPerEpoch[first]
                continue
            }
            if (i >= last) {
                filled[i] = hrPerEpoch[last]
                continue
            }
            var lo = first
            var hi = last
            for (m in maskIdx) {
                if (m <= i) lo = m
                if (m >= i) {
                    hi = m
                    break
                }
            }
            if (hi == lo) {
                filled[i] = hrPerEpoch[lo]
            } else {
                val frac = (i - lo).toDouble() / (hi - lo).toDouble()
                filled[i] = hrPerEpoch[lo] + frac * (hrPerEpoch[hi] - hrPerEpoch[lo])
            }
        }

        val k1 = gaussianKernel(sigmaS = hrDogSigma1S)
        val k2 = gaussianKernel(sigmaS = hrDogSigma2S)
        val g1 = convolveReflect(filled.toList(), k1)
        val g2 = convolveReflect(filled.toList(), k2)
        return List(n) { g1[it] - g2[it] }
    }

    // ── Respiration rate + RRV (raw 1 Hz) ────────────────────────────────────

    /**
     * Estimate respiratory rate (breaths/min) and RRV (s) from a raw resp window.
     * Detrend → peak-pick (≥2 s apart) → breath intervals (1.5–12 s) → rate =
     * 60/median interval, RRV = std of intervals. (NaN, NaN) when too few samples.
     *
     * Faithful port of sleep_features.resp_rate_and_rrv using a simple local-maxima
     * peak finder. Returned as a Pair(rate, rrv).
     */
    internal fun respRateAndRRV(respRaw: List<Double>, dtS: Double = 1.0): Pair<Double, Double> {
        val nan = Double.NaN
        if (respRaw.size < 8) return Pair(nan, nan)
        val mean = respRaw.sum() / respRaw.size.toDouble()
        val x = respRaw.map { it - mean }
        if (x.all { abs(it) < 1e-12 }) return Pair(nan, nan)

        val std = standardDeviation(x)
        if (std <= 0) return Pair(nan, nan)

        val minDistance = maxOf(2, (2.0 / dtS).roundToInt())
        val peaks = findPeaks(x, distance = minDistance, height = 0.0)
        if (peaks.size < 3) return Pair(nan, nan)

        val intervals = ArrayList<Double>()
        for (i in 1 until peaks.size) {
            val iv = (peaks[i] - peaks[i - 1]).toDouble() * dtS
            if (iv in 1.5..12.0) intervals.add(iv)
        }
        if (intervals.size < 2) return Pair(nan, nan)
        val rate = 60.0 / HrvAnalyzer.median(intervals)
        val rrv = standardDeviation(intervals) // population std (numpy default)
        return Pair(rate, rrv)
    }

    // ── Respiration rate from R-R (RSA) — WHOOP5 on-wire path ────────────────

    /**
     * Local-maxima peak finder mirroring scipy.find_peaks(distance, height):
     * a sample is a peak if strictly greater than both neighbours and ≥ height;
     * peaks closer than `distance` are resolved by keeping the taller.
     */
    internal fun findPeaks(x: List<Double>, distance: Int, height: Double): List<Int> {
        val n = x.size
        if (n < 3) return emptyList()
        val candidates = ArrayList<Int>()
        var i = 1
        while (i < n - 1) {
            if (x[i] > x[i - 1] && x[i] >= height) {
                // handle flat plateaus: find right edge of the plateau
                var j = i
                while (j + 1 < n && x[j + 1] == x[i]) j += 1
                if (j + 1 < n && x[j + 1] < x[i]) {
                    candidates.add((i + j) / 2) // plateau midpoint
                }
                i = j + 1
            } else {
                i += 1
            }
        }
        if (distance <= 1 || candidates.isEmpty()) return candidates
        // Enforce minimum distance: greedily keep tallest, scipy-style.
        val byHeight = candidates.sortedByDescending { x[it] }
        val keep = BooleanArray(candidates.size) { true }
        val indexOf = HashMap<Int, Int>(candidates.size)
        for ((off, c) in candidates.withIndex()) indexOf[c] = off
        for (p in byHeight) {
            val pi = indexOf[p] ?: continue
            if (!keep[pi]) continue
            for ((qi, q) in candidates.withIndex()) {
                if (qi != pi && keep[qi]) {
                    if (abs(q - p) < distance) keep[qi] = false
                }
            }
        }
        return candidates.filterIndexed { off, _ -> keep[off] }.sorted()
    }

    // ── Per-epoch features ──────────────────────────────────────────────────

    internal class EpochFeatures(
        val index: Int,
        val midTs: Double,
        /** rescaled Cole–Kripke activity count. */
        val count: Double,
        val moveFrac: Double,
        val ckSleep: Boolean,
        /** mean HR over the feature window. */
        val hr: Double,
        /** Walch DoG-HR windowed std. */
        val hrVar: Double,
        /** ms. */
        val rmssd: Double,
        /** ms. */
        val sdnn: Double,
        /** breaths/min. */
        val respRate: Double,
        /** respiratory-rate variability (s). */
        val rrv: Double,
        /** normalized time since onset, 0..1. */
        val clock: Double,
    )

    internal fun extractFeatures(
        grid: EpochGrid, ckFlags: List<Boolean>, dogHR: List<Double>,
        onsetIdx: Int, finalWakeIdx: Int,
    ): List<EpochFeatures> {
        val n = grid.nEpochs
        val rescaled = rescaleCounts(grid.counts)
        val halfW = (featureWindowS / epochS / 2).roundToInt()
        val span = maxOf(1, finalWakeIdx - onsetIdx).toDouble()

        val feats = ArrayList<EpochFeatures>(n)
        for (i in 0 until n) {
            val lo = maxOf(0, i - halfW)
            val hi = minOf(n, i + halfW + 1)

            val winHR = (lo until hi).map { grid.hr[it] }.filter { !it.isNaN() }
            val hrMean = if (winHR.isEmpty()) Double.NaN else winHR.sum() / winHR.size.toDouble()

            val winDog = (lo until hi).map { if (dogHR.isEmpty()) 0.0 else dogHR[it] }
            val hrVar = if (winDog.size >= 2) standardDeviation(winDog) else Double.NaN

            // RMSSD/SDNN over the pooled RR window (range-filtered, like the
            // Python per-epoch hrv_from_rr which uses RAW range-filtered RR).
            val winRR = ArrayList<Double>()
            for (j in lo until hi) winRR.addAll(grid.rr[j])
            val filteredRR = HrvAnalyzer.rangeFilter(winRR)
            val rmssd = if (filteredRR.size >= 5) (HrvAnalyzer.rmssdRaw(filteredRR) ?: Double.NaN) else Double.NaN
            val sdnn = if (filteredRR.size >= 5) (HrvAnalyzer.sdnnRaw(filteredRR) ?: Double.NaN) else Double.NaN

            val winResp = ArrayList<Double>()
            for (j in lo until hi) winResp.addAll(grid.resp[j])
            val (respRate, rrv) = respRateAndRRV(winResp)

            val clock = minOf(1.0, maxOf(0.0, (i - onsetIdx).toDouble() / span))

            feats.add(
                EpochFeatures(
                    index = i, midTs = grid.epochMid(i), count = rescaled[i],
                    moveFrac = grid.moveFrac[i],
                    ckSleep = if (i < ckFlags.size) ckFlags[i] else true,
                    hr = hrMean, hrVar = hrVar, rmssd = rmssd, sdnn = sdnn,
                    respRate = respRate, rrv = rrv, clock = clock,
                )
            )
        }
        return feats
    }

    // ── Percentile helper ─────────────────────────────────────────────────────

    /** numpy-style linear-interpolated percentile over finite values; null if none. */
    internal fun percentile(values: List<Double>, pct: Double): Double? {
        val vals = values.filter { it.isFinite() }.sorted()
        if (vals.isEmpty()) return null
        return percentileSorted(vals, pct)
    }

    /**
     * Linear-interpolated percentile of an already-sorted sequence (numpy-style).
     * Inlined from Swift `StrainScorer.percentile` (not yet ported to Kotlin); same
     * algorithm so a later StrainScorer port stays consistent.
     */
    private fun percentileSorted(sortedValues: List<Double>, pct: Double): Double {
        val n = sortedValues.size
        if (n == 0) return 0.0
        if (n == 1) return sortedValues[0]
        val position = (pct / 100.0) * (n - 1).toDouble()
        val lower = position.toInt()
        val upper = minOf(lower + 1, n - 1)
        val frac = position - lower.toDouble()
        return sortedValues[lower] + frac * (sortedValues[upper] - sortedValues[lower])
    }

    // ── Classifier seam (Stage 2) ─────────────────────────────────────────────

    internal fun classifyEpochs(features: List<EpochFeatures>): List<String> {
        val n = features.size
        if (n == 0) return emptyList()

        // Session-relative reference distributions over SLEEP-PERIOD epochs.
        val sleepFeats = if (features.any { it.ckSleep }) features.filter { it.ckSleep } else features
        val hrLo = percentile(sleepFeats.map { it.hr }, stageHRLowPct)
        val hrHi = percentile(sleepFeats.map { it.hr }, stageHRHighPct)
        val rmssdHi = percentile(sleepFeats.map { it.rmssd }, stageHRVHighPct)
        val hrvarHi = percentile(sleepFeats.map { it.hrVar }, stageHRVarHighPct)
        val rrvHi = percentile(sleepFeats.map { it.rrv }, stageRRVHighPct)
        val rrvLo = percentile(sleepFeats.map { it.rrv }, stageRRVLowPct)
        val cardiacSparse = isCardiacSparse(sleepFeats)

        return features.map {
            classifyOne(it, hrLo = hrLo, hrHi = hrHi, rmssdHi = rmssdHi,
                hrvarHi = hrvarHi, rrvHi = rrvHi, rrvLo = rrvLo,
                cardiacSparse = cardiacSparse)
        }
    }

    /**
     * Session-level PPG-derived / sparse-cardiac tell: most sleep-period epochs carry NO finite
     * per-epoch RMSSD (sparse R-R). On those nights the HR is PPG-derived and its windowed variance
     * (`hrVar`) is noisier, so the percentile `hrvarHigh` bar fires on genuinely still, low-HR sleep —
     * which the WAKE rule must NOT treat as cardiac activation. Same `!rmssd.isFinite()` signal already
     * trusted for the pro-deep RMSSD handling (#127/#129), aggregated across the night. (#705)
     */
    internal fun isCardiacSparse(sleepFeats: List<EpochFeatures>): Boolean {
        if (sleepFeats.isEmpty()) return false
        val sparse = sleepFeats.count { !it.rmssd.isFinite() }
        return sparse.toDouble() >= cardiacSparseEpochFrac * sleepFeats.size.toDouble()
    }

    /**
     * What one epoch's respiration says about depth — FIVE states, because "we did not measure it" is not
     * an observation and must not be spendable as one.
     *
     * This used to be two booleans over a NaN RRV, and the `regular` one read
     * `(!f.rrv.isFinite()) || (f.rrv <= rrvLo)`: a MISSING respiration reading was converted into a
     * positive assertion that breathing was regular, which is pro-deep. On a WHOOP 5/MG that is not an
     * edge case, it is the only code path — the v18 layout emits no `resp_rate_raw` at all (pinned by
     * `Whoop5HistoricalDecodeTest`), so `respSample` has zero rows, every epoch's RRV is NaN, and the
     * fabricated "regular" fires on 100% of epochs. Where a night with real respiration data has ~50% of
     * its epochs clear the `regular` bar (it is the MEDIAN — `stageRRVLowPct` = 50), a 5/MG night has
     * 100% clear it, on no measurement whatsoever.
     *
     * The five cases are the exact CROSS-PRODUCT of the two predicates this replaced, so the mapping is
     * total and no case is decided by which bar `of` happens to test first:
     *
     * | pre-fix `rrvIrregular` | pre-fix `rrvRegular`     | case                |
     * |------------------------|--------------------------|---------------------|
     * | false                  | true (via `!isFinite()`) | [UNMEASURED]        |
     * | false                  | true (via the low bar)   | [REGULAR]           |
     * | true                   | false                    | [IRREGULAR]         |
     * | false                  | false                    | [MEASURED_MID_BAND] |
     * | true                   | true                     | [BARS_DEGENERATE]   |
     *
     * [UNMEASURED] and [MEASURED_MID_BAND] are deliberately DISTINCT. Both fail the regular and irregular
     * bars, but they mean opposite things — one is "no reading", the other is a real reading that simply
     * sits between the bars — and the classifier already treats them differently (the REM fallback fires
     * only on a missing reading). Collapsing them would silently change the hypnogram.
     *
     * Mirror of the Swift `SleepStager.RespEvidence`.
     */
    internal enum class RespEvidence {
        /** A finite RRV at or below the session's low bar — breathing measured as regular. */
        REGULAR,

        /** A finite RRV at or above the session's high bar — breathing measured as irregular. */
        IRREGULAR,

        /** A finite RRV between the bars: measured, but neither notably regular nor notably irregular. */
        MEASURED_MID_BAND,

        /**
         * No usable RRV for this epoch. Either the strap has no respiration channel at all (every 5/MG),
         * or this epoch's window had too few / too flat samples to derive one (`respRateAndRRV` returns
         * NaN below 8 samples, on a flat signal, under 3 peaks, or under 2 in-band breath intervals).
         */
        UNMEASURED,

        /**
         * A finite RRV that clears BOTH bars at once — at or above the high bar AND at or below the low
         * bar. The session's two percentile bars have collapsed onto this reading, so it satisfies each
         * of them and the pair carries no information at this value.
         *
         * Reachable, not hypothetical, and for a structural reason: RRV is the population std of breath
         * intervals measured in WHOLE SECONDS (`respRateAndRRV`, `dtS` = 1), so it is quantised onto a
         * small discrete lattice and exact ties between epochs are ordinary. `percentile` interpolates
         * between order statistics, so p50 and p65 coincide whenever the tie run spans them — and when
         * only ONE sleep epoch has a finite RRV (the rest NaN, which that same function returns freely
         * on short, flat or low-peak windows) `percentile` returns that single value for both, so the
         * epoch that SET the bars necessarily sits on both of them.
         *
         * Kept as its own case because a four-state enum cannot represent it: both pre-fix booleans were
         * true here, so whichever bar the factory tested first would silently decide the label.
         * Behaviour is pinned to the pre-fix outcome — waived for depth (`rrvRegular` was true, see
         * [contradictsDepth]) and clearing the REM irregular bar (`rrvIrregular` was true, see
         * [meetsIrregularBar]) — which keeps this change a representation fix.
         *
         * That pre-fix outcome resolves to DEEP only because the deep rule is written before the REM
         * rule in [classifyOne]; statement order is not a reason, and re-deciding it is a live question.
         * It is deliberately NOT re-decided here: doing so is a scoring change on the
         * degenerate-distribution nights, and this repo has no staged nights of that shape to validate
         * it against (CLAUDE.md, "validate against the artifact, not one match"). The point of naming
         * the case is that the decision is now a one-line edit in [contradictsDepth] /
         * [meetsIrregularBar] with a test that fails loudly, instead of an invisible consequence of
         * statement order.
         */
        BARS_DEGENERATE,
        ;

        /**
         * Whether respiration CONTRADICTS depth. The deep rule reads this rather than a "regular" flag,
         * because [UNMEASURED] is not evidence of regular breathing — it is the absence of evidence, and
         * the rule it feeds is "respiration must not rule depth out".
         *
         * [UNMEASURED] is WAIVED here, not because missing respiration is reassuring, but because
         * blocking on it would decode 0 m of deep on every 5/MG night — the exact regression #127/#129
         * fixed for the parallel missing-RMSSD case, whose rule statement already carries the same
         * qualifier ("with high parasympathetic tone WHEN MEASURABLE"). This makes the respiration waiver
         * explicit and equally qualified instead of leaving it implied by a NaN short-circuit.
         *
         * [BARS_DEGENERATE] is waived too, matching the pre-fix `rrvRegular`; see its doc for why that is
         * preserved rather than re-decided.
         *
         * KNOWN LIMITATION, deliberately not changed here: on a 5/MG BOTH waivers can fire at once
         * (sparse R-R leaves RMSSD NaN too), and the deep rule then reduces to stillness + a low HR with
         * no physiological corroboration at all. That is a real weakness, but it is bounded — `hrLow` is
         * a PERCENTILE bar (`stageHRLowPct` = 25), so at most ~25% of sleep epochs can clear it however
         * the respiration term resolves. Narrowing the waiver is a scoring change that needs validation
         * data this repo does not have; `SleepStagerRespEvidenceTest` pins the current behaviour and
         * quantifies the bias so that decision can be made on numbers.
         */
        val contradictsDepth: Boolean
            get() = when (this) {
                REGULAR, UNMEASURED, BARS_DEGENERATE -> false
                IRREGULAR, MEASURED_MID_BAND -> true
            }

        /**
         * Whether this epoch clears the session's IRREGULAR bar — the pre-fix `rrvIrregular` predicate,
         * which the main REM rule reads. [BARS_DEGENERATE] clears it (it IS at or above the high bar)
         * even though [contradictsDepth] also waives it; that pair of answers is precisely the pre-fix
         * state where both booleans were true, and it is preserved deliberately.
         */
        val meetsIrregularBar: Boolean
            get() = when (this) {
                IRREGULAR, BARS_DEGENERATE -> true
                REGULAR, MEASURED_MID_BAND, UNMEASURED -> false
            }

        companion object {
            /**
             * Total mapping of the two pre-fix predicates. Written as an exhaustive branch on the pair
             * rather than an ordered `if` chain, because an ordered chain is exactly how the
             * [BARS_DEGENERATE] case used to be decided by accident.
             */
            fun of(rrv: Double, lowBar: Double?, highBar: Double?): RespEvidence {
                if (!rrv.isFinite()) return UNMEASURED
                val atOrAboveHigh = highBar != null && rrv >= highBar
                val atOrBelowLow = lowBar != null && rrv <= lowBar
                return when {
                    atOrAboveHigh && atOrBelowLow -> BARS_DEGENERATE
                    atOrAboveHigh -> IRREGULAR
                    atOrBelowLow -> REGULAR
                    else -> MEASURED_MID_BAND
                }
            }
        }
    }

    internal fun classifyOne(
        f: EpochFeatures, hrLo: Double?, hrHi: Double?,
        rmssdHi: Double?, hrvarHi: Double?, rrvHi: Double?, rrvLo: Double?,
        cardiacSparse: Boolean = false,
    ): String {
        val hasHR = f.hr.isFinite()
        val hrLow = hasHR && hrLo != null && f.hr <= hrLo
        val hrHigh = hasHR && hrHi != null && f.hr >= hrHi

        // NOTE: HF omitted (no neurokit2). Parasympathetic tone = RMSSD only. A MISSING per-epoch
        // RMSSD (sparse R-R, common on BLE-offloaded nights and especially 5/MG) is treated as
        // pro-deep rather than deep-blocking — mirroring how a missing respiration value is handled
        // below — so those nights stop decoding 0 m of deep sleep despite a real depth signature
        // (still + low HR + regular breathing). An epoch WITH a finite RMSSD must still clear the
        // high-tone bar. (#127, #129)
        val parasympOK = (!f.rmssd.isFinite()) || (rmssdHi != null && f.rmssd >= rmssdHi)

        val hrvarHigh = f.hrVar.isFinite() && hrvarHi != null && f.hrVar >= hrvarHi
        val cardiacActivated = hrHigh || hrvarHigh

        // WAKE-specific cardiac vetting. On a PPG-derived / sparse-cardiac night the per-epoch HR-variance
        // is noisy, so `hrvarHigh` fires on still, low-HR sleep and used to flip those epochs to WAKE. When
        // the session is sparse we DOWN-WEIGHT hrVar for the wake promotion and require a real elevated HR
        // (`hrHigh`) — the down-weighting mirrors how sparse R-R is trusted for the pro-deep RMSSD handling.
        // Dense 4.0 nights keep the full `hrHigh || hrvarHigh` signal, so their behaviour is unchanged. (#705)
        val cardiacActivatedForWake = if (cardiacSparse) hrHigh else cardiacActivated

        val resp = RespEvidence.of(f.rrv, lowBar = rrvLo, highBar = rrvHi)

        val still = f.moveFrac <= stageStillMoveFrac
        val moving = f.moveFrac >= stageWakeMoveFrac

        // WAKE: sustained motion + activated cardiac (or no HR to vet motion). On a sparse/PPG night the
        // cardiac half is vetted by HR only (see `cardiacActivatedForWake`), so noisy hrVar no longer
        // over-promotes still sleep to wake. (#705)
        if (moving && (cardiacActivatedForWake || !hasHR)) return "wake"
        // DEEP: still + low HR + respiration that does not RULE OUT depth, with high parasympathetic tone
        // when measurable. [RespEvidence.contradictsDepth] is where an unmeasured respiration is waived —
        // see its doc for why the waiver stays and what it costs.
        if (still && parasympOK && hrLow && !resp.contradictsDepth) return "deep"
        // REM: still body + activated cardiac + respiration clearing the irregular bar.
        if (still && cardiacActivated && resp.meetsIrregularBar) return "rem"
        // REM fallback when respiration was never MEASURED (not merely mid-band): require BOTH cardiac
        // signals. A mid-band reading is real evidence and does not earn the fallback.
        if (still && hrHigh && hrvarHigh && resp == RespEvidence.UNMEASURED) return "rem"
        return "light"
    }

    // ── Post-processing (Stage 3) ─────────────────────────────────────────────

    internal fun smoothLabels(labels: List<String>, window: Int = smoothEpochs): List<String> {
        val n = labels.size
        if (n == 0 || window <= 1) return labels
        var w = window
        if (w % 2 == 0) w += 1
        val half = w / 2
        val out = ArrayList<String>(n)
        for (i in 0 until n) {
            val lo = maxOf(0, i - half)
            val hi = minOf(n, i + half + 1)
            val counts = HashMap<String, Int>()
            val order = ArrayList<String>()
            for (idx in lo until hi) {
                val s = labels[idx]
                if (counts[s] == null) order.add(s)
                counts[s] = (counts[s] ?: 0) + 1
            }
            val best = counts.values.maxOrNull()
            if (best == null) { out.add(labels[i]); continue }
            val winners = order.filter { counts[it] == best } // insertion order preserved
            out.add(if (winners.contains(labels[i])) labels[i] else winners[0])
        }
        return out
    }

    internal fun reimposePhysiology(
        labels: List<String>, features: List<EpochFeatures>,
        onsetIdx: Int, finalWakeIdx: Int,
    ): List<String> {
        val out = labels.toMutableList()
        val noREMEpochs = (noREMAfterOnsetMin * 60.0 / epochS).roundToInt()
        // "Deep is front-loaded" re-imposes scattered late "deep" back to light — BUT only when there's
        // deep in the first third to anchor that prior. If the whole detected deep block lands later
        // (individual variation, or HR/HRV-only staging without respiration placing the deepest, lowest-HR
        // window later), zeroing it out gives a wrong "0 m deep"; keeping the best estimate is better. (#127)
        val hasEarlyDeep = labels.indices.any { labels[it] == "deep" && features[it].clock <= deepFirstFraction }
        for ((i, f) in features.withIndex()) {
            if (i < onsetIdx || i > finalWakeIdx) continue
            if (out[i] == "rem" && (i - onsetIdx) < noREMEpochs) out[i] = "light"
            if (out[i] == "deep" && f.clock > deepFirstFraction && hasEarlyDeep) out[i] = "light"
        }
        return out
    }

    // ── REM-funnel diagnostic (#688) ──────────────────────────────────────────

    // 0% REM over a whole night is physiologically implausible (healthy adults cycle ~20–25% REM),
    // so a 0%-REM hypnogram — common on WHOOP 4.0 nights staged WITHOUT a respiration channel —
    // points at the STAGER, not the sleeper. The REM path in [classifyOne] is gated by three
    // predicates (still body + activated cardiac + irregular respiration), with a no-resp fallback
    // (still + high HR + high HR-variability), and any surviving early-REM is then stripped by the
    // no-REM-after-onset re-imposition. This pure, READ-ONLY diagnostic re-runs that exact funnel and
    // counts where REM was lost — WITHOUT changing a single label or score. It is a triage surface,
    // logged by the caller, never a scoring change. Mirrors Swift `remFunnelDiagnostic`. (#688)

    /**
     * Why REM funneled toward zero for one staged session window. Counts are over the SLEEP-PERIOD
     * epochs (onset…finalWake) the classifier actually ranges; pure + deterministic; shares the exact
     * classifier seam with [stageSession]. Mirrors Swift `SleepStager.REMFunnelDiagnostic`. (#688)
     */
    data class REMFunnelDiagnostic(
        /** Sleep-period epochs considered (onset…finalWake inclusive). */
        val sleepEpochs: Int,
        /** Epochs the classifier labelled "rem" BEFORE smoothing / re-imposition. */
        val remAtClassify: Int,
        /** "rem" epochs surviving the no-REM-after-onset re-imposition (the final hypnogram's REM). */
        val remAfterReimpose: Int,
        /** Classified-REM epochs stripped specifically by the 15-min onset guard. */
        val remStrippedByOnsetGuard: Int,
        /**
         * Whether ANY epoch carried a finite respiration-variability feature (the resp channel was
         * usable). False ⇒ the whole night ran the no-resp REM fallback — the dominant 4.0 cause.
         */
        val respChannelPresent: Boolean,
        /** Body not still enough (moveFrac above the still bar). */
        val blockedNotStill: Int,
        /** Neither HR-high nor HR-variability-high. */
        val blockedNoCardiacActivation: Int,
        /** Resp present but NOT irregular (regular breathing). */
        val blockedRespRegular: Int,
        /** Resp absent and the stricter no-resp REM bar unmet. */
        val blockedNoRespFallbackBar: Int,
        /** Won a non-REM stage outright (wake/deep/light) before any REM gate — not a REM rejection. */
        val wonOtherStage: Int,
    ) {
        /** True when the final hypnogram carries no REM at all — the case this diagnostic triages. */
        val isZeroREM: Boolean get() = remAfterReimpose == 0

        /** One human-readable line for the caller to LOG. No I/O here — the engine stays pure. */
        val summary: String
            get() = "REM-funnel: $sleepEpochs sleep-epochs, classify=$remAtClassify rem, " +
                "final=$remAfterReimpose rem (onset-guard stripped $remStrippedByOnsetGuard); " +
                "resp=${if (respChannelPresent) "present" else "ABSENT"}; " +
                "blocked[notStill=$blockedNotStill, noCardiac=$blockedNoCardiacActivation, " +
                "respRegular=$blockedRespRegular, noRespBar=$blockedNoRespFallbackBar], " +
                "otherStage=$wonOtherStage"
    }

    /**
     * Per-epoch reason REM was rejected, evaluated in classifier precedence order. `REM_ELIGIBLE`
     * means the epoch WOULD be labelled REM. Internal — drives [remFunnelDiagnostic].
     */
    internal enum class REMRejectReason {
        REM_ELIGIBLE, WON_OTHER_STAGE, NOT_STILL, NO_CARDIAC_ACTIVATION, RESP_REGULAR, NO_RESP_FALLBACK_BAR
    }

    /**
     * Classify a single epoch's REM-eligibility AND, when not eligible, the FIRST reason it failed —
     * using the exact predicates and precedence of [classifyOne] so the diagnostic can never diverge
     * from the real classifier. Read-only. Mirrors Swift `remRejectReason`. (#688)
     */
    internal fun remRejectReason(
        f: EpochFeatures, hrLo: Double?, hrHi: Double?,
        rmssdHi: Double?, hrvarHi: Double?, rrvHi: Double?, rrvLo: Double?,
        cardiacSparse: Boolean = false,
    ): REMRejectReason {
        // Mirror classifyOne's derived predicates exactly.
        val hasHR = f.hr.isFinite()
        val hrLow = hasHR && hrLo != null && f.hr <= hrLo
        val hrHigh = hasHR && hrHi != null && f.hr >= hrHi
        val parasympOK = (!f.rmssd.isFinite()) || (rmssdHi != null && f.rmssd >= rmssdHi)
        val hrvarHigh = f.hrVar.isFinite() && hrvarHi != null && f.hrVar >= hrvarHi
        val cardiacActivated = hrHigh || hrvarHigh
        val cardiacActivatedForWake = if (cardiacSparse) hrHigh else cardiacActivated
        // Same respiration evidence the classifier uses, from the same factory — so the diagnostic cannot
        // drift from the rule it explains (these predicates were duplicated by hand).
        val resp = RespEvidence.of(f.rrv, lowBar = rrvLo, highBar = rrvHi)
        val still = f.moveFrac <= stageStillMoveFrac
        val moving = f.moveFrac >= stageWakeMoveFrac

        // classifyOne precedence: WAKE, then DEEP, then REM (then REM fallback), else LIGHT.
        // An epoch that wins WAKE or DEEP was never a REM candidate.
        if (moving && (cardiacActivatedForWake || !hasHR)) return REMRejectReason.WON_OTHER_STAGE  // → wake
        if (still && parasympOK && hrLow && !resp.contradictsDepth) return REMRejectReason.WON_OTHER_STAGE // → deep
        // From here the epoch did NOT win wake/deep; it is either REM or falls through to LIGHT.
        if (still && cardiacActivated && resp.meetsIrregularBar) return REMRejectReason.REM_ELIGIBLE
        if (still && hrHigh && hrvarHigh && resp == RespEvidence.UNMEASURED) return REMRejectReason.REM_ELIGIBLE
        // Not REM → attribute to the FIRST unmet REM precondition (in REM-rule order).
        if (!still) return REMRejectReason.NOT_STILL
        if (!cardiacActivated) return REMRejectReason.NO_CARDIAC_ACTIVATION
        if (resp != RespEvidence.UNMEASURED) return REMRejectReason.RESP_REGULAR  // measured, not irregular
        return REMRejectReason.NO_RESP_FALLBACK_BAR                 // never measured and no-resp bar unmet
    }

    /**
     * Read-only REM-funnel triage for ONE in-bed window [start, end] (#688). Re-runs THIS object's
     * Stage-0→3 seam (epoch grid → Cole–Kripke → features → classify → smooth → re-impose), but
     * instead of emitting a hypnogram it COUNTS where REM was lost. Changes NOTHING: no label, no
     * score, no session. Returns null only when the window has too little gravity to grid (mirroring
     * [stageSession]'s degenerate fallback, which carries no REM to explain). The caller logs
     * `.summary`; tests assert the counts. Pure + deterministic. Mirrors Swift. (#688)
     *
     * WHICH HYPNOGRAM THIS EXPLAINS. V1's, always — this is [SleepStager]'s own seam. It used to say it
     * explained "the SAME hypnogram" as the screen, and that has been false since V2 became the
     * default: the shipped hypnogram is staged by `SleepStagerV2` whenever `experimentalSleepV2` says
     * so, which is by default. On a 5/MG the two can be far apart, because V1's primary REM gate needs
     * the raw respiratory channel the hardware never emits while V2 recovers respiration regularity
     * from R-R: one field pair reported ~46 min REM here against hours on the screen for the same night
     * (#2365). The caller's line names both stagers for that reason (#2366); do not restore the claim
     * that they are one.
     */
    fun remFunnelDiagnostic(
        start: Long, end: Long, grav: List<GravitySample>,
        hr: List<HrSample>, rr: List<RrInterval>, resp: List<RespSample>,
    ): REMFunnelDiagnostic? {
        val gSeg = rowsBetween(grav, start, end) { it.ts }
        if (gSeg.size < 2) return null
        val gDeltas = gravityDeltas(gSeg)
        val gTimes = gSeg.map { it.ts }
        val hrSeg = rowsBetween(hr, start, end) { it.ts }
        val rrSeg = rowsBetween(rr, start, end) { it.ts }
        val respSeg = rowsBetween(resp, start, end) { it.ts }

        val grid = buildEpochGrid(
            start = start.toDouble(), end = end.toDouble(),
            gravTimes = gTimes, gravDeltas = gDeltas,
            hr = hrSeg, rr = rrSeg, resp = respSeg,
        )
        if (grid.nEpochs == 0) return null

        val rescaled = rescaleCounts(grid.counts)
        val ckFlags = coleKripke(rescaled)
        val (onsetIdx, finalWakeIdx) = onsetAndFinalWake(ckFlags)
        val dogHR = dogHRVariability(grid.hr)
        val feats = extractFeatures(grid = grid, ckFlags = ckFlags, dogHR = dogHR,
            onsetIdx = onsetIdx, finalWakeIdx = finalWakeIdx)

        // The SAME session-relative reference percentiles classifyEpochs derives.
        val sleepFeats = if (feats.any { it.ckSleep }) feats.filter { it.ckSleep } else feats
        val hrLo = percentile(sleepFeats.map { it.hr }, stageHRLowPct)
        val hrHi = percentile(sleepFeats.map { it.hr }, stageHRHighPct)
        val rmssdHi = percentile(sleepFeats.map { it.rmssd }, stageHRVHighPct)
        val hrvarHi = percentile(sleepFeats.map { it.hrVar }, stageHRVarHighPct)
        val rrvHi = percentile(sleepFeats.map { it.rrv }, stageRRVHighPct)
        val rrvLo = percentile(sleepFeats.map { it.rrv }, stageRRVLowPct)
        val cardiacSparse = isCardiacSparse(sleepFeats)

        // Classify + post-process exactly as stageSession does, so we explain the SAME hypnogram.
        val labels = classifyEpochs(feats)
        val smoothed = smoothLabels(labels)
        val reimposed = reimposePhysiology(smoothed, features = feats,
            onsetIdx = onsetIdx, finalWakeIdx = finalWakeIdx)

        val noREMEpochs = (noREMAfterOnsetMin * 60.0 / epochS).roundToInt()
        var sleepEpochs = 0; var remAtClassify = 0; var remAfterReimpose = 0; var remStrippedByOnsetGuard = 0
        var blockedNotStill = 0; var blockedNoCardiacActivation = 0; var blockedRespRegular = 0
        var blockedNoRespFallbackBar = 0; var wonOtherStage = 0
        var respChannelPresent = false

        for (i in onsetIdx..maxOf(onsetIdx, finalWakeIdx)) {
            if (i >= feats.size) break
            val f = feats[i]
            sleepEpochs += 1
            if (f.rrv.isFinite()) respChannelPresent = true
            // Per-epoch REM reason at the raw classifier seam (pre-smoothing) — the funnel's mouth.
            when (remRejectReason(f, hrLo = hrLo, hrHi = hrHi, rmssdHi = rmssdHi,
                hrvarHi = hrvarHi, rrvHi = rrvHi, rrvLo = rrvLo,
                cardiacSparse = cardiacSparse)) {
                REMRejectReason.REM_ELIGIBLE -> remAtClassify += 1
                REMRejectReason.WON_OTHER_STAGE -> wonOtherStage += 1
                REMRejectReason.NOT_STILL -> blockedNotStill += 1
                REMRejectReason.NO_CARDIAC_ACTIVATION -> blockedNoCardiacActivation += 1
                REMRejectReason.RESP_REGULAR -> blockedRespRegular += 1
                REMRejectReason.NO_RESP_FALLBACK_BAR -> blockedNoRespFallbackBar += 1
            }
            // Final-hypnogram REM (post smooth + re-impose) and the onset-guard strip.
            if (reimposed[i] == "rem") remAfterReimpose += 1
            // The re-imposition strips a SMOOTHED "rem" epoch inside the onset guard → light; count
            // the strip off the smoothed labels reimpose actually sees (exact, not the raw seam).
            if (smoothed[i] == "rem" && (i - onsetIdx) < noREMEpochs) remStrippedByOnsetGuard += 1
        }

        return REMFunnelDiagnostic(
            sleepEpochs = sleepEpochs, remAtClassify = remAtClassify, remAfterReimpose = remAfterReimpose,
            remStrippedByOnsetGuard = remStrippedByOnsetGuard, respChannelPresent = respChannelPresent,
            blockedNotStill = blockedNotStill, blockedNoCardiacActivation = blockedNoCardiacActivation,
            blockedRespRegular = blockedRespRegular, blockedNoRespFallbackBar = blockedNoRespFallbackBar,
            wonOtherStage = wonOtherStage,
        )
    }

    /** A contiguous run of one stage spanning [len] epochs. */
    private data class StageRun(val stage: String, var len: Int)

    // ── Per-session HR / HRV ─────────────────────────────────────────────────

    /** One 5-min HRV window: its start ts, the sleep stage at its center, the clean-beat count, and the
     *  window RMSSD (null when fewer than 2 clean beats, or when every successive pair straddles a dropped
     *  beat). Drives both [sessionAvgHRV] and the HRV test-mode trace. */
    data class HrvWindow(val startTs: Long, val stage: String, val cleanBeats: Int, val rmssd: Double?)

    // ── AASM hypnogram metrics ───────────────────────────────────────────────

    // ── Small stats helpers ───────────────────────────────────────────────────

    /** Population standard deviation (numpy default, ddof=0). */
    internal fun standardDeviation(values: List<Double>): Double {
        if (values.isEmpty()) return 0.0
        val mean = values.sum() / values.size.toDouble()
        var ss = 0.0
        for (v in values) {
            val d = v - mean
            ss += d * d
        }
        return sqrt(ss / values.size.toDouble())
    }
}
