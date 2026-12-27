import Foundation
import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

/// `widgets.fitness` ends its day series on the day Today is about.
@MainActor
final class CoreWidgetsTests: XCTestCase {
    private func row(_ day: String, sleep: Double? = nil, strain: Double? = nil, steps: Int? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: strain, exerciseCount: nil,
                    steps: steps)
    }

    private func at(_ day: Int, _ hour: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }

    func testTheEveningIsStillTodayUntilFourAndTheBankedNightStartsTheDay() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        _ = try await store.upsertDailyMetrics([row("2026-12-21", steps: 4_000), row("2026-12-22", strain: 41, steps: 9_000)],
                                               deviceId: "my-whoop")
        func days(_ now: Date) async throws -> (last: String, steps: Any?) {
            let json = await CoreWidgets.fitness([:], reader: reader, now: now)
            let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let keys = try XCTUnwrap(o["days"] as? [String])
            XCTAssertEqual(keys.count, 14)
            return (try XCTUnwrap(keys.last), (o["steps"] as? [Any])?.last)
        }
        let oneAM = try await days(at(23, 1))
        XCTAssertEqual(oneAM.last, "2026-12-22")
        XCTAssertEqual(oneAM.steps as? Int, 9_000)
        let morning = try await days(at(23, 7))
        XCTAssertEqual(morning.last, "2026-12-23")
        XCTAssertNil(morning.steps as? Int, "yesterday's steps are not today's")

        _ = try await store.upsertDailyMetrics([row("2026-12-23", sleep: 430)], deviceId: "my-whoop")
        let earlyRiser = try await days(at(23, 3))
        XCTAssertEqual(earlyRiser.last, "2026-12-23")
    }
}
