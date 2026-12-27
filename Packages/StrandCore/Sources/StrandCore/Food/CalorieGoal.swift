import Foundation
import WhoopStore

/// The wearer's fixed calorie goal, kept in the core (owner decision 2026-12-16, D2). Until then each platform kept
/// it apart (UserDefaults on Apple, SharedPreferences on Android); now both read and write it here, in the database
/// every backup carries, and the core's own readers (`FoodDayComplete`) can fall back on it.
///
/// Zero means "follow the energy plan", as before. The first read from a platform hands over the value the
/// platform kept (`read(store:adopting:)`), once: from then on the stored value answers, also a zero. The platform
/// key stays only as the backup's echo (`settings.json` still carries `food.goal.kcal`, so a backup restores into
/// an older app too) and is never read again once the core holds a value.
///
/// Analysis migration required: no. Completeness already read a goal when one was passed; it now finds the same
/// goal itself, and the unshipped AI-41 rebuild reads it.
public enum CalorieGoal {
    /// The setting's canonical key, the same the platforms and the backup use.
    public static let key = FoodTargets.Keys.calories

    /// The range a fixed goal may take (`FoodTargets.calories(fixedKcal:plan:)`); anything else follows the plan.
    public static let range: ClosedRange<Double> = 800...10_000

    /// The fixed goal in kcal, nil when none is set (the plan's goal applies).
    public static func kcal(store: WhoopStore) async -> Double? {
        valid(await stored(store: store))
    }

    /// The stored value as written: nil while the core never held one, zero for "follow the plan".
    public static func stored(store: WhoopStore) async -> Double? {
        (try? await store.coreSetting(key)) ?? nil
    }

    /// The platforms' read: the stored goal, after taking over `adopting` (the value the platform kept before) the
    /// first time. Nil when no goal is set.
    public static func read(store: WhoopStore, adopting legacy: Double?) async -> Double? {
        if let value = await stored(store: store) { return valid(value) }
        let taken = valid(legacy) ?? 0
        try? await store.setCoreSetting(key, taken)
        return valid(taken)
    }

    /// Sets the fixed goal; zero (or anything outside `range`) clears it, so the plan's goal applies. True once the
    /// store reads back what was written.
    @discardableResult
    public static func set(store: WhoopStore, kcal: Double) async -> Bool {
        let value = valid(kcal) ?? 0
        guard (try? await store.setCoreSetting(key, value)) != nil else { return false }
        return await stored(store: store) == value
    }

    static func valid(_ kcal: Double?) -> Double? {
        guard let kcal, kcal.isFinite, range.contains(kcal) else { return nil }
        return kcal
    }
}
