import XCTest
@testable import StrandAnalytics

final class BatterySeriesTests: XCTestCase {

    private func socs(_ s: [(ts: Int, soc: Double)]) -> [Double] { BatterySeries.cleaned(s).map(\.soc) }

    func testSinglePointSpikeIsDroppedInTheMiddleAndAtTheEnd() {
        XCTAssertEqual(socs([(0, 85), (60, 85), (120, 100), (180, 85), (240, 85)]), [85, 85, 85, 85])
        XCTAssertEqual(socs([(0, 85), (60, 85), (120, 100), (180, 85)]), [85, 85, 85])
        XCTAssertEqual(socs([(0, 85), (60, 100), (120, 85)]), [85, 85])
        XCTAssertEqual(socs([(0, 85), (60, 85), (120, 100)]), [85, 85])
        XCTAssertEqual(socs([(0, 100), (60, 85), (120, 85)]), [85, 85])
    }

    func testSpikeBetweenReadingsEightMinutesApartIsDropped() {
        XCTAssertEqual(socs([(0, 85), (480, 85), (960, 100), (1440, 85)]), [85, 85, 85])
        XCTAssertEqual(socs([(0, 90), (480, 100), (960, 90)]), [90, 90])
        XCTAssertEqual(socs([(0, 90), (480, 90), (960, 100), (1440, 90), (1920, 90)]), [90, 90, 90, 90])
        XCTAssertEqual(socs([(0, 85), (480, 85), (960, 75), (1440, 85)]), [85, 85, 85])
        XCTAssertEqual(socs([(0, 85), (480, 85), (960, 100)]), [85, 85])
    }

    func testAChangeThatStaysIsKept() {
        XCTAssertEqual(socs([(0, 85), (60, 85), (120, 70), (180, 70)]), [85, 85, 70, 70])
        XCTAssertEqual(socs([(0, 98), (480, 100), (960, 90), (1440, 90)]), [98, 100, 90, 90])
    }

    func testRealChargeAndDischargePass() {
        XCTAssertEqual(socs([(0, 40), (600, 52), (1200, 64), (1800, 75)]), [40, 52, 64, 75])
        XCTAssertEqual(socs([(0, 85), (600, 84), (1200, 83)]), [85, 84, 83])
    }

    func testJumpAfterHoursPasses() {
        XCTAssertEqual(socs([(0, 85), (60, 85), (18_000, 30)]), [85, 85, 30])
        XCTAssertEqual(socs([(0, 30), (60, 30), (18_000, 100)]), [30, 30, 100])
    }

    func testSeriesIsNeverEmptied() {
        XCTAssertEqual(socs([(0, 85), (10, 20)]), [85, 20])
        XCTAssertEqual(socs([(0, 85)]), [85])
        XCTAssertEqual(socs([]), [])
    }

    func testStepLimits() {
        XCTAssertFalse(BatterySeries.isHeld((240, 93), after: (0, 85)))    // +8 = 3 + 1.25 * 4 min
        XCTAssertTrue(BatterySeries.isHeld((240, 93.1), after: (0, 85)))
        XCTAssertFalse(BatterySeries.isHeld((300, 81), after: (0, 85)))    // -4 = 3 + 0.2 * 5 min
        XCTAssertTrue(BatterySeries.isHeld((300, 80.9), after: (0, 85)))
        XCTAssertTrue(BatterySeries.isHeld((0, 89), after: (60, 85)))      // minutes never below 0
        XCTAssertFalse(BatterySeries.isHeld((0, 100), after: nil))
    }
}
