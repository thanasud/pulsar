import Foundation

/// Which of the wearer's own goal settings act, and what a diet plan leaves behind when it ends (reported by a
/// tester on 2026-12-21, owner decision the same day).
///
/// `FoodTargets.dayGoal` reads the diet plan first. While a plan is set, the fixed calorie goal, the macro split and
/// the energy plan's weekly rate therefore change nothing, so a screen that kept offering them showed settings that
/// did nothing. Both platforms ask this one place whether to show them, so the iPhone and Android cannot drift apart
/// again: until this change the iPhone hid the fixed goal under a plan and Android did not.
///
/// The settings are only hidden, never cleared: they act again once the plan ends, unless the wearer takes the plan's
/// last goal over as their own (`takeover`).
///
/// Analysis migration required: no. Nothing derived changes; only what a screen offers.
public enum FoodGoalAuthority {
    /// True while a diet plan sets the day's calories and macros.
    public static func planSetsGoals(_ plan: DietPlan?) -> Bool { plan != nil }

    /// The same for the stored plan (`DietPlan.storageKey`), as both platforms keep it.
    public static func planSetsGoals(planRaw: String?) -> Bool { planSetsGoals(DietPlan.decode(planRaw)) }

    /// The plan's pace in kilograms a week, negative while losing, as the plan resolves it (`DietTargets.resolve`):
    /// from today's weight, capped at the pace limit, and zero where the plan holds instead (maintaining,
    /// recomposition, or a deficit it refuses for the young, in pregnancy or when underweight). Asking the one resolver
    /// keeps this readout equal to the plan page's. The burn does not change the pace, so a nominal one is passed.
    public static func planKgPerWeek(_ plan: DietPlan, person: DietPerson) -> Double {
        DietTargets.resolve(plan, person: person, burnKcal: person.weightKg * 30).paceKgPerWeek
    }

    /// A plan's goal kept as the wearer's own when the plan ends: the calories as the fixed goal, the macros as the
    /// split in whole percent that add up to 100.
    public struct Takeover: Equatable, Sendable, Codable {
        public let kcal: Double
        public let proteinPercent: Double
        public let carbsPercent: Double
        public let fatPercent: Double
    }

    /// The takeover of a resolved plan: its average day (`DietTargets.Result.averageKcal`) and that day's macros,
    /// never one day's figure, which a training-day shift, an active day or a diet break moves. Nil without calories.
    public static func takeover(_ result: DietTargets.Result) -> Takeover? {
        takeover(kcal: result.averageKcal, proteinG: result.proteinG, carbsG: result.carbsG, fatG: result.fatG)
    }

    /// The same from the plan's figures, as Android hands them over. Macros count only when all three are given.
    /// Calories are rounded to 10 kcal; without macros the usual split (`FoodTargets.defaultSplit`) stands.
    public static func takeover(kcal: Double, proteinG: Double?, carbsG: Double?, fatG: Double?) -> Takeover? {
        guard kcal.isFinite, kcal > 0 else { return nil }
        let rounded = (kcal / 10).rounded() * 10
        let split = FoodTargets.defaultSplit
        let usual = Takeover(kcal: rounded, proteinPercent: split.protein, carbsPercent: split.carbs, fatPercent: split.fat)
        guard let proteinG, let carbsG, let fatG else { return usual }
        let energy = [proteinG * 4, carbsG * 4, fatG * 9].map { $0.isFinite ? max(0, $0) : 0 }
        let total = energy.reduce(0, +)
        guard total > 0 else { return usual }
        // Whole percent; the largest share takes what rounding left over, so the three always make 100.
        var shares = energy.map { ($0 / total * 100).rounded() }
        let largest = shares.indices.max { energy[$0] < energy[$1] } ?? 0
        shares[largest] += 100 - shares.reduce(0, +)
        return Takeover(kcal: rounded, proteinPercent: shares[0], carbsPercent: shares[1], fatPercent: shares[2])
    }
}
