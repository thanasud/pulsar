import XCTest
@testable import StrandCore
import WhoopStore

/// "Day complete" is no longer a switch (plan "Topf aus Zutaten", N6): a day counts as completely logged once it is
/// over and its logged energy reaches 80 % of the usual intake (the calorie goal while there is no usual intake yet).
/// Days the wearer marked by hand before keep counting. One resolver; every reader asks it.
final class FoodDayCompleteTests: XCTestCase {
    private func entry(_ day: String, kcal: Double) -> FoodLogEntry {
        let totals: FoodNutrientValues = ["energy_kcal": kcal]
        return FoodLogEntry(id: UUID().uuidString, loggedAt: Int(WeightSeries.date(forDay: day)!.timeIntervalSince1970) + 12 * 3600,
                            day: day, meal: nil, foodId: "bls:X", name: "x", grams: 100, per100g: totals, totals: totals,
                            origin: .search, createdAt: 0, updatedAt: 0)
    }

    /// Five days of 2000 kcal before, so the usual intake is 2000.
    private var history: [FoodLogEntry] { (1...5).map { entry("2026-12-0\($0)", kcal: 2_000) } }

    func testADayOverWithEightyPercentOfTheUsualIntakeIsComplete() {
        let entries = history + [entry("2026-12-07", kcal: 1_600), entry("2026-12-08", kcal: 1_599)]
        let days = FoodDayComplete.days(entries: entries, from: "2026-12-07", to: "2026-12-08", today: "2026-12-10",
                                        marked: [], goalKcal: nil)
        XCTAssertEqual(days, ["2026-12-07"], "1600 of 2000 is 80 %, 1599 is not")
    }

    func testTodayIsNeverCompleteYet() {
        let entries = history + [entry("2026-12-10", kcal: 3_000)]
        XCTAssertTrue(FoodDayComplete.days(entries: entries, from: "2026-12-10", to: "2026-12-10", today: "2026-12-10",
                                           marked: [], goalKcal: nil).isEmpty)
    }

    func testWithoutAUsualIntakeTheGoalDecidesAndWithoutAGoalNothingIs() {
        let entries = [entry("2026-12-07", kcal: 1_700)]
        XCTAssertEqual(FoodDayComplete.days(entries: entries, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10",
                                            marked: [], goalKcal: 2_000), ["2026-12-07"])
        XCTAssertTrue(FoodDayComplete.days(entries: entries, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10",
                                           marked: [], goalKcal: nil).isEmpty)
    }

    func testAnOldMarkStillCountsEvenOnAThinDay() {
        let entries = history + [entry("2026-12-07", kcal: 500)]
        XCTAssertEqual(FoodDayComplete.days(entries: entries, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10",
                                            marked: ["2026-12-07"], goalKcal: nil), ["2026-12-07"])
    }

    func testADayWithNothingLoggedIsNeverComplete() {
        XCTAssertTrue(FoodDayComplete.days(entries: history, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10",
                                           marked: [], goalKcal: 2_000).isEmpty)
    }

