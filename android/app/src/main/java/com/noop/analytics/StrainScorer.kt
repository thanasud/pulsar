package com.noop.analytics

import com.noop.data.HrSample

/*
 * StrainScorer.kt: cardiovascular load (NOOP "Effort") on a 0 to 100 logarithmic scale.
 *
 * The score itself comes from the shared core (`StrainScorer.swift` through `math.strain`), as on iOS. The Kotlin
 * copy of the TRIMP pipeline left Android with the Kotlin scoring (decisions 2026-12-17); this object keeps the scale
 * constants and the read-out helpers the screens use, and [strain] asks the core.
 */
object StrainScorer {
    // ---- Constants (strain.py) ----

    /** Top of the Effort scale (was 21.0 — rescaled to 0–100 for "Effort"). */
    const val maxStrain: Double = 100.0

    /** Top of WHOOP's Day Strain axis. Every inherited 0–21 value maps through [effortValueFromWhoopStrain]. */
    const val whoopMaxStrain: Double = 21.0

    /**
     * Map any value on WHOOP's 0–21 Day Strain axis onto NOOP's current 0–[maxStrain] Effort axis.
     * This is a value conversion rather than a one-off threshold constant so every range boundary
     * inherited from the 0–21 scale uses the same proportional mapping.
     * Swift twin: `StrainScorer.effortValue`. Multiplies by the pre-divided ratio so the result is
     * bit-identical to the importers' existing rescale of the same fact
     * (WhoopCsvImporter.DAY_STRAIN_TO_EFFORT_SCALE, Swift's dayStrainToEffortScale);
     * `value * maxStrain / whoopMaxStrain` disagrees with them by an ULP on about a quarter of inputs.
     */
    fun effortValueFromWhoopStrain(value: Double): Double = value * (maxStrain / whoopMaxStrain)

    /**
     * Logarithmic-map denominator D. Chosen so the Edwards daily ceiling
     * (top zone weight 5 sustained 24 h = 7200) maps to exactly maxStrain:
     * D = 7200 + 1 = 7201 makes ln(7201)/ln(7201) = 1, so the curve shape and
     * its saturation point are independent of maxStrain (the 21→100 rescale is a
     * pure linear scaling of the whole curve).
     */
    const val strainDenominator: Double = 7201.0

    const val defaultRestingHR: Double = 60.0

    /** TRIMP accumulation method. */
    enum class Method { EDWARDS, BANISTER }

    /**
     * The one Effort figure every read-out on Today must show (#1001).
     *
     * Effort has two sources. [stored] is the daily row, rewritten only when the heavy daily pass runs.
     * [live] is today's in-progress recompute over the raw HR stream (local midnight → now), which exists
     * precisely because the stored row lags — early in the day it still holds yesterday's Effort or a
     * stale 0.0 (#402). Past days have no live value and use the row.
     *
     * Taking the MAX rather than preferring [live] is not a tie-break: Effort accrues over a day and must
     * never visibly DROP. The live recompute can UNDER-read when today's HR is sparse, or when a logged
     * workout's load is not in the raw stream — a 5/MG user who trained in the morning had a real 38.3
     * replaced by a live 0 (#489/#506). Flooring at what is already earned is what stops that.
     *
     * Shared so the hero ring, the Key Metrics tile and the chart's edge badge cannot drift apart: they
     * each resolved Effort themselves, and only the ring knew about [live], so an active morning showed
     * 2.3 on the ring and 0.5 in the other two until the daily pass caught up (#1001).
     */
    fun effectiveEffort(live: Double?, stored: Double?): Double? {
        if (live == null) return stored
        if (stored == null) return live
        if (live == 0.0 && stored == 0.0) return 0.0
        return kotlin.math.max(live, stored)
    }

    /**
     * Cardiovascular Effort (0–100) from an HR series, scored by the shared core. APPROXIMATE.
     *
     * Returns null when the core finds too little data to trust the number (the sparse-strap path, #482), when
     * maxHR ≤ restingHR (invalid HRR), or when there is no core in the build.
     *
     * @param hr time-ordered [HrSample] list.
     * @param maxHR HRmax (bpm). Defaults to 220 − defaultAge when null.
     * @param restingHR resting HR (bpm) for the HRR denominator (default 60).
     * @param method [Method.EDWARDS] (default) or [Method.BANISTER].
     * @param sex "male"/"female" — selects the Banister coefficient (ignored by Edwards).
     * @param denominator log-map D (default [strainDenominator]).
     */
    fun strain(
        hr: List<HrSample>,
        maxHR: Double? = null,
        restingHR: Double = defaultRestingHR,
        method: Method = Method.EDWARDS,
        sex: String = "male",
        // null (the default) resolves to the denominator that BELONGS to [method] — Edwards' 7201, or
        // Banister's sex-dependent ceiling. Pass a value only to override.
        denominator: Double? = null,
        // Optional diagnostic sink. Null by default and the line is built ONLY when one is supplied, so a
        // scoring pass that nobody is watching pays nothing — which matters because a pass re-scores many
        // days. Callers hand this in for the day worth explaining, not for all of them.
        diag: ((String) -> Unit)? = null,
        day: String = "",
        // True when [hr] is one workout: its time below 50 % HRR counts, as the core's `.counted` scores it.
        // False (the default) scores a day, where it does not (#2438, `StrainScorer.LowIntensity.day`).
        workout: Boolean = false,
    ): Double? {
        // The shared core scores Effort with the fork's curve, as iOS does (`math.strain`). The Kotlin copy is gone
        // with the Kotlin scoring (decisions 2026-12-17): without the core there is no Effort. [method], [sex],
        // [denominator], [diag] and [day] are kept for the callers and no longer change the result.
        return com.noop.core.CoreMath.strain(hr, maxHR, restingHR, workout)?.value
    }
}
