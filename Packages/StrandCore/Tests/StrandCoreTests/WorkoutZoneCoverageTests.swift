import XCTest
@testable import StrandCore

final class WorkoutZoneCoverageTests: XCTestCase {
    func testFiveZoneSharesUseZoneTotalOnly() {
        let zones = [4.0, 6.0, 10.0, 0.0, 0.0]
        let shares = WorkoutZoneCoverage.fiveZoneShares(zones)
        XCTAssertEqual(shares.count, 5)
        XCTAssertEqual(shares[0], 0.2, accuracy: 0.0001)
        XCTAssertEqual(shares[1], 0.3, accuracy: 0.0001)
        XCTAssertEqual(shares[2], 0.5, accuracy: 0.0001)
        XCTAssertEqual(shares[3], 0.0, accuracy: 0.0001)
        XCTAssertEqual(shares[4], 0.0, accuracy: 0.0001)
    }

    func testFootballMatchWith20Of55MinutesReportsGapAndBelowZone1() {
        let zones = [4.0, 6.0, 6.0, 4.0, 0.0] // 20 min
        let coverage = WorkoutZoneCoverage.evaluate(
            zoneMinutes: zones,
            sessionSeconds: 55 * 60,
            hasHeartRate: true
        )
        XCTAssertNotNil(coverage)
        XCTAssertEqual(coverage?.measuredDisplayMinutes, 20)
        XCTAssertEqual(coverage?.sessionDisplayMinutes, 55)
        XCTAssertEqual(coverage?.uncoveredMinutes ?? 0, 35, accuracy: 0.001)
        XCTAssertTrue(coverage?.hasUncoveredGap == true)
        XCTAssertTrue(coverage?.showBelowZone1 == true)
    }

    func testNoGapWithinTwoMinutes() {
        let zones = [10.0, 20.0, 15.0, 5.0, 3.5] // 53.5 min
        let coverage = WorkoutZoneCoverage.evaluate(
            zoneMinutes: zones,
            sessionSeconds: 55 * 60,
            hasHeartRate: true
        )
        XCTAssertNotNil(coverage)
        XCTAssertFalse(coverage?.hasUncoveredGap == true)
        XCTAssertFalse(coverage?.showBelowZone1 == true)
    }

    func testNoHeartRateHidesBelowZone1ButKeepsGap() {
        let zones = [5.0, 5.0, 5.0, 5.0, 0.0] // 20 min
        let coverage = WorkoutZoneCoverage.evaluate(
            zoneMinutes: zones,
            sessionSeconds: 55 * 60,
            hasHeartRate: false
        )
        XCTAssertNotNil(coverage)
        XCTAssertTrue(coverage?.hasUncoveredGap == true)
        XCTAssertFalse(coverage?.showBelowZone1 == true)
    }
}
