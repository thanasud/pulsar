import XCTest
import StrandImport
import WhoopProtocol
import WhoopStore
@testable import StrandCore

/// A workout file imported again corrects its session's heart rate, and a removed one takes its heart rate and steps
/// with it. Synthetic GPX files through the real importer, into an in-memory store.
final class ActivityFileCorrectionTests: XCTestCase {
    private let source = ActivityFileImporter.sourceId
    private let start = 1_781_085_600   // 2026-06-10 10:00:00 UTC

    /// One track point per reading, `(seconds after the start, bpm)`; nil bpm is a point without heart rate.
    private func importRide(_ store: WhoopStore, at offset: Int = 0, _ points: [(Int, Int?)]) async {
        let iso = ISO8601DateFormatter()
        let track: String = points.map { second, bpm -> String in
            let time = iso.string(from: Date(timeIntervalSince1970: TimeInterval(start + offset + second)))
            let hr = bpm.map { "<extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>\($0)</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>" } ?? ""
            return "<trkpt lat=\"52.\(100_000 + second)\" lon=\"13.4\"><time>\(time)</time>\(hr)</trkpt>"
        }.joined(separator: "")
        let gpx = """
            <?xml version="1.0"?><gpx version="1.1" creator="t" xmlns="http://www.topografix.com/GPX/1/1" \
            xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"><trk><type>cycling</type><trkseg>\
            \(track)</trkseg></trk></gpx>
            """
        let outcome = await ActivityFileImport.importFile(.init(name: "ride.gpx", data: Data(gpx.utf8)), store: store)
        XCTAssertTrue(outcome.succeeded, "\(outcome)")
    }

