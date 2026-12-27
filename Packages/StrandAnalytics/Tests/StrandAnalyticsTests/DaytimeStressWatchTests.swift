import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A watch day: heart rate every five minutes. Its hours score from those readings, a walking hour is masked from
/// the watch's own steps, and a strap day is scored exactly as before.
final class DaytimeStressWatchTests: XCTestCase {
    // 2026-12-16 00:00 UTC, scored with a zero offset so hours are UTC hours.
    private let midnight = 1_797_379_200

    /// Readings every five minutes from 06:00 to 22:00: `bpm(hour)` per hour.
    private func watchDay(_ bpm: (Int) -> Int) -> [HRSample] {
        stride(from: midnight + 6 * 3_600, to: midnight + 22 * 3_600, by: 300).map {
            HRSample(ts: $0, bpm: bpm(($0 - midnight) / 3_600))
        }
    }

    private func movement(walkingHour: Int?) -> [SparseHeartRateFill.Activity] {
        stride(from: midnight + 6 * 3_600, to: midnight + 22 * 3_600, by: 300).map {
            let walking = walkingHour == ($0 - midnight) / 3_600
            return .init(start: $0, seconds: 300, activeKcal: walking ? 25 : 2, steps: walking ? 550 : 20)
        }
    }

    func testAWatchDayScoresItsHoursAndATenseHourReadsHigher() {
        let hr = watchDay { $0 == 14 ? 86 : 64 }
        let result = DaytimeStress.analyze(hr: hr, rr: [], movement: movement(walkingHour: nil))
        let scored = result.hours.filter { $0.level != nil }
        XCTAssertGreaterThanOrEqual(scored.count, 15)
        let tense = try! XCTUnwrap(result.hours.first { $0.hour == 14 }?.level)
        let calm = try! XCTUnwrap(result.hours.first { $0.hour == 10 }?.level)
        XCTAssertGreaterThanOrEqual(tense, DaytimeStress.highBandFloor)
        XCTAssertLessThan(calm, DaytimeStress.calmBandCeiling)
    }

    func testAWalkingHourIsMaskedFromTheWatchsSteps() {
        let hr = watchDay { $0 == 11 ? 98 : 64 }
        let result = DaytimeStress.analyze(hr: hr, rr: [], movement: movement(walkingHour: 11))
        let walk = try! XCTUnwrap(result.hours.first { $0.hour == 11 })
        XCTAssertTrue(walk.maskedForActivity)
        XCTAssertNil(walk.level)
    }

    func testTheSameSparseReadingsWithoutAWatchStayUnscored() {
        let hr = watchDay { _ in 64 }
        XCTAssertTrue(DaytimeStress.analyze(hr: hr, rr: []).hours.allSatisfy { $0.level == nil },
                      "a strap day keeps its 300-sample floor")
        XCTAssertFalse(DaytimeStress.hasEnoughForAnHour(Array(hr.prefix(12)), watchDay: false))
        XCTAssertTrue(DaytimeStress.hasEnoughForAnHour(Array(hr.prefix(12)), watchDay: true))
    }

    func testAHourWithReadingsBunchedInAFewMinutesIsNotScored() {
        let bunched = (0..<8).map { HRSample(ts: midnight + 9 * 3_600 + $0 * 30, bpm: 70) }
        let result = DaytimeStress.analyze(hr: bunched, rr: [], movement: [])
        XCTAssertNil(result.hours.first { $0.hour == 9 }?.level)
    }
}
