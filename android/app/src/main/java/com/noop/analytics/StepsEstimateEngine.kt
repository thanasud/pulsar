package com.noop.analytics

import com.noop.data.GravitySample
import kotlin.math.sqrt

/**
 * Estimate daily steps for a WHOOP 4.0 from the strap's MOTION, calibrated per-user against a phone
 * step count (Apple Health / Health Connect). Byte-for-byte twin of the Swift StepsEstimateEngine.
 *
 * WHY A CALIBRATED ESTIMATE, NOT A PEDOMETER. A WHOOP 4.0 does not send a step count over BLE, and the
 * gravity data we DO get is sparse (~one vector per stored record, ~minute granularity) — far below the
 * ~25–50 Hz a true step counter needs to see footfalls. So we cannot count steps. We CAN measure movement
 * VOLUME (how much the gravity vector moved over the day) and map it to steps with a coefficient learned
 * from days where the phone ALSO counted steps. The output is always framed as an estimate.
 *
 * THE MODEL. `steps ≈ k · motionIntensity`, through-origin. `k` (steps per unit of motion) is the only free
 * parameter and is PERSONAL (wrist placement, gait, how the strap rides) — hence calibrated per user, not a
 * global constant. We fit `k` robustly (a MOTION-WEIGHTED median of per-day steps/motion ratios) so one odd
 * day can't drag it AND high-activity days drive the fit (#682): a busy 15,000-step day pins the ratio far
 * more reliably than a near-still 500-step day, so motion VOLUME votes, not every day equally. A user with no
 * phone step history can set `k` by hand with the calibration slider.
 */
object StepsEstimateEngine {
    /** Fewest calibration days (each with both motion and a reference step count) before we trust an auto-fit `k`. */
    const val MIN_CALIBRATION_DAYS = 3
    /** A day must move at least this much (summed gravity-delta) to enter the fit / produce an estimate. */
    const val MIN_MOTION_FOR_FIT = 1.0
    /** Sanity clamp on a daily estimate. */
    const val MAX_DAILY_STEPS = 60_000

    /** The fitted (or manually-set) personal model. */
    data class Calibration(
        val coefficient: Double,
        /** How many usable auto-fit days exist alongside this model (0 when none). */
        val sampleDays: Int,
        val confidence: Double,
        val manual: Boolean,
    )

    /**
     * A coarse confidence tier for the auto-fit, for a one-word badge on the steps tile/Settings. Derived
     * from the engine's 0–1 confidence by fixed thresholds so iOS + Android show the SAME word. A manual `k`
     * is reported as [HIGH] (the user asserted it). Mirror of Swift `ConfidenceTier`. (#760/#792)
     */
    enum class ConfidenceTier { LOW, MEDIUM, HIGH;

        companion object {
            /** 0–1 confidence → tier. < 0.34 low, < 0.67 medium, else high. Byte-identical to Swift. */
            fun from(confidence: Double): ConfidenceTier = when {
                confidence < 0.34 -> LOW
                confidence < 0.67 -> MEDIUM
                else -> HIGH
            }
        }
    }

    /**
     * A readable read-out of the calibration state, for the Today steps tile and the Settings section.
     * Pure data (no UI strings beyond a single short status line) so both surfaces stay in step.
     * Mirror of Swift `CalibrationStatus`.
     */
    sealed interface CalibrationStatus {
        sealed interface Headline {
            object Manual : Headline
            data class Calibrated(val sampleDays: Int) : Headline
            object ConnectPhoneSteps : Headline
            data class NeedMoreDays(val remaining: Int) : Headline
        }

        sealed interface Detail {
            data class Manual(val coefficient: Double) : Detail
            data class Calibrated(
                val coefficient: Double,
                val sampleDays: Int,
                val confidenceTier: ConfidenceTier,
            ) : Detail
            data class Calibrating(val have: Int, val need: Int) : Detail
        }

        /** True when an estimate can be produced right now (manual or a usable auto-fit). */
        val canEstimate: Boolean

        /** A short, honest one-liner for the tile/Settings. US-neutral, no em-dashes. */
        val headline: Headline

        /** The confidence tier for the steps estimate. [Calibrated] maps its 0–1 confidence; [Manual] is
         *  HIGH (asserted by the user); [NeedsMoreDays] is LOW. Mirror of Swift `confidenceTier`. (#760/#792) */
        val confidenceTier: ConfidenceTier

