import Foundation
import XCTest
@testable import StrandCore

/// Tomorrow morning's Charge on the Sleep page (`TomorrowChargeEstimate`): an estimate with a range, only in the
/// evening, only on recent scored nights.
final class TomorrowChargeEstimateTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: hour))!
    }

    /// `count` scored days ending on 2026-12-17.
    private func days(_ count: Int, endingOn last: Int = 17, charge: Double = 60) -> [TomorrowChargeEstimate.Day] {
        (0..<count).map { i in
            let day = String(format: "2026-12-%02d", last - count + 1 + i)
            return TomorrowChargeEstimate.Day(day: day, charge: charge + Double(i % 3), effort: 50, asleepMin: 450)
        }
    }

    func testOnlyInTheEvening() {
        XCTAssertFalse(TomorrowChargeEstimate.isEvening(now: at(10), calendar: calendar))
        XCTAssertFalse(TomorrowChargeEstimate.isEvening(now: at(17), calendar: calendar))
        XCTAssertTrue(TomorrowChargeEstimate.isEvening(now: at(18), calendar: calendar))
        XCTAssertTrue(TomorrowChargeEstimate.isEvening(now: at(23), calendar: calendar))
        // After midnight the evening goes on until the logical day rolls.
        XCTAssertTrue(TomorrowChargeEstimate.isEvening(now: at(2), calendar: calendar))
        XCTAssertFalse(TomorrowChargeEstimate.isEvening(now: at(4), calendar: calendar))
        XCTAssertNil(TomorrowChargeEstimate.estimate(days: days(12), todayKey: "2026-12-17", needMin: 480,
                                                     now: at(10), calendar: calendar))
    }

    func testAnEstimateWithItsRange() {
        let e = TomorrowChargeEstimate.estimate(days: days(12), todayKey: "2026-12-17", needMin: 480,
                                                now: at(21), calendar: calendar)
        XCTAssertNotNil(e)
        guard let e else { return }
        XCTAssertLessThan(e.low, e.charge)
        XCTAssertGreaterThan(e.high, e.charge)
        XCTAssertEqual(e.nights, 12)
        XCTAssertEqual(e.sleepNights, 12)
        XCTAssertEqual(e.assumedSleepHours, 7.5, accuracy: 0.0001)
    }

    func testHiddenWithTooFewNights() {
        XCTAssertNil(TomorrowChargeEstimate.estimate(days: days(4), todayKey: "2026-12-17", needMin: 480,
                                                     now: at(21), calendar: calendar))
    }

    /// Nights from before a break do not anchor the estimate: twelve scored nights a month ago and none since is not
    /// a baseline for tomorrow.
    func testOldNightsDoNotCount() {
        let old = days(12, endingOn: 26).map {
            TomorrowChargeEstimate.Day(day: $0.day.replacingOccurrences(of: "2026-12-", with: "2026-11-"),
                                       charge: $0.charge, effort: $0.effort, asleepMin: $0.asleepMin)
        }
        XCTAssertNil(TomorrowChargeEstimate.estimate(days: old, todayKey: "2026-12-17", needMin: 480,
                                                     now: at(21), calendar: calendar))
    }

    /// Without any recent sleep the need stands in for tonight's sleep, and the estimate says so.
    func testTheNeedStandsInForMissingSleep() {
        let rows = days(8).map { TomorrowChargeEstimate.Day(day: $0.day, charge: $0.charge, effort: nil, asleepMin: nil) }
        let e = TomorrowChargeEstimate.estimate(days: rows, todayKey: "2026-12-17", needMin: 510,
                                                now: at(21), calendar: calendar)
        XCTAssertEqual(e?.sleepNights, 0)
        XCTAssertEqual(e?.assumedSleepHours ?? 0, 8.5, accuracy: 0.0001)
        XCTAssertEqual(e?.building, true)
    }
}
