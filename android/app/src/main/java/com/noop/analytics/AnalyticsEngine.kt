package com.noop.analytics

import com.noop.data.DailyMetric
import com.noop.data.V18AuxRow
import com.noop.data.HrSample
import com.noop.data.SkinTempSample
import com.noop.protocol.DeviceFamily
import com.noop.protocol.Whoop4SkinTemp
import com.noop.protocol.skinTempCelsius
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import kotlin.math.min
import kotlin.math.roundToInt

/*
 * AnalyticsEngine.kt — orchestrator producing DailyMetric + sleep-session results.
 *
 * Faithful Kotlin port of StrandAnalytics/AnalyticsEngine.swift (verified on macOS).
 * Same algorithm, same constants, same thresholds; Kotlin-ized types, Double math.
 *
 * Given a day's raw streams + a user profile + personal baselines, it runs the
 * individual analyzers (SleepStager / RecoveryScorer / StrainScorer / WorkoutDetector
 * / Baselines) and assembles a [com.noop.data.DailyMetric] (Room cache shape) plus the
 * detected [DetectedSleep] sessions.
 *
 * This is a PURE function over its inputs — it does NOT touch the database
 * (persistence is wired by IntelligenceEngine). All derived values are APPROXIMATE.
 *
 * All `ts` / `start` / `end` are wall-clock unix SECONDS (Long); the Swift source
 * uses Int seconds.
 */
object AnalyticsEngine {
    // ─────────────────────────────────────────────────────────────────────────
    // Day-string helper (UTC YYYY-MM-DD), mirrors Swift AnalyticsEngine.isoDay.
    // ─────────────────────────────────────────────────────────────────────────

    // Locale.ROOT so the stored day-key stays ASCII yyyy-MM-dd regardless of the app-language selection
    // (#1004): the six shipped languages already emit Latin digits, but pinning keeps this the primary
    // DailyMetric.day writer's numerals stable if a non-Latin-digit locale is ever added — and keeps it
    // byte-identical to Swift AnalyticsEngine.isoDay.
    private val isoDay: DateTimeFormatter =
        DateTimeFormatter.ofPattern("yyyy-MM-dd").withZone(ZoneOffset.UTC).withLocale(java.util.Locale.ROOT)

    /** Format a unix-seconds timestamp as a UTC YYYY-MM-DD day string. */
    fun dayString(ts: Long): String = isoDay.format(Instant.ofEpochSecond(ts))

    /**
     * Format a unix-seconds timestamp as the device's LOCAL YYYY-MM-DD day string (#277).
     *
     * The day key is the core aggregation key for daily metrics; the dashboard reads "today" by the
     * device's LOCAL calendar day, so the bucket must be the LOCAL day too. A west-of-UTC user's
     * evening (which crosses midnight UTC) would otherwise flow into the next UTC bucket and the local
     * "today" read would never find it — freezing the dashboard (Toronto/UTC-4 report). [offsetSec] is
     * seconds EAST of UTC (TimeZone.getDefault().getOffset(...)/1000). The local date is the UTC date
     * of `(ts + offsetSec)`: shifting the instant by the offset turns the fixed-UTC formatter into a
     * local-calendar formatter. [offsetSec] == 0 is byte-identical to the UTC [dayString] above, so
     * pure-function callers/tests on UTC are unchanged.
     */
    fun dayString(ts: Long, offsetSec: Long): String = dayString(ts + offsetSec)

