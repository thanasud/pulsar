import GRDB
import StrandTraining
import XCTest
@testable import WhoopStore

/// Measured series and pool lengths beside their workout (GRDB v130).
final class SessionMeasureStoreTests: XCTestCase {

    private let ride = WorkoutKey(deviceId: "A", startTs: 1_000_000, sport: "Cycling")

    private func row(_ key: WorkoutKey, seconds: Int = 3_600) -> WorkoutRow {
        WorkoutRow(startTs: key.startTs, endTs: key.startTs + seconds, sport: key.sport, source: "manual",
                   durationS: Double(seconds), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil)
    }

    private func store(_ keys: WorkoutKey...) async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        for key in keys { try await store.upsertWorkouts([row(key)], deviceId: key.deviceId) }
        return store
    }

    private func power(_ from: Int, _ values: [Double?], _ source: MeasureSource = .bluetooth) -> SessionSeries {
        SessionSeries(kind: .power, source: source, grid: SecondGrid(firstTs: from, values: values))
    }

    func testASeriesComesBackAsItWasMeasuredWithItsGapsAndSource() async throws {
        let store = try await store(ride)
        let watts = power(1_000_002, [250, nil, 0, 1_180])
        let height = SessionSeries(kind: .altitude, source: .file,
                                   grid: SecondGrid(firstTs: 1_000_000, values: [-12.4, 2_345.6]))
        try await store.saveSessionSeries([watts, height], for: ride)
        let all = try await store.sessionSeries(for: ride)
        XCTAssertEqual(all, [height, watts])
        let onlyPower = try await store.sessionSeries(for: ride, kinds: [.power])
        XCTAssertEqual(onlyPower, [watts])
        let info = try await store.sessionSeriesInfo(from: 0, to: 2_000_000)
        XCTAssertEqual(info.map(\.measuredSeconds), [2, 3])
        XCTAssertEqual(info.first?.key, ride)
    }

    func testTheSameSourceReplacesItsSeriesAndAnotherSourceStandsBesideIt() async throws {
        let store = try await store(ride)
        try await store.saveSessionSeries([power(1_000_000, [100])], for: ride)
        try await store.saveSessionSeries([power(1_000_000, [200]), power(1_000_000, [210], .file)], for: ride)
        let all = try await store.sessionSeries(for: ride)
        XCTAssertEqual(all, [power(1_000_000, [200]), power(1_000_000, [210], .file)])
    }

    /// A corrected file no longer has the broken power channel or the wrong lengths: both go, a sensor's own copy stays.
    func testACorrectedFileReplacesEverythingItBroughtBefore() async throws {
        let store = try await store(ride)
        try await store.saveSessionSeries([power(1_000_000, [200])], for: ride)
        let length = PoolLength(startTs: 1_000_000, seconds: 30, meters: 25, strokes: 12, style: nil)
        try await store.replaceSessionMeasures([power(1_000_000, [2_000], .file)], poolLengths: [length], source: .file, for: ride)
        try await store.replaceSessionMeasures([], poolLengths: [], source: .file, for: ride)
        let all = try await store.sessionSeries(for: ride)
        XCTAssertEqual(all, [power(1_000_000, [200])])
        let lengths = try await store.poolLengths(for: ride)
        XCTAssertTrue(lengths.isEmpty)
    }

    func testAMeasurementWithoutItsWorkoutIsRefused() async throws {
        let store = try await store()
        do {
            try await store.saveSessionSeries([power(1, [100])], for: ride)
            XCTFail("a series needs its workout")
        } catch {}
    }

    /// The promise in `SessionSeries`: two bytes a second. What the file grows by includes SQLite's pages.
    func testAnHourOfPowerCostsAboutSevenKilobytes() async throws {
        XCTAssertEqual(power(1_000_000, [Double?](repeating: 250, count: 3_600)).packed.count, 7_200)
        let hours = 100
        let keys = (0..<hours).map { WorkoutKey(deviceId: "A", startTs: 1_000_000 + $0 * 10_000, sport: "Cycling") }
        let store = try await WhoopStore.inMemory()
        try await store.upsertWorkouts(keys.map { row($0) }, deviceId: "A")
        func bytes() async throws -> Int {
            try await store.registryWriter.read { db in
                try (Int.fetchOne(db, sql: "PRAGMA page_count") ?? 0) * (Int.fetchOne(db, sql: "PRAGMA page_size") ?? 0)
            }
        }
        let before = try await bytes()
        for key in keys {
            let watts = (0..<3_600).map { Double(180 + ($0 * 37) % 90) }
            try await store.saveSessionSeries([power(key.startTs, watts)], for: key)
        }
        let perHour = try await (bytes() - before) / hours
        print("session series: \(perHour) bytes of database per hour of 1 Hz power")
        XCTAssertGreaterThanOrEqual(perHour, 7_200)
        XCTAssertLessThan(perHour, 9_500)
    }

    func testDeletingTheWorkoutTakesItsMeasurementsAndNobodyElses() async throws {
        let other = WorkoutKey(deviceId: "activity-file", startTs: 1_000_010, sport: "Cycling")
        let store = try await store(ride, other)
        try await store.saveSessionSeries([power(1_000_000, [100])], for: ride)
        try await store.saveSessionSeries([power(1_000_010, [100], .file)], for: other)
        try await store.savePoolLengths([PoolLength(startTs: 1_000_000, seconds: 25, meters: 25)], source: .file, for: ride)
        _ = try await store.deleteWorkouts(deviceId: "A", sport: "Cycling", from: 0, to: 2_000_000)
        let info = try await store.sessionSeriesInfo(from: 0, to: 2_000_000)
        XCTAssertEqual(info.map(\.key), [other])
        let lengths = try await store.poolLengths(for: ride)
        XCTAssertTrue(lengths.isEmpty)
    }

    /// A strap that turns out to be a known one takes its workouts along; what hangs on them must follow.
    func testMovingTheWorkoutToAnotherDeviceMovesItsMeasurements() async throws {
        let store = try await store(ride)
        try await store.saveSessionSeries([power(1_000_000, [100])], for: ride)
        try await store.savePoolLengths([PoolLength(startTs: 1_000_000, seconds: 25, meters: 25)], source: .file, for: ride)
        try await store.registryWriter.write { db in try db.execute(sql: "UPDATE workout SET deviceId = 'B'") }
        let moved = WorkoutKey(deviceId: "B", startTs: ride.startTs, sport: ride.sport)
        let series = try await store.sessionSeries(for: moved)
        XCTAssertEqual(series.count, 1)
        let lengths = try await store.poolLengths(for: moved)
        XCTAssertEqual(lengths[.file]?.count, 1)
    }

    func testPoolLengthsKeepTheirOrderStrokesAndStyle() async throws {
        let store = try await store(ride)
        let first = PoolLength(startTs: 1_000_000, seconds: 24.5, meters: 25, strokes: 18, style: .freestyle)
        let second = PoolLength(startTs: 1_000_026.5, seconds: 31, meters: 25, strokes: nil, style: nil)
        let impossible = PoolLength(startTs: 1_000_060, seconds: 2, meters: 25)
        try await store.savePoolLengths([second, impossible, first], source: .appleHealth, for: ride)
        let stored = try await store.poolLengths(for: ride)
        XCTAssertEqual(stored, [.appleHealth: [first, second]])
        try await store.savePoolLengths([first], source: .appleHealth, for: ride)
        let again = try await store.poolLengths(for: ride)
        XCTAssertEqual(again[.appleHealth], [first])
    }

    func testAnEditedOrMergedWorkoutKeepsWhatWasMeasured() async throws {
        let late = WorkoutKey(deviceId: "A", startTs: 1_000_100, sport: "Cycling")
        let merged = WorkoutKey(deviceId: "A", startTs: 1_000_000, sport: "Mountain Biking")
        let store = try await store(ride, late, merged)
        try await store.saveSessionSeries([power(1_000_000, [100, 110])], for: ride)
        try await store.saveSessionSeries([power(1_000_100, [200])], for: late)
        try await store.savePoolLengths([PoolLength(startTs: 1_000_000, seconds: 25, meters: 25)], source: .file, for: ride)
        try await store.carrySessionMeasures(from: [ride, late], to: merged)
        _ = try await store.deleteWorkouts(deviceId: "A", sport: "Cycling", from: 0, to: 2_000_000)
        let series = try await store.sessionSeries(for: merged)
        XCTAssertEqual(series.count, 1)
        XCTAssertEqual(series.first?.grid.firstTs, 1_000_000)
        XCTAssertEqual(series.first?.grid.values.count, 101)
        XCTAssertEqual(series.first?.grid.measuredSeconds, 3)
        XCTAssertEqual(series.first?.grid.value(at: 1_000_100), 200)
        let lengths = try await store.poolLengths(for: merged)
        XCTAssertEqual(lengths[.file]?.count, 1)
    }

    func testTheBackupCarriesSeriesLengthsAndAnswers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("measures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore(path: dir.appendingPathComponent("live.sqlite").path)
        try await store.upsertWorkouts([row(ride)], deviceId: "A")
        try await store.saveSessionSeries([power(1_000_000, [100, nil, 120])], for: ride)
        try await store.savePoolLengths([PoolLength(startTs: 1_000_000, seconds: 25, meters: 25, strokes: 17)],
                                        source: .file, for: ride)
        let answer = ThresholdDecision(kind: .cyclingPower, answer: .accepted, value: 250, low: 240, high: 260,
                                       method: .powerMeter, decidedAt: 7)
        try await store.saveThresholdDecision(answer)
        let snapshot = dir.appendingPathComponent("backup.sqlite").path
        _ = try await store.writeBackupSnapshot(to: snapshot)
        let restored = try await WhoopStore(path: snapshot)
        let series = try await restored.sessionSeries(for: ride)
        XCTAssertEqual(series, [power(1_000_000, [100, nil, 120])])
        let lengths = try await restored.poolLengths(for: ride)
        XCTAssertEqual(lengths[.file]?.first?.strokes, 17)
        let answers = try await restored.thresholdDecisions()
        XCTAssertEqual(answers, [answer])
    }

    /// A store from before keeps every workout and simply gains empty tables.
    func testTheMigrationLeavesAnOlderStoreAlone() throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v128-apple-watch-device-id")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO workout (deviceId, startTs, endTs, sport, source) VALUES ('A', 1, 2, 'Cycling', 'manual')
                """)
        }
        try WhoopStore.makeMigrator().migrate(queue)
        try queue.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workout"), 1)
            for table in ["sessionSeries", "sessionPoolLength", "thresholdDecision"] {
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)"), 0)
            }
        }
    }
}
