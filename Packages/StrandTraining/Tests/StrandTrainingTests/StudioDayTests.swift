import XCTest
@testable import StrandTraining

/// Day arithmetic on "yyyy-MM-dd" strings answers only for real calendar days.
final class StudioDayTests: XCTestCase {
    func testRealDaysGiveTheirWeekdayAndDistance() {
        XCTAssertEqual(StudioDay.weekday("2026-12-14"), .monday)
        XCTAssertEqual(StudioDay.weekday("2028-02-29"), .tuesday, "2028 is a leap year")
        XCTAssertEqual(StudioDay.days(from: "2026-12-31", to: "2027-01-01"), 1)
        XCTAssertEqual(StudioDay.days(from: "2027-02-07", to: "2026-12-14"), -55)
    }

    func testDaysTheCalendarWouldRollOverAreNoDays() {
        for bad in ["2026-13-01", "2026-02-30", "2027-02-29", "2026-00-10", "2026-04-31", "2026-12-00"] {
            XCTAssertNil(StudioDay.weekday(bad), bad)
            XCTAssertNil(StudioDay.days(from: bad, to: "2026-12-14"), bad)
        }
    }

    func testTextThatIsNoDateIsNoDay() {
        for bad in ["", "14.12.2026", "2026-12", "2026-12-14-01", "soon"] {
            XCTAssertNil(StudioDay.weekday(bad), bad)
        }
    }
}
