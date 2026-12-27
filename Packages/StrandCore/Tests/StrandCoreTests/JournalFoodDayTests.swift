import XCTest
@testable import StrandCore
import WhoopStore

/// The journal's food answers from the food log (plan "Topf aus Zutaten", Q13): group A on every day with food,
/// only yes or an amount; group B only on a complete day (`FoodDayComplete`), yes or no. The groups come from the
/// nutrition score's own resolver, so the journal and the score cannot place a food differently.
final class JournalFoodDayTests: XCTestCase {
    private let day = "2026-12-10"
    private var noon: Int { Int(WeightSeries.date(forDay: day)!.timeIntervalSince1970) + 12 * 3600 }

    private func entry(_ id: String, _ name: String, grams: Double, per100: FoodNutrientValues, at: Int? = nil) -> FoodLogEntry {
        var totals: FoodNutrientValues = [:]
        for (k, v) in per100 { totals[k] = v * grams / 100 }
        return FoodLogEntry(id: UUID().uuidString, loggedAt: at ?? noon, day: day, meal: nil, foodId: id, name: name,
                            grams: grams, per100g: per100, totals: totals, origin: .search, createdAt: 0, updatedAt: 0)
    }

    private func answers(_ entries: [FoodLogEntry], complete: Bool, onset: Int? = nil,
                         facts: [String: FoodScore.FoodFacts] = [:]) -> JournalFoodDay.Answers {
        JournalFoodDay.answers(entries, facts: facts, complete: complete, sleepOnset: onset)
    }

    func testFruitAndVegetablesFromEightyGrams() {
        let carrot = entry("bls:G620100", "Karotte/Möhre, roh", grams: 50, per100: ["energy_kcal": 40])
        let apple = entry("bls:F110100", "Apfel, roh", grams: 30, per100: ["energy_kcal": 54])
        XCTAssertEqual(answers([carrot, apple], complete: false).yes.contains("fruit_veg"), true, "80 g is enough")
        let less = entry("bls:F110100", "Apfel, roh", grams: 29, per100: ["energy_kcal": 54])
        let a = answers([carrot, less], complete: true)
        XCTAssertFalse(a.yes.contains("fruit_veg"))
        XCTAssertFalse(a.no.contains("fruit_veg"), "79 g is never a healthy no either: group A only says yes")
    }

    func testPotatoesAndJuiceAreNotFruitAndVegetables() {
        let potato = entry("bls:K110100", "Kartoffel, roh", grams: 300, per100: ["energy_kcal": 70])
        let juice = entry("bls:F601100", "Orangensaft", grams: 200, per100: ["energy_kcal": 45])
        XCTAssertFalse(answers([potato, juice], complete: true).yes.contains("fruit_veg"))
    }

    func testMeatIncludesPoultryAndProcessedAndDairyAndFattyFish() {
        let chicken = entry("bls:V416100", "Hähnchen Brust, roh", grams: 200, per100: ["energy_kcal": 110])
        XCTAssertTrue(answers([chicken], complete: false).yes.contains("meat"))
        let ham = entry("bls:W210100", "Kochschinken", grams: 50, per100: ["energy_kcal": 120])
        XCTAssertTrue(answers([ham], complete: false).yes.contains("meat"))
        let skyr = entry("bls:M140100", "Skyr", grams: 150, per100: ["energy_kcal": 63])
        XCTAssertTrue(answers([skyr], complete: false).yes.contains("dairy"))
        let salmon = entry("bls:T410100", "Lachs, roh", grams: 120, per100: ["energy_kcal": 200, "fat_g": 13])
        XCTAssertTrue(answers([salmon], complete: false).yes.contains("fatty_fish"))
        let cod = entry("bls:T110100", "Kabeljau, roh", grams: 120, per100: ["energy_kcal": 77, "fat_g": 0.6])
        let lean = answers([cod], complete: true)
        XCTAssertFalse(lean.yes.contains("fatty_fish"))
        XCTAssertFalse(lean.no.contains("fatty_fish"))
        XCTAssertFalse(lean.yes.contains("meat"), "fish is not meat")
    }