    /**
     * JSON-encode stage segments to the verbatim array shape the sleepSession cache
     * stores. Mirrors Swift `encodeStages` (JSONEncoder on [StageSegment]); the field
     * names (start, end, stage) match the Codable wire shape and the Android
     * SleepScreen reader (decoders are key-order-independent, so the reader is unaffected).
     *
     * DETERMINISM (parity with Swift's `.sortedKeys`): the object keys are emitted in a FIXED
     * alphabetical order — `end`, `stage`, `start` — built by hand rather than via
     * `JSONObject.put` order. `org.json.JSONObject` (both the stock Android runtime impl and the
     * `org.json:json` JVM test jar) backs its key store with a plain `HashMap`, so `toString()`
     * emits keys in hash-iteration order, which is NOT insertion order and is not guaranteed stable
     * across runtimes/versions. The post-sync self-heal ([SleepStageHealer.selfHealEditedStages])
     * skips its write when the re-derived JSON equals the stored JSON; an unstable key order would
     * defeat that equality check (spurious rewrites, or a Robolectric-vs-device mismatch). Sorting
     * the keys makes a re-derive over identical bounds+raw byte-identical to what was stored.
     * Values are escaped via [JSONObject.quote] (the stage string is constrained, but stay safe).
     */
    fun encodeStages(stages: List<StageSegment>): String? {
        return try {
            val sb = StringBuilder()
            sb.append('[')
            for ((i, s) in stages.withIndex()) {
                if (i > 0) sb.append(',')
                // Keys alphabetical: end, stage, start — matches Swift JSONEncoder.outputFormatting
                // = .sortedKeys on StageSegment{start,end,stage}.
                sb.append("{\"end\":").append(s.end)
                    .append(",\"stage\":").append(JSONObject.quote(s.stage))
                    .append(",\"start\":").append(s.start)
                    .append('}')
            }
            sb.append(']')
            sb.toString()
        } catch (_: Throwable) {
            null
        }
    }

    /** Min worn, in-bed skin-temp samples (1 Hz ⇒ seconds) before a nightly mean is trusted. ~5 min
     *  guards against a few stray samples fabricating a baseline value. (PR #85) */
    private const val MIN_SKIN_TEMP_SAMPLES_INLINE = 300

    /**
     * Nightly gated mean of the 5/MG SpO2 **candidate** byte (`@82`) over the detected in-bed [sessions],
     * paired with the sample count it rests on — or null when no in-band reading fell inside any span.
     * (#112, tracking #103.)
     *
     * WHY THIS EXISTS. The candidate is decoded and stored but deliberately never scored: `@82` looks like
     * a strap-computed SpO2 %, and on one independent 8-night check it tracked the WHOOP app almost
     * exactly, but on the two nights from the strap it was found on it moved the OPPOSITE way. Two
     * devices, contradictory answers, so it cannot be promoted. Breaking that tie needs a third strap —
     * and until now the only way to read the candidate was to scroll the Deep Timeline chart and eyeball
     * it, which is a poor instrument to hand a volunteer and produces a number nobody can check.
     *
     * This makes the comparison one number against one number: the wearer reads this and the figure the
     * WHOOP app reports for the same night. The count travels with the mean on purpose — a mean over 11
     * readings and a mean over 1100 are not the same evidence.
     *
     * Gated to `70..100`, the SAME in-band window the decoder applies when it emits `spo2_candidate_82`:
     * sub-70 nonzero values are diagnostic codes and bit-7 values are saturation sentinels, so averaging
     * them in would produce a number that is not a percentage of anything.
     *
     * DIAGNOSTIC ONLY. Nothing scores this and it never writes `spo2Pct`.
     *
     * The mean is ROUNDED (`roundToInt()`), not floored — `sum / kept` on two integer types truncates
     * toward zero, silently biasing every candidate down by up to 0.99. All values here are positive
     * (70..100), so the rounding-rule choice (half-up vs half-away-from-zero) is inert. Byte-parity
     * twin of the Swift `nightlySpo2CandidateMean`.
     */
    internal fun nightlySpo2CandidateMean(
        sessions: List<DetectedSleep>,
        aux: List<V18AuxRow>,
    ): Pair<Int, Int>? {
        if (sessions.isEmpty() || aux.isEmpty()) return null
        var sum = 0L
        var kept = 0
        for (a in aux) {
            val v = a.auxByte82 ?: continue
            if (v < 70L || v > 100L) continue
            if (sessions.none { a.ts in it.start..it.end }) continue
            sum += v
            kept += 1
        }
        if (kept == 0) return null
        return Pair((sum.toDouble() / kept.toDouble()).roundToInt(), kept)
    }

