import XCTest
@testable import StrandCore
import WhoopProtocol
import WhoopStore

/// The heart-rate zone measures read "No data yet" for everyone without a WHOOP export, and for every day after the
/// last export for the rest, although NOOP counted those minutes itself in each analysis pass.
final class HeartZoneMinutesTests: XCTestCase {
    private let computed = "my-whoop-noop"

    private func series(_ store: WhoopStore, _ key: String) async -> [(day: String, value: Double)] {
        await StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
            .exploreSeries(key: key, source: "my-whoop", from: "2026-12-01", to: "2026-12-31",
                           dailyRows: [], suppressedSleepWakeDays: [])
    }

    private func seeded() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertMetricSeries([
            .init(day: "2026-12-20", key: DailyAnalysis.healthspanZone13Key, value: 40),
            .init(day: "2026-12-20", key: DailyAnalysis.healthspanZone45Key, value: 6),
            .init(day: "2026-12-21", key: DailyAnalysis.healthspanZone13Key, value: 0),
            .init(day: "2026-12-21", key: DailyAnalysis.healthspanZone45Key, value: 0),
        ], deviceId: computed)
        return store
    }

    func testMinutesNoopCountedAnswerTheZoneMeasures() async throws {
        let store = try await seeded()
        let low = await series(store, "hr_zones13_min"), high = await series(store, "hr_zones45_min")
        let all = await series(store, "hr_zones_all_min")
        XCTAssertEqual(low.map(\.day), ["2026-12-20", "2026-12-21"])
        XCTAssertEqual(low.map(\.value), [40, 0], "a worn day without training is zero minutes, not missing")
        XCTAssertEqual(high.map(\.value), [6, 0])
        XCTAssertEqual(all.map(\.value), [46, 0])
    }

    func testAnImportedDayKeepsTheImportsFigure() async throws {
        let store = try await seeded()
        _ = try await store.upsertMetricSeries([.init(day: "2026-12-20", key: "hr_zones13_min", value: 55)], deviceId: "my-whoop")
        let low = await series(store, "hr_zones13_min")
        XCTAssertEqual(low.map(\.value), [55, 0])
    }

    /// The grouped read answers exactly what the single read does.
    func testTheGroupedReadAgrees() async throws {
        let store = try await seeded()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        let grouped = await reader.exploreSeries(keys: ["hr_zones13_min", "hr_zones_all_min"], source: "my-whoop",
                                                 from: "2026-12-01", to: "2026-12-31", dailyRows: [], suppressedSleepWakeDays: [])
        XCTAssertEqual(grouped["hr_zones13_min"]?.map(\.value), [40, 0])
        XCTAssertEqual(grouped["hr_zones_all_min"]?.map(\.value), [46, 0])
    }

    /// The zone minutes need an age, not a sex: a profile without one had none at all.
    func testAProfileWithoutASexGetsItsZoneMinutes() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-20"
        let start = try XCTUnwrap(DailyAnalysis.midnightForDayKey(day, offsetSec: 0)) + 17 * 3_600
        _ = try await store.upsertDailyMetrics([DailyMetric(day: day, totalSleepMin: 420, efficiency: nil, deepMin: nil,
            remMin: nil, lightMin: nil, disturbances: nil, restingHr: 60, avgHrv: nil, recovery: nil, strain: nil,
            exerciseCount: nil, steps: nil)], deviceId: computed)
        // The zones are shares of the heart rate reserve, which starts at the night's mean heart rate.
        _ = try await store.upsertMetricSeries([.init(day: day, key: "rhr_primary_session", value: 60)], deviceId: computed)
        _ = try await store.upsertWorkouts([WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Walking", source: "my-whoop",
            durationS: 1_800, energyKcal: nil, avgHr: 140, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
            steps: nil)], deviceId: "my-whoop")
        _ = try await store.insert(Streams(hr: (0..<1_800).map { HRSample(ts: start + $0, bpm: 140) }), deviceId: "my-whoop")
        await DailyAnalysis.runHealthspanPass(store: store, strapId: "my-whoop", computedId: computed, age: 30, sex: "",
                                              hrMaxOverride: 190, oldestDay: "2026-12-19", newestDay: day, tzOffset: 0)
        let low = await series(store, "hr_zones13_min")
        XCTAssertEqual(try XCTUnwrap(low.last?.value), 30, accuracy: 0.1)
        let ages = try await store.metricSeries(deviceId: computed, key: DailyAnalysis.healthspanAgeKey, from: "2026-01-01", to: day)
        XCTAssertTrue(ages.isEmpty, "the age itself still needs the sex")
    }
}
