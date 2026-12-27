import XCTest
import ZIPFoundation
@testable import StrandCore
import StrandImport
import WhoopProtocol
import WhoopStore

/// Directions 2 and 3 of the intervals.icu lane against a fake transport and an in-memory ledger: the skip rules,
/// the export refusals, the FIT a workout becomes, and a recorded activity imported end to end into a store where
/// the same run already sits from Apple Health.
final class IntervalsICUTransferTests: XCTestCase {

    // MARK: - Fakes

    actor FakeTransport: IntervalsICUTransport {
        var responses: [String: IntervalsICUResponse] = [:]
        private(set) var sent: [IntervalsICURequest] = []

        init(_ responses: [String: IntervalsICUResponse]) { self.responses = responses }

        func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
            sent.append(request)
            guard let response = responses["\(request.method.rawValue) \(request.path)"] else {
                throw URLError(.notConnectedToInternet)
            }
            return response
        }
    }

    actor MemoryLedger: IntervalsICULinkLedger {
        private(set) var rows: [String: IntervalsICULedgerLink] = [:]

        func ledgerLink(kind: String, localKey: String) throws -> IntervalsICULedgerLink? {
            rows[kind + "\u{1f}" + localKey]
        }
        func ledgerLinks(kind: String) throws -> [IntervalsICULedgerLink] { rows.values.filter { $0.kind == kind } }
        func recordLedgerLink(_ link: IntervalsICULedgerLink) throws { rows[link.kind + "\u{1f}" + link.localKey] = link }
    }

    private let credentials = IntervalsICUCredentials(athleteID: "i42", apiKey: "test-key")
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func store() async throws -> WhoopStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return try await WhoopStore(path: dir.appendingPathComponent("s.sqlite").path)
    }

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
    }

    private func row(source: String, start: Int = 1_765_000_000, minutes: Int = 30, sport: String = "Running",
                     avgHr: Int? = 142, distance: Double? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + minutes * 60, sport: sport, source: source,
                   durationS: Double(minutes * 60), energyKcal: 320, avgHr: avgHr, maxHr: avgHr.map { $0 + 20 },
                   strain: 11.2, distanceM: distance, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func pulse(start: Int, minutes: Int) -> [HRSample] {
        (0..<(minutes * 60)).filter { $0 % 5 == 0 }.map { HRSample(ts: start + $0, bpm: 120 + ($0 / 60) % 40) }
    }

    /// A gzip member around `data` (RFC 1952), the way intervals.icu can hand an original back.
    private func gzip(_ data: Data) throws -> Data {
        var deflated = Data()
        _ = try Data.compress(size: Int64(data.count), bufferSize: 16 * 1024, provider: { position, size in
            data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
        }, consumer: { deflated.append($0) })
        var out = Data([0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0xFF])
        out.append(deflated)
        for value in [data.crc32(checksum: 0), UInt32(data.count)] {
            out.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF),
                                    UInt8(value >> 24 & 0xFF)])
        }
        return out
    }

    private func ok(_ text: String) -> IntervalsICUResponse { .init(status: 200, body: Data(text.utf8)) }

    // MARK: - Skip rules

    func testTheSkipRulesInTheirOrder() {
        typealias A = IntervalsICUActivities.Activity
        let decide = { (a: A) in IntervalsICUActivityImport.decide(a, linkedIDs: ["i3"]) }
        XCTAssertEqual(decide(A(id: "i1", source: .upload, externalID: "forge-manual|1|running", fileType: "fit")),
                       .skip(.ownUpload))
        XCTAssertEqual(decide(A(id: "i2", source: .strava)), .skip(.strava))
        XCTAssertEqual(decide(A(id: "i3", startDateLocal: "2026-12-01T07:00:00", source: .garminConnect,
                                fileType: "fit")), .skip(.alreadyLinked))
        XCTAssertEqual(decide(A(id: "i4", startDateLocal: "2026-12-01T07:00:00", source: .hevy)), .skip(.hevy))
        XCTAssertEqual(decide(A(id: "i5", startDateLocal: "2026-12-01T07:00:00", source: .manual)), .skip(.manual))
        XCTAssertEqual(decide(A(id: "i6", source: .upload)), .skip(.noFile))
        XCTAssertEqual(decide(A(id: "i7", startDateLocal: "2026-12-01T07:00:00", source: .garminConnect,
                                externalID: "garmin-77", fileType: "fit")), .fetch)
        // A third party's id that merely contains the prefix is not ours.
        XCTAssertEqual(decide(A(id: "i8", startDateLocal: "2026-12-01T07:00:00", source: .upload,
                                externalID: "my-forge-1", fileType: "fit")), .fetch)
    }

    func testTheWindowIsNinetyDaysFirstThenSinceTheLastRun() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)         // 2025-12-17 19:33 UTC
        let first = IntervalsICUActivityImport.window(lastRun: nil, now: now, calendar: utc)
        XCTAssertEqual(first.oldest, "2025-09-18")
        XCTAssertEqual(first.newest, "2025-12-17")
        let later = IntervalsICUActivityImport.window(lastRun: 1_765_900_000, now: now, calendar: utc)
        XCTAssertEqual(later.oldest, "2025-12-02")                    // fourteen days of overlap before the last run
        let day = Date(timeIntervalSince1970: 1_765_584_000)          // 2025-12-13 00:00 UTC, a failed fetch
        let cursor = IntervalsICUActivityImport.nextCursor(retryDay: day, now: now)
        XCTAssertLessThanOrEqual(IntervalsICUActivityImport.window(lastRun: Int(cursor.timeIntervalSince1970),
                                                                   now: now, calendar: utc).oldest, "2025-12-13")
        // An activity that reached intervals.icu a week after it started is still in a later run's window.
        let weekLate = IntervalsICUActivityImport.window(lastRun: Int(now.timeIntervalSince1970), now: now,
                                                         calendar: utc)
        XCTAssertLessThanOrEqual(weekLate.oldest, "2025-12-10")
    }

    // MARK: - Export refusals and the file

    func testRefusals() {
        XCTAssertEqual(IntervalsICUWorkoutExport.refusal(for: row(source: "intervals")), .fromIntervals)
        XCTAssertEqual(IntervalsICUWorkoutExport.refusal(for: row(source: "manual", minutes: 0)), .noTimeWindow)
        var inverted = row(source: "manual")
        inverted = WorkoutRow(startTs: inverted.endTs, endTs: inverted.startTs, sport: "Running", source: "manual",
                              durationS: nil, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                              zonesJSON: nil, notes: nil, steps: nil)
        XCTAssertEqual(IntervalsICUWorkoutExport.refusal(for: inverted), .noTimeWindow)
        XCTAssertEqual(IntervalsICUWorkoutExport.refusal(for: row(source: "manual", minutes: 25 * 60)), .noTimeWindow)
        XCTAssertNil(IntervalsICUWorkoutExport.refusal(for: row(source: "manual")))
        XCTAssertEqual(IntervalsICUWorkoutExport.build(row: row(source: "manual"), heartRate: []).failureValue,
                       .noData)
    }

    func testTheStableIdIsTheFusionKeyWithoutTheTracker() {
        XCTAssertEqual(IntervalsICUWorkoutExport.stableID(for: row(source: "manual", sport: "Strength Training")),
                       "manual|1765000000|strengthtraining")
        XCTAssertEqual(IntervalsICUWorkoutExport.externalID(for: row(source: "native-training:AA-BB")),
                       "forge-native-training|1765000000|running")
        XCTAssertTrue(IntervalsICUWorkoutExport.isOwnRecording(row(source: "manual")))
        XCTAssertTrue(IntervalsICUWorkoutExport.isOwnRecording(row(source: "native-training:AA-BB")))
        XCTAssertFalse(IntervalsICUWorkoutExport.isOwnRecording(row(source: "apple-health")))
        XCTAssertFalse(IntervalsICUWorkoutExport.isOwnRecording(row(source: "intervals")))
    }

    func testSportsMapToTheFitEnum() {
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Running").sport, 1)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Treadmill run").subSport, 1)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Strength Training").sport, 10)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Strength Training").subSport, 20)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Spin").sport, 2)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Spin").subSport, 6)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Stairmaster").subSport, 16)
        XCTAssertEqual(IntervalsICUWorkoutExport.fitSport(for: "Martial arts").sport, 0) // unknown stays generic
    }

    /// The export is `RouteExporter.buildFit`'s file byte for byte, with energy and strain left out.
    func testTheFileIsTheExportersAndCarriesNoEstimate() throws {
        let workout = row(source: "manual", distance: 5_000)
        let hr = pulse(start: workout.startTs, minutes: 30)
        let export = try XCTUnwrap(IntervalsICUWorkoutExport.build(row: workout, heartRate: hr, calendar: utc)
            .successValue)
        let direct = RouteExporter.buildFit(route: [], startTs: workout.startTs, endTs: workout.endTs, sport: "Running",
                                            distanceM: 5_000, energyKcal: nil, avgHr: 142, maxHr: 162,
                                            heartRate: hr.map { ActivityHRSample(ts: $0.ts, bpm: $0.bpm) })
        XCTAssertEqual(export.fit, direct)
        XCTAssertEqual(export.name, "Running")
        XCTAssertEqual(export.externalID, "forge-manual|1765000000|running")
        XCTAssertEqual(export.filename, "noop-forge-1765000000.fit")
        XCTAssertEqual(export.day, "2025-12-06")
        let back = try XCTUnwrap(ActivityFileImporter.parse(data: export.fit, filename: export.filename).activity)
        XCTAssertNil(back.energyKcal)
        XCTAssertEqual(back.hrSamples.count, hr.count)
        XCTAssertEqual(Int(back.start.timeIntervalSince1970), workout.startTs)
    }

    // MARK: - Workouts up

    func testUploadSendsTheStrapTraceAndRecordsTheLink() async throws {
        let store = try await store()
        let workout = row(source: "manual")
        try await store.upsertWorkouts([workout], deviceId: "my-whoop")
        try await store.insert(Streams(hr: pulse(start: workout.startTs, minutes: 30)), deviceId: "my-whoop")
        let fromIntervals = row(source: "intervals", start: workout.startTs + 7_200)
        try await store.upsertWorkouts([fromIntervals], deviceId: ActivityFileImporter.sourceId)
        let ledger = MemoryLedger()
        let transport = FakeTransport(["POST /api/v1/athlete/i42/activities":
            ok(#"{"icu_athlete_id":"i42","id":"i900","activities":[{"id":"i900"}]}"#)])
        let id = IntervalsICUWorkoutExport.stableID(for: workout)
        let pending = try await IntervalsICUWorkoutExport.pendingWorkoutIDs(
            reader: reader(store), ledger: ledger, from: workout.startTs - 86_400, to: workout.startTs + 86_400)
        XCTAssertEqual(pending, [id])

        let summary = try await IntervalsICUWorkoutExport.upload(
            workoutIDs: [id, IntervalsICUWorkoutExport.stableID(for: fromIntervals), "manual|1|nothing"],
            transport: transport, credentials: credentials, ledger: ledger, reader: reader(store), calendar: utc)
        XCTAssertEqual(summary.uploaded, [id])
        XCTAssertEqual(summary.skipped.map(\.reason), ["fromIntervals", "notFound"])
        let sent = await transport.sent
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.query["external_id"], "forge-" + id)
        XCTAssertEqual(sent.first?.query["device_name"], "NOOP Forge")
        let link = try await ledger.ledgerLink(kind: "upload", localKey: id)
        XCTAssertEqual(link?.remoteID, "i900")
        XCTAssertEqual(link?.day, "2025-12-06")
        XCTAssertEqual(link?.payloadHash?.count, 64)

        let again = try await IntervalsICUWorkoutExport.upload(
            workoutIDs: [id], transport: transport, credentials: credentials, ledger: ledger, reader: reader(store))
        XCTAssertEqual(again.skipped.map(\.reason), ["alreadySent"])
        let pendingAfter = try await IntervalsICUWorkoutExport.pendingWorkoutIDs(
            reader: reader(store), ledger: ledger, from: workout.startTs - 86_400, to: workout.startTs + 86_400)
        XCTAssertEqual(pendingAfter, [])
    }

    func testAWrongKeyStopsTheUpload() async throws {
        let store = try await store()
        let workout = row(source: "manual")
        try await store.upsertWorkouts([workout], deviceId: "my-whoop")
        try await store.insert(Streams(hr: pulse(start: workout.startTs, minutes: 30)), deviceId: "my-whoop")
        let transport = FakeTransport(["POST /api/v1/athlete/i42/activities": .init(status: 401, body: Data())])
        let ledger = MemoryLedger()
        do {
            _ = try await IntervalsICUWorkoutExport.upload(
                workoutIDs: [IntervalsICUWorkoutExport.stableID(for: workout)], transport: transport,
                credentials: credentials, ledger: ledger, reader: reader(store))
            XCTFail("expected unauthorized")
        } catch let error as IntervalsICUError {
            XCTAssertEqual(error, .unauthorized)
        }
        let links = try await ledger.ledgerLinks(kind: "upload")
        XCTAssertTrue(links.isEmpty)
    }

    // MARK: - Activities down

    func testARecordedActivityImportsOnceAndJoinsTheAppleHealthTwin() async throws {
        let store = try await store()
        let start = 1_765_000_000
        // The same run Apple Health already holds, a few seconds apart.
        try await store.upsertWorkouts([row(source: "apple-health", start: start + 4, minutes: 30, avgHr: nil)],
                                       deviceId: WorkoutSource.appleHealthSource)
        let fit = RouteExporter.buildFit(route: [], startTs: start, endTs: start + 1_800, sport: "running",
                                         distanceM: 6_100, avgHr: 150, maxHr: 171,
                                         heartRate: (0..<360).map { ActivityHRSample(ts: start + $0 * 5, bpm: 150) })
        let list = """
        [{"id":"i701","start_date_local":"2025-12-06T05:46:40","type":"Run","source":"GARMIN_CONNECT","file_type":"fit"},
         {"id":"i702","start_date_local":"2025-12-06T09:00:00","type":"Run","source":"UPLOAD",
          "external_id":"forge-manual|1765011000|running","file_type":"fit"},
         {"id":"i703","source":"STRAVA"},
         {"id":"i704","start_date_local":"2025-12-07T09:00:00","type":"Run","source":"COROS","file_type":"fit"}]
        """
        let transport = FakeTransport([
            "GET /api/v1/athlete/i42/activities": ok(list),
            "GET /api/v1/activity/i701/file": .init(status: 200, body: try gzip(fit)),
            "GET /api/v1/activity/i704/file": .init(status: 500, body: Data()),
        ])
        let ledger = MemoryLedger()
        let now = Date(timeIntervalSince1970: 1_765_100_000)
        let summary = try await IntervalsICUActivityImport.run(transport: transport, credentials: credentials,
                                                               ledger: ledger, store: store, now: now, calendar: utc)
        XCTAssertEqual(summary.imported, ["i701"])
        XCTAssertEqual(Set(summary.skipped.map(\.reason)), ["ownUpload", "strava"])
        XCTAssertEqual(summary.failed, [.init(id: "i704", reason: "server")])
        let listRequest = await transport.sent.first
        XCTAssertEqual(listRequest?.query["oldest"], "2025-09-08")

        let link = try await ledger.ledgerLink(kind: "download", localKey: "i701")
        XCTAssertEqual(link?.remoteID, "i701")
        XCTAssertEqual(link?.day, "2025-12-06")

        // Stored as an activity file from intervals.icu, with its heart rate.
        let stored = try await store.workouts(deviceId: ActivityFileImporter.sourceId, from: 0, to: Int.max, limit: 10)
        XCTAssertEqual(stored.map(\.source), ["intervals"])
        XCTAssertEqual(stored.first?.sport, "Running")
        XCTAssertEqual(WorkoutSource.classify("intervals"), .activityFile)

        // The union shows the run once and the fusion links the two sources into one session.
        let rows = await reader(store).rawWorkoutRows(from: start - 3_600, to: start + 3_600, dismissedDetectedSpans: [])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(WorkoutSource.dedupCrossSource(rows).count, 1)
        let fused = TrainingSessionResolver.resolve(rows: rows, metadata: [], links: [], preferences: [])
        XCTAssertEqual(fused.sessions.count, 1)
        XCTAssertEqual(fused.sessions.first?.components.count, 2)
        // And it is never sent back.
        XCTAssertEqual(IntervalsICUWorkoutExport.refusal(for: try XCTUnwrap(stored.first)), .fromIntervals)

        // The cursor holds the failed day for the next run, which fetches only what is still missing.
        let cursor = try await store.cursor(IntervalsICUActivityImport.lastRunCursor)
        XCTAssertLessThanOrEqual(IntervalsICUActivityImport.window(lastRun: cursor, now: now, calendar: utc).oldest,
                                 "2025-12-07")
        let second = try await IntervalsICUActivityImport.run(transport: transport, credentials: credentials,
                                                              ledger: ledger, store: store, now: now, calendar: utc)
        XCTAssertEqual(second.imported, [])
        XCTAssertTrue(second.skipped.contains(.init(id: "i701", reason: "alreadyLinked")))
    }

    func testRateLimitStopsTheDownloadAndKeepsTheCursor() async throws {
        let store = try await store()
        let transport = FakeTransport([
            "GET /api/v1/athlete/i42/activities":
                ok(#"[{"id":"i1","start_date_local":"2025-12-06T05:00:00","source":"POLAR","file_type":"fit"}]"#),
            "GET /api/v1/activity/i1/file": .init(status: 429, body: Data()),
        ])
        do {
            _ = try await IntervalsICUActivityImport.run(transport: transport, credentials: credentials,
                                                         ledger: MemoryLedger(), store: store)
            XCTFail("expected rateLimited")
        } catch let error as IntervalsICUError {
            XCTAssertEqual(error, .rateLimited)
        }
        let cursor = try await store.cursor(IntervalsICUActivityImport.lastRunCursor)
        XCTAssertNil(cursor)
    }

    func testNotConnectedSendsNothing() async throws {
        let store = try await store()
        let transport = FakeTransport([:])
        await XCTAssertThrowsErrorAsync {
            _ = try await IntervalsICUActivityImport.run(
                transport: transport, credentials: .init(athleteID: "", apiKey: ""), ledger: MemoryLedger(),
                store: store)
        }
        let sent = await transport.sent
        XCTAssertTrue(sent.isEmpty)
    }

    private func XCTAssertThrowsErrorAsync(_ body: () async throws -> Void, line: UInt = #line) async {
        do {
            try await body()
            XCTFail("expected an error", line: line)
        } catch {}
    }
}

private extension Result {
    var successValue: Success? { if case .success(let value) = self { return value } else { return nil } }
    var failureValue: Failure? { if case .failure(let error) = self { return error } else { return nil } }
}
