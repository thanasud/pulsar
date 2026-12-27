import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

final class FreeDaySleepReadTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// Twelve weeks around the October clock change: the wearer goes to bed by the same clock before and after it.
    func testAClockChangeInsideTheSpanMovesNothing() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = berlin
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
        var sessions: [CachedSleepSession] = []
        for back in 0..<84 {
            let morning = cal.startOfDay(for: cal.date(byAdding: .day, value: -back, to: now)!)
            let free = [1, 7].contains(cal.component(.weekday, from: morning))
            func at(_ hour: Int, _ minute: Int, dayBefore: Bool) -> Int {
                let day = dayBefore ? cal.date(byAdding: .day, value: -1, to: morning)! : morning
                return Int(cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!.timeIntervalSince1970)
            }
            let start = free ? at(0, 30, dayBefore: false) : at(23, 0, dayBefore: true)
            let end = free ? at(8, 30, dayBefore: false) : at(7, 0, dayBefore: false)
            sessions.append(CachedSleepSession(startTs: start, endTs: end, efficiency: 0.9, restingHr: 50, avgHrv: 60,
                                               stagesJSON: nil))
        }
        let s = FreeDaySleepRead.summary(sessions: sessions, freeWeekdays: [1, 7], now: now, timeZone: berlin)
        XCTAssertEqual(s.freeNights, 24)
        XCTAssertEqual(s.workNights, 60)
        let c = try XCTUnwrap(s.comparison)
        XCTAssertEqual(c.shiftMin, 90)
        XCTAssertEqual(c.work.onsetMin, -60, accuracy: 1)
        XCTAssertEqual(c.free.wakeMin, 510, accuracy: 1)
    }
}
