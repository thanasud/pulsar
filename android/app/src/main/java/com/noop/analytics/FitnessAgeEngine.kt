package com.noop.analytics

// FitnessAgeEngine.kt — on-device "Fitness Age" from resting HR + activity + profile.
// Byte-for-byte mirror of Strand/Packages/StrandAnalytics/Sources/StrandAnalytics/FitnessAgeEngine.swift.
//
// INDEPENDENT implementation of published, peer-reviewed methods (NOT medical advice; a fitness
// comparison, never a "biological age"):
//   • VO₂max estimate: Nes et al. 2011 HUNT non-exercise model, WAIST-CIRCUMFERENCE variant — the
//     CONFIRMED original (Nes 2011 MSSE; coefficients reproduced verbatim in JAHA 2020 PMC7428991,
//     corroborated by CERG/NTNU). SEE ≈ 5.70 (men) / 5.14 (women). The circulating BMI-variant
//     coefficients could NOT be reliably confirmed against the original and are deliberately not used.
//   • Physical-activity index: HUNT1 PA-Q (Kurtze 2008), frequency×intensity×duration ∈ [0, 15];
//     reconstructed from NOOP's measured weekly signals.
//   • Fitness Age: invert the SAME Nes equation self-consistently — normative curve at population-
//     reference RHR and PA-index. The waist term cancels, so the headline number needs only
//     age/sex/RHR/PA, and an average-fitness person maps to their own age by construction.
object FitnessAgeEngine {
    const val seeMen = 5.70; const val seeWomen = 5.14

    const val minAge = 20.0; const val maxAge = 80.0

    /** Body-mass index from metric height/weight (used by callers; not required for Fitness Age). */
    fun bmi(weightKg: Double, heightCm: Double): Double {
        val m = heightCm / 100.0
        if (m <= 0) return 0.0
        return weightKg / (m * m)
    }

    /** Reconstruct the HUNT PA-index (0–15 = frequency×intensity×duration) from measured weekly
     *  aggregates. Bucket edges mirror the HUNT1 PA-Q response options (Kurtze 2008). */
    fun physicalActivityIndex(activeDaysPerWeek: Int, avgActiveMinutesPerDay: Double,
                              highIntensityFraction: Double): Double {
        val frequency = when {
            activeDaysPerWeek < 1 -> 0.0
            activeDaysPerWeek == 1 -> 0.5
            activeDaysPerWeek == 2 -> 1.0
            activeDaysPerWeek <= 4 -> 2.5
            else -> 5.0
        }
        val intensity = when {
            highIntensityFraction < 0.15 -> 1.0
            highIntensityFraction < 0.5 -> 2.0
            else -> 3.0
        }
        val duration = when {
            avgActiveMinutesPerDay < 15 -> 0.10
            avgActiveMinutesPerDay < 30 -> 0.38
            avgActiveMinutesPerDay < 60 -> 0.75
            else -> 1.0
        }
        if (frequency == 0.0) return 0.0
        return frequency * intensity * duration
    }

    // ── Readiness checklist (transparency: which inputs we have, grouped by what each unlocks) ──
    const val minCoverageDays = 4
    const val goodCoverageDays = 6

    /** Nights of resting-HR still needed before the headline can compute AT ALL — the countdown the
     *  not-ready card shows ("N more nights of wear…"). 0 once [minCoverageDays] is met. Assumes continued
     *  nightly wear. Shared with the iOS engine so both platforms show the same number. */
    fun nightsUntilReady(rhrDays: Int): Int = maxOf(0, minCoverageDays - rhrDays)

    private fun coverageStatus(days: Int, floor: Int): FitnessReadinessStatus = when {
        days >= goodCoverageDays -> FitnessReadinessStatus.SATISFIED
        days >= floor || days > 0 -> FitnessReadinessStatus.PARTIAL
        else -> FitnessReadinessStatus.MISSING
    }

    /** Build the readiness checklist + overall confidence. Weight/height/waist sit under the VO₂max
     *  role — they don't move the headline age (body term cancels). */
    fun assessReadiness(hasAge: Boolean, hasSex: Boolean, rhrDays: Int, activityDays: Int,
                        hasHeightWeight: Boolean, hasWaist: Boolean): FitnessAgeReadiness {
        val items = listOf(
            FitnessReadinessItem("age", "Your age",
                if (hasAge) FitnessReadinessStatus.SATISFIED else FitnessReadinessStatus.MISSING,
                required = true, role = FitnessReadinessRole.DRIVES_AGE,
                detail = if (hasAge) "Set" else "Add it in Settings"),
            FitnessReadinessItem("sex", "Biological sex",
                if (hasSex) FitnessReadinessStatus.SATISFIED else FitnessReadinessStatus.MISSING,
                required = true, role = FitnessReadinessRole.DRIVES_AGE,
                detail = if (hasSex) "Set" else "Add it in Settings"),
            FitnessReadinessItem("rhr", "Resting heart rate",
                coverageStatus(rhrDays, minCoverageDays), required = true,
                role = FitnessReadinessRole.DRIVES_AGE, detail = "$rhrDays of last 7 nights"),
            FitnessReadinessItem("activity", "Recent activity",
                coverageStatus(activityDays, minCoverageDays), required = false,
                role = FitnessReadinessRole.DRIVES_AGE, detail = "$activityDays of last 7 days"),
            FitnessReadinessItem("bodyMetrics", "Height & weight",
                if (hasHeightWeight) FitnessReadinessStatus.SATISFIED else FitnessReadinessStatus.MISSING,
                required = false, role = FitnessReadinessRole.UNLOCKS_VO2MAX,
                // Height/weight feed calories/BMI, not the VO₂max estimate (Nes uses waist; the Uth
                // fallback uses HR only). So neutral "Set" — never implying they gate or sharpen VO₂max.
                detail = if (hasHeightWeight) "Set" else "Add it in Settings"),
            FitnessReadinessItem("waist", "Waist (optional)",
                if (hasWaist) FitnessReadinessStatus.SATISFIED else FitnessReadinessStatus.MISSING,
                required = false, role = FitnessReadinessRole.UNLOCKS_VO2MAX,
                detail = if (hasWaist) "Sharpens VO₂max" else "Optional - sharpens VO₂max"),
        )
        val confidence = when {
            !hasAge || !hasSex || rhrDays < minCoverageDays -> FitnessAgeConfidence.NOT_READY
            rhrDays >= goodCoverageDays && activityDays >= goodCoverageDays -> FitnessAgeConfidence.READY
            else -> FitnessAgeConfidence.ESTIMATE
        }
        return FitnessAgeReadiness(items, confidence)
    }
}

enum class FitnessReadinessStatus { SATISFIED, PARTIAL, MISSING }
enum class FitnessReadinessRole { DRIVES_AGE, UNLOCKS_VO2MAX }
enum class FitnessAgeConfidence { READY, ESTIMATE, NOT_READY }

data class FitnessReadinessItem(
    val key: String,
    val label: String,
    val status: FitnessReadinessStatus,
    val required: Boolean,
    val role: FitnessReadinessRole,
    val detail: String,
)

data class FitnessAgeReadiness(
    val items: List<FitnessReadinessItem>,
    val confidence: FitnessAgeConfidence,
) {
    val canCompute: Boolean get() = confidence != FitnessAgeConfidence.NOT_READY
}