    func testMacroGramsAndCountedCaloriesOnEveryDay() {
        let skyr = entry("bls:M140100", "Skyr", grams: 200, per100: ["energy_kcal": 63, "protein_g": 11, "fat_g": 0.2, "carbs_g": 4])
        let a = answers([skyr], complete: false)
        XCTAssertEqual(a.amounts["protein"] ?? 0, 22, accuracy: 1e-9)
        XCTAssertEqual(a.amounts["carbs"] ?? 0, 8, accuracy: 1e-9)
        XCTAssertTrue(a.yes.contains("counted_calories"))
    }

    func testFreeSugarSaysYesOnAnyDayAndNoOnlyOnACompleteOne() {
        let cola = entry("bls:N310100", "Cola", grams: 330, per100: ["energy_kcal": 42, "sugar_g": 10.6])
        XCTAssertTrue(answers([cola], complete: false).yes.contains("added_sugar"))
        let water = entry("bls:N110100", "Wasser", grams: 500, per100: ["energy_kcal": 0])
        let bread = entry("bls:B111100", "Weizenbrot", grams: 100, per100: ["energy_kcal": 250, "sugar_g": 3])
        XCTAssertFalse(answers([water, bread], complete: false).no.contains("added_sugar"), "an open day says no no")
        XCTAssertTrue(answers([water, bread], complete: true).no.contains("added_sugar"))
    }

    func testFibreAndProcessedOnlyOnACompleteDay() {
        let oats = entry("bls:C133000", "Haferflocken", grams: 300, per100: ["energy_kcal": 370, "fiber_g": 10])
        XCTAssertTrue(answers([oats], complete: true).yes.contains("fibre"))
        XCTAssertTrue(answers([oats], complete: false).yes.isDisjoint(with: ["fibre"]))
        let little = entry("bls:C133000", "Haferflocken", grams: 100, per100: ["energy_kcal": 370, "fiber_g": 10])
        XCTAssertTrue(answers([little], complete: true).no.contains("fibre"))
        XCTAssertFalse(answers([little], complete: false).no.contains("fibre"))

        // Processed: only where the class is known for most of the energy, the score's own rule.
        let unknown = answers([little], complete: true)
        XCTAssertFalse(unknown.yes.contains("avoided_processed") || unknown.no.contains("avoided_processed"))
        let bar = entry("own:bar", "Riegel", grams: 100, per100: ["energy_kcal": 400])
        let facts: [String: FoodScore.FoodFacts] = ["own:bar": .init(group: nil, nova: 4)]
        XCTAssertTrue(answers([bar], complete: true, facts: facts).no.contains("avoided_processed"))
        let apple = entry("own:apple", "Apfel", grams: 1_000, per100: ["energy_kcal": 54])
        let mostlyFresh: [String: FoodScore.FoodFacts] = ["own:bar": .init(group: nil, nova: 4), "own:apple": .init(group: nil, nova: 1)]
        let small = entry("own:bar", "Riegel", grams: 10, per100: ["energy_kcal": 400])
        XCTAssertTrue(answers([apple, small], complete: true, facts: mostlyFresh).yes.contains("avoided_processed"))
    }

    func testEatingWindowAndLastMealBeforeSleepOnACompleteDay() {
        let first = entry("bls:C133000", "Haferflocken", grams: 50, per100: ["energy_kcal": 370], at: noon - 2 * 3600)
        let last = entry("bls:F110100", "Apfel, roh", grams: 100, per100: ["energy_kcal": 54], at: noon + 5 * 3600)
        let onset = noon + 9 * 3600
        let a = answers([first, last], complete: true, onset: onset)
        XCTAssertTrue(a.yes.contains("intermittent_fasting"), "a 7 hour window")
        XCTAssertTrue(a.yes.contains("meals_daytime"), "4 hours before sleep")
        let late = entry("bls:F110100", "Apfel, roh", grams: 100, per100: ["energy_kcal": 54], at: onset - 3600)
        let b = answers([first, late], complete: true, onset: onset)
        XCTAssertTrue(b.no.contains("intermittent_fasting"))
        XCTAssertTrue(b.no.contains("meals_daytime"))
        let open = answers([first, late], complete: false, onset: onset)
        XCTAssertTrue(open.no.isEmpty, "an open day never says no")
        XCTAssertFalse(answers([first, last], complete: true, onset: nil).yes.contains("meals_daytime"),
                       "without a known sleep onset nothing is said")
    }