    /**
     * #1169 SHADOW METRIC: the primary-session MEAN resting HR — window each detected sleep session's HR
     * samples to `[start, end)` and delegate to the #1174-defined [PrimarySessionRestingHR.meanHR] (that
     * definition is UNCHANGED). IntelligenceEngine stores the result beside the shipped nightly HR FLOOR
     * (`daily.restingHr`) as "rhr_primary_session" — instrumentation only, never shown, never scored — so
     * the mean-vs-floor comparison #1169 asks for can be evaluated from exports without a headline switch.
     * Byte-parity twin of the Swift `primarySessionRestingHR`.
     */
    internal fun primarySessionRestingHR(
        sessions: List<DetectedSleep>,
        hr: List<HrSample>,
        validBpm: IntRange = PrimarySessionRestingHR.DEFAULT_VALID_BPM,
        minValidSamples: Int = PrimarySessionRestingHR.DEFAULT_MIN_VALID_SAMPLES,
    ): Double? = PrimarySessionRestingHR.meanHR(primarySessions(sessions, hr), validBpm, minValidSamples)

    /** #1169 coverage inputs for the shadow `rhr_primary_session` mean (valid-sample count + primary-session
     *  duration). Builds the SAME per-session inputs as [primarySessionRestingHR] and delegates to
     *  [PrimarySessionRestingHR.coverage], so it is null in lockstep with the mean. Byte-parity twin of the
     *  Swift `primarySessionRestingHRCoverage`. */
    internal fun primarySessionRestingHRCoverage(
        sessions: List<DetectedSleep>,
        hr: List<HrSample>,
        validBpm: IntRange = PrimarySessionRestingHR.DEFAULT_VALID_BPM,
        minValidSamples: Int = PrimarySessionRestingHR.DEFAULT_MIN_VALID_SAMPLES,
    ): PrimarySessionRestingHR.Coverage? =
        PrimarySessionRestingHR.coverage(primarySessions(sessions, hr), validBpm, minValidSamples)

    /** Window [hr] to each session's `[start, end)` once — the shared input BOTH the #1169 mean and its coverage
     *  average over. Extracted so a caller that needs both windows the samples a SINGLE time (this is O(sessions
     *  × hr); doing it once per metric is pure duplicate work). Twin of the Swift `primarySessions`. */
    private fun primarySessions(
        sessions: List<DetectedSleep>,
        hr: List<HrSample>,
    ): List<PrimarySessionRestingHR.Session> = sessions.map { s ->
        PrimarySessionRestingHR.Session(
            durationSec = (s.end - s.start).toDouble(),
            bpm = hr.filter { it.ts >= s.start && it.ts < s.end }.map { it.bpm },
        )
    }

    /** Plausible worn skin-temperature range (°C). Off-wrist/charging samples drift to ambient and are
     *  excluded; the strap's own decode gate is the looser 20–45. (PR #85) */
    private const val SKIN_TEMP_MIN_C: Double = 28.0
    private const val SKIN_TEMP_MAX_C: Double = 42.0

    // ── Skin-temp funnel diagnostic (#752) ──────────────────────────────────────────────────────────

