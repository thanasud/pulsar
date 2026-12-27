import Foundation
import WhoopStore

// JournalFoodDay.swift — the journal's food questions answered from the food log (plan "Topf aus Zutaten", Q13,
// 2026-12-16).
//
// Group A, on every day with food logged, says only yes or an amount: fruit and vegetables (80 g or more), meat (red,
// processed or poultry), dairy, oily fish (fish with 5 g fat or more per 100 g), free sugar (10 g or more), the
// grams of protein, fat and carbohydrate, and that calories were counted. Group B speaks only on a complete day
// (`FoodDayComplete`), yes or no: fibre (30 g), little highly processed food (at most 10 % of the energy, only where
// the class is known for most of it, the score's own rule), no free sugar (under 10 g), an eating window of at most
// 8 hours, and the last meal 3 hours or more before sleep. Missing logging never yields a healthy answer: an open day
// says no "no". Cravings, keto, takeout and supplements stay the wearer's to answer.
//
// Foods are placed by the nutrition score's resolver (`FoodScore.groups`, `FoodScore.freeSugarShare`,
// `FoodScore.score`'s processed share) and the meal pictures' groups (`FoodGroupMotif`: dairy, fish, poultry), so the
// journal and the score cannot place one food two ways. The wearer's own answer wins in `JournalObservations`.
//
// Analysis migration required: yes (AI-41 rebuilds every day's answers from the whole food log, `.journalFood`).

public enum JournalFoodDay {
    public static let fruitVegMinG = 80.0
    public static let fibreMinG = 30.0
    public static let freeSugarMinG = 10.0
    public static let processedMaxShare = 0.10
    public static let eatingWindowMaxHours = 8.0
    public static let lastMealBeforeSleepHours = 3.0
    public static let oilyFishFatPer100G = 5.0

    /// What one day's food says.
    public struct Answers: Equatable, Sendable {
        public var yes: Set<String> = []
        public var no: Set<String> = []
        /// Grams of protein, fat and carbohydrate.
        public var amounts: [String: Double] = [:]
    }

    /// The answers for one journal day's entries. `complete` from `FoodDayComplete`; `sleepOnset` the night's onset
    /// after that day (unix seconds), nil when not known.
    public static func answers(_ entries: [FoodLogEntry], facts: [String: FoodScore.FoodFacts], complete: Bool,
                               sleepOnset: Int?) -> Answers {
        var out = Answers()
        let eaten = entries.filter { ($0.totals[FoodNutrient.energyKcal.rawValue] ?? 0) > 0 || ($0.grams ?? 0) > 0 }
        guard !eaten.isEmpty else { return out }

        // Group A.
        var fruitVegG = 0.0, freeSugarG = 0.0
        var total = NutrientAmounts()
        for entry in eaten {
            let amounts = NutrientAmounts(stored: entry.totals)
            total = total + amounts
            let info = entry.foodId.flatMap { facts[$0] }
            let placed = FoodScore.groups(of: entry, facts: facts)
            freeSugarG += (amounts[.sugarG] ?? 0) * FoodScore.freeSugarShare(entry, facts: info, groups: placed)
            let grams = entry.grams ?? 0
            for (group, share) in placed {
                switch group {
                case .vegetables, .fruit: fruitVegG += grams * share
                case .redMeat, .processedMeat: out.yes.insert("meat")
                default: break
                }
            }
            switch motif(entry, facts: info) {
            case .poultry, .meat: out.yes.insert("meat")
            case .dairy: out.yes.insert("dairy")
            case .fish where (entry.per100g?[FoodNutrient.fatG.rawValue] ?? 0) >= oilyFishFatPer100G:
                out.yes.insert("fatty_fish")
            default: break
            }
        }
        if fruitVegG >= fruitVegMinG - 1e-9 { out.yes.insert("fruit_veg") }
        if freeSugarG >= freeSugarMinG - 1e-9 { out.yes.insert("added_sugar") }
        for (id, nutrient) in [("protein", FoodNutrient.proteinG), ("fat", .fatG), ("carbs", .carbsG)] {
            if let grams = total[nutrient], grams > 0 { out.amounts[id] = grams }
        }
        if (total[.energyKcal] ?? 0) > 0 { out.yes.insert("counted_calories") }

        // Group B, only on a complete day.
        guard complete else { return out }
        out.insert((total[.fiberG] ?? 0) >= fibreMinG - 1e-9, "fibre")
        if freeSugarG < freeSugarMinG - 1e-9 { out.no.insert("added_sugar") }
        if let processed = FoodScore.score(eaten, days: 1, facts: facts, male: nil).processedShare {
            out.insert(processed <= processedMaxShare + 1e-9, "avoided_processed")
        }
        let times = eaten.filter { ($0.totals[FoodNutrient.energyKcal.rawValue] ?? 0) > 0 }.map(\.loggedAt)
        if let first = times.min(), let last = times.max() {
            out.insert(Double(last - first) <= eatingWindowMaxHours * 3_600, "intermittent_fasting")
            if let onset = sleepOnset, onset > last - 86_400 {
                out.insert(Double(onset - last) >= lastMealBeforeSleepHours * 3_600, "meals_daytime")
            }
        }
        return out
    }

    /// The meal-picture group of an entry: its BLS letter, else its stored group.
    static func motif(_ entry: FoodLogEntry, facts: FoodScore.FoodFacts?) -> FoodGroupMotif? {
        FoodGroupMotif.forFoodId(entry.foodId) ?? FoodGroupMotif.forGroup(facts?.group)
    }

    /// The day answers as journal events from the food log, one per behaviour and journal day. `completeDays` are
    /// journal days (`FoodDayComplete` asked with the journal's day, split at sleep onset); `onsets` the night onsets
    /// keyed by evening day.
    public static func events(_ entries: [FoodLogEntry], facts: [String: FoodScore.FoodFacts], completeDays: Set<String>,
                              onsets: [String: Int], now: Int) -> [JournalEvent] {
        let source = JournalEvent.Source.foodLog
        var out: [JournalEvent] = []
        let byDay = Dictionary(grouping: entries) { JournalSources.day($0.loggedAt, onsets: onsets) }
        for (day, list) in byDay.sorted(by: { $0.key < $1.key }) {
            let a = answers(list, facts: facts, complete: completeDays.contains(day), sleepOnset: onsets[day])
            let ts = list.map(\.loggedAt).max() ?? now
            func add(_ id: String, answer: Bool, amount: Double? = nil, unit: JournalUnit? = nil) {
                let external = "day:\(id):\(day)"
                out.append(JournalEvent(id: source + ":" + external, behaviourId: id, day: day, ts: ts, amount: amount,
                                        unit: unit?.rawValue, answer: answer, source: source, externalId: external,
                                        prefillOrigin: .data, createdTs: now, updatedTs: now))
            }
            for id in a.yes.sorted() { add(id, answer: true) }
            for id in a.no.sorted() where !a.yes.contains(id) { add(id, answer: false) }
            for (id, grams) in a.amounts.sorted(by: { $0.key < $1.key }) { add(id, answer: true, amount: grams, unit: .g) }
        }
        return out
    }
}

private extension JournalFoodDay.Answers {
    mutating func insert(_ yes: Bool, _ id: String) {
        if yes { self.yes.insert(id) } else { no.insert(id) }
    }
}
