import XCTest
@testable import StrandDesign

/// The widgets' day rolls at 04:00 like the app's: until then the evening's figures are still today's.
final class WidgetDayTests: XCTestCase {
    private func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: identifier)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ text: String, _ calendar: Calendar) -> Date {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text)!
    }

    func testTheSmallHoursBelongToTheEveningBefore() {
        let c = calendar("Europe/Berlin")
        XCTAssertEqual(WidgetDay.key(at("2026-12-22 23:59", c), calendar: c), "2026-12-22")
        XCTAssertEqual(WidgetDay.key(at("2026-12-23 00:00", c), calendar: c), "2026-12-22")
        XCTAssertEqual(WidgetDay.key(at("2026-12-23 03:59", c), calendar: c), "2026-12-22")
        XCTAssertEqual(WidgetDay.key(at("2026-12-23 04:00", c), calendar: c), "2026-12-23")
    }

    /// The wall clock decides on the nights the clocks change, not four hours of seconds.
    func testTheClockChangeNightsRollAtFourOnTheWall() {
        let c = calendar("Europe/Berlin")
        XCTAssertEqual(WidgetDay.key(at("2026-03-29 04:10", c), calendar: c), "2026-03-29")
        XCTAssertEqual(WidgetDay.key(at("2026-10-25 03:30", c), calendar: c), "2026-10-24")
        XCTAssertEqual(WidgetDay.nextTurn(after: at("2026-03-28 22:00", c), calendar: c), at("2026-03-29 04:00", c))
        XCTAssertEqual(WidgetDay.nextTurn(after: at("2026-10-24 22:00", c), calendar: c), at("2026-10-25 04:00", c))
    }

    func testTheNextTurnIsTheComingFourOClock() {
        let c = calendar("America/New_York")
        XCTAssertEqual(WidgetDay.nextTurn(after: at("2026-12-23 01:00", c), calendar: c), at("2026-12-23 04:00", c))
        XCTAssertEqual(WidgetDay.nextTurn(after: at("2026-12-23 04:00", c), calendar: c), at("2026-12-24 04:00", c))
        XCTAssertEqual(WidgetDay.nextTurn(after: at("2026-12-23 18:00", c), calendar: c), at("2026-12-24 04:00", c))
    }

    /// Stored keys are Gregorian whatever calendar the phone shows.
    func testAThaiCalendarKeepsTheStoredKeys() {
        let c = calendar("Asia/Bangkok", .buddhist)
        XCTAssertEqual(WidgetDay.key(at("2026-12-23 12:00", c), calendar: c), "2026-12-23")
    }
}