        /** The personal coefficient `k` in force, or null when none is fit/set yet. Mirror of Swift
         *  `coefficient`. (#760/#792) */
        val coefficientOrNull: Double?

        /** A denser status line (numbers, vs the plain-English [headline]): confidence tier plus, when
         *  calibrated/manual, `k` and the day count, so a frozen or dashed steps tile self-explains. Mirror of
         *  Swift `detail`. (#760/#792) */
        val detail: Detail

        /** A manual `k` is in force. [sampleDays] = auto-fit days that exist alongside it (informational). */
        data class Manual(val coefficient: Double, val sampleDays: Int) : CalibrationStatus {
            override val canEstimate: Boolean get() = true
            override val headline: Headline get() = Headline.Manual
            override val confidenceTier: ConfidenceTier get() = ConfidenceTier.HIGH
            override val coefficientOrNull: Double get() = coefficient
            override val detail: Detail get() = Detail.Manual(coefficient)
        }

        /** Enough overlapping days fit an auto coefficient. Carries the fit and its 0–1 confidence. */
        data class Calibrated(val coefficient: Double, val sampleDays: Int, val confidence: Double) : CalibrationStatus {
            override val canEstimate: Boolean get() = true
            override val headline: Headline get() = Headline.Calibrated(sampleDays)
            override val confidenceTier: ConfidenceTier get() = ConfidenceTier.from(confidence)
            override val coefficientOrNull: Double get() = coefficient
            override val detail: Detail
                get() = Detail.Calibrated(coefficient, sampleDays, ConfidenceTier.from(confidence))
        }

        /** Not yet calibrated: [have] overlapping phone-counted days out of [need]. */
        data class NeedsMoreDays(val have: Int, val need: Int) : CalibrationStatus {
            override val canEstimate: Boolean get() = false
            override val headline: Headline
                get() {
                    // #589 follow-up: have == 0 means NO day yet had BOTH strap motion and a phone-counted step
                    // total. A WHOOP 4.0 always streams motion, so on a 4.0 this is really "no phone step source
                    // connected" - the "Need N more days" countdown would never advance (no day will ever gain a
                    // phone step count). Say what actually unblocks it instead of a frozen counter.
                    if (have == 0) {
                        return Headline.ConnectPhoneSteps
                    }
                    val more = maxOf(0, need - have)
                    return Headline.NeedMoreDays(more)
                }
            override val confidenceTier: ConfidenceTier get() = ConfidenceTier.LOW
            override val coefficientOrNull: Double? get() = null
            override val detail: Detail get() = Detail.Calibrating(minOf(have, need), need)
        }
    }

    /** Format the steps coefficient `k` to one decimal place for the status line (US-neutral, locale-free so
     *  iOS + Android match byte-for-byte). Mirror of Swift `formatK`. (#760/#792) */
    internal fun formatK(k: Double): String = String.format(java.util.Locale.getDefault(), "%.1f", k)

    /**
     * Total daily MOTION INTENSITY = sum of per-record gravity-vector deltas (L2 magnitude of the change
     * between consecutive samples). Movement VOLUME over the day — the same proxy the sleep stager uses for
     * stillness, integrated. (Mirror of Swift dayMotionIntensity.)
     */
    fun dayMotionIntensity(grav: List<GravitySample>): Double {
        if (grav.size < 2) return 0.0
        var total = 0.0
        var prev = grav[0]
        for (i in 1 until grav.size) {
            val r = grav[i]
            val dx = prev.x - r.x; val dy = prev.y - r.y; val dz = prev.z - r.z
            total += sqrt(dx * dx + dy * dy + dz * dz)
            prev = r
        }
        return total
    }

    /**
     * Estimated steps for a day from its motion volume and the personal calibration. null below
     * MIN_MOTION_FOR_FIT (too little to say) — the UI then shows "—", never a fake 0.
     */
    fun estimate(motion: Double, calibration: Calibration): Int? {
        if (motion < MIN_MOTION_FOR_FIT || calibration.coefficient <= 0) return null
        return Math.round(motion * calibration.coefficient).toInt().coerceIn(0, MAX_DAILY_STEPS)
    }
}