    /**
     * Why nightly skin temp funneled toward absent for one night. Counts are over the night's raw skin-temp
     * samples; each sample is attributed to the FIRST gate that dropped it, in the SAME order
     * [wornNightlySkinTempC] applies (not-worn → out-of-window → out-of-range → kept), so the four drop
     * buckets plus [kept] sum to [totalSamples]. Pure + deterministic; shares the exact gate logic with the
     * real computation, so it explains the SAME mean the app uses. Mirrors Swift `SkinTempFunnelDiagnostic`.
     * (#752)
     */
    data class SkinTempFunnelDiagnostic(
        val totalSamples: Int,
        val droppedNotWorn: Int,
        val droppedOutOfWindow: Int,
        val droppedOutOfRange: Int,
        val kept: Int,
        val minSamples: Int,
        val mean: Double?,
        // #skin-diag: raw-ADC visibility so an absent WHOOP 4.0 skin temp explains WHY (anchor mis-map
        // vs genuinely no worn data). Pure observations of the input — they do NOT affect mean/gates.
        /** Min / median / max of the night's RAW skin-temp ADC values (null when no samples). */
        val rawMin: Int? = null,
        val rawMedian: Int? = null,
        val rawMax: Int? = null,
        /** Raw samples inside the worn ADC band (WORN_MIN..WORN_MAX_RAW); ≥100 lets the per-device anchor learn. */
        val inBandCount: Int = 0,
        /** The anchor raw actually used for the °C map (caller's per-device anchor, else the global 826). null on 5/MG. */
        val resolvedAnchorRaw: Double? = null,
        /** What °C the median raw maps to under [resolvedAnchorRaw]; outside 28–42 °C ⇒ every worn sample gated out. */
        val medianMappedC: Double? = null,
    ) {
        /** True when the night produced no usable mean - the case this diagnostic exists to triage. */
        val isAbsent: Boolean get() = mean == null

        /** Human-readable line(s) for the caller to LOG. No I/O here - the engine stays pure. When raw
         *  samples exist, a second `skin-temp-raw:` line surfaces the ADC band + resolved anchor mapping. */
        val summary: String
            get() {
                var s = "skin-temp-funnel: $totalSamples samples → kept $kept/$minSamples " +
                    "(mean=${mean?.let { String.format(java.util.Locale.US, "%.2f°C", it) } ?: "absent"}); " +
                    "dropped[notWorn=$droppedNotWorn, outOfWindow=$droppedOutOfWindow, " +
                    "outOfRange=$droppedOutOfRange]"
                if (rawMin != null && rawMedian != null && rawMax != null) {
                    s += "\nskin-temp-raw: raw[min=$rawMin p50=$rawMedian max=$rawMax] inBand=$inBandCount/$totalSamples"
                    if (resolvedAnchorRaw != null && medianMappedC != null) {
                        s += String.format(
                            java.util.Locale.US,
                            "; anchor=%.0f → p50 maps %.1f°C (worn gate 28–42°C, ADC band 550–2040)",
                            resolvedAnchorRaw, medianMappedC,
                        )
                    }
                }
                return s
            }
    }

