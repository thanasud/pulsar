import XCTest
import StrandCore

final class TimelineDayTests: XCTestCase {
    func testStepperAndPanEdgesStayAtLocalMidnight() throws {
        for (name, month, day, minutes) in [
            ("America/New_York", 3, 8, 1380), ("America/New_York", 11, 1, 1500),
            ("Australia/Lord_Howe", 4, 5, 1470), ("Australia/Lord_Howe", 10, 4, 1410),
            ("Asia/Qatar", 12, 31, 1440)
        ] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: name))
            let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: month, day: day)))
            let next = TimelineDay.start(start, offset: 1, calendar: cal)
            XCTAssertEqual(next.timeIntervalSince(start), Double(minutes * 60), name)
            XCTAssertEqual(TimelineDay.start(next, offset: -1, calendar: cal), start, name)
            XCTAssertEqual(TimelineDay.start(next, offset: -2, calendar: cal),
                           cal.date(byAdding: .day, value: -1, to: start), name)
        }
    }

    /// Santiago changes its clocks AT midnight: 6 September 2026 has no 00:00 (its day starts at 01:00), and
    /// 4 April 2026 runs 25 hours to a midnight that comes once. Stepping lands on each day's first instant both
    /// ways, so the stepper and the chart edges agree there too.
    func testAZoneWhoseMidnightIsSkippedOrRepeated() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let days: [[TimeInterval]] = [[1_788_580_800, 1_788_667_200, 1_788_750_000],   // 5, 6 (01:00), 7 Sep
                                      [1_775_271_600, 1_775_361_600, 1_775_448_000]]   // 4 (25 h), 5, 6 Apr
        for run in days {
            let starts = run.map { Date(timeIntervalSince1970: $0) }
            XCTAssertEqual(TimelineDay.start(starts[0], offset: 1, calendar: cal), starts[1])
            XCTAssertEqual(TimelineDay.start(starts[1], offset: 1, calendar: cal), starts[2])
            XCTAssertEqual(TimelineDay.start(starts[2], offset: -1, calendar: cal), starts[1])
            XCTAssertEqual(TimelineDay.start(starts[2], offset: -2, calendar: cal), starts[0])
        }
    }

    /// A new time zone keeps the shown date and moves it to that zone's midnight, but never past today: at 05:00 on the
    /// 23rd in Doha it is 21:00 on the 22nd in New York.
    func testANewTimeZoneKeepsTheShownDateButNeverShowsTomorrow() throws {
        let doha = try XCTUnwrap(TimeZone(identifier: "Asia/Qatar"))
        var there = Calendar(identifier: .gregorian), here = there
        there.timeZone = doha
        here.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func midnight(_ day: Int, _ calendar: Calendar) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day)))
        }
        let now = try midnight(23, there).addingTimeInterval(5 * 3_600), today = here.startOfDay(for: now)
        XCTAssertEqual(today, try midnight(22, here))
        XCTAssertEqual(TimelineDay.moved(try midnight(20, there), from: doha, today: today, calendar: here), try midnight(20, here))
        XCTAssertEqual(TimelineDay.moved(try midnight(23, there), from: doha, today: today, calendar: here), today)
    }
}
