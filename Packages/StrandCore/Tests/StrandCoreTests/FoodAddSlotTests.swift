import XCTest
import WhoopStore
@testable import StrandCore

/// Adding from a meal's own plus joins that meal, whatever the clock says.
final class FoodAddSlotTests: XCTestCase {
    private let calendar = Calendar.current.gregorianForDayKeys

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: hour, minute: minute))!
    }

    private func entry(_ id: String, at: Date, meal: FoodLog.MealKind? = nil) -> FoodLogEntry {
        var made = FoodLog.quickEntry(name: id, kcal: 100, at: at, meal: meal, id: id, now: at)
        made.createdAt = Int(at.timeIntervalSince1970)
        return made
    }

    func testAnAddedFoodJoinsAMealThatGoesByTime() {
        let logged = [entry("a", at: time(8)), entry("b", at: time(8, 20)), entry("c", at: time(12, 30))]
        let slot = FoodAddSlot.joining(FoodLog.meals(logged)[0])
        XCTAssertNil(slot.mark)
        var late = FoodLog.quickEntry(name: "late", kcal: 50, at: slot.at, meal: slot.mark, id: "late", now: time(20))
        late.createdAt = Int(time(20).timeIntervalSince1970)
        let meals = FoodLog.meals(logged + [late])
        XCTAssertEqual(meals.map(\.kind), [.breakfast, .lunch])
        XCTAssertEqual(meals[0].entries.map(\.id), ["a", "b", "late"])
    }

    func testAnAddedFoodJoinsAMarkedMeal() {
        let logged = [entry("a", at: time(11, 50), meal: .breakfast), entry("c", at: time(12, 30))]
        let slot = FoodAddSlot.joining(FoodLog.meals(logged)[0])
        XCTAssertEqual(slot.mark, .breakfast)
        let late = FoodLog.quickEntry(name: "late", kcal: 50, at: slot.at, meal: slot.mark, id: "late", now: time(20))
        XCTAssertEqual(FoodLog.meals(logged + [late]).map(\.entries.count), [2, 1])
    }

    func testAnEmptyMealIsEnteredAtItsHourAndNeverAheadOfNow() {
        let evening = time(20)
        XCTAssertEqual(FoodAddSlot.empty(.breakfast, day: "2026-12-03", now: evening).at, time(8))
        XCTAssertEqual(FoodAddSlot.empty(.dinner, day: "2026-12-03", now: evening).at, evening)
        XCTAssertEqual(FoodAddSlot.empty(.dinner, day: "2026-12-03", now: time(9)).at, time(9))
        XCTAssertEqual(FoodAddSlot.empty(.dinner, day: "2026-12-02", now: time(9)).at,
                       calendar.date(byAdding: .day, value: -1, to: time(19)))
    }

    func testTheEmptyMealsAreTheOnesWithNothingLogged() {
        let meals = FoodLog.meals([entry("a", at: time(8)), entry("c", at: time(12, 30))])
        XCTAssertEqual(FoodAddSlot.empties(meals: meals, day: "2026-12-03", now: time(13)).map(\.kind), [.dinner, .snack])
    }
}