    /**
     * Read-only skin-temp funnel for one night (#752). Re-runs the SAME wear/window/range gates
     * [wornNightlySkinTempC] uses (and produces the IDENTICAL mean), additionally counting where each
     * sample dropped, so an absent skin temp is self-explaining. [wornNightlySkinTempC] is a thin wrapper
     * over this, so the two can never disagree. Pure + deterministic. Mirrors Swift `skinTempFunnel`. (#752)
     */
    fun skinTempFunnel(
        sessions: List<DetectedSleep>,
        hr: List<HrSample>,
        skinTemp: List<SkinTempSample>,
        family: DeviceFamily = DeviceFamily.WHOOP5,
        // Per-device WHOOP 4.0 worn anchor raw (#938 second capture); null → the global
        // Whoop4SkinTemp.ANCHOR_RAW, so 5/MG + pure-function callers are byte-identical.
        anchorRaw: Double? = null,
        minSamples: Int = MIN_SKIN_TEMP_SAMPLES_INLINE,
        // #1467: 0 (default) = exact-timestamp "worn" match, byte-identical to every caller before this
        // change. A device whose HR and skin-temp streams aren't co-sampled at 1 Hz (an Oura ring)
        // needs > 0 — see [DEFAULT_OURA_WORN_TOLERANCE_SEC]'s doc for the ground truth behind the value.
        // IntelligenceEngine threads it per the OWNER device, never globally, so WHOOP is untouched.
        wornToleranceSec: Long = 0,
    ): SkinTempFunnelDiagnostic {
        val total = skinTemp.size
        // #skin-diag: raw-ADC band + resolved anchor — PURE observation of the input, computed once and
        // reported on both return paths. Never touches the mean/gate logic below (byte-parity preserved).
        val sortedRaws = skinTemp.map { it.raw }.sorted()
        val rawMin = sortedRaws.firstOrNull()
        val rawMax = sortedRaws.lastOrNull()
        val rawMedian = if (sortedRaws.isEmpty()) null else sortedRaws[sortedRaws.size / 2]
        val inBandCount = if (family == DeviceFamily.WHOOP4) {
            sortedRaws.count { it in Whoop4SkinTemp.WORN_MIN_RAW..Whoop4SkinTemp.WORN_MAX_RAW }
        } else {
            total
        }
        val usedAnchor: Double? = if (family == DeviceFamily.WHOOP4) (anchorRaw ?: Whoop4SkinTemp.ANCHOR_RAW) else null
        val medianMappedC: Double? = if (usedAnchor != null && rawMedian != null) {
            skinTempCelsius(rawMedian, family, usedAnchor)
        } else {
            null
        }
        // No sessions ⇒ every sample is out of window; no samples ⇒ an empty funnel. Either way the mean is
        // null, exactly as [wornNightlySkinTempC]'s early return produced before.
        if (sessions.isEmpty() || skinTemp.isEmpty()) {
            return SkinTempFunnelDiagnostic(
                totalSamples = total, droppedNotWorn = 0,
                droppedOutOfWindow = if (sessions.isEmpty()) total else 0,
                droppedOutOfRange = 0, kept = 0, minSamples = minSamples, mean = null,
                rawMin = rawMin, rawMedian = rawMedian, rawMax = rawMax,
                inBandCount = inBandCount, resolvedAnchorRaw = usedAnchor, medianMappedC = medianMappedC,
            )
        }
        // #1467: tolerance 0 keeps the ORIGINAL O(1) exact-second HashSet lookup, untouched — every
        // caller before this change, and every WHOOP night today, takes this branch and is byte-
        // identical. tolerance > 0 (an Oura owner) instead sorts the valid HR timestamps once and
        // binary-searches each skin-temp sample for the nearest one, so the check stays
        // O(hr log hr + skinTemp log hr) rather than an O(hr × skinTemp) scan.
        val wornSeconds: HashSet<Long>?
        val sortedValidHrTs: LongArray?
        if (wornToleranceSec <= 0) {
            val s = HashSet<Long>(hr.size)
            for (h in hr) if (h.bpm in 30..220) s.add(h.ts)
            wornSeconds = s
            sortedValidHrTs = null
        } else {
            wornSeconds = null
            sortedValidHrTs = hr.filter { it.bpm in 30..220 }.map { it.ts }.sorted().toLongArray()
        }
        // True when some valid HR reading sits within [wornToleranceSec] of [ts] (inclusive both sides).
        fun isWorn(ts: Long): Boolean {
            if (wornSeconds != null) return ts in wornSeconds
            if (sortedValidHrTs == null || sortedValidHrTs.isEmpty()) return false
            var lo = 0
            var hi = sortedValidHrTs.size - 1
            while (lo <= hi) {
                val mid = (lo + hi) / 2
                val d = sortedValidHrTs[mid] - ts
                if (kotlin.math.abs(d) <= wornToleranceSec) return true
                if (d < 0) lo = mid + 1 else hi = mid - 1
            }
            return false
        }
        var sum = 0.0
        var kept = 0
        var notWorn = 0
        var outOfWindow = 0
        var outOfRange = 0
        for (t in skinTemp) {
            if (!isWorn(t.ts)) { notWorn++; continue }
            if (sessions.none { t.ts in it.start..it.end }) { outOfWindow++; continue }
            // WHOOP 4.0 ONLY (#938 second capture): drop raws outside the plausible worn ADC band BEFORE the
            // anchor map. The no-contact floor (~509) and the 11-bit saturation ceiling (2047) are doff /
            // charging transients, not worn skin — with a per-device anchor a floor or pegged raw could
            // otherwise map into the 28–42 °C window and poison the mean. Attributed to the SAME `outOfRange`
            // bucket the °C gate uses ("out of plausible range"), so the four drop buckets + kept still sum to
            // totalSamples. WHOOP5 is untouched here → its centidegree path stays byte-identical.
            if (family == DeviceFamily.WHOOP4 &&
                t.raw !in Whoop4SkinTemp.WORN_MIN_RAW..Whoop4SkinTemp.WORN_MAX_RAW
            ) { outOfRange++; continue }
            // Per-device anchor (#938): null anchorRaw → the global Whoop4SkinTemp.ANCHOR_RAW (826), byte-
            // identical to the pre-change conversion; WHOOP5 ignores the anchor.
            val c = skinTempCelsius(t.raw, family, anchorRaw ?: Whoop4SkinTemp.ANCHOR_RAW)
            if (c < SKIN_TEMP_MIN_C || c > SKIN_TEMP_MAX_C) { outOfRange++; continue }
            sum += c
            kept++
        }
        val mean = if (kept >= minSamples) sum / kept else null
        return SkinTempFunnelDiagnostic(
            totalSamples = total, droppedNotWorn = notWorn, droppedOutOfWindow = outOfWindow,
            droppedOutOfRange = outOfRange, kept = kept, minSamples = minSamples, mean = mean,
            rawMin = rawMin, rawMedian = rawMedian, rawMax = rawMax,
            inBandCount = inBandCount, resolvedAnchorRaw = usedAnchor, medianMappedC = medianMappedC,
        )
    }
}

