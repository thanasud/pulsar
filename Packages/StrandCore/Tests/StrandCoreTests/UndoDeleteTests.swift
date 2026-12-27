import XCTest
@testable import StrandCore
import WhoopStore

/// Decision 7 (2026-12-17): one undo bar for every delete, a confirmation only for a whole meal or several workouts;
/// the Food page hides a delete that waits on its bar exactly as `FoodPot.delete` will take it; and an amount read
/// off a photo stays marked as estimated in its saved entry.
final class UndoDeleteTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_762_600_000)
    private let oats = FoodItem(id: "bls:C133000", source: .bls, name: "Haferflocken",
                                per100g: NutrientAmounts([.energyKcal: 370, .proteinG: 13]))

    // MARK: Confirmation

    func testOnlyAWholeMealOrSeveralWorkoutsAreConfirmed() {
        XCTAssertTrue(UndoDelete.needsConfirmation(.meal, count: 2))
        XCTAssertFalse(UndoDelete.needsConfirmation(.meal, count: 1), "a meal of one dish is one entry")
        XCTAssertTrue(UndoDelete.needsConfirmation(.workout, count: 3))
        XCTAssertFalse(UndoDelete.needsConfirmation(.workout, count: 1))
        for kind in [UndoDelete.Kind.foodEntry, .weighIn, .journalIntake, .goalAnswer] {
            XCTAssertFalse(UndoDelete.needsConfirmation(kind, count: 5), "\(kind) goes straight to the bar")
        }
    }

    func testTheBarStandsLongerWithAScreenReader() {
        XCTAssertEqual(UndoDelete.duration(screenReader: false), 5)
        XCTAssertGreaterThan(UndoDelete.duration(screenReader: true), UndoDelete.duration(screenReader: false))
    }

    // MARK: Hiding a pending delete

    private func entry(_ id: String, kcal: Double, minute: Int, portion: String? = nil) -> FoodLogEntry {
        let loggedAt = Int(at.timeIntervalSince1970) + minute * 60
        return FoodLogEntry(id: id, loggedAt: loggedAt, day: "2025-11-08", meal: "breakfast", foodId: nil, name: id,
                            grams: 100, per100g: nil, totals: NutrientAmounts([.energyKcal: kcal]).stored,
                            origin: .search, recipeId: portion == nil ? nil : "pot", createdAt: loggedAt,
                            updatedAt: loggedAt, portionId: portion)
    }

    private func summary(_ entries: [FoodLogEntry]) -> FoodLog.DaySummary {
        FoodLog.DaySummary(day: "2025-11-08", entries: entries, meals: FoodLog.meals(entries),
                           totals: .sum(entries.map { NutrientAmounts(stored: $0.totals) }))
    }

    func testAHiddenEntryLeavesTheMealsAndTheTotals() {
        let day = summary([entry("oats", kcal: 300, minute: 0), entry("milk", kcal: 100, minute: 1)])
        let hidden = FoodLog.hiding(["oats"], in: day)
        XCTAssertEqual(hidden.entries.map(\.id), ["milk"])
        XCTAssertEqual(hidden.meals.flatMap(\.entries).map(\.id), ["milk"])
        XCTAssertEqual(hidden.totals[.energyKcal], 100)
    }

    func testHidingOneIngredientHidesItsWholePortion() {
        let day = summary([entry("rice", kcal: 200, minute: 0, portion: "p1"),
                           entry("beans", kcal: 150, minute: 0, portion: "p1"),
                           entry("apple", kcal: 50, minute: 2)])
        XCTAssertEqual(FoodLog.removalIds(["rice"], in: day.entries), ["rice", "beans"])
        let hidden = FoodLog.hiding(["rice"], in: day)
        XCTAssertEqual(hidden.entries.map(\.id), ["apple"])
        XCTAssertEqual(hidden.totals[.energyKcal], 50)
    }

    func testHidingNothingOnTheDayKeepsTheSummary() {
        let day = summary([entry("oats", kcal: 300, minute: 0)])
        XCTAssertEqual(FoodLog.hiding([], in: day), day)
        XCTAssertEqual(FoodLog.hiding(["elsewhere"], in: day), day)
    }

    // MARK: An amount from a photo

    func testAnAmountFromAPhotoIsMarkedOnItsEntry() async throws {
        let store = try await WhoopStore.inMemory()
        let logged = await FoodCartLog.log([.init(item: oats, grams: 60, amountEstimated: true),
                                            .init(item: oats, grams: 40)], at: at, meal: nil, store: store)
        XCTAssertEqual(logged?.entries.map { FoodEstimate.isAmountEstimated($0.estimatedKeys) }, [true, false])
        let stored = try await store.foodLogEntries(ids: logged?.entries.map(\.id) ?? [])
        XCTAssertEqual(stored.filter { FoodEstimate.isAmountEstimated($0.estimatedKeys) }.count, 1,
                       "the mark reaches the store, not only the reply")
    }

    func testANewAmountFromTheWearerRetiresTheMark() {
        var photo = FoodLog.entry(for: oats, grams: 60, at: at, origin: .search)
        photo.estimatedKeys = FoodEstimate.markingAmount(photo.estimatedKeys, estimated: true)
        XCTAssertTrue(FoodEstimate.isAmountEstimated(FoodLog.edited(photo, at: at.addingTimeInterval(60)).estimatedKeys),
                      "a new time keeps the estimated amount")
        XCTAssertFalse(FoodEstimate.isAmountEstimated(FoodLog.edited(photo, grams: 80).estimatedKeys))
    }

    func testACorrectedProductKeepsTheEntrysAmountMark() {
        var photo = FoodLog.entry(for: oats, grams: 60, at: at, origin: .search)
        photo.estimatedKeys = FoodEstimate.markingAmount(photo.estimatedKeys, estimated: true)
        var corrected = oats
        corrected.per100g[.proteinG] = 14
        let restated = FoodLog.restated(photo, from: corrected)
        XCTAssertEqual(restated.map { FoodEstimate.isAmountEstimated($0.estimatedKeys) }, true)
    }

    func testTheAmountMarkIsNotANutrientMark() {
        let keys = FoodEstimate.markingAmount(["ai:iron_mg"], estimated: true)
        XCTAssertEqual(Set(keys), ["ai:iron_mg", FoodEstimate.amountMark])
        XCTAssertFalse(FoodNutrient.allCases.contains { keys.contains($0.rawValue) })
        XCTAssertEqual(FoodEstimate.markingAmount(keys, estimated: false), ["ai:iron_mg"])
    }
}
