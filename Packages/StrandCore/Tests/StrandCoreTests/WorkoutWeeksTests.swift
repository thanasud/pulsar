import XCTest
import StrandCore

final class WorkoutWeeksTests: XCTestCase {
    func testMidnightStartsTheLabelledWeekAcrossBothClockChanges() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for (month, day) in [(3, 13), (11, 6)] {
            let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: 14)))
            let today = cal.startOfDay(for: now)
            let starts = try [-27, -20, -13, -6].map {
                try XCTUnwrap(cal.date(byAdding: .day, value: $0, to: today))
            }
            let times = starts.flatMap { date -> [Int] in
                let ts = Int(date.timeIntervalSince1970)
                return [ts - 1, ts, ts + 86399]
            } + [Int(now.timeIntervalSince1970), Int(now.timeIntervalSince1970) + 1]
            let weeks = WorkoutWeeks(timestamps: times, now: now, calendar: cal)
            XCTAssertEqual(weeks.starts, starts)
            XCTAssertEqual(weeks.counts, [3, 3, 3, 3])
        }
    }

    /// The 30 days above the bars end at the second, and a workout dated ahead of the clock counts in neither.
    func testTheThirtyDaysRollAndLeaveOutFutureWorkouts() {
        let now = 1_780_000_000, date = Date(timeIntervalSince1970: Double(now))
        for (start, counted) in [(now - 30 * 86_400, true), (now - 30 * 86_400 - 1, false),
                                 (now, true), (now + 1, false), (now + 40 * 86_400, false)] {
            XCTAssertEqual(WorkoutWeeks.inLastThirtyDays(start, now: date), counted, "\(start - now)")
        }
        XCTAssertEqual(WorkoutWeeks(timestamps: [now], now: date).counts, [0, 0, 0, 1])
        XCTAssertEqual(WorkoutWeeks(timestamps: [now + 1, now + 40 * 86_400], now: date).counts, [0, 0, 0, 0])
    }
}
