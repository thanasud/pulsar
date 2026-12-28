import XCTest
import StrandAnalytics
@testable import Strand

/// The Battery test mode's gated per-sample emit: banking a SoC reading drops one tagged (t, soc) line
/// when the mode is on, and NOTHING when it is off (the zero-cost-when-off contract). Twin of the Android
/// BatterySocLineFormatTest's shape (#713, Test Centre). No em-dashes.
@MainActor
final class BatteryBankTraceTests: XCTestCase {

    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(true, forKey: "testcentre.active.battery")
    }
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "testcentre.active.battery")
        super.tearDown()
    }

    func testBankEmitsTaggedSocLineWhenBatteryModeActive() {
        let live = LiveState()
        live.bankBatterySample(80, now: 1000)
        XCTAssertTrue(live.log.contains { $0.contains("[battery] bank soc=80.0 t=1000s") },
                      "expected a battery-tagged SoC line, got: \(live.log)")
    }

    func testBankEmitsNothingWhenBatteryModeOff() {
        UserDefaults.standard.set(false, forKey: "testcentre.active.battery")
        let live = LiveState()
        live.bankBatterySample(80, now: 1000)
        XCTAssertFalse(live.log.contains { $0.contains("[battery]") })
    }

    // MARK: - Impossible readings

    /// A LiveState that has banked 85% twice, ten minutes apart.
    private func at85() -> LiveState {
        let live = LiveState()
        live.setBattery(85, now: 0)
        live.setBattery(85, now: 600)
        return live
    }

    func testSingleSpikeIsHeldThenDropped() {
        let live = at85()
        var alerted: [Double] = []
        live.onBatteryUpdate = { alerted.append($0) }
        live.setBattery(100, source: .event, now: 630)
        XCTAssertEqual(live.batteryPct, 85)
        XCTAssertTrue(live.log.contains { $0.hasSuffix("Battery: reading held: event 100.0%, previous standard 85.0%") })
        live.setBattery(85, now: 660)
        XCTAssertEqual(live.batterySamples.map(\.soc), [85, 85])
        XCTAssertEqual(alerted, [85])
    }

    func testTwoAgreeingReadingsPass() {
        let live = at85()
        live.setBattery(100, now: 630)
        live.setBattery(99, source: .command, now: 660)
        XCTAssertEqual(live.batteryPct, 99)
        XCTAssertEqual(live.batterySamples.map(\.soc), [85, 85, 100, 99])
        XCTAssertEqual(live.batterySamples.map(\.ts), [0, 600, 630, 660])
    }

    func testRealChargingAndAJumpAfterHoursPass() {
        let live = at85()
        live.setBattery(87, now: 660)
        live.setBattery(89, now: 720)
        XCTAssertEqual(live.batteryPct, 89)
        live.setBattery(40, now: 36_000)
        XCTAssertEqual(live.batteryPct, 40)
        XCTAssertEqual(live.batterySamples.map(\.soc), [85, 85, 87, 89, 40])
    }

    func testFlickerDoesNotFillTheBuffer() {
        let live = LiveState()
        for i in 0..<19 { live.setBattery(i % 2 == 0 ? 85 : 84.7, now: i * 30) }
        XCTAssertEqual(live.batterySamples.count, 1)
    }

    func testSeededSpikeIsDropped() {
        let live = LiveState()
        live.seedBatterySamples([(0, 85), (60, 85), (120, 100), (180, 85)])
        XCTAssertEqual(live.batterySamples.map(\.soc), [85, 85, 85])
    }

    func testWrongFirstReadingIsTakenBackBySeeding() {
        let live = LiveState()
        live.setBattery(100, now: 300)
        XCTAssertEqual(live.batteryPct, 100)   // shows at once
        live.seedBatterySamples([(0, 85), (240, 85)])
        XCTAssertEqual(live.batterySamples.map(\.soc), [85, 85])
        XCTAssertEqual(live.batteryPct, 85)
    }

    func testClearingTheLinkDropsTheHeldReading() {
        let live = at85()
        live.setBattery(100, now: 630)
        live.clearBatterySamples()
        live.setBattery(100, now: 660)
        XCTAssertEqual(live.batteryPct, 100)
        XCTAssertEqual(live.batterySamples.map(\.ts), [660])
    }
}