    /// The wearer's own answer wins over the food log's.
    func testTheWearersAnswerWins() {
        let carrot = entry("bls:G620100", "Karotte/Möhre, roh", grams: 200, per100: ["energy_kcal": 40])
        let events = JournalFoodDay.events([carrot], facts: [:], completeDays: [], onsets: [:], now: noon)
        let fromFood = events.filter { $0.behaviourId == "fruit_veg" }
        XCTAssertEqual(fromFood.count, 1)
        XCTAssertEqual(fromFood.first?.source, JournalEvent.Source.foodLog)
        let wearer = JournalEvent(behaviourId: "fruit_veg", day: fromFood[0].day, answer: false, createdTs: noon + 1, updatedTs: noon + 1)
        let observation = JournalObservations.combine(day: fromFood[0].day, id: "fruit_veg", events: fromFood + [wearer], legacy: nil)
        XCTAssertEqual(observation?.answer, false)
        XCTAssertEqual(observation?.provenance, .wearer)
    }

    /// A day with no food logged says nothing at all.
    func testNoFoodNoAnswers() {
        let events = JournalFoodDay.events([], facts: [:], completeDays: [day], onsets: [:], now: noon)
        XCTAssertTrue(events.isEmpty)
    }

    /// The pass writes them with the meals, replacing per day range, and the whole-history rebuild reaches days the
    /// daily pass never sees.
    func testTheRefreshWritesDayAnswersOverAnyRange() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
        let old = "2025-03-01"
        let at = Int(WeightSeries.date(forDay: old)!.timeIntervalSince1970) + 12 * 3600
        var carrot = entry("bls:G620100", "Karotte/Möhre, roh", grams: 200, per100: ["energy_kcal": 40], at: at)
        carrot.day = old
        _ = try await store.saveFoodLogEntries([carrot])
        await JournalSources.refreshFood(reader: reader, from: "2025-01-01", to: "2025-06-30",
                                         now: Date(timeIntervalSince1970: TimeInterval(at + 400 * 86_400)))
        let events = try await store.journalEvents(from: old, to: old)
        XCTAssertTrue(events.contains { $0.behaviourId == "fruit_veg" && $0.answer && $0.source == JournalEvent.Source.foodLog })
        XCTAssertTrue(events.contains { ["breakfast", "lunch", "dinner", "snacks"].contains($0.behaviourId) }, "\(events.map(\.behaviourId))")
    }

    /// A 00:30 snack is the evening's in the journal, and the evening's completeness counts it: the group B answers
    /// appear on that day and none on the calendar day after (review finding 7).
    func testALateSnackCountsForTheEveningsCompleteness() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
        func plate(_ day: String, kcal: Double, minutes: Int = 12 * 60) -> FoodLogEntry {
            let at = Int(StoreReader.localDay(fromKey: day)!.timeIntervalSince1970) + minutes * 60
            var e = entry("bls:G620100", "Karotte/Möhre, roh", grams: kcal * 100 / 40, per100: ["energy_kcal": 40], at: at)
            e.day = day
            return e
        }
        let history = (1...5).map { plate("2026-11-2\($0)", kcal: 2_000) }
        _ = try await store.saveFoodLogEntries(history + [plate("2026-11-28", kcal: 1_400),
                                                          plate("2026-11-29", kcal: 300, minutes: 30)])
        await JournalSources.refreshFood(reader: reader, from: "2026-11-27", to: "2026-11-29", now: WeightSeries.date(forDay: "2026-12-05")!,
                                         onsets: [:])
        let evening = try await store.journalEvents(from: "2026-11-28", to: "2026-11-28")
        XCTAssertTrue(evening.contains { $0.behaviourId == "fibre" }, "\(evening.map(\.behaviourId))")
        let after = try await store.journalEvents(from: "2026-11-29", to: "2026-11-29")
        XCTAssertTrue(after.isEmpty, "the snack is the evening's")
    }
}
