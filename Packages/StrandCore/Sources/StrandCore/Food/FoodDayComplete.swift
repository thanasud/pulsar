import Foundation
import WhoopStore

/// Whether a day's intake is complete (plan "Topf aus Zutaten", N6, 2026-12-16). The switch "day complete" is
/// gone from both platforms. A day counts once it is over and
/// - its intake is a whole-day total: imported (Apple Health, Health Connect, a CSV file) or typed by the wearer,
///   a typed "ate nothing" included (review 2026-12-16, finding 1), or
/// - its food log reaches `share` of the usual intake (`FoodQuality.usualKcal`, the middle of the last logged days),
///   or of the calorie goal while there is no usual intake yet (`CalorieGoal`, kept in the core, D2); without either
///   it does not count.
/// A day the wearer marked by hand before keeps counting. Which lane answers a day is `NutritionReads`' own
/// precedence, so a food-log day over an import is the food log's.
///
/// The one resolver for every reader: the energy page's digestion and scale figures, the diet tracker, the scale
/// correction, the training food signals, the studio and the journal's day answers. A day that does not count never
/// gives a healthy answer anywhere; it only leaves things out. The journal asks with its own day (split at sleep
/// onset, `day:`), so a snack after midnight counts for the evening it belongs to (finding 7).
///
/// Analysis migration required: yes, on AI-41 (every derived value that read the marks is rebuilt).
public enum FoodDayComplete {
    /// The share of the usual intake a finished food-log day must reach (owner decision D1, 2026-12-16).
    public static let share = 0.8

    /// The complete days from `from` to `to`, both included. `entries` must reach back far enough for the usual
    /// intake (`FoodQuality.usualDays` logged days before `from`), keyed by the day they count for; `marked` are the
    /// days marked by hand, `wholeDays` the days whose intake is an imported or typed whole-day total.
    public static func days(entries: [FoodLogEntry], from: String, to: String, today: String, marked: Set<String>,
                            goalKcal: Double?, wholeDays: Set<String> = []) -> Set<String> {
        var out = Set(marked.filter { $0 >= from && $0 <= to })
        out.formUnion(wholeDays.filter { $0 >= from && $0 <= to && $0 < today })
        let byDay = Dictionary(grouping: entries, by: \.day)
        for (day, list) in byDay where day >= from && day <= to && day < today && !out.contains(day) {
            let kcal = list.reduce(0) { $0 + ($1.totals[FoodNutrient.energyKcal.rawValue] ?? 0) }
            guard kcal > 0, let usual = FoodQuality.usualKcal(entries: entries, before: day) ?? goalKcal.flatMap({ $0 > 0 ? $0 : nil })
            else { continue }
            if kcal >= share * usual - 1e-9 { out.insert(day) }
        }
        return out
    }

    /// How far back the entries are read for the usual intake: enough calendar days to find its logged days.
    static let lookBackDays = 60

    /// The complete days from `from` to `to`, read from the store. `goalKcal` overrides the stored calorie goal
    /// (`CalorieGoal`); `day` names the day an entry counts for, the calendar day it was logged on when nil.
    public static func days(store: WhoopStore, from: String, to: String, today: String = LogicalDay.key(Date()),
                            goalKcal: Double? = nil, day: ((FoodLogEntry) -> String)? = nil) async -> Set<String> {
        let start = FoodQuality.shifted(from, by: -lookBackDays, calendar: .current) ?? from
        // A day split elsewhere than midnight can take entries from the calendar day after it.
        let end = day == nil ? to : (FoodQuality.shifted(to, by: 1, calendar: .current) ?? to)
        var entries = (try? await store.foodLogEntries(from: start, to: end)) ?? []
        if let day { entries = entries.map { var e = $0; e.day = day($0); return e } }
        let marked = (try? await store.foodCompleteDays(from: from, to: to)) ?? []
        let whole = await NutritionReads.nutritionByDay(store: store, from: from, to: to, fields: [NutritionReads.caloriesKey])
            .values.filter { n in
                guard let source = n.caloriesSource, source != .foodLog else { return false }
                return (n.calories ?? 0) > 0 || n.isConfirmedNoIntake
            }.map(\.day)
        let goal: Double?
        if let goalKcal { goal = goalKcal } else { goal = await CalorieGoal.kcal(store: store) }
        return days(entries: entries, from: from, to: to, today: today, marked: marked, goalKcal: goal,
                    wholeDays: Set(whole))
    }

    /// Whether one day is complete.
    public static func isComplete(store: WhoopStore, day: String, today: String = LogicalDay.key(Date()),
                                  goalKcal: Double? = nil) async -> Bool {
        await days(store: store, from: day, to: day, today: today, goalKcal: goalKcal).contains(day)
    }
}