/*
 * RestScorer — NOOP "Rest" (sleep_performance) composite, 0–100.
 *
 * Faithful Kotlin mirror of the Swift Rest composite (AnalyticsEngine / RestScorer). Keep every
 * constant and the weight set byte-identical to Swift — parity tests enforce it.
 *
 *   Rest = 0.50·duration + 0.20·efficiency + 0.20·restorative + 0.10·consistency
 *
 * Each sub-component is itself on 0–100:
 *   duration     — asleep hours / personal need, clamped at 100 (8 h default, refined by recent avg).
 *   efficiency   — asleep / in-bed (0..1) × 100.
 *   restorative  — (deep + REM) / asleep share, normalized by a healthy target share, clamped 100.
 *   consistency  — sleep/wake regularity (0..1) × 100; when the caller has no history it is null and
 *                  the term DROPS, renormalizing the remaining weights (same discipline as recovery).
 *
 * Outputs APPROXIMATE — not WHOOP's proprietary Sleep Performance.
 */
object RestScorer {
    /** Component weights (sum 1.0 when all present). Byte-identical to Swift. */
    const val wDuration: Double = 0.50
    const val wEfficiency: Double = 0.20
    const val wRestorative: Double = 0.20
    const val wConsistency: Double = 0.10

    /** Default personal sleep need (hours) before any recent-average refinement. */
    const val defaultSleepNeedHours: Double = 8.0

    /**
     * Minimum trailing nights before a personal sleep-need estimate is trusted; below this the
     * population default is used (cold-start honesty — never learn a need from a few nights). Mirrors
     * Swift `AnalyticsEngine.Rest.minNeedNights`.
     */
    const val minNeedNights: Int = 7

    /** Hard cap on personalized need (h): beyond typical adult need even for genuine long sleepers.
     *  Mirrors Swift `AnalyticsEngine.Rest.maxNeedHours`. */
    const val maxNeedHours: Double = 9.5

    /**
     * Population TARGET nightly sleep need (hours) for an age (NSF/AASM recommended-range midpoint).
     * Used as a FLOOR: the personal estimate can only adjust it UP for genuine long sleepers, NEVER
     * below the population target — so a chronic under-sleeper's need can't drift toward their own
     * deficit (which would falsely erase their sleep debt and read a short night as "Strong").
     * Deliberately the target, not the minimum: flooring at the low end of the range would understate
     * a sleep-deprived (vs genuinely short-sleeping) user's deficit. Byte-identical to Swift
     * `AnalyticsEngine.Rest.populationNeedFloorHours`.
     */
    fun populationNeedFloorHours(age: Int?): Double {
        if (age == null || age <= 0) return 8.0   // unknown → adult target
        return if (age < 18) 9.0 else 8.0         // children/teens ~9 (NSF 8–12); adults & older ~8 (NSF 7–9)
    }

    /**
     * Personalized nightly sleep need (hours), population-ANCHORED and age-floored (T1). The personal
     * component is the user's UPPER-QUARTILE nightly duration over the trailing window — what they
     * sleep on their less-restricted nights, NOT their average (which a chronic deficit drags down) —
     * floored at the age-appropriate population TARGET and capped at [maxNeedHours]. So it only ever
     * ADJUSTS UP for genuine long sleepers, never below the target. Fewer than [minNeedNights] scorable
     * nights → the population default (cold-start). Zero/negative entries (no-data days) are dropped and
     * do not count toward the minimum. Byte-identical to Swift
     * `AnalyticsEngine.Rest.personalizedNeedHours`.
     */
    fun personalizedNeedHours(nightlyHours: List<Double>, age: Int?): Double {
        val floor = populationNeedFloorHours(age)
        val xs = nightlyHours.filter { it > 0.0 }.sorted()
        if (xs.size < minNeedNights) {
            return minOf(maxOf(defaultSleepNeedHours, floor), maxNeedHours)
        }
        // Linear-interpolated 75th percentile — the "unrestricted" nights.
        val pos = 0.75 * (xs.size - 1)
        val lo = pos.toInt()
        val hi = minOf(lo + 1, xs.size - 1)
        val q = xs[lo] + (pos - lo) * (xs[hi] - xs[lo])
        return minOf(maxOf(q, floor), maxNeedHours)
    }

