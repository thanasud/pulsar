import XCTest
@testable import StrandCore
import StrandAnalytics
import StrandImport
import WhoopProtocol
import WhoopStore

/// The facade the shells call: the store as the ledger, the three runners `IntervalsICUSync.standard` registers, the
/// automatic run's order and failure isolation, the per-workout button and its state, the plan in the start sheet's
/// template list, and the disconnect. All against a scripted transport.
final class IntervalsICUFacadeTests: XCTestCase {

    /// Answers by "METHOD path" (200 with an empty array when unscripted) and records the order of the requests.
    final class ScriptedTransport: IntervalsICUTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String: IntervalsICUResponse]
        private var log: [IntervalsICURequest] = []

        init(_ answers: [String: IntervalsICUResponse] = [:]) { self.answers = answers }

        func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
            lock.withLock {
                log.append(request)
                return answers["\(request.method.rawValue) \(request.path)"]
                    ?? IntervalsICUResponse(status: 200, body: Data("[]".utf8))
            }
        }

        func answer(_ key: String, _ response: IntervalsICUResponse) { lock.withLock { answers[key] = response } }
        var requests: [IntervalsICURequest] { lock.withLock { log } }
        var keys: [String] { requests.map { "\($0.method.rawValue) \($0.path)" } }
    }

    private let credentials = IntervalsICUCredentials(athleteID: "i42", apiKey: "key")
    /// Local noon of 2026-12-18.
    private let now = StoreReader.localDay(fromKey: "2026-12-18")!.addingTimeInterval(12 * 3_600)

    private let wellnessKey = "PUT /api/v1/athlete/i42/wellness-bulk"
    private let uploadKey = "POST /api/v1/athlete/i42/activities"
    private let listKey = "GET /api/v1/athlete/i42/activities"
    private let eventsKey = "GET /api/v1/athlete/i42/events.json"

    private let plan = """
    [{"id":11,"start_date_local":"2026-12-18T07:00:00","category":"WORKOUT","type":"Run","name":"5x3",
      "workout_doc":{"steps":[{"duration":600,"warmup":true,"_hr":{"start":110,"end":118}},
        {"reps":5,"steps":[{"duration":180,"_hr":{"start":165,"end":175}},{"duration":120,"_hr":{"start":120,"end":130}}]},
        {"duration":300,"cooldown":true}]}},
     {"id":12,"start_date_local":"2026-12-18T17:30:00","category":"WORKOUT","type":"Ride","name":"Sweet spot",
      "workout_doc":{"steps":[{"duration":1200,"power":{"value":90,"units":"%ftp"}}]}},
     {"id":30,"start_date_local":"2026-12-20T00:00:00","category":"WORKOUT","type":"Run","name":"Long run",
      "moving_time":5400,"workout_doc":{"steps":[{"duration":5400,"_hr":{"start":128,"end":136}}]}}]
    """

    private let zones = HRZones.zones(maxHR: 200)

    private func ok(_ text: String) -> IntervalsICUResponse { .init(status: 200, body: Data(text.utf8)) }

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
    }

    private func cacheDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("icu-plan-" + UUID().uuidString)
    }

    private func settings(automatic: [IntervalsICUDirection] = [], off: [IntervalsICUDirection] = [])
        -> IntervalsICUSettings {
        var s = IntervalsICUSettings(athleteID: "i42")
        for direction in automatic { s.setMode(.automatic, direction) }
        for direction in off { s.setEnabled(false, direction) }
        return s
    }

    private func makeSync(_ store: WhoopStore, _ transport: ScriptedTransport, settings: IntervalsICUSettings,
                          status: IntervalsICUStatus = .init(), credentials: IntervalsICUCredentials? = nil,
                          directory: URL? = nil) -> IntervalsICUSync {
        IntervalsICUSync.standard(transport: transport, credentials: credentials ?? self.credentials,
                                  reader: reader(store), settings: settings, status: status,
                                  planCacheDirectory: directory ?? cacheDirectory(), zones: zones,
                                  stepsSource: .automatic, clock: { [now] in now })
    }

    /// A strap session the wearer logged yesterday with its heart rate, and a night with something to send.
    private func seededStore() async throws -> (WhoopStore, WorkoutRow) {
        let store = try await WhoopStore.inMemory()
        let start = Int(now.timeIntervalSince1970) - 86_400
        let workout = WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual",
                                 durationS: 1_800, energyKcal: 300, avgHr: 140, maxHr: 165, strain: 10,
                                 distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        try await store.upsertWorkouts([workout], deviceId: "my-whoop")
        let hr = (0..<360).map { HRSample(ts: start + $0 * 5, bpm: 130 + $0 % 30) }
        try await store.insert(Streams(hr: hr), deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics([
            DailyMetric(day: "2026-12-18", totalSleepMin: 450, efficiency: nil, deepMin: nil, remMin: nil,
                        lightMin: nil, disturbances: nil, restingHr: 50, avgHrv: 51, recovery: 70, strain: 10,
                        exerciseCount: nil, spo2Pct: nil, respRateBpm: nil, steps: nil),
        ], deviceId: "my-whoop")
        return (store, workout)
    }

    // MARK: - The store is the ledger

    func testTheStoreForwardsTheLedger() async throws {
        let store = try await WhoopStore.inMemory()
        let ledger: IntervalsICULinkLedger = store
        try await ledger.recordLedgerLink(.init(kind: "upload", localKey: "manual|1|running", remoteID: "i9",
                                                day: "2026-12-17", payloadHash: "ab", updatedAt: 77))
        let one = try await ledger.ledgerLink(kind: "upload", localKey: "manual|1|running")
        XCTAssertEqual(one, .init(kind: "upload", localKey: "manual|1|running", remoteID: "i9", day: "2026-12-17",
                                  payloadHash: "ab", updatedAt: 77))
        let none = try await ledger.ledgerLink(kind: "download", localKey: "manual|1|running")
        XCTAssertNil(none)
        let all = try await ledger.ledgerLinks(kind: "upload")
        XCTAssertEqual(all.map(\.remoteID), ["i9"])
        // The same row through the store's own typed read.
        let row = try await store.intervalsICULink(kind: .upload, localKey: "manual|1|running")
        XCTAssertEqual(row?.remoteID, "i9")
    }

    // MARK: - Workouts up

    func testTheUploadWindowIsFourteenDaysAtMostWithFourteenDaysOfOverlap() {
        let now = 2_000_000_000
        XCTAssertEqual(IntervalsICUUploadRunner.window(lastRun: nil, now: now).from, now - 14 * 86_400)
        // A strap session confirmed a week late is still in the window of the next run.
        XCTAssertEqual(IntervalsICUUploadRunner.window(lastRun: now - 3_600, now: now).from, now - 14 * 86_400)
        XCTAssertEqual(IntervalsICUUploadRunner.window(lastRun: now - 90 * 86_400, now: now).from, now - 14 * 86_400)
        XCTAssertEqual(IntervalsICUUploadRunner.window(lastRun: nil, now: now).to, now)
    }

    func testTheUploadRunnerSendsOwnRecordingsOnceAndKeepsItsCursor() async throws {
        let (store, workout) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i900","activities":[{"id":"i900"}]}"#)])
        let sync = makeSync(store, transport, settings: settings(automatic: [.upload]))
        let count = try await sync.run(.upload, automatic: true)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(transport.keys, [uploadKey])
        let id = IntervalsICUWorkoutExport.stableID(for: workout)
        let link = try await store.intervalsICULink(kind: .upload, localKey: id)
        XCTAssertEqual(link?.remoteID, "i900")
        let cursor = try await store.cursor(IntervalsICUUploadRunner.lastRunCursor)
        XCTAssertEqual(cursor, Int(now.timeIntervalSince1970))
        let status = await sync.status
        XCTAssertEqual(status.upload.lastCount, 1)
        XCTAssertEqual(status.upload.lastSkipped, [:])

        // A second run finds nothing pending and sends nothing.
        let again = try await sync.run(.upload, automatic: true)
        XCTAssertEqual(again, 0)
        XCTAssertEqual(transport.keys, [uploadKey])
    }

    func testAFailedUploadKeepsTheCursorAtTheWorkout() async throws {
        let (store, workout) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: .init(status: 500, body: Data())])
        let sync = makeSync(store, transport, settings: settings())
        let count = try await sync.run(.upload, automatic: false)
        XCTAssertEqual(count, 0)
        let cursor = try await store.cursor(IntervalsICUUploadRunner.lastRunCursor)
        let nowTs = Int(now.timeIntervalSince1970)
        XCTAssertEqual(cursor, min(workout.startTs + 14 * 86_400, nowTs))
        XCTAssertLessThanOrEqual(IntervalsICUUploadRunner.window(lastRun: cursor, now: nowTs).from, workout.startTs)
        let status = await sync.status
        XCTAssertEqual(status.upload.lastFailed, ["server": 1])
        let summary = await sync.lastSummaries[.upload]
        XCTAssertEqual(summary?.failed.map(\.reason), ["server"])
    }

    // MARK: - One workout

    func testTheWorkoutButtonAndItsState() async throws {
        let (store, workout) = try await seededStore()
        let id = IntervalsICUWorkoutExport.stableID(for: workout)
        let fromIntervals = WorkoutRow(startTs: workout.startTs + 7_200, endTs: workout.startTs + 9_000,
                                       sport: "Running", source: "intervals", durationS: 1_800, energyKcal: nil,
                                       avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                                       steps: nil)
        try await store.upsertWorkouts([fromIntervals], deviceId: ActivityFileImporter.sourceId)
        let foreignID = IntervalsICUWorkoutExport.stableID(for: fromIntervals)
        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i901","activities":[{"id":"i901"}]}"#)])
        let sync = makeSync(store, transport, settings: settings())

        let before = await sync.workoutUploadState(id: id)
        XCTAssertEqual(before, .notSent)
        let foreignState = await sync.workoutUploadState(id: foreignID)
        XCTAssertEqual(foreignState, .unavailable(.fromIntervals))
        let missingState = await sync.workoutUploadState(id: "manual|1|running")
        XCTAssertEqual(missingState, .unavailable(.notFound))

        let sent = try await sync.uploadWorkout(id: id)
        XCTAssertEqual(sent, .sent(remoteID: "i901"))
        let after = await sync.workoutUploadState(id: id)
        XCTAssertEqual(after, .sent(at: Int(now.timeIntervalSince1970), remoteID: "i901"))
        let twice = try await sync.uploadWorkout(id: id)
        XCTAssertEqual(twice, .alreadySent)
        let foreign = try await sync.uploadWorkout(id: foreignID)
        XCTAssertEqual(foreign, .refused(.fromIntervals))
        let missing = try await sync.uploadWorkout(id: "manual|1|running")
        XCTAssertEqual(missing, .refused(.notFound))
        XCTAssertEqual(transport.keys, [uploadKey])
        let status = await sync.status
        XCTAssertEqual(status.upload.lastCount, 1)

        // Switched off: nothing goes.
        let off = makeSync(store, transport, settings: settings(off: [.upload]))
        let refused = try await off.uploadWorkout(id: id)
        XCTAssertEqual(refused, .refused(.disabled))
    }

    func testAWorkoutIntervalsTurnsDownThrowsAndIsRecorded() async throws {
        let (store, workout) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: .init(status: 422, body: Data())])
        let sync = makeSync(store, transport, settings: settings())
        do {
            _ = try await sync.uploadWorkout(id: IntervalsICUWorkoutExport.stableID(for: workout))
            XCTFail("expected server")
        } catch let error as IntervalsICUError {
            XCTAssertEqual(error, .server)
        }
        let status = await sync.status
        XCTAssertEqual(status.upload.lastError, "server")
        XCTAssertNotNil(status.upload.failingSince)
    }

    // MARK: - Activities down and plan down through the factory

    func testTheFactoryRegistersDownloadAndPlan() async throws {
        let store = try await WhoopStore.inMemory()
        let directory = cacheDirectory()
        let transport = ScriptedTransport([
            listKey: ok(#"[{"id":"i1","source":"STRAVA"},{"id":"i2","source":"STRAVA"}]"#),
            eventsKey: ok(plan),
        ])
        let sync = makeSync(store, transport, settings: settings(), directory: directory)
        let downloaded = try await sync.run(.download, automatic: false)
        XCTAssertEqual(downloaded, 0)
        var status = await sync.status
        XCTAssertEqual(status.download.lastSkipped, ["strava": 2])
        XCTAssertEqual(status.download.lastFailed, [:])

        let planned = try await sync.run(.plan, automatic: false)
        XCTAssertEqual(planned, 3)
        status = await sync.status
        XCTAssertEqual(status.plan.lastCount, 3)
        XCTAssertNil(status.plan.lastSkipped)
        // The kept plan is the one the start sheet reads, in this process and from the file.
        XCTAssertTrue(sync.planCache === IntervalsICUPlanCache.shared(directory: directory))
        let kept = await IntervalsICUPlanCache(directory: directory).snapshot()
        XCTAssertEqual(kept?.events.count, 3)
        // An automatic call meets directions set to the button and does nothing.
        let automatic = try await sync.run(.plan, automatic: true)
        XCTAssertNil(automatic)
    }

    // MARK: - The automatic run

    func testTheAutomaticRunGoesWellnessUploadDownloadPlanInOrder() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i900"}"#), eventsKey: ok(plan)])
        let sync = makeSync(store, transport, settings: settings(automatic: IntervalsICUDirection.allCases))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(transport.keys, [wellnessKey, uploadKey, listKey, eventsKey])
        XCTAssertEqual(result.counts, ["wellness": 1, "upload": 1, "download": 0, "plan": 3])
        XCTAssertEqual(result.errors, [:])
        XCTAssertNil(result.stoppedBy)
        XCTAssertEqual(result.wellness?.sentDays, ["2026-12-18"])
        let status = await sync.status
        for direction in IntervalsICUDirection.allCases {
            XCTAssertEqual(status[direction].lastSuccessAt, Int(now.timeIntervalSince1970), direction.rawValue)
        }
    }

    func testOnlyAutomaticDirectionsThatAreOnRun() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport([eventsKey: ok(plan)])
        let sync = makeSync(store, transport, settings: settings(automatic: [.download, .plan], off: [.plan]))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(transport.keys, [listKey])
        XCTAssertEqual(result.counts, ["download": 0])
    }

    func testOneFailingDirectionDoesNotStopTheNext() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i900"}"#), listKey: .init(status: 500, body: Data()),
                                           eventsKey: ok(plan)])
        let sync = makeSync(store, transport, settings: settings(automatic: IntervalsICUDirection.allCases))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(transport.keys, [wellnessKey, uploadKey, listKey, eventsKey])
        XCTAssertEqual(result.errors, ["download": "server"])
        XCTAssertEqual(result.counts["plan"], 3)
        XCTAssertNil(result.stoppedBy)
        let status = await sync.status
        XCTAssertEqual(status.download.lastError, "server")
        XCTAssertNotNil(status.plan.lastSuccessAt)
    }

    func testAWrongKeyStopsEveryDirectionAfterIt() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport([wellnessKey: .init(status: 401, body: Data())])
        let sync = makeSync(store, transport, settings: settings(automatic: IntervalsICUDirection.allCases))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(transport.keys, [wellnessKey])
        XCTAssertEqual(result.stoppedBy, "unauthorized")
        XCTAssertEqual(result.errors, ["wellness": "unauthorized"])
        let status = await sync.status
        XCTAssertEqual(status.wellness.lastError, "unauthorized")
        XCTAssertEqual(status.upload, IntervalsICUDirectionStatus())
        XCTAssertEqual(status.plan, IntervalsICUDirectionStatus())
    }

    func testABackOffInTheMiddleStopsTheRest() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: .init(status: 429, body: Data()), eventsKey: ok(plan)])
        let sync = makeSync(store, transport, settings: settings(automatic: IntervalsICUDirection.allCases))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(transport.keys, [wellnessKey, uploadKey])
        XCTAssertEqual(result.stoppedBy, "rateLimited")
        XCTAssertEqual(result.counts, ["wellness": 1])
    }

    func testNothingRunsBeforeAKeyIsConnected() async throws {
        let (store, _) = try await seededStore()
        let transport = ScriptedTransport()
        let sync = makeSync(store, transport, settings: settings(automatic: IntervalsICUDirection.allCases),
                            credentials: .init(athleteID: "i42", apiKey: " "))
        let result = await sync.automaticRun(now: now)
        XCTAssertEqual(result, IntervalsICUSync.AutomaticRunResult())
        XCTAssertTrue(transport.keys.isEmpty)
        let status = await sync.status
        XCTAssertEqual(status, IntervalsICUStatus())
    }

    // MARK: - The plan in the start sheet

    func testTodaysPlanComesFirstInTheTemplateListAndIsNeverSaved() async throws {
        let store = try await WhoopStore.inMemory()
        let cache = IntervalsICUPlanCache()
        let transport = ScriptedTransport([eventsKey: ok(plan)])
        _ = try await IntervalsICUPlan.fetchPlan(transport: transport, credentials: credentials, today: now,
                                                 zones: zones, cache: cache)

        let plain = await IntervalLibrary.all(store: store)
        XCTAssertEqual(plain.count, IntervalTemplate.builtIns.count)
        let withPlan = await IntervalLibrary.all(store: store, planCache: cache, zones: zones, today: now)
        // Only today's guided workout: the ride with power targets is listed, not offered; the 20th is not today.
        XCTAssertEqual(withPlan.first?.id, "icu.11")
        XCTAssertEqual(withPlan.count, IntervalTemplate.builtIns.count + 1)
        XCTAssertEqual(withPlan.dropFirst().map(\.id), IntervalTemplate.builtIns.map(\.id))

        let found = await IntervalLibrary.template(id: "icu.11", store: store, planCache: cache, zones: zones)
        XCTAssertEqual(found?.workCount, 5)
        let withoutCache = await IntervalLibrary.template(id: "icu.11", store: store)
        XCTAssertNil(withoutCache)
        // Built-ins still resolve with the new parameters.
        let builtIn = await IntervalLibrary.template(id: IntervalTemplate.builtIns[0].id, store: store,
                                                     planCache: cache, zones: zones)
        XCTAssertNotNil(builtIn)

        let saved = await IntervalLibrary.save(try XCTUnwrap(found), store: store)
        XCTAssertFalse(saved)
        let own = await IntervalLibrary.own(store: store)
        XCTAssertTrue(own.isEmpty)
    }

    // MARK: - Disconnect and status

    func testForgetClearsTheLedgerTheCursorsAndThePlan() async throws {
        let store = try await WhoopStore.inMemory()
        let cache = IntervalsICUPlanCache(directory: cacheDirectory())
        await cache.store(IntervalsICUPlanSnapshot(fetchedAt: now, oldest: "2026-12-18", newest: "2026-12-31",
                                                   events: []))
        try await store.upsertIntervalsICULink(kind: .upload, localKey: "a", remoteID: "b", day: nil, payloadHash: nil,
                                               updatedAt: 1)
        try await store.setCursor(IntervalsICUUploadRunner.lastRunCursor, 5)
        try await store.setCursor(IntervalsICUActivityImport.lastRunCursor, 6)
        try await IntervalsICUSync.forget(store: store, planCache: cache)
        let links = try await store.intervalsICULinks(kind: .upload)
        XCTAssertTrue(links.isEmpty)
        let up = try await store.cursor(IntervalsICUUploadRunner.lastRunCursor)
        let down = try await store.cursor(IntervalsICUActivityImport.lastRunCursor)
        XCTAssertNil(up)
        XCTAssertNil(down)
        let snapshot = await cache.snapshot()
        XCTAssertNil(snapshot)
    }

    func testTheReasonCountsSurviveTheStatusJSONAndOlderCopiesStillRead() throws {
        var status = IntervalsICUStatus()
        var summary = IntervalsICUTransferSummary()
        summary.imported = ["i1"]
        summary.skipped = [.init(id: "i2", reason: "strava"), .init(id: "i3", reason: "strava"),
                           .init(id: "i4", reason: "ownUpload")]
        summary.failed = [.init(id: "i5", reason: "server")]
        status.recordSuccess(.download, count: 1, now: 10, summary: summary)
        XCTAssertEqual(status.download.lastSkipped, ["strava": 2, "ownUpload": 1])
        let back = try XCTUnwrap(IntervalsICUStatus.decode(status.encoded))
        XCTAssertEqual(back, status)
        let older = try XCTUnwrap(IntervalsICUStatus.decode(Data(#"{"download":{"lastCount":3,"lastSuccessAt":9}}"#.utf8)))
        XCTAssertEqual(older.download.lastCount, 3)
        XCTAssertNil(older.download.lastSkipped)
    }

    // MARK: - Review fixes (2026-12-18)

    /// A workout that went up and was then given another sport is the same workout: no second upload, and the
    /// button reads "sent" for it.
    func testARelabelledWorkoutIsNotSentAgain() async throws {
        let (store, workout) = try await seededStore()
        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i910","activities":[{"id":"i910"}]}"#)])
        let sync = makeSync(store, transport, settings: settings(automatic: [.upload]))
        let first = try await sync.run(.upload, automatic: true)
        XCTAssertEqual(first, 1)

        _ = try await store.deleteWorkouts(deviceId: "my-whoop", sport: workout.sport, from: workout.startTs,
                                           to: workout.startTs)
        let relabelled = WorkoutRow(startTs: workout.startTs, endTs: workout.endTs, sport: "Cycling",
                                    source: workout.source, durationS: workout.durationS, energyKcal: workout.energyKcal,
                                    avgHr: workout.avgHr, maxHr: workout.maxHr, strain: workout.strain,
                                    distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        try await store.upsertWorkouts([relabelled], deviceId: "my-whoop")
        let newID = IntervalsICUWorkoutExport.stableID(for: relabelled)
        XCTAssertNotEqual(newID, IntervalsICUWorkoutExport.stableID(for: workout))
        XCTAssertEqual(IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: newID),
                       IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: IntervalsICUWorkoutExport.stableID(for: workout)))

        let pending = try await IntervalsICUWorkoutExport.pendingWorkoutIDs(
            reader: reader(store), ledger: store, from: workout.startTs - 1, to: workout.endTs)
        XCTAssertEqual(pending, [])
        let again = try await sync.run(.upload, automatic: true)
        XCTAssertEqual(again, 0)
        let state = await sync.workoutUploadState(id: newID)
        XCTAssertEqual(state, .sent(at: Int(now.timeIntervalSince1970), remoteID: "i910"))
        let tapped = try await sync.uploadWorkout(id: newID)
        XCTAssertEqual(tapped, .alreadySent)
        XCTAssertEqual(transport.keys, [uploadKey])
    }

    /// Answers every upload after a pause, as a slow network would, and counts the uploads.
    final class SlowUploads: IntervalsICUTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var posts = 0

        func send(_ request: IntervalsICURequest) async throws -> IntervalsICUResponse {
            if request.method == .post {
                lock.withLock { posts += 1 }
                try await Task.sleep(nanoseconds: 300_000_000)
            }
            return IntervalsICUResponse(status: 200, body: Data(#"{"id":"i950","activities":[{"id":"i950"}]}"#.utf8))
        }

        var postCount: Int { lock.withLock { posts } }
    }

    /// The automatic upload after a save and a tap on the button that start together post the workout once.
    func testTwoUploadsOfOneWorkoutPostItOnce() async throws {
        let (store, workout) = try await seededStore()
        let id = IntervalsICUWorkoutExport.stableID(for: workout)
        let transport = SlowUploads()
        let automatic = IntervalsICUSync.standard(
            transport: transport, credentials: credentials, reader: reader(store), settings: settings(automatic: [.upload]),
            planCacheDirectory: cacheDirectory(), zones: zones, clock: { [now] in now })
        let button = IntervalsICUSync.standard(
            transport: transport, credentials: credentials, reader: reader(store), settings: settings(),
            planCacheDirectory: cacheDirectory(), zones: zones, clock: { [now] in now })

        let run = Task { try await automatic.run(.upload, automatic: true) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let inFlight = await IntervalsICUUploadFlight.shared.isInFlight(id)
        XCTAssertTrue(inFlight)
        let tapped = try await button.uploadWorkout(id: id)
        let count = try await run.value
        XCTAssertEqual(count, 1)
        XCTAssertEqual(tapped, .alreadySent)
        XCTAssertEqual(transport.postCount, 1)
        let landed = await IntervalsICUUploadFlight.shared.isInFlight(id)
        XCTAssertFalse(landed)
        await IntervalsICUUploadFlight.shared.waitUntilLanded(id)   // returns at once when nothing is in flight
    }

    /// "Last sent" moves only when something went; "Last checked" (`lastSuccessAt`) moves on every good run. An
    /// older copy without `lastSentAt` takes it from a last success that moved something.
    func testLastSentMovesOnlyWhenSomethingWent() throws {
        var status = IntervalsICUStatus()
        status.recordSuccess(.wellness, count: 2, now: 100)
        status.recordSuccess(.wellness, count: 0, now: 200)
        XCTAssertEqual(status.wellness.lastSentAt, 100)
        XCTAssertEqual(status.wellness.lastSuccessAt, 200)
        status.recordFailure(.wellness, error: .network, now: 300)
        XCTAssertEqual(status.wellness.lastSentAt, 100)
        XCTAssertEqual(IntervalsICUStatus.decode(status.encoded), status)

        let older = try XCTUnwrap(IntervalsICUStatus.decode(Data(
            #"{"upload":{"lastCount":2,"lastSuccessAt":9},"wellness":{"lastCount":0,"lastSuccessAt":8}}"#.utf8)))
        XCTAssertEqual(older.upload.lastSentAt, 9)
        XCTAssertNil(older.wellness.lastSentAt)
    }

    /// Two syncs that end close together each keep the direction they recorded: a save merges by direction.
    func testTwoRunsSavingTheStatusKeepEachOthersDirections() async throws {
        let (store, _) = try await seededStore()
        let suite = "icu-status-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var before = IntervalsICUStatus()
        before.recordSuccess(.plan, count: 3, now: 50)
        before.save(to: defaults)

        let transport = ScriptedTransport([uploadKey: ok(#"{"id":"i920","activities":[{"id":"i920"}]}"#)])
        let wellness = makeSync(store, transport, settings: settings(), status: .load(defaults))
        let upload = makeSync(store, transport, settings: settings(), status: .load(defaults))
        _ = try await wellness.sendWellness(days: ["2026-12-18"])
        _ = try await upload.run(.upload, automatic: false)
        let fromUpload = await upload.statusChanges
        let fromWellness = await wellness.statusChanges
        XCTAssertEqual(Set(fromUpload.keys), [.upload])
        XCTAssertEqual(Set(fromWellness.keys), [.wellness])
        IntervalsICUStatus.saveChanges(fromUpload, defaults: defaults)
        let stored = IntervalsICUStatus.saveChanges(fromWellness, defaults: defaults)
        XCTAssertEqual(stored.upload.lastCount, 1)
        XCTAssertEqual(stored.wellness.lastCount, 1)
        XCTAssertEqual(stored.plan.lastCount, 3)
        XCTAssertEqual(IntervalsICUStatus.load(defaults), stored)
    }

    /// A "+" in a query value reaches intervals.icu as a plus, not as a space.
    func testAPlusInAQueryValueIsEscaped() {
        let url = IntervalsICUURLSessionTransport.url(for: IntervalsICURequest(
            method: .post, path: "/api/v1/athlete/i1/activities", query: ["name": "Run + strides", "x": "a+b"]))
        XCTAssertEqual(url?.absoluteString,
                       "https://intervals.icu/api/v1/athlete/i1/activities?name=Run%20%2B%20strides&x=a%2Bb")
        XCTAssertEqual(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "Run + strides")
    }
}
