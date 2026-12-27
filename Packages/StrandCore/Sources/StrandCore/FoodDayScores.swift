import Foundation
import WhoopStore

/// The Food page's day notes for a run of days, for the self-hosted push's `foodScore` stream (owner decision D6,
/// 2026-12-16, `docs/AGENT_BRIDGE.md`). It resolves each day through `FoodQuality.day` with the inputs the page
/// uses: the whole food log up to today, the facts of the wearer's own foods, the diet form's options and the
/// usual intake before the day. Nothing is stored; a corrected entry changes the next push's score.
public enum FoodDayScores {
    /// One note per day of `fromDay...toDay` that has one; a day with nothing or too little logged has none.
    /// `goalKcal` stands in for the usual intake while fewer than `FoodQuality.usualMinimumDays` days are logged
    /// before a day, as the calorie goal does on the page; nil leaves such a day ungated.
    public static func notes(store: WhoopStore, fromDay: String, toDay: String, today: String, male: Bool?,
                             options: FoodScore.Options, goalKcal: Double?,
                             calendar: Calendar = .current) async throws -> [FoodQuality.Note] {
        guard fromDay <= toDay else { return [] }
        let all = try await store.foodLogEntries(from: "2000-01-01", to: max(toDay, today))
        guard all.contains(where: { $0.day >= fromDay && $0.day <= toDay }) else { return [] }
        var facts: [String: FoodScore.FoodFacts] = [:]
        for id in Set(all.compactMap(\.foodId)) where !id.hasPrefix("bls:") {
            if let item = await FoodLibrary.item(store: store, id: id) { facts[id] = item.scoreFacts }
        }
        let days = Set(all.map(\.day).filter { $0 >= fromDay && $0 <= toDay }).sorted()
        return days.compactMap { day in
            let usual = FoodQuality.usualKcal(entries: all, before: day) ?? goalKcal
            return try? FoodQuality.day(day, entries: all, facts: facts, male: male, options: options,
                                        usualKcal: usual, today: today, calendar: calendar).get()
        }
    }
}
