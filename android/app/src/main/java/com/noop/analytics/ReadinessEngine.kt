package com.noop.analytics

import com.noop.data.DailyMetric

/**
 * On-device "Readiness" intelligence.
 *
 * Synthesizes a handful of established, non-medical sports-science signals from the daily-metrics
 * history into a single readiness read plus the drivers behind it. Everything here is a pure,
 * deterministic function of the rows you pass in — no networking, no strap commands, no state.
 *
 * Faithful Kotlin port of
 * Packages/StrandAnalytics/Sources/StrandAnalytics/ReadinessEngine.swift (verified on macOS).
 * Same windows, same thresholds, same outputs.
 *
 * Signals and their references:
 * - **HRV readiness** — z-score of today's HRV against the personal trailing baseline. A drop of
 *   roughly half a standard deviation flags autonomic fatigue (Plews et al. 2013; Buchheit 2014).
 * - **Resting-HR drift** — elevated resting HR vs baseline is a classic overtraining / illness
 *   signal (Lamberts et al. 2004).
 * - **Respiratory-rate drift** — a rise in sleeping respiratory rate is an early illness signal.
 * - **Training Stress Balance (ACWR)** — acute (7-day) vs chronic (28-day) strain. The 0.8–1.3
 *   band is the "sweet spot"; >1.5 is associated with higher injury risk (Gabbett 2016).
 * - **Training monotony** — mean/SD of daily strain over a week; high monotony (low variety) is
 *   associated with higher strain and illness (Foster 1998).
 *
 * Not medical advice. These are approximations from a consumer strap; they describe trends in
 * *your own* data, nothing more.
 */
object ReadinessEngine {
    // MARK: Output types

    enum class Level {
        PRIMED,       // signals aligned, load supported
        BALANCED,     // nothing notable either way
        STRAINED,     // one meaningful signal down / load high
        RUNDOWN,      // several recovery signals down
        INSUFFICIENT, // not enough history yet
    }

    enum class Flag { GOOD, NEUTRAL, WATCH, BAD }

    enum class MetricUnit { MS, BPM, RPM }

    /** Semantic display-copy identifiers; Android resources are resolved only in the UI layer. */
    enum class Copy {
        TODAY_READINESS_BALANCED, TODAY_READINESS_BALANCED_SUMMARY,
        TODAY_READINESS_HRV_BAD, TODAY_READINESS_HRV_GOOD, TODAY_READINESS_HRV_WATCH,
        TODAY_READINESS_LOAD_BUILDING_FAST, TODAY_READINESS_LOAD_RAMPING_DOWN,
        TODAY_READINESS_LOAD_SPIKING, TODAY_READINESS_LOAD_SWEET_SPOT,
        TODAY_READINESS_MONOTONY_WATCH, TODAY_READINESS_MORE_NIGHTS,
        TODAY_READINESS_NORMAL_RANGE, TODAY_READINESS_PRIMED, TODAY_READINESS_PRIMED_SUMMARY,
        TODAY_READINESS_RESP_BAD, TODAY_READINESS_RESP_WATCH,
        TODAY_READINESS_RHR_BAD, TODAY_READINESS_RHR_GOOD, TODAY_READINESS_RHR_WATCH,
        TODAY_READINESS_RUN_DOWN, TODAY_READINESS_RUN_DOWN_SUMMARY,
        TODAY_READINESS_SIGNAL_HRV, TODAY_READINESS_SIGNAL_RESPIRATORY,
        TODAY_READINESS_SIGNAL_RESTING_HR, TODAY_READINESS_SIGNAL_TRAINING_LOAD,
        TODAY_READINESS_SIGNAL_TRAINING_VARIETY, TODAY_READINESS_STRAINED,
        TODAY_READINESS_STRAINED_SUMMARY, TODAY_READINESS_TITLE,
        TODAY_READINESS_WEAR_FOR_NIGHTS,
    }

    sealed interface Evidence {
        data class MetricVsBaseline(
            val value: Double,
            val baseline: Double,
            val decimals: Int,
            val unit: MetricUnit,
        ) : Evidence
        data class Monotony(val value: Double) : Evidence
        data class TrainingLoad(val acute: Double, val chronic: Double) : Evidence
    }

    data class Signal(
        val key: String,            // "hrv" | "rhr" | "respRate" | "acwr" | "monotony"
        val labelRes: Copy,
        val detailRes: Copy,
        val flag: Flag,
        // The numbers behind the signal, e.g. "48 vs 55 ms" or "7d 12.1 / 28d 9.4". Optional and
        // backward-compatible (defaults null); rendered as a small caption under the signal in the UI.
        val evidence: Evidence? = null,
        /** The shared core's own wording (CORE-ONLY-PLAN); when set, the card shows these instead of the copy ids. */
        val labelText: String? = null,
        val detailText: String? = null,
        val evidenceText: String? = null,
    )

    data class Readiness(
        val level: Level,
        val headlineRes: Copy,
        val summaryRes: Copy,
        val signals: List<Signal>,
        /** Acute:chronic workload ratio (null if not enough strain history). */
        val acwr: Double?,
        /** Foster training monotony over the last week (null if not enough strain history). */
        val monotony: Double?,
        /**
         * How much history backs this read (HRV/RHR baseline density) — so the card can show
         * calibrating / building / solid instead of a confident number off a 7-night baseline.
         * Defaults to CALIBRATING to match Swift's default init parameter.
         */
        val confidence: ScoreConfidence = ScoreConfidence.CALIBRATING,
        /** The shared core's headline and summary; when set, the card shows these. */
        val headlineText: String? = null,
        val summaryText: String? = null,
    )

    // MARK: Entry point

    /**
     * Evaluate readiness from daily metrics through the shared core (`math.readiness`, as iOS). [days] may be in
     * any order; the most recent day is treated as "today" unless [today] (a YYYY-MM-DD string) is given. Without
     * an answer from the core (no core in the build, or the call failed) the card reads "insufficient": the Kotlin
     * copy of the synthesis is gone with the Kotlin scoring (decisions 2026-12-17).
     */
    fun evaluate(days: List<DailyMetric>, today: String? = null): Readiness =
        com.noop.core.CoreMath.readiness(days, today) ?: Readiness(
            level = Level.INSUFFICIENT,
            headlineRes = Copy.TODAY_READINESS_TITLE,
            summaryRes = Copy.TODAY_READINESS_WEAR_FOR_NIGHTS,
            signals = emptyList(), acwr = null, monotony = null,
        )
}
