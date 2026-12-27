import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

/// One Rest per night on every page: the series the Health week, the weekly report and the trends read must say what
/// Today's ring says, also while the stored point still holds the score from before a correction.
final class ExploreSeriesRestTests: XCTestCase {
    private func row(_ day: String, asleep: Double) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: asleep, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: asleep - 170,
                    disturbances: 2, restingHr: 52, avgHrv: 60, recovery: nil, strain: nil, exerciseCount: nil)
    }

    private func rest(_ reader: StoreReader, _ rows: [DailyMetric]) async -> [String: Double] {
        let series = await reader.exploreSeries(key: "sleep_performance", source: MetricResolver.whoopSource,
                                                from: "2026-12-10", to: "2026-12-12", dailyRows: rows, suppressedSleepWakeDays: [])
        return Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    func testACorrectedNightReadsAsTheRingDoesAndAnImportStaysOnTop() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "strap", mac: nil, name: nil)
        let rows = [row("2026-12-10", asleep: 300), row("2026-12-11", asleep: 420)]
        // The points as scored before the correction, one night without a row, and an imported figure.
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-10", key: "sleep_performance", value: 99),
                                            MetricPoint(day: "2026-12-12", key: "sleep_performance", value: 71),
                                            MetricPoint(day: "2026-12-10", key: RestTraitLookup.needKey, value: 450)], deviceId: "strap-noop")
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-11", key: "sleep_performance", value: 64)], deviceId: "strap")
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let read = await rest(reader, rows)
        let ring = TodaySnapshot.restValue(day: "2026-12-10", days: rows, importedPct: nil,
                                           restTraits: await reader.restTraits(from: "2026-12-10", to: "2026-12-12"))
        XCTAssertNotNil(ring)
        XCTAssertEqual(read["2026-12-10"], ring)
        XCTAssertNotEqual(read["2026-12-10"], 99)
        XCTAssertEqual(read["2026-12-11"], 64)
        XCTAssertEqual(read["2026-12-12"], 71)
    }

    func testANightWithoutTraitsOfItsOwnKeepsTheScoreItWasGiven() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "strap", mac: nil, name: nil)
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-10", key: "sleep_performance", value: 88)], deviceId: "strap-noop")
        let read = await rest(StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"]),
                              [row("2026-12-10", asleep: 300), row("2026-12-11", asleep: 420)])
        XCTAssertEqual(read["2026-12-10"], 88)
        XCTAssertNotNil(read["2026-12-11"], "a night no pass has scored yet is still read from its row")
    }
}
