import Foundation
import XCTest
@testable import NoopCore
@testable import StrandAnalytics
import StrandCore
import WhoopStore

/// The card "Free days and work days" as Android reads it, words included.
final class FreeDaySleepCoreTests: XCTestCase {
    func testTheOpComparesTheStoredNightsAndAnswersATap() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 28, hour: 12))!
        var sessions: [CachedSleepSession] = []
        for back in 0..<42 {
            let morning = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: now)!)
            let free = [1, 7].contains(calendar.component(.weekday, from: morning))
            let start = Int(morning.timeIntervalSince1970) + (free ? 30 : -50) * 60
            sessions.append(CachedSleepSession(startTs: start, endTs: start + 8 * 3_600, efficiency: 0.9, restingHr: 50,
                                               avgHrv: 60, stagesJSON: nil))
        }
        _ = try await store.upsertSleepSessions(sessions, deviceId: "my-whoop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        func card(_ args: [String: Any]) async throws -> [String: Any] {
            let json = await CoreFreeDaySleep.run(args: args, reader: reader, now: now)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }

        let weekend = try await card([:])
        XCTAssertEqual(weekend["shown"] as? Bool, true)
        XCTAssertEqual(weekend["headline"] as? String, "On free days you sleep 1 h 20 min later.")
        XCTAssertEqual(weekend["weekdays"] as? [Int], [1, 7])
        XCTAssertEqual((weekend["bars"] as? [[String: Any]])?.count, 2)
        XCTAssertTrue((weekend["basis"] as? String ?? "").contains("12 before free days"), "\(weekend)")

        let tapped = try await card(["stored": "1,7", "toggle": 2])
        XCTAssertEqual(tapped["stored"] as? String, "1,2,7")
        let last = try await card(["stored": "7", "toggle": 7])
        XCTAssertEqual(last["stored"] as? String, "7", "one free day stays")
    }

    func testWithoutNightsTheCardIsHiddenUnlessTheDaysWereChosen() {
        let empty = FreeDaySleep.Summary(freeNights: 0, workNights: 0, comparison: nil)
        XCTAssertFalse(CoreFreeDaySleep.card(empty, stored: nil).shown)
        XCTAssertTrue(CoreFreeDaySleep.card(empty, stored: "2,3").shown)
        XCTAssertNotNil(CoreFreeDaySleep.card(empty, stored: "2,3").waiting)
    }
}
