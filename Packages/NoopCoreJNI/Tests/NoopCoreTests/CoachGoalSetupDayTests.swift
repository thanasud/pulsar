import XCTest
@testable import NoopCore

/// The goal setup tool reads the coach's `target_date` and `count_from`: only real calendar days count, never a day
/// the calendar would roll into the next month.
final class CoachGoalSetupDayTests: XCTestCase {
    func testARealDayIsItsNoon() throws {
        let date = try XCTUnwrap(AICoachEngine.parseSetupDay("2027-02-28"))
        let c = Calendar.autoupdatingCurrent.gregorianForDayKeys.dateComponents([.year, .month, .day, .hour], from: date)
        XCTAssertEqual([c.year, c.month, c.day, c.hour], [2027, 2, 28, 12])
        XCTAssertNotNil(AICoachEngine.parseSetupDay("2028-02-29"), "2028 is a leap year")
    }

    func testADayTheCalendarWouldRollIsNoDay() {
        for bad in ["2027-02-29", "2026-02-30", "2026-13-01", "2026-04-31", "2026-12-00", "2026-12", "next week"] {
            XCTAssertNil(AICoachEngine.parseSetupDay(bad), bad)
        }
    }
}