    /**
     * Healthy restorative (deep + REM) share of asleep time. A share at/above this earns full
     * restorative credit; below it scales linearly. ~0.50 reflects ~20% deep + ~25–30% REM in a
     * well-structured night.
     */
    const val restorativeTargetShare: Double = 0.50

    /**
     * Deep-sleep share of asleep time that earns FULL restorative credit (~13% is the healthy floor
     * for adults; below it the restorative term scales down toward [deepFloorFactor]). DEEP honesty
     * (Reddit HRV/sleep report): pooling deep+REM let a night with normal REM but almost no DEEP earn
     * near-full restorative credit (Rest read 95+ with little deep). Byte-identical to Swift.
     */
    const val deepShareTarget: Double = 0.13

    /** Most the restorative term is scaled down when deep is ~absent — half, never zeroed, so a
     *  low-deep night reads honestly without the whole night tanking. Swift parity. */
    const val deepFloorFactor: Double = 0.5

    /** Neutral consistency (fraction) used when the caller supplies no regularity signal. Swift parity. */
    const val NEUTRAL_CONSISTENCY: Double = 0.5

    /**
     * Rest composite [0,100], or null when there is no asleep time.
     *
     * @param asleepSeconds total sleep time (TST) for the night, seconds.
     * @param efficiency asleep / in-bed in [0,1].
     * @param deepSeconds deep-stage seconds.
     * @param remSeconds REM-stage seconds.
     * @param sleepNeedHours personal need (hours); null → [defaultSleepNeedHours].
     * @param consistency sleep/wake regularity in [0,1]; null drops the term + renormalizes.
     */
    fun rest(
        asleepSeconds: Double,
        efficiency: Double,
        deepSeconds: Double,
        remSeconds: Double,
        sleepNeedHours: Double? = null,
        consistency: Double? = null,
    ): Double? {
        if (asleepSeconds <= 0.0) return null

        val asleepHours = asleepSeconds / 3600.0
        // Parity: Swift Rest.composite and Kotlin's own subScoreLine both floor need at 0.1 h (not 1e-9).
        val needHours = (sleepNeedHours ?: defaultSleepNeedHours).coerceAtLeast(0.1)

        // Duration vs personal need (clamped at 100 — sleeping past need does not over-credit).
        val durationScore = min(100.0, asleepHours / needHours * 100.0)
        // Efficiency (0..1 → 0..100), clamped.
        val efficiencyScore = (efficiency * 100.0).coerceIn(0.0, 100.0)
        // Restorative share vs healthy target (clamped at 100), then scaled by a gentle deep-adequacy
        // factor in [deepFloorFactor, 1]: full once deep ≥ target share, ramping to the floor as
        // deep → 0, so a near-zero-deep night loses up to half this term (~10 pts) — honest, not
        // tanking, no fabricated stages. Mirrors Swift Rest.composite EXACTLY.
        val restorativeShare = (deepSeconds + remSeconds) / asleepSeconds
        val deepAdequacy = ((deepSeconds / asleepSeconds) / deepShareTarget).coerceIn(0.0, 1.0)
        val deepFactor = deepFloorFactor + (1.0 - deepFloorFactor) * deepAdequacy
        val restorativeScore = min(100.0, restorativeShare / restorativeTargetShare * 100.0) * deepFactor

        // Consistency uses a NEUTRAL 0.5 (→50) when the caller supplies none — matching the Swift
        // Rest.composite EXACTLY (parity is required; Swift adds a neutral term, it does NOT drop +
        // renormalize). Weights sum to 1.0 so the weighted sum is already on 0..100.
        val consistencyScore = ((consistency ?: NEUTRAL_CONSISTENCY) * 100.0).coerceIn(0.0, 100.0)
        val weighted = wDuration * durationScore +
            wEfficiency * efficiencyScore +
            wRestorative * restorativeScore +
            wConsistency * consistencyScore
        return (weighted * 100.0).roundToInt() / 100.0
    }

