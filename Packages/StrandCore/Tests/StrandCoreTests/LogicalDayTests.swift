import XCTest
import StrandCore
import WhoopStore

/// The one day boundary (`LogicalDay`, 04:00): what a drink, a meal and a copied meal count to. The cycle page's day
/// is pinned in `NoopCoreTests.CoreCycleTests`, beside the read it goes through.
final class LogicalDayTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.gregorianForDayKeys.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testTheDayRollsAt4AM() {
        XCTAssertEqual(LogicalDay.key(at(11, 1, 30)), "2026-11-10")
        XCTAssertEqual(LogicalDay.key(at(11, 3, 59)), "2026-11-10")
        XCTAssertEqual(LogicalDay.key(at(11, 4, 30)), "2026-11-11")
        XCTAssertEqual(LogicalDay.key(at(10, 23, 50)), "2026-11-10")
    }

    func testADrinkAt0130CountsToTheEveningBeforeAndOneAt0430ToTheNewDay() {
        XCTAssertEqual(HydrationRead.day(of: at(11, 1, 30)), "2026-11-10")
        XCTAssertEqual(HydrationRead.day(of: at(11, 4, 30)), "2026-11-11")
    }

    func testTheWaterHistoryEndsOnTheLogicalToday() async throws {
        let store = try await WhoopStore.inMemory()
        // A drink logged at 01:30 on the 11th is stored under the 10th, the day it is shown on.
        _ = try await store.upsertMetricSeries([.init(day: HydrationRead.day(of: at(11, 1, 30)), key: HydrationRead.manualKey,
                                                      value: 250)], deviceId: HydrationRead.sourceId)
        let night = await HydrationRead.history(store: store, days: 2, now: at(11, 2))
        XCTAssertEqual(night.map(\.day), ["2026-11-09", "2026-11-10"])
        XCTAssertEqual(night.map(\.value), [0, 250])
        let morning = await HydrationRead.history(store: store, days: 2, now: at(11, 4, 30))
        XCTAssertEqual(morning.map(\.day), ["2026-11-10", "2026-11-11"])
        XCTAssertEqual(morning.map(\.value), [250, 0])
    }

    func testAMealAt2350StaysOnItsDayAndASnackAfterMidnightJoinsIt() {
        let dinner = FoodLog.quickEntry(name: "Dinner", kcal: 700, at: at(10, 23, 50))
        XCTAssertEqual(dinner.day, "2026-11-10")
        let snack = FoodLog.quickEntry(name: "Snack", kcal: 150, at: at(11, 0, 30))
        XCTAssertEqual(snack.day, "2026-11-10")
        let morning = FoodLog.quickEntry(name: "Breakfast", kcal: 400, at: at(11, 7))
        XCTAssertEqual(morning.day, "2026-11-11")
        // Moving an entry's time moves its day by the same rule.
        XCTAssertEqual(FoodLog.edited(morning, at: at(11, 1)).day, "2026-11-10")
        XCTAssertEqual(FoodLog.edited(snack, grams: nil).day, "2026-11-10")
    }

    func testAMomentOnALogicalDayPutsTheSmallHoursAfterIt() {
        XCTAssertEqual(LogicalDay.moment(onDay: "2026-11-10", timeOf: at(3, 19)), at(10, 19))
        XCTAssertEqual(LogicalDay.moment(onDay: "2026-11-10", timeOf: at(3, 0, 30)), at(11, 0, 30))
        XCTAssertNil(LogicalDay.moment(onDay: "not a day", timeOf: at(3, 12)))
    }

    func testACopiedLateSnackLandsOnTheChosenDay() {
        let snack = FoodLog.quickEntry(name: "Snack", kcal: 150, at: at(11, 0, 30))
        let dinner = FoodLog.quickEntry(name: "Dinner", kcal: 700, at: at(10, 19))
        let copies = FoodLog.copies(of: [dinner, snack], toDays: ["2026-11-14"])
        XCTAssertEqual(copies.map(\.day), ["2026-11-14", "2026-11-14"])
        XCTAssertEqual(copies.map(\.loggedAt), [Int(at(14, 19).timeIntervalSince1970), Int(at(15, 0, 30).timeIntervalSince1970)])
    }

    func testAMealAddedInTheSmallHoursIsAddedToTheEveningBefore() {
        // At 01:00 the evening before is still today, so a snack added from its empty meal is eaten now.
        let slot = FoodAddSlot.empty(.snack, day: "2026-11-10", now: at(11, 1))
        XCTAssertEqual(slot.at, at(11, 1))
        XCTAssertEqual(FoodLog.day(of: slot.at), "2026-11-10")
    }
}
