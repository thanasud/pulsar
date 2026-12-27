import Foundation
import XCTest
@testable import NoopCore
import StrandAnalytics
import StrandCore
import WhoopStore

/// A score page opened on a day, as Android reads it.
final class ScoreDayCoreTests: XCTestCase {
    func testAPastDayCarriesItsPageAndTodayOnlyItsArrows() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        try await store.upsertDevice(id: "my-whoop-noop", mac: nil, name: "NOOP")
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 28, hour: 12))!
        let today = "2026-06-28"
        // Every day for two months, but none on the 20th.
        try await store.upsertDailyMetrics((0..<60).filter { $0 != 8 }.map { i in
            DailyMetric(day: HealthspanWindow.dayKey(today, plus: -i), totalSleepMin: 440, efficiency: 0.9, deepMin: 80,
                        remMin: 90, lightMin: 270, disturbances: 2, restingHr: 50 + i % 5, avgHrv: 50 + Double(i % 9),
                        recovery: 40 + Double(i % 40), strain: 30, exerciseCount: 0, respRateBpm: 14)
        }, deviceId: "my-whoop-noop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        func read(_ args: [String: Any]) async throws -> [String: Any] {
            let json = await CoreScoreDay.run(args: args, reader: reader, now: now)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }

        let current = try await read(["kind": "charge"])
        XCTAssertTrue(current["page"] == nil || current["page"] is NSNull)
        XCTAssertEqual(current["day"] as? String, today)
        XCTAssertEqual(current["previousDay"] as? String, "2026-06-27")
        XCTAssertTrue(current["nextDay"] == nil || current["nextDay"] is NSNull)

        let past = try await read(["kind": "charge", "day": "2026-06-21"])
        XCTAssertEqual(past["previousDay"] as? String, "2026-06-19", "a day without a Charge is passed over")
        XCTAssertEqual(past["nextDay"] as? String, "2026-06-22")
        let page = try XCTUnwrap(past["page"] as? [String: Any])
        XCTAssertEqual(page["score"] as? Double, 47)
        let drivers = try XCTUnwrap(page["drivers"] as? [[String: Any]])
        XCTAssertTrue(drivers.contains { $0["label"] as? String == "Heart rate variability" && $0["range"] is [String: Any] })
        XCTAssertTrue(drivers.contains { $0["label"] as? String == "Sleep quality" })

        let empty = try await read(["kind": "charge", "day": "2026-06-20"])
        XCTAssertEqual((empty["page"] as? [String: Any])?["missing"] as? String, "Nothing was recorded on this day.")

        let effort = try await read(["kind": "effort", "day": "2026-06-21"])
        let sentence = try XCTUnwrap((effort["page"] as? [String: Any])?["sentence"] as? String)
        for slot in [CoreScoreDay.valueSlot, CoreScoreDay.lowSlot, CoreScoreDay.highSlot] {
            XCTAssertTrue(sentence.contains(slot), sentence)
        }
    }
}