    func testTheStoreReadsMarksAndEntries() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.saveFoodLogEntries(history + [entry("2026-12-07", kcal: 1_900), entry("2026-12-08", kcal: 100)])
        try await store.setFoodDayComplete("2026-12-08", true)
        let days = await FoodDayComplete.days(store: store, from: "2026-12-06", to: "2026-12-09", today: "2026-12-10")
        XCTAssertEqual(days, ["2026-12-07", "2026-12-08"])
        let one = await FoodDayComplete.isComplete(store: store, day: "2026-12-07", today: "2026-12-10")
        XCTAssertTrue(one)
    }

    /// A whole-day total from Apple Health, Health Connect, a CSV import or a typed day value is a complete day; only
    /// a food-log day is held to the 80 % rule (review finding 1). A typed "ate nothing" is a complete day too.
    func testAnImportedOrTypedWholeDayCountsAsComplete() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-07", key: NutritionReads.caloriesKey, value: 2_100)],
                                               deviceId: MetricResolver.appleHealthSource)
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-08", key: NutritionReads.caloriesKey, value: 1_800)],
                                               deviceId: NutritionReads.csvIntakeSource)
        let typed = await NutritionReads.recordManualNutrition(store: store, ManualNutritionEntry(
            day: "2026-12-09", calories: 0, proteinG: nil, carbsG: nil, fatG: nil, isConfirmedNoIntake: true))
        XCTAssertTrue(typed)
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-10", key: NutritionReads.caloriesKey, value: 900)],
                                               deviceId: MetricResolver.healthConnectSource)
        let days = await FoodDayComplete.days(store: store, from: "2026-12-06", to: "2026-12-10", today: "2026-12-10")
        XCTAssertEqual(days, ["2026-12-07", "2026-12-08", "2026-12-09"], "today stays open, also when imported")
    }

    /// A food-log day over an imported total is the food log's, held to the 80 % rule.
    func testAFoodLogDayOverAnImportIsHeldToTheRule() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.saveFoodLogEntries(history + [entry("2026-12-07", kcal: 300)])
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-07", key: NutritionReads.caloriesKey, value: 2_100)],
                                               deviceId: MetricResolver.appleHealthSource)
        let days = await FoodDayComplete.days(store: store, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10")
        XCTAssertTrue(days.isEmpty)
    }

    /// The calorie goal comes from the core when the caller passes none (owner decision D2).
    func testTheStoredGoalIsTheFallback() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.saveFoodLogEntries([entry("2026-12-07", kcal: 1_700)])
        let without = await FoodDayComplete.days(store: store, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10")
        XCTAssertTrue(without.isEmpty)
        let set = await CalorieGoal.set(store: store, kcal: 2_000)
        XCTAssertTrue(set)
        let stored = await CalorieGoal.kcal(store: store)
        XCTAssertEqual(stored, 2_000)
        let with = await FoodDayComplete.days(store: store, from: "2026-12-07", to: "2026-12-07", today: "2026-12-10")
        XCTAssertEqual(with, ["2026-12-07"])
    }

    /// The journal splits its days at sleep onset (04:00 without one), so a 00:30 snack belongs to the evening
    /// before. Completeness is judged on the same days (review finding 7).
    func testCompletenessFollowsTheDayDefinitionItIsAskedWith() async throws {
        let store = try await WhoopStore.inMemory()
        var snack = entry("2026-12-08", kcal: 300)
        snack.loggedAt = Int(StoreReader.localDay(fromKey: "2026-12-08")!.timeIntervalSince1970) + 30 * 60
        _ = try await store.saveFoodLogEntries(history + [entry("2026-12-07", kcal: 1_400), snack])
        let byCalendar = await FoodDayComplete.days(store: store, from: "2026-12-07", to: "2026-12-08", today: "2026-12-10")
        XCTAssertTrue(byCalendar.isEmpty, "1400 of 2000 alone is not enough")
        let byJournal = await FoodDayComplete.days(store: store, from: "2026-12-07", to: "2026-12-08", today: "2026-12-10",
                                                   day: { JournalSources.day($0.loggedAt, onsets: [:]) })
        XCTAssertEqual(byJournal, ["2026-12-07"], "with the 00:30 snack the evening reaches 1700")
    }

    /// The platform's value is taken over once; after that the core's answers, also a cleared goal.
    func testTheCalorieGoalIsAdoptedOnceFromThePlatform() async throws {
        let store = try await WhoopStore.inMemory()
        let first = await CalorieGoal.read(store: store, adopting: 2_300)
        XCTAssertEqual(first, 2_300)
        let again = await CalorieGoal.read(store: store, adopting: 1_900)
        XCTAssertEqual(again, 2_300, "adopted once only")
        let cleared0 = await CalorieGoal.set(store: store, kcal: 0)
        XCTAssertTrue(cleared0)
        let cleared = await CalorieGoal.read(store: store, adopting: 2_300)
        XCTAssertNil(cleared, "a cleared goal stays cleared")
        let none = try await WhoopStore.inMemory()
        let nothing = await CalorieGoal.read(store: none, adopting: 0)
        XCTAssertNil(nothing)
        let stored = await CalorieGoal.stored(store: none)
        XCTAssertEqual(stored, 0, "nothing to adopt is adopted as no goal")
    }
}
