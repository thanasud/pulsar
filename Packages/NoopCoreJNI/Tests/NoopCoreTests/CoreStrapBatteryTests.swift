import XCTest
@testable import NoopCore

/// Android's strap battery status (`battery.status`): a level from an earlier link carries its time, never a live look.
final class CoreStrapBatteryTests: XCTestCase {
    func testDisconnectedKeepsTheStoredLevelWithItsStampAndOffersTheSearch() {
        // Today at noon, so the stored level ten minutes earlier is still today's even just after midnight.
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let now = Int(noon.timeIntervalSince1970)
        let out = CoreStrapBattery.run(["active": true, "connected": false, "livePercent": 70,
                                        "stored": ["percent": 68, "readAt": now - 600], "now": now])
        XCTAssertEqual(out.percent, 68, "a live level without a time does not beat a timed stored one while disconnected")
        XCTAssertFalse(out.isLive)
        XCTAssertEqual(out.link, "notConnected")
        XCTAssertEqual(out.action, "search")
        XCTAssertTrue(out.summary.contains(CoreStrapBattery.time), out.summary)
        XCTAssertNil(out.runtime)
    }

    func testConnectedLevelIsLiveAndGetsItsRuntime() {
        let out = CoreStrapBattery.run(["active": true, "connected": true, "livePercent": 20, "liveCharging": false,
                                        "hoursLeft": 30.0])
        XCTAssertTrue(out.isLive)
        XCTAssertEqual(out.tone, "warning")
        XCTAssertEqual(out.action, "refresh")
        XCTAssertNotNil(out.runtime)
        XCTAssertEqual(out.summary, "20%")
    }

    func testAnotherActiveDeviceShowsNoStrapLevel() {
        let out = CoreStrapBattery.run(["active": false, "connected": true, "livePercent": 90])
        XCTAssertNil(out.percent)
        XCTAssertNil(out.action)
        XCTAssertNotNil(out.messageTitle)
    }
}
