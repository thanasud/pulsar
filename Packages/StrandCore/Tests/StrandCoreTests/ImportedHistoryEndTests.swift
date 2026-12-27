import StrandAnalytics
import WhoopStore
import XCTest
@testable import StrandCore

/// Where imported WHOOP scores end, read from each day's stored source.
final class ImportedHistoryEndTests: XCTestCase {
    private func days(_ range: ClosedRange<Int>) -> Set<String> { Set(range.map(key)) }
    private func key(_ n: Int) -> String { WeeklyDigestEngine.addDays("2026-01-01", n) }

    private func row(_ n: Int, recovery: Double? = nil, strain: Double? = nil) -> DailyMetric {
        DailyMetric(day: key(n), totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: recovery, strain: strain,
                    exerciseCount: nil, steps: nil)
    }

    func testTheLineSitsOnTheFirstCalculatedDayAfterTheImport() {
        XCTAssertEqual(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...99), calculated: days(100...120)), key(100))
        // A gap between the two: the line waits for the first day that is calculated.
        XCTAssertEqual(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...99), calculated: days(110...120)), key(110))
        // Days both hold are the import's, as the merge shows them.
        XCTAssertEqual(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...99), calculated: days(80...120)), key(100))
        // A few gaps the calculation filled leave the import's part of the history its own.
        XCTAssertEqual(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...49).union(days(60...99)),
                                                             calculated: days(50...120)), key(100))
    }

    func testNoLineWithoutTwoClearSides() {
        XCTAssertNil(ImportedHistoryEnd.firstCalculatedDay(imported: [], calculated: days(0...50)))
        XCTAssertNil(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...50), calculated: []))
        XCTAssertNil(ImportedHistoryEnd.firstCalculatedDay(imported: days(0...50), calculated: days(0...50)))
        XCTAssertNil(ImportedHistoryEnd.firstCalculatedDay(imported: days(100...105), calculated: days(0...150)),
                     "six imported days inside a calculated history are not where a WHOOP history ends")
    }

    func testTheLineIsDrawnOnlyWhereBothSidesShow() {
        XCTAssertEqual(ImportedHistoryEnd.line(at: key(10), firstShown: key(5), lastShown: key(20)), key(10))
        XCTAssertNil(ImportedHistoryEnd.line(at: key(5), firstShown: key(5), lastShown: key(20)))
        XCTAssertNil(ImportedHistoryEnd.line(at: key(21), firstShown: key(5), lastShown: key(20)))
        XCTAssertNil(ImportedHistoryEnd.line(at: nil, firstShown: key(5), lastShown: key(20)))
    }

    func testEachScoreIsReadFromItsOwnStoredSource() async throws {
        let store = try await WhoopStore.inMemory()
        // The export has Effort two days longer than Charge; the calculation runs over the end of both.
        _ = try await store.upsertDailyMetrics((0..<32).map { row($0, recovery: $0 < 30 ? 60 : nil, strain: 40) }, deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics((25..<40).map { row($0, recovery: 55, strain: 35) }, deviceId: "my-whoop-noop")
        _ = try await store.upsertMetricSeries((0..<30).map { MetricPoint(day: key($0), key: "sleep_performance", value: 80) }, deviceId: "my-whoop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let read = await ImportedHistoryEnd.read(reader: reader, to: key(60))
        XCTAssertEqual(read, [.recovery: key(30), .strain: key(32)], "no calculated Rest, so no line for it")
    }

    func testAnotherProvidersDaysInTheSameLayerDrawNoLine() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics((0..<30).map { row($0, recovery: 60) }, deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics((20..<35).map { row($0, recovery: 70) }, deviceId: "ring-1")
        _ = try await store.upsertDailyMetrics((35..<40).map { row($0, recovery: 55) }, deviceId: "ring-1-noop")
        let ring = StoreReader(store: store, activeDeviceId: "ring-1", registeredWhoopIds: ["strap-2"])
        let answer = await ImportedHistoryEnd.read(reader: ring, to: key(60))
        XCTAssertTrue(answer.isEmpty)
        // A second strap with no imported rows of its own changes nothing.
        let strap = StoreReader(store: store, activeDeviceId: "strap-2", registeredWhoopIds: ["strap-2"])
        _ = try await store.upsertDailyMetrics((30..<40).map { row($0, recovery: 55) }, deviceId: "strap-2-noop")
        let second = await ImportedHistoryEnd.read(reader: strap, to: key(60))
        XCTAssertEqual(second[.recovery], key(30))
    }
}