    private func trace(_ store: WhoopStore, _ id: String? = nil) async throws -> [Int: Int] {
        let rows = try await store.hrSamples(deviceId: id ?? source, from: 0, to: Int.max, limit: Int.max)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.ts - start, $0.bpm) })
    }

    func testACorrectedFileReplacesItsTrace() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140), (20, 160)])
        await importRide(store, [(0, 130), (10, nil), (20, 170)])
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 130, 20: 170])
    }

    func testAShorterCorrectedFileLeavesNoTail() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140), (20, 160), (30, 165)])
        await importRide(store, [(0, 120), (10, 140)])
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 120, 10: 140])
    }

    /// Importing the same file again changes nothing, so it must not ask for the day to be scored again.
    func testTheSameFileAgainChangesNothing() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140)])
        let before = try await store.analysisInputRevision(deviceId: source, from: start, to: start + 10)
        await importRide(store, [(0, 120), (10, 140)])
        let same = try await store.analysisInputRevision(deviceId: source, from: start, to: start + 10)
        XCTAssertEqual(same.inputRevision, before.inputRevision)
        await importRide(store, [(0, 121), (10, 140)])
        let corrected = try await store.analysisInputRevision(deviceId: source, from: start, to: start + 10)
        XCTAssertGreaterThan(corrected.inputRevision, before.inputRevision, "a correction is scored")
    }

    func testAFileWithoutHeartRateKeepsTheStoredTrace() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140)])
        await importRide(store, [(0, nil), (10, nil)])
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 120, 10: 140])
    }

    /// A shorter file without heart rate keeps the trace only as far as the session still reaches, and never
    /// touches a second another session spans.
    func testAShorterFileWithoutHeartRateLeavesNoTail() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140), (20, 160), (30, 165)])
        await importRide(store, at: 28, [(0, 100), (4, 101)])
        await importRide(store, [(0, nil), (10, nil)])
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 120, 10: 140, 28: 100, 30: 165, 32: 101])
    }

    /// Two files overlap by ten seconds: nothing says whose reading a shared second holds, so it stays.
    func testASecondAnotherSessionSpansIsKept() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140), (20, 160)])
        await importRide(store, at: 15, [(0, 100), (5, 101), (20, 102)])
        await importRide(store, [(0, 130), (10, 131)])
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 130, 10: 131, 15: 100, 20: 160, 35: 102])
    }

    /// A session the wearer removed stays away when its file is imported again, and so does its trace.
    func testARemovedSessionsFileStoresNoHeartRate() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140)])
        let removed = try await store.removeImportedWorkout(deviceId: source, startTs: start)
        XCTAssertTrue(removed)
        await importRide(store, [(0, 120), (5, 150), (10, 140)])
        let hr = try await trace(store)
        XCTAssertNil(hr[5])
    }

    func testARemovedFileTakesItsHeartRateAndStepsAndNothingElse() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: start, bpm: 80)]), deviceId: "strap")
        await importRide(store, [(0, 120), (10, 140)])
        await importRide(store, at: 600, [(0, 100), (10, 101)])
        try await giveSteps(store, [start: 4_000, start + 600: 2_000])
        var total = try await daySteps(store)
        XCTAssertEqual(total, 6_000)

        var removed = try await store.removeImportedWorkout(deviceId: source, startTs: start)
        XCTAssertTrue(removed)
        total = try await daySteps(store)
        XCTAssertEqual(total, 2_000)
        var hr = try await trace(store)
        XCTAssertEqual(hr, [600: 100, 610: 101])
        let strap = try await trace(store, "strap")
        XCTAssertEqual(strap, [0: 80])

        // The same file again stays away, with its trace.
        await importRide(store, [(0, 120), (10, 140)])
        hr = try await trace(store)
        XCTAssertEqual(hr, [600: 100, 610: 101])

        removed = try await store.removeImportedWorkout(deviceId: source, startTs: start + 600)
        XCTAssertTrue(removed)
        total = try await daySteps(store)
        XCTAssertNil(total)
        hr = try await trace(store)
        XCTAssertEqual(hr, [:])
    }

    /// A health store's heart rate is not a session's: removing its workout leaves it.
    func testAHealthStoreWorkoutLeavesItsHeartRate() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: start, bpm: 90)]), deviceId: "apple-health")
        _ = try await store.upsertWorkouts([WorkoutRow(startTs: start, endTs: start + 60, sport: "Running", source: "apple-health",
                                                       durationS: 60, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                                       distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)],
                                           deviceId: "apple-health")
        let removed = try await store.removeImportedWorkout(deviceId: "apple-health", startTs: start)
        XCTAssertTrue(removed)
        let hr = try await trace(store, "apple-health")
        XCTAssertEqual(hr, [0: 90])
    }

    /// Android replaces an edited import by a manual copy, which has no trace or day steps of its own: they stay, also
    /// when another file adds to the same day afterwards.
    func testASessionReplacedByACopyLeavesItsHeartRateAndSteps() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140)])
        try await giveSteps(store, [start: 1_000])
        let removed = try await store.removeImportedWorkout(deviceId: source, startTs: start, keepingReadings: true)
        XCTAssertTrue(removed)
        let hr = try await trace(store)
        XCTAssertEqual(hr, [0: 120, 10: 140])
        let left = try await store.workouts(deviceId: source, from: 0, to: Int.max, limit: 10)
        XCTAssertEqual(left, [])
        var total = try await daySteps(store)
        XCTAssertEqual(total, 1_000)

        let walk = WorkoutRow(startTs: start + 600, endTs: start + 1_200, sport: "Walking", source: source, durationS: 600,
                              energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                              steps: 500)
        try await ActivityFileImport.upsertKeepingDaySteps(walk, start: Date(timeIntervalSince1970: TimeInterval(walk.startTs)),
                                                           store: store)
        total = try await daySteps(store)
        XCTAssertEqual(total, 1_500)
        // Removing that file for good takes only its own share.
        _ = try await store.removeImportedWorkout(deviceId: source, startTs: start + 600)
        total = try await daySteps(store)
        XCTAssertEqual(total, 1_000)
    }

    /// Steps the day holds without a session (imports from before sessions had their own) are not the removed file's.
    func testRemovingAFileKeepsStepsNoSessionAccountsFor() async throws {
        let store = try await WhoopStore.inMemory()
        await importRide(store, [(0, 120), (10, 140)])
        await importRide(store, at: 600, [(0, 100), (10, 101)])
        try await giveSteps(store, [start: 4_000, start + 600: 2_000])
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE workout SET steps = NULL WHERE startTs = ?", arguments: [self.start])
        }
        _ = try await store.removeImportedWorkout(deviceId: source, startTs: start + 600)
        let total = try await daySteps(store)
        XCTAssertEqual(total, 4_000)
    }

    private func daySteps(_ store: WhoopStore) async throws -> Int? {
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(start)))
        return try await store.dailyMetrics(deviceId: source, from: day, to: day).first?.steps
    }

    /// A GPX carries no steps: gives the stored sessions some, as a FIT would.
    private func giveSteps(_ store: WhoopStore, _ steps: [Int: Int]) async throws {
        for row in try await store.workouts(deviceId: source, from: 0, to: Int.max, limit: 10) {
            guard let count = steps[row.startTs] else { continue }
            try await ActivityFileImport.upsertKeepingDaySteps(
                WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: row.source, durationS: row.durationS,
                           energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                           steps: count),
                start: Date(timeIntervalSince1970: TimeInterval(row.startTs)), store: store)
        }
    }
}