    /**
     * Sleep & Rest test-mode (E11) diagnostic line for the Rest composite. Recomputes the four weighted
     * sub-scores from the SAME inputs `rest()` reads (on the 0..1 scale, byte-aligned with the Swift
     * `Rest.subScoreLine`), and reuses `rest()` for the final `composite=` value so the trace can never
     * disagree with the score. `groupFragments` / `groupInBedSeconds` describe the main-night GROUP
     * composition (#525/#561). Pure, side-effect-free, no em-dashes. Mirrors Swift exactly.
     */
    @Suppress("UNUSED_PARAMETER") // inBedSeconds mirrors the Swift subScoreLine signature (parity)
    fun subScoreLine(
        tstSeconds: Double, inBedSeconds: Double, efficiency: Double, restorativeSeconds: Double,
        needHours: Double, consistency: Double?, deepSeconds: Double?,
        groupFragments: Int, groupInBedSeconds: Double,
    ): String {
        fun clamp01(x: Double) = maxOf(0.0, minOf(1.0, x))
        fun r2(x: Double) = Math.round(x * 100.0) / 100.0
        val needSeconds = maxOf(needHours, 0.1) * 3600.0
        val durationScore = clamp01(tstSeconds / needSeconds)
        val efficiencyScore = clamp01(efficiency)
        val deepFactor = if (deepSeconds != null && tstSeconds > 0 && deepShareTarget > 0) {
            val adequacy = clamp01((deepSeconds / tstSeconds) / deepShareTarget)
            deepFloorFactor + (1.0 - deepFloorFactor) * adequacy
        } else 1.0
        val restorativeScore = if (tstSeconds > 0)
            clamp01((restorativeSeconds / tstSeconds) / restorativeTargetShare) * deepFactor else 0.0
        val consistencyScore = clamp01(consistency ?: NEUTRAL_CONSISTENCY)
        // Reuse the real scorer for the composite (cannot diverge). `rest()` takes deep + REM separately;
        // restorative = deep + REM, so REM = restorative - deep. null deep -> 0 deep (no-adequacy path).
        val composite = rest(
            asleepSeconds = tstSeconds, efficiency = efficiency,
            deepSeconds = deepSeconds ?: 0.0,
            remSeconds = restorativeSeconds - (deepSeconds ?: 0.0),
            sleepNeedHours = needHours, consistency = consistency,
        ) ?: 0.0
        return "rest composite=${r2(composite)} " +
            "dur=${r2(durationScore)}*wDur=$wDuration " +
            "eff=${r2(efficiencyScore)}*wEff=$wEfficiency " +
            "restor=${r2(restorativeScore)}*wRestor=$wRestorative deepFactor=${r2(deepFactor)} " +
            "consist=${r2(consistencyScore)}*wConsist=$wConsistency " +
            "group=$groupFragments groupInBedMin=${(groupInBedSeconds / 60).toInt()}"
    }

    /**
     * Rest composite [0,100] derived from a persisted [DailyMetric] (the pass-2 / display path — raw
     * streams are gone but the night's totals remain). null when there's no sleep. Single source of
     * truth so the persisted sleep_performance series and the Charge "Rest quality" term agree. Mirrors
     * Swift `AnalyticsEngine.Rest.composite(daily:inputs:)`. [traits] are the night's stored need and
     * regularity (AI-35); no default on purpose, since the old default (8 h, neutral) is how every screen
     * dropped the personal need.
     */
    fun restFromDaily(daily: DailyMetric, traits: RestTraitLookup): Double? {
        val tstMin = daily.totalSleepMin ?: return null
        val eff = daily.efficiency ?: return null
        if (tstMin <= 0.0) return null
        return rest(
            asleepSeconds = tstMin * 60.0,
            efficiency = eff,
            deepSeconds = (daily.deepMin ?: 0.0) * 60.0,
            remSeconds = (daily.remMin ?: 0.0) * 60.0,
            sleepNeedHours = traits.needHoursFor(daily.day),
            consistency = traits.consistencyFor(daily.day),
        )
    }
}
