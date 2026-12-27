#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The home-screen widgets' figures stay today's until the app's day rolls at 04:00, like the pages they come from.
final class WidgetDayRuleTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testFoodLoggedInTheEveningStaysUntilFour() {
        let food = WidgetFoodSnapshot(day: "2026-12-22", eatenKcal: 1_850, goalKcal: 2_300, proteinG: 120, carbsG: 180,
                                      fatG: 60, proteinGoal: nil, carbsGoal: nil, fatGoal: nil)
        XCTAssertTrue(food.isCurrent(at: at(22, 23), calendar: berlin))
        XCTAssertTrue(food.isCurrent(at: at(23, 0), calendar: berlin))
        XCTAssertTrue(food.isCurrent(at: at(23, 3), calendar: berlin))
        XCTAssertFalse(food.isCurrent(at: at(23, 4), calendar: berlin))
    }

    func testABriefIsTodaysUntilFourTheNextMorningAndThenNamesItsDay() {
        let brief = WidgetCoachBrief(text: "**Easy day.** Walk a little.", written: at(22, 7))
        XCTAssertTrue(brief.isToday(at: at(22, 20), calendar: berlin))
        XCTAssertTrue(brief.isToday(at: at(23, 2), calendar: berlin))
        XCTAssertFalse(brief.isToday(at: at(23, 7), calendar: berlin))
        XCTAssertFalse(WidgetCoachBrief(text: "No moment", written: nil).isToday(at: at(22, 20), calendar: berlin))
        XCTAssertEqual(brief.firstSentence, "Easy day.")
        let now = Date()
        XCTAssertNil(WidgetCoachBrief(text: "Now", written: now).age(at: now))
        XCTAssertNotNil(WidgetCoachBrief(text: "Old", written: now.addingTimeInterval(-3 * 86_400)).age(at: now))
    }

    func testTheFitnessFiguresAreOldOnlyOnceTheirDayIsOver() {
        var fitness = FitnessWidgetSnapshot.placeholder
        fitness.days = ["2026-12-21", "2026-12-22"]
        fitness.updated = at(22, 23)
        XCTAssertFalse(fitness.isStale(at: at(23, 1), calendar: berlin))
        XCTAssertTrue(fitness.isStale(at: at(23, 5), calendar: berlin))
        // Written at 03:00 with the new night already banked: its day is today's until the next 04:00 roll.
        fitness.days = ["2026-12-22", "2026-12-23"]
        fitness.updated = at(23, 3)
        XCTAssertFalse(fitness.isStale(at: at(23, 3), calendar: berlin))
        XCTAssertFalse(fitness.isStale(at: at(24, 3), calendar: berlin))
        XCTAssertTrue(fitness.isStale(at: at(24, 4), calendar: berlin))
    }
}
#endif
