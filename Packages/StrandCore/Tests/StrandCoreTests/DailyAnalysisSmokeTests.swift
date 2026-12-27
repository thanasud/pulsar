import XCTest
import GRDB
import StrandAnalytics
@testable import StrandCore
import WhoopProtocol
import WhoopStore

/// The whole daily pass runs inside StrandCore against a real store, with platform services reduced to what a
/// store alone can answer. On Android this is the proof that the engine runs there, not only that it builds.
@MainActor
final class DailyAnalysisSmokeTests: XCTestCase {
    private final class StoreServices: AnalysisDataServices {
        let reader: StoreReader
        var days: [DailyMetric] = []
        private(set) var refreshes = 0
        private(set) var cardioRecomputes = 0
        private(set) var energyRefreshDays: [Int] = []

        init(reader: StoreReader) { self.reader = reader }

        /// Runs once, inside the next `storeHandle` call (the first read of a pass), then clears itself.
        var onStoreHandle: (@MainActor () -> Void)?
        private(set) var storeHandleCalls = 0
        func storeHandle() async -> WhoopStore? {
            storeHandleCalls += 1
            if let hook = onStoreHandle { onStoreHandle = nil; hook() }
            return reader.store
        }
        func refresh(days nDays: Int) async { refreshes += 1 }
        func dailyMetrics(fromDay: String, toDay: String) async -> [DailyMetric] {
            await reader.unionDailyMetrics(from: fromDay, to: toDay)
        }
        func fillCardioLoadLedger() async {}
        func recomputeCardioLoadHistory() async { cardioRecomputes += 1 }
        func energyPeakMETByDay(fromDay: String, toDay: String) async -> [String: Double] { [:] }
        func workoutRows(days: Int, reconcileHrCap: Int?) async -> [WorkoutRow] {
            let now = Int(Date().timeIntervalSince1970)
            return await reader.rawWorkoutRows(from: now - days * 86_400, to: now + 86_400, dismissedDetectedSpans: [])
        }
        func selfHealEditedStages(from windowStart: Int, to windowEnd: Int, unchangedDays: Set<String>,
                                  tzOffsetSeconds: Int) async -> [CachedSleepSession] {
            // The stored corrections, as the app's repository hands them to the pass (without its re-staging).
            ((try? await reader.store.sleepSessions(deviceId: reader.activeDeviceId + "-noop", from: windowStart,
                                                    to: windowEnd, limit: Int.max)) ?? []).filter(\.userEdited)
        }
        func resolvedSteps(from: String, to: String) async -> MetricSeriesResolution {
            await MetricResolver.resolvedSteps(store: reader.store, actualWhoopSource: reader.activeDeviceId,
                                               from: from, to: to)
        }
        func refreshWhoopEnergyModel(days: Int, profile: UserProfile) async -> Bool {
            energyRefreshDays.append(days)
            return true
        }
        func noteEnergyInputsRederived(dayStartTs: Int) async {}
        func fillRecordedWorkoutHeartRate(from: Int, to: Int) async throws -> Int { 0 }
        func fillAppleWorkoutHeartRate(from: Int, to: Int) async throws -> Int { 0 }
        func ensureEnergyHistoryCurrent(profile: UserProfile, waitIfRunning: Bool) async {}
        func dismissedSleepWindows() -> [(start: Int, end: Int)] { [] }
        var dismissedWorkoutSpans: [String] = []
        func rawWorkoutRows(from lo: Int, to hi: Int) async -> [WorkoutRow] {
            await reader.rawWorkoutRows(from: lo, to: hi, dismissedDetectedSpans: dismissedWorkoutSpans)
        }
        func dismissedDetectedWorkoutWindows() -> [Range<Int>] { WorkoutSource.dismissedWindows(dismissedWorkoutSpans) }
        func correctLegacyWorkoutEnergy(profile base: UserProfile) async throws -> Int? { nil }
        func bodyMetrics(days: Int) async -> BodyMetrics {
            await BodyMetricsReader.read(reader: reader, activeDeviceId: reader.activeDeviceId, days: days)
        }
        func weightSeries(days: Int) async -> [WeightPoint] {
            await WeightSeries.series(reader: reader, from: "0000-01-01", to: "9999-12-31")
        }
        func agelessLongSessions(days: Int) async -> [HealthspanVO2.LongSession] { [] }
        func trainingSessions(from lo: Int, to hi: Int) async -> TrainingSessionFusionResult {
            TrainingSessionResolver.resolve(rows: [], metadata: [], links: [], preferences: [])
        }
    }

    private final class Profile: AnalysisProfileSource {
        var age = 35
        var sex = "male"
        var weightKg = 80.0
        var heightCm = 180.0
        var waistCm = 0.0
        var hrMaxOverride = 0
        var hrMax: Int { 190 }
        var stepTicksPerStep = 1.0
        var stepsManualOverride: Double? { nil }
        var stepsCalibrationCoefficient = 0.0
        var stepsCalibrationSampleDays = 0
        var stepsCalibrationConfidence = 0.0
        var stepsCalibrationManual = false
        var stepsHasBankedMotion = false
        func analyticsProfile() -> UserProfile {
            UserProfile(weightKg: weightKg, heightCm: heightCm, age: Double(age), sex: sex)
        }
        func enteredVO2max() -> (day: String, value: Double)? { nil }
    }

    @MainActor
    private final class Host: AnalysisHost {
        var lines: [String] = []
        var bools: [String: Bool] = [:]
        var strings: [String: String] = [:]
        var sleepStagerMethod: SleepStager.Method = .v1
        var dayCycleMode: DayCycleMode = .persisted(nil)
        var traces: Set<TestDomain> = []
        func analysisSettings() -> AnalysisSettings {
            AnalysisSettings(spo2CandidateDisplay: false, sleepStagerV2: false,
                             motionAwareWake: false, deepHrvWindow: false, dayCycleMode: dayCycleMode,
                             rhythmAge: false, healthspan: false, hrvBaselineEpoch: 0, recoveryBaselineEpoch: 0,
                             traces: traces, sleepStagerMethod: sleepStagerMethod)
        }
        func diagnostic(_ line: String, domain: TestDomain?) { lines.append(line) }
        func storedBool(_ key: String) -> Bool { bools[key] ?? false }
        func storedString(_ key: String) -> String? { strings[key] }
        func store(_ value: Bool, forKey key: String) { bools[key] = value }
        func store(_ value: String?, forKey key: String) { strings[key] = value }
        func store(_ value: Double, forKey key: String) {}
        func passWillStart() -> AnalysisPassTicket {
            AnalysisPassTicket(owedToken: nil, cpuSecondsAtStart: nil, assertionExpiriesAtStart: 0)
        }
        func passDidFinish(_ ticket: AnalysisPassTicket, elapsedSeconds: Double) -> AnalysisPassReport {
            AnalysisPassReport(settled: true, costLine: "re-score: cost test")
        }
        nonisolated func paceIfBackgrounded(since mark: inout UInt64) async {}
        func costReading() -> (cpuSeconds: Double?, batteryPercent: Int?) { (nil, nil) }
    }

    func testAPassOverAStoreWithNoHeartRateFinishesWithNothingScored() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })

        await engine.analyzeRecent(maxDays: 3, force: true, allowDayReuse: false)

        XCTAssertTrue(engine.results.isEmpty)
        XCTAssertFalse(engine.computing)
        XCTAssertNil(engine.analysisProgress, "progress is cleared on every exit")
        XCTAssertNotNil(engine.note, "a pass with nothing to score says so")
    }

    /// A data delete landing while a pass reads must not be undone by that pass's writes. The pass is
    /// dropped, the delete runs once it has ended, and the delete's re-score takes the dropped pass along
    /// with its whole window, so a wide pass does not come back as the default 21 days.
    func testADataDeleteDuringAPassDropsItAndTheRescoreKeepsItsWindow() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        var relaunched: [Int] = []
        engine.launchRescoreAfterDataDelete = { [weak engine] days in
            relaunched.append(days)
            Task { await engine?.analyzeRecent(maxDays: days, force: true, allowDayReuse: false) }
        }
        var deletedWhileComputing: Bool?
        var laterPassWindows: [Int] = []
        var delete: Task<Void, Never>?
        services.onStoreHandle = { [weak engine] in
            delete = Task {
                await engine?.withScoringHeld {
                    deletedWhileComputing = engine?.computing
                    services.onStoreHandle = { laterPassWindows.append(engine?.analysisProgress?.totalDays ?? -1) }
                }
            }
        }

        await engine.analyzeRecent(maxDays: 40, force: true, allowDayReuse: false)
        await delete?.value

        XCTAssertEqual(deletedWhileComputing, false, "the delete waits for the running pass to end")
        XCTAssertEqual(relaunched, [21], "one re-score follows the delete")
        XCTAssertEqual(laterPassWindows, [40], "the re-score takes the dropped pass along with its window")
        XCTAssertFalse(engine.computing)
        XCTAssertFalse(engine.isScoringHeldForDataDelete)
    }

    /// With no pass running the delete runs at once and is followed by one re-score.
    func testADataDeleteWithNoPassRunningRunsAtOnceAndRescores() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })
        var relaunched: [Int] = []
        engine.launchRescoreAfterDataDelete = { relaunched.append($0) }
        var ran = false
        await engine.withScoringHeld { ran = true }
        XCTAssertTrue(ran)
        XCTAssertEqual(relaunched, [21])
        XCTAssertEqual(services.storeHandleCalls, 0, "no pass ran around the delete")
    }

    /// Local midnight `daysAgo` calendar days back. Counted in days, not 24-hour steps, so a DST change
    /// inside the window cannot fold two keys onto one date late in the evening.
    private func dayStart(_ daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: Date()))!
    }

    private func dayKey(_ daysAgo: Int) -> String {
        StoreReader.localDayKey(dayStart(daysAgo))
    }

    func testSwitchingSleepMethodInvalidatesPersistedDayReuseInBothDirections() async throws {
        let store = try await WhoopStore.inMemory()
        let deviceId = "my-whoop"
        let yesterday = Calendar.current.date(byAdding: .day, value: -1,
                                              to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        let day = StoreReader.localDayKey(yesterday)
        let end = start + 8 * 3_600
        let hr = stride(from: start - 24 * 3_600, to: end, by: 60).map {
            HRSample(ts: $0, bpm: $0 < start ? 70 : 50)
        }
        let gravity = stride(from: start, to: end, by: 60).map {
            GravitySample(ts: $0, x: 0, y: 0, z: 1)
        }
        try await store.insert(Streams(hr: hr, gravity: gravity), deviceId: deviceId)
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: deviceId,
                                                         registeredWhoopIds: []))
        let host = Host()
        host.sleepStagerMethod = .v2
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: deviceId,
                                   host: host, messages: { "\($0)" })

        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: true)
        let originalRows = try await store.dayScanFingerprints(deviceId: deviceId + "-noop",
                                                              from: day, to: day)
        let original = try XCTUnwrap(originalRows[day], "The real pass must persist a reusable day")
        let originalSignature = try XCTUnwrap(original.semanticSignature)

        // No raw, profile, recipe or calendar input changes between these passes. The persisted
        // semantic fingerprint must prevent the previous method's result from being reused.
        for method in [SleepStager.Method.v3, .v2] {
            host.sleepStagerMethod = method
            host.lines.removeAll()
            await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: true)
            let rows = try await store.dayScanFingerprints(deviceId: deviceId + "-noop", from: day, to: day)
            let updated = try XCTUnwrap(rows[day])
            XCTAssertEqual(updated.inputRevision, original.inputRevision)
            XCTAssertEqual(updated.deviceRevision, original.deviceRevision)
            let signature = try XCTUnwrap(updated.semanticSignature)
            if method == .v3 {
                XCTAssertNotEqual(signature, originalSignature)
            } else {
                XCTAssertEqual(signature, originalSignature)
            }
            XCTAssertTrue(host.lines.contains {
                $0.hasPrefix("reuse day=\(day) reuse=false miss=") && $0.contains("semanticSignature")
            }, "A method switch must recompute the stored day even when reuse is allowed: \(host.lines)")
            XCTAssertTrue(host.lines.contains {
                $0.hasPrefix("reuse semantic diff") && $0.contains("sleepMethod:")
            }, "The cache miss must be attributed to the pipeline method")
        }
    }

    /// A store one recipe behind runs the whole rebuild: every step once, the weekly scores for every week
    /// the raw history covers, the stress proxy over the history, and only then both cursors.
    func testAMigrationRunsTheRebuildAndMovesTheRecipeLast() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.setCursor(AnalysisRecipe.cursor, AnalysisRecipe.currentVersion - 1)
        // A few raw samples 20 days back mark where the raw history begins (too few to score a day).
        let rawStart = Int(dayStart(20).timeIntervalSince1970) + 12 * 3_600
        try await store.insert(Streams(hr: (0..<10).map { HRSample(ts: rawStart + $0 * 60, bpm: 60) }),
                               deviceId: "my-whoop")
        // Three weeks of computed days with a slowly moving resting rate and HRV.
        let rows = (0...21).map { ago in
            DailyMetric(day: dayKey(ago), totalSleepMin: 420 + Double(ago % 3) * 10, efficiency: nil,
                        deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                        restingHr: 52 + ago % 4, avgHrv: 60 + Double(ago % 5), recovery: nil, strain: nil,
                        exerciseCount: nil)
        }
        _ = try await store.upsertDailyMetrics(rows, deviceId: "my-whoop-noop")
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })

        let ok = await engine.prepareAnalysisRecipe()

        XCTAssertTrue(ok)
        // The cost of a rebuild is logged: where it started, every step, the whole run.
        let label = AnalysisRecipe.label(AnalysisRecipe.currentVersion)
        let rebuildLines = host.lines.filter { $0.hasPrefix("rebuild \(label): ") }
        XCTAssertTrue(rebuildLines.first?.contains("start from") ?? false, rebuildLines.first ?? "no lines")
        XCTAssertEqual(rebuildLines.filter { $0.contains(" done, ") }.count,
                       AnalysisRecipe.RebuildStep.allCases.count)
        XCTAssertTrue(rebuildLines.last?.contains("finished, ") ?? false)
        let recipe = try await store.cursor(AnalysisRecipe.cursor)
        let position = try await store.cursor(AnalysisRecipe.rebuildCursor)
        XCTAssertEqual(recipe, AnalysisRecipe.currentVersion)
        XCTAssertEqual(position, AnalysisRecipe.rebuildPosition(target: AnalysisRecipe.currentVersion,
                                                                after: .publish))
        XCTAssertEqual(services.cardioRecomputes, 1)
        XCTAssertEqual(services.energyRefreshDays, [21], "21 days of raw history price the standard window")
        let vitality = try await store.metricSeries(deviceId: "my-whoop-noop", key: "vitality",
                                                    from: "0000-01-01", to: "9999-12-31")
        var expected: [String] = []
        var saturday = DailyAnalysis.saturdayKey(onOrBefore: dayKey(20))
        while saturday <= dayKey(0) {
            expected.append(saturday)
            saturday = WeeklyDigestEngine.addDays(saturday, 7)
        }
        XCTAssertEqual(vitality.map(\.day), expected, "one weekly row per week the raw history covers")
        let stress = try await store.metricSeries(deviceId: MetricResolver.whoopSource, key: "stress",
                                                  from: "0000-01-01", to: "9999-12-31")
        XCTAssertEqual(stress.count, rows.count - 1, "every day after the first has a stress reading")
    }

    /// A rebuild interrupted after its energy step resumes with the one step still owed.
    func testAnInterruptedRebuildRunsOnlyTheStepsStillOwed() async throws {
        let store = try await WhoopStore.inMemory()
        let target = AnalysisRecipe.currentVersion
        try await store.setCursor(AnalysisRecipe.cursor, target - 1)
        try await store.setCursor(AnalysisRecipe.rebuildCursor,
                                  AnalysisRecipe.rebuildPosition(target: target, after: .energyHistory))
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })

        let ok = await engine.prepareAnalysisRecipe()

        XCTAssertTrue(ok)
        XCTAssertEqual(services.cardioRecomputes, 0)
        XCTAssertTrue(services.energyRefreshDays.isEmpty)
        XCTAssertEqual(services.refreshes, 1, "only the journal and publish steps ran")
        let recipe = try await store.cursor(AnalysisRecipe.cursor)
        XCTAssertEqual(recipe, target)
    }

    // MARK: - The night with no motion of its own (#2890)

    /// A night that scored as nothing at all although it had heart rate all the way through, because the
    /// motion gate counted the 54-hour read WINDOW instead of the night (#2890, reported 2026-11-17).
    ///
    /// The shape is the one in the report, and it is not particular to any firmware: gravity reaches the
    /// store only through the history offload, so a strap whose offload stalls keeps the motion it
    /// delivered earlier — here the day before yesterday, inside the window's 30-hour lookback — while
    /// every night after it has none. The old gate saw those rows, decided there was motion, and the
    /// heart-rate-only fallback that exists for exactly this night never ran.
    func testANightWithMotionOnlyInTheLookbackIsStagedFromHeartRate() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        // Heart rate right through: asleep from 23:00 the evening before until 07:00, awake either side.
        let hr = stride(from: start - 10 * 3_600, to: start + 16 * 3_600, by: 60).map {
            HRSample(ts: $0, bpm: $0 >= start - 3_600 && $0 < start + 7 * 3_600 ? 50 : 70)
        }
        // Motion ONLY in the stale part of the window: 30 to 20 hours before the day, nothing in its night.
        let gravity = stride(from: start - 30 * 3_600, to: start - 20 * 3_600, by: 60).map {
            GravitySample(ts: $0, x: 0, y: 0, z: 1)
        }
        try await store.insert(Streams(hr: hr, gravity: gravity), deviceId: "my-whoop")

        let host = Host()
        host.traces = [.sleep]
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)

        let day = StoreReader.localDayKey(yesterday)
        let gate = try XCTUnwrap(host.lines.first { $0.hasPrefix("[sleep] hr-only gate day=\(day) ") },
                                 "the gate never ran for this night: \(host.lines)")
        XCTAssertTrue(gate.contains("attempted=true"), gate)
        XCTAssertTrue(gate.contains("grav=0 "), "the night has no motion of its own: \(gate)")
        XCTAssertFalse(gate.contains("windowGrav=0 "), "the window does hold the stale rows: \(gate)")
        let stored = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day).first
        XCTAssertGreaterThan(try XCTUnwrap(stored?.totalSleepMin), 0,
                             "the night is staged from heart rate instead of being lost")
    }

    /// A pass whose scores the store refused must not advance the watermark: the next idle tick would then
    /// skip the days that have no stored scores. The refusal is real, the same file opened read-only.
    func testARefusedScoreWriteLeavesTheWatermarkWhereItWas() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("refused-pass-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.sqlite").path
        let writable = try await WhoopStore(path: path)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        let hr = stride(from: start - 10 * 3_600, to: start + 16 * 3_600, by: 60).map {
            HRSample(ts: $0, bpm: $0 >= start - 3_600 && $0 < start + 7 * 3_600 ? 50 : 70)
        }
        try await writable.insert(Streams(hr: hr, gravity: hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }),
                                  deviceId: "my-whoop")
        let refusing = try WhoopStore.readOnly(path: path)
        let services = StoreServices(reader: StoreReader(store: refusing, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)

        XCTAssertFalse(engine.results.isEmpty, "the night was scored, only its write was refused")
        XCTAssertNil(host.strings[DailyAnalysis.analyzeWatermarkKey],
                     "a refused write must leave the pass owed: \(host.lines)")
    }

    /// A day whose raw read failed was not looked at, so its stored scores stay: the stale-row cleanup used to
    /// read "not produced this pass" as "no longer exists" and deleted it. Two nights are scored, then the
    /// raw read breaks while the earlier night is reused and the later one has new data to re-read.
    func testAFailedRawReadLeavesTheStoredDayAlone() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unread-day-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.sqlite").path
        let store = try await WhoopStore(path: path)
        let today = Calendar.current.startOfDay(for: Date())
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let start = Int(yesterday.timeIntervalSince1970)
        // Two nights of heart rate with motion, the second ending this morning.
        let hr = stride(from: start - 34 * 3_600, to: start + 32 * 3_600, by: 60).map { ts -> HRSample in
            let local = (ts - start + 48 * 3_600) % 86_400
            return HRSample(ts: ts, bpm: local >= 23 * 3_600 || local < 7 * 3_600 ? 50 : 70)
        }
        try await store.insert(Streams(hr: hr, gravity: hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }),
                               deviceId: "my-whoop")
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 3, force: true, allowDayReuse: false)
        let day = StoreReader.localDayKey(yesterday)
        let todayKey = StoreReader.localDayKey(today)
        let scored = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: todayKey, to: todayKey).first
        // A watch's import has a figure for every one of these days, enough of them for a score of its own.
        try await store.upsertDailyMetrics((0..<14).map { back in
            DailyMetric(day: StoreReader.localDayKey(Calendar.current.date(byAdding: .day, value: -back, to: today)!),
                        totalSleepMin: 111, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil,
                        restingHr: 60 + back % 3, avgHrv: 40 + Double(back % 5), recovery: nil, strain: nil, exerciseCount: nil)
        }, deviceId: MetricResolver.healthConnectSource)
        let before = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: todayKey).map(\.day)
        XCTAssertTrue(before.contains(day) && before.contains(todayKey), "both days scored first: \(before)")

        // New data for today only, then the raw read breaks.
        // Between two stored minutes and never in the future, so it is new data at any time of day: one after the last
        // stored reading (08:00 today) lies outside the window while local midnight is past and UTC midnight is not.
        let now = Int(Date().timeIntervalSince1970)
        try await store.insert(Streams(hr: [HRSample(ts: min(start + 32 * 3_600, now - now % 60) - 30, bpm: 72)]),
                               deviceId: "my-whoop")
        let raw = try DatabaseQueue(path: path)
        try await raw.write { try $0.execute(sql: "ALTER TABLE ppgHrSample RENAME TO ppgHrSampleBroken") }
        let host = Host()
        let second = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await second.analyzeRecent(maxDays: 14, force: true, allowDayReuse: true)

        let kept = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: todayKey, to: todayKey).first
        XCTAssertEqual(kept, scored, "the import's figures do not take the strap's place on a day that could not be read")
        XCTAssertTrue(host.lines.contains { $0.contains("reused 1 ") || $0.contains("reused 2 ") }, "\(host.lines)")
        let after = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: todayKey).map(\.day)
        XCTAssertTrue(after.contains(todayKey), "a day whose raw could not be read keeps its stored row: \(host.lines)")
        XCTAssertNil(host.strings[DailyAnalysis.analyzeWatermarkKey], "the unread day stays owed")
    }

    /// A failed read of a scored input other than heart rate is not an empty stream either. Scoring the day on it
    /// stored a night without its motion or beats, recorded the day as scanned and moved the watermark, so no later
    /// pass scored it again. The day must keep its stored row and stay owed, and the next pass must score it.
    private func assertAFailedReadKeepsTheDay(_ table: String, file: StaticString = #filePath,
                                              line: UInt = #line) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unread-\(table)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.sqlite").path
        let store = try await WhoopStore(path: path)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        // Two nights with motion and beats, ending at 20:00 yesterday, so they lie in the past at any time of day.
        let hr = stride(from: start - 34 * 3_600, to: start + 20 * 3_600, by: 60).map { ts -> HRSample in
            let local = (ts - start + 48 * 3_600) % 86_400
            return HRSample(ts: ts, bpm: local >= 23 * 3_600 || local < 7 * 3_600 ? 50 : 70)
        }
        let rr = hr.map { RRInterval(ts: $0.ts, rrMs: 60_000 / $0.bpm + ($0.ts / 60 % 5) * 8) }
        try await store.insert(Streams(hr: hr, rr: rr, gravity: hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }),
                               deviceId: "my-whoop")
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        await DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                            messages: { "\($0)" }).analyzeRecent(maxDays: 3, force: true, allowDayReuse: false)
        let day = StoreReader.localDayKey(yesterday)
        let before = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day)
        XCTAssertFalse(before.isEmpty, "the day scored first", file: file, line: line)

        // New data for that night, then the table cannot be read for one pass.
        try await store.insert(Streams(hr: [HRSample(ts: start + 30, bpm: 50)]), deviceId: "my-whoop")
        let raw = try DatabaseQueue(path: path)
        try await raw.write { try $0.execute(sql: "ALTER TABLE \(table) RENAME TO \(table)Broken") }
        let host = Host()
        await DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                            messages: { "\($0)" }).analyzeRecent(maxDays: 3, force: false, allowDayReuse: true)
        let kept = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day)
        XCTAssertEqual(kept, before, "the day keeps its stored row: \(host.lines)", file: file, line: line)
        XCTAssertTrue(host.lines.contains { $0.contains("day=\(day) SKIPPED") && $0.contains("read failed") },
                      "\(host.lines)", file: file, line: line)
        XCTAssertNil(host.strings[DailyAnalysis.analyzeWatermarkKey], "the unread day stays owed", file: file, line: line)

        // The table is back: the next ordinary pass scores the day and settles.
        try await raw.write { try $0.execute(sql: "ALTER TABLE \(table)Broken RENAME TO \(table)") }
        let linesBefore = host.lines.count
        await DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                            messages: { "\($0)" }).analyzeRecent(maxDays: 3, force: false, allowDayReuse: true)
        XCTAssertFalse(host.lines[linesBefore...].contains { $0.contains("day=\(day) SKIPPED") },
                       "scored again once readable: \(host.lines[linesBefore...])", file: file, line: line)
        XCTAssertNotNil(host.strings[DailyAnalysis.analyzeWatermarkKey], "and no longer owed", file: file, line: line)
    }

    /// A store with two nights of motion and beats (ending 20:00 yesterday, so in the past at any time of day), one
    /// host kept across passes, and the levers the retry tests pull.
    @MainActor
    private final class RetryRig {
        let store: WhoopStore
        let raw: DatabaseQueue
        let host = Host()
        let services: StoreServices
        let start: Int

        init(dir: URL) async throws {
            let path = dir.appendingPathComponent("s.sqlite").path
            store = try await WhoopStore(path: path)
            let yesterday = Calendar.current.date(byAdding: .day, value: -1,
                                                  to: Calendar.current.startOfDay(for: Date()))!
            let midnight = Int(yesterday.timeIntervalSince1970)
            start = midnight
            let hr = stride(from: midnight - 34 * 3_600, to: midnight + 20 * 3_600, by: 60).map { ts -> HRSample in
                let local = (ts - midnight + 48 * 3_600) % 86_400
                return HRSample(ts: ts, bpm: local >= 23 * 3_600 || local < 7 * 3_600 ? 50 : 70)
            }
            try await store.insert(Streams(hr: hr, gravity: hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }),
                                   deviceId: "my-whoop")
            services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
            raw = try DatabaseQueue(path: path)
        }

        /// One pass; answers the pass's own lines, its "scanned N, reused M" counts and the days it skipped.
        func pass(force: Bool, reuse: Bool = true, days: Int = 3) async -> (lines: [String], scanned: Int, reused: Int,
                                                              skipped: Set<String>) {
            let before = host.lines.count
            await DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                messages: { "\($0)" }).analyzeRecent(maxDays: days, force: force, allowDayReuse: reuse)
            let lines = Array(host.lines[before...])
            var scanned = 0, reused = 0
            if let line = lines.first(where: { $0.hasPrefix("re-score: scanned ") }) {
                let numbers = line.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if numbers.count >= 2 { scanned = numbers[0]; reused = numbers[1] }
            }
            let skipped = Set(lines.filter { $0.contains("SKIPPED") && $0.contains("read failed") }
                .compactMap { line -> String? in
                    guard let r = line.range(of: "day=") else { return nil }
                    return String(line[r.upperBound...].prefix(10))
                })
            return (lines, scanned, reused, skipped)
        }

        var watermark: String? { host.strings[DailyAnalysis.analyzeWatermarkKey] }
        var owed: Set<String> { DailyAnalysis.owedDays(host.strings[DailyAnalysis.owedDaysKey]) }

        func rows() async throws -> [DailyMetric] {
            try await store.dailyMetrics(deviceId: "my-whoop-noop", from: "2000-01-01", to: "2100-01-01")
        }

        func breakGravity() async throws {
            try await raw.write { try $0.execute(sql: "ALTER TABLE gravitySample RENAME TO gravitySampleBroken") }
        }

        func mendGravity() async throws {
            try await raw.write { try $0.execute(sql: "ALTER TABLE gravitySampleBroken RENAME TO gravitySample") }
        }

        /// The store takes no score, as with a full disk or a busy timeout.
        func refuseScores() async throws {
            try await raw.write {
                for event in ["INSERT", "UPDATE"] {
                    try $0.execute(sql: """
                        CREATE TRIGGER refuse\(event) BEFORE \(event) ON dailyMetric
                        BEGIN SELECT RAISE(ABORT, 'refused'); END
                        """)
                }
            }
        }

        func acceptScores() async throws {
            try await raw.write { try $0.execute(sql: "DROP TRIGGER refuseINSERT; DROP TRIGGER refuseUPDATE") }
        }
    }

    @MainActor
    private func retryRig() async throws -> RetryRig {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unread-retry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try await RetryRig(dir: dir)
    }

    /// A FORCED pass that rescores over inputs the watermark already covers (a recalibration or rebuild, nothing new
    /// from the strap) and cannot read gravity. The skipped days' old fingerprints still match their unchanged
    /// inputs, so an ordinary pass could reuse them without reading anything and settle while gravity is still
    /// gone. Each later pass must rescan exactly those days until it can read them, keep their stored rows
    /// meanwhile, and settle once gravity is back.
    @MainActor
    func testAFailedReadInAForcedPassIsRescannedUntilItCanBeRead() async throws {
        let rig = try await retryRig()
        let first = await rig.pass(force: true, reuse: false)
        let settled = rig.watermark
        XCTAssertNotNil(settled, "the first pass settles the window: \(first.lines)")
        let good = try await rig.rows()
        XCTAssertFalse(good.isEmpty)

        try await rig.breakGravity()
        let forced = await rig.pass(force: true, reuse: false)
        XCTAssertFalse(forced.skipped.isEmpty, "\(forced.lines)")
        XCTAssertNil(rig.watermark, "the skipped days are owed")
        var rows = try await rig.rows()
        XCTAssertEqual(rows, good, "the stored results are kept")

        // Gravity is still gone: the ordinary pass rescans the owed days, skips them again, and stays owed.
        let stillBroken = await rig.pass(force: false)
        // A skipped day is not counted as scanned; its skip line is the proof that it was read again (a reused
        // day prints none).
        XCTAssertEqual(stillBroken.skipped, forced.skipped, "the owed days are read again: \(stillBroken.lines)")
        XCTAssertNil(rig.watermark, "still owed while the read fails")
        rows = try await rig.rows()
        XCTAssertEqual(rows, good, "and the stored results are still kept")

        try await rig.mendGravity()
        let mended = await rig.pass(force: false)
        XCTAssertTrue(mended.skipped.isEmpty, "\(mended.lines)")
        XCTAssertGreaterThanOrEqual(mended.scanned, forced.skipped.count, "the owed days are scored")
        XCTAssertEqual(rig.watermark, settled, "and the pass settles")
        let calm = await rig.pass(force: false)
        XCTAssertFalse(calm.lines.contains { $0.hasPrefix("re-score: trigger") },
                       "nothing is owed any more, so the next ordinary pass stops at the gate: \(calm.lines)")
    }

    /// Days a Keep filled in stay on the list until a pass has stored their scores: not after a pass whose scores the
    /// store refused, not after one that could not read them, and not before a pass dropped for a data delete ran again.
    @MainActor
    func testKeptOlderDaysAreNotedOnlyWhenAPassStoredThem() async throws {
        let rig = try await retryRig()
        defer { OlderStrapRecords.scoreFailedAt.at = nil }
        try await rig.raw.write {
            try $0.execute(sql: "INSERT INTO strapPairing (strapId, peripheralId, pairedAt, scoreFrom) VALUES ('my-whoop', 'AA:01', ?, ?)",
                           arguments: [rig.start + 86_400, rig.start])
        }
        let engine = DailyAnalysis(services: rig.services, profile: Profile(), deviceId: "my-whoop", host: rig.host,
                                   messages: { "\($0)" })
        func score() async -> Bool {
            await engine.scoringKeptOlderDays(store: rig.store) {
                await engine.analyzeRecent(maxDays: 3, force: true, allowDayReuse: true)
            }
        }
        func waits() async throws -> Bool { try await OlderStrapRecords.toScore(store: rig.store) != nil }

        try await rig.refuseScores()
        var noted = await score()
        XCTAssertFalse(noted)
        var waiting = try await waits()
        XCTAssertTrue(waiting, "the store took no score")
        let paused = try await OlderStrapRecords.scoreDue(store: rig.store)
        XCTAssertNil(paused, "and the next minute does not run the pass again")
        let later = try await OlderStrapRecords.scoreDue(store: rig.store, now: Date().addingTimeInterval(3_601))
        XCTAssertNotNil(later)
        try await rig.acceptScores()

        try await rig.breakGravity()
        noted = await score()
        XCTAssertFalse(noted, "the days could not be read")
        try await rig.mendGravity()

        // A data delete drops the running pass; it runs again before the caller goes on.
        engine.launchRescoreAfterDataDelete = { [weak engine] days in
            Task { await engine?.analyzeRecent(maxDays: days, force: true, allowDayReuse: true) }
        }
        var waitingAtDelete: Bool?
        rig.services.onStoreHandle = { [weak engine] in
            Task { await engine?.withScoringHeld { waitingAtDelete = try? await waits() } }
        }
        noted = await score()
        XCTAssertEqual(waitingAtDelete, true, "the dropped pass noted nothing")
        XCTAssertTrue(noted)
        waiting = try await waits()
        XCTAssertFalse(waiting)
        let rows = try await rig.rows()
        XCTAssertTrue(rows.contains { $0.day == StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(rig.start))) })
    }

    /// A table that stays unreadable must not run a pass on every tick for ever. After three failed passes the days
    /// stop holding the watermark back; stored rows of earlier days stay, and once the table reads again the next
    /// pass scores them.
    @MainActor
    func testAReadThatKeepsFailingStopsHoldingPassesBack() async throws {
        let rig = try await retryRig()
        _ = await rig.pass(force: true, reuse: false)
        let settled = rig.watermark
        let good = try await rig.rows()
        let todayKey = StoreReader.localDayKey(Date())
        try await rig.breakGravity()
        _ = await rig.pass(force: true, reuse: false)
        XCTAssertNil(rig.watermark)
        _ = await rig.pass(force: false)
        XCTAssertNil(rig.watermark, "two failures still hold")
        _ = await rig.pass(force: false)
        XCTAssertEqual(rig.watermark, settled, "the third lets go")
        let calm = await rig.pass(force: false)
        XCTAssertFalse(calm.lines.contains { $0.hasPrefix("re-score: trigger") }, "\(calm.lines)")
        XCTAssertFalse(rig.owed.isEmpty, "the days are still written down")

        _ = await rig.pass(force: true)
        let kept = try await rig.rows().filter { $0.day != todayKey }
        XCTAssertEqual(kept, good.filter { $0.day != todayKey }, "earlier days keep their stored rows")

        try await rig.mendGravity()
        let mended = await rig.pass(force: true)
        XCTAssertTrue(mended.skipped.isEmpty, "\(mended.lines)")
        XCTAssertTrue(rig.owed.isEmpty)
        XCTAssertNil(rig.host.strings[DailyAnalysis.failedReadsKey])
        let rows = try await rig.rows()
        XCTAssertEqual(rows, good)
    }

    /// A day with no stored row at all is scored from what can be read once the read has failed three times.
    @MainActor
    func testADayWithoutARowIsScoredWithoutTheStreamThatKeepsFailing() async throws {
        let rig = try await retryRig()
        try await rig.breakGravity()
        for _ in 0..<3 { _ = await rig.pass(force: true, reuse: false) }
        var rows = try await rig.rows()
        XCTAssertTrue(rows.isEmpty, "not before the third failure")
        let fourth = await rig.pass(force: true, reuse: false)
        rows = try await rig.rows()
        XCTAssertFalse(rows.isEmpty, "\(fourth.lines)")
        XCTAssertTrue(fourth.lines.contains { $0.contains("scored WITHOUT gravity") }, "\(fourth.lines)")
    }

    /// A shorter pass between the failed read and the retry, as every sleep edit starts one. It reads its own days
    /// and says nothing about the older one, which must stay owed and hold the watermark back until the ordinary
    /// pass has read it.
    @MainActor
    func testAShorterPassDoesNotForgetAnOlderUnreadDay() async throws {
        let rig = try await retryRig()
        _ = await rig.pass(force: true, reuse: false)
        let settled = rig.watermark
        try await rig.breakGravity()
        let forced = await rig.pass(force: true, reuse: false)
        XCTAssertGreaterThan(forced.skipped.count, 1, "\(forced.lines)")
        try await rig.mendGravity()

        let short = await rig.pass(force: true, days: 1)
        XCTAssertTrue(short.skipped.isEmpty, "\(short.lines)")
        XCTAssertFalse(rig.owed.isEmpty, "the older days were not read")
        XCTAssertTrue(rig.owed.isStrictSubset(of: forced.skipped), "today was: \(rig.owed)")
        XCTAssertNil(rig.watermark, "so the pass is not settled")

        let older = rig.owed.count
        let ordinary = await rig.pass(force: false)
        XCTAssertEqual(ordinary.scanned, older, "exactly the older days are read: \(ordinary.lines)")
        XCTAssertTrue(rig.owed.isEmpty)
        XCTAssertEqual(rig.watermark, settled)
        let calm = await rig.pass(force: false)
        XCTAssertFalse(calm.lines.contains { $0.hasPrefix("re-score: trigger") }, "nothing owed: \(calm.lines)")
    }

    /// A day only a history pass reaches (more than 21 days back) stays owed, but must not hold the watermark back:
    /// no ordinary tick would read it, so every tick would run for nothing.
    @MainActor
    func testAnOwedDayBeforeTheRoutineWindowDoesNotRerunTheOrdinaryPass() async throws {
        let rig = try await retryRig()
        let old = StoreReader.localDayKey(Calendar.current.date(byAdding: .day, value: -30, to: Date())!)
        rig.host.strings[DailyAnalysis.owedDaysKey] = old
        _ = await rig.pass(force: false)
        XCTAssertNotNil(rig.watermark)
        XCTAssertEqual(rig.owed, [old])
        let calm = await rig.pass(force: false)
        XCTAssertTrue(calm.lines.isEmpty, "\(calm.lines)")
        _ = await rig.pass(force: true, days: 32)
        XCTAssertTrue(rig.owed.isEmpty, "a pass wide enough reads it")
    }

    /// A forced pass over unchanged inputs whose scores the store refuses: the watermark already matched and every
    /// old fingerprint too, so the new scores were never tried again. The next ordinary pass must score the days.
    @MainActor
    func testRefusedScoresAreScoredAgainByTheNextOrdinaryPass() async throws {
        let rig = try await retryRig()
        let first = await rig.pass(force: true, reuse: false)
        let settled = rig.watermark
        try await rig.refuseScores()
        let refused = await rig.pass(force: true, reuse: false)
        XCTAssertTrue(refused.lines.contains { $0.contains("scores not stored") }, "\(refused.lines)")
        XCTAssertNil(rig.watermark)

        try await rig.acceptScores()
        let retried = await rig.pass(force: false)
        XCTAssertEqual(retried.scanned, first.scanned, "\(retried.lines)")
        XCTAssertTrue(rig.owed.isEmpty)
        XCTAssertEqual(rig.watermark, settled)
    }

    /// An ordinary pass after new data for one day, with gravity unreadable: only the moved day is scanned and
    /// skipped; the others stay reusable on every later pass, the moved day is read again on each, and the pass
    /// converges once gravity is back.
    @MainActor
    func testOnlyTheUnreadDayIsRetriedAndTheOthersStayReusable() async throws {
        let rig = try await retryRig()
        _ = await rig.pass(force: true, reuse: false)
        let good = try await rig.rows()
        let settled = rig.watermark

        // A reading a minute ago moves today's inputs (and at most yesterday's); the oldest day stays unmoved.
        try await rig.store.insert(Streams(hr: [HRSample(ts: Int(Date().timeIntervalSince1970) - 60, bpm: 50)]),
                                   deviceId: "my-whoop")
        try await rig.breakGravity()
        let broken = await rig.pass(force: false)
        XCTAssertFalse(broken.skipped.isEmpty, "\(broken.lines)")
        XCTAssertGreaterThan(broken.reused, 0, "the unmoved days are reused: \(broken.lines)")
        // New data moved the sensor revision, so the watermark held at its old value already keeps the pass owed.
        XCTAssertEqual(rig.watermark, settled, "not advanced past the unread day")

        let again = await rig.pass(force: false)
        XCTAssertEqual(again.skipped, broken.skipped, "the unread day is read again: \(again.lines)")
        XCTAssertEqual(again.reused, broken.reused, "and the others are still reused")
        XCTAssertEqual(rig.watermark, settled)
        let kept = try await rig.rows()
        XCTAssertEqual(kept, good, "every stored result is kept while the read fails")

        try await rig.mendGravity()
        let mended = await rig.pass(force: false)
        XCTAssertTrue(mended.skipped.isEmpty, "\(mended.lines)")
        XCTAssertEqual(mended.reused, broken.reused, "the others are still reused: \(mended.lines)")
        XCTAssertGreaterThanOrEqual(mended.scanned, broken.skipped.count)
        XCTAssertNotNil(rig.watermark)
        XCTAssertNotEqual(rig.watermark, settled, "and the pass settles on the new data")
    }

    func testAFailedGravityReadLeavesTheStoredDayAlone() async throws {
        try await assertAFailedReadKeepsTheDay("gravitySample")
    }

    /// A repeat sync should leave the same source for every retained series point as a full scan.
    @MainActor
    func testDayReuseKeepsMetricSources() async throws {
        let rig = try await retryRig()
        func sources() async throws -> [String] {
            try await rig.raw.read { db in
                try String.fetchAll(db, sql: """
                    SELECT p.day || '/' || p.key || '/' || p.sourceId
                    FROM scoreInputProvenance p JOIN metricSeries m USING (deviceId, day, key)
                    WHERE p.deviceId = 'my-whoop-noop' ORDER BY p.day, p.key
                    """)
            }
        }
        _ = await rig.pass(force: true, reuse: false)
        let original = try await sources()
        XCTAssertFalse(original.isEmpty)
        let repeatPass = await rig.pass(force: true)
        XCTAssertGreaterThan(repeatPass.reused, 0)
        let repeated = try await sources()
        XCTAssertEqual(repeated, original)
    }

    @MainActor
    func testUnreadDayKeepsProvenanceDuringPartialPass() async throws {
        let rig = try await retryRig()
        _ = await rig.pass(force: true, reuse: false)
        let day = StoreReader.localDayKey(Date())
        try await rig.raw.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO scoreInputProvenance(deviceId,day,key,sourceId) VALUES (?,?,?,?)",
                           arguments: ["my-whoop-noop", day, "recovery", "original"])
        }
        rig.host.strings[DailyAnalysis.owedDaysKey] = day
        try await rig.breakGravity()
        let partial = await rig.pass(force: true)
        XCTAssertTrue(partial.skipped.contains(day))
        XCTAssertGreaterThan(partial.reused, 0)
        let source = try await rig.store.scoreInputSource(deviceId: "my-whoop-noop", day: day, key: "recovery")
        XCTAssertEqual(source, "original")
    }

    func testFailedEventReadKeepsScores() async throws {
        try await assertAFailedReadKeepsTheDay("event")
    }

    func testFailedSpo2ReadKeepsScores() async throws {
        try await assertAFailedReadKeepsTheDay("spo2Sample")
    }

    func testFailedPhoneUseReadKeepsScores() async throws {
        try await assertAFailedReadKeepsTheDay("phoneUseEvent")
    }

    func testFailedBandStateReadKeepsScores() async throws {
        try await assertAFailedReadKeepsTheDay("sleepStateSample")
    }

    @MainActor
    func testMatchingWatermarkCannotHideReachableDebt() async throws {
        let rig = try await retryRig()
        _ = await rig.pass(force: true, reuse: false)
        let day = StoreReader.localDayKey(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        rig.host.strings[DailyAnalysis.owedDaysKey] = day
        let retry = await rig.pass(force: false)
        XCTAssertEqual(retry.scanned, 1)
        XCTAssertTrue(rig.owed.isEmpty)
    }

    @MainActor
    func testFutureDebtDoesNotBlockToday() async throws {
        let rig = try await retryRig()
        let tomorrow = StoreReader.localDayKey(Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        rig.host.strings[DailyAnalysis.owedDaysKey] = tomorrow
        _ = await rig.pass(force: false)
        XCTAssertEqual(rig.owed, [tomorrow])
        XCTAssertNotNil(rig.watermark)
    }

    func testAFailedBeatReadLeavesTheStoredDayAlone() async throws {
        try await assertAFailedReadKeepsTheDay("rrInterval")
    }

    func testAFailedSkinTemperatureReadLeavesTheStoredDayAlone() async throws {
        try await assertAFailedReadKeepsTheDay("skinTempSample")
    }

    func testAFailedStepReadLeavesTheStoredDayAlone() async throws {
        try await assertAFailedReadKeepsTheDay("stepSample")
    }

    /// The gate still holds where it should: an ordinary night WITH motion goes the motion way, and the
    /// heart-rate fallback is not offered a night the detector can stage itself.
    func testANightWithItsOwnMotionDoesNotReachTheFallback() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        let hr = stride(from: start - 10 * 3_600, to: start + 16 * 3_600, by: 60).map {
            HRSample(ts: $0, bpm: $0 >= start - 3_600 && $0 < start + 7 * 3_600 ? 50 : 70)
        }
        let gravity = hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }
        try await store.insert(Streams(hr: hr, gravity: gravity), deviceId: "my-whoop")

        let host = Host()
        host.traces = [.sleep]
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)

        let day = StoreReader.localDayKey(yesterday)
        XCTAssertNil(host.lines.first { $0.hasPrefix("[sleep] hr-only gate day=\(day) ") },
                     "a night with its own motion never reaches this gate")
    }

    // MARK: - Effort's workout time (#2438)

    /// Yesterday as the smoke tests above build it (a night at 50 bpm after a day at 70), then a still day at
    /// 70 once a minute. `walk` adds a detected bout at 15:00: a 15-minute warm-up at 100 bpm (below 50 % HRR)
    /// and 20 minutes at 155, both moving, once a second. `lowHour` adds an hour at 100 bpm sitting still from
    /// 18:00, once a second, which no detector takes for a workout.
    private func seedYesterday(_ store: WhoopStore, walk: Bool, lowHour: Bool,
                               deviceId: String = "my-whoop") async throws -> (start: Int, day: String) {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        let walkStart = start + 15 * 3_600, walkEnd = walkStart + 35 * 60
        let lowStart = start + 18 * 3_600, lowEnd = lowStart + 3_600
        // Typed closures: as one chain, Xcode 26's compiler gives up on this expression.
        let minutes: [Int] = stride(from: start - 24 * 3_600, to: start + 22 * 3_600, by: 60).filter { (t: Int) -> Bool in
            if walk, t >= walkStart, t < walkEnd { return false }
            return !(lowHour && t >= lowStart && t < lowEnd)
        }
        let nightEnd = start + 8 * 3_600
        var hr: [HRSample] = minutes.map { (t: Int) -> HRSample in
            HRSample(ts: t, bpm: t < start || t >= nightEnd ? 70 : 50)
        }
        var gravity = hr.filter { $0.ts >= start }.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }
        if walk {
            for t in walkStart ..< walkEnd {
                hr.append(HRSample(ts: t, bpm: t < walkStart + 15 * 60 ? 100 : 155))
                gravity.append(GravitySample(ts: t, x: Double(t % 2) * 0.5, y: 0, z: 1))
            }
        }
        if lowHour {
            for t in lowStart ..< lowEnd {
                hr.append(HRSample(ts: t, bpm: 100))
                gravity.append(GravitySample(ts: t, x: 0, y: 0, z: 1))
            }
        }
        try await store.insert(Streams(hr: hr.sorted { $0.ts < $1.ts }, gravity: gravity.sorted { $0.ts < $1.ts }),
                               deviceId: deviceId)
        return (start, StoreReader.localDayKey(yesterday))
    }

    private func storedEffort(_ store: WhoopStore, _ day: String) async throws -> Double {
        let row = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day).first
        return try XCTUnwrap(row?.strain)
    }

    private func workout(_ start: Int, _ end: Int, sport: String, source: String) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: Double(end - start),
                   energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil)
    }

    /// A manual workout's heart rate the wearer typed stays as typed when the strap's own trace later fills its
    /// Effort: the rescore took the typed average for its own (AGENT_RULES: never replace a supplied value).
    func testATypedAverageHeartRateSurvivesTheRescore() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, _) = try await seedYesterday(store, walk: false, lowHour: false)
        let from = start + 15 * 3_600, to = from + 30 * 60
        try await store.insert(Streams(hr: (from ... to).map { HRSample(ts: $0, bpm: 120) }), deviceId: "my-whoop")
        let typed = WorkoutRow(startTs: from, endTs: to, sport: "Running", source: "manual", durationS: 1_800,
                               energyKcal: nil, avgHr: 150, maxHr: nil, strain: nil, distanceM: nil,
                               zonesJSON: nil, notes: nil, steps: nil)
        _ = try await store.upsertWorkouts([typed], deviceId: "my-whoop")
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)

        let rows = try await store.workouts(deviceId: "my-whoop", from: from - 1, to: to + 1, limit: 10)
        let row = try XCTUnwrap(rows.first { $0.startTs == from })
        XCTAssertNotNil(row.strain, "the strap's trace still fills the Effort")
        XCTAssertEqual(row.avgHr, 150, "the typed average stays")
    }

    /// The stored day and `LiveEffort` read one resolver, the union the Workouts list shows: an activity file,
    /// a lifting session and a retained strap's recording count, a dismissed detected row does not.
    func testEffortWorkoutTimeIsTheUnionTheWorkoutsListShows() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "new-mg",
                                                         registeredWhoopIds: ["new-mg", "old-five"]))
        let t = Int(Date().timeIntervalSince1970) - 10 * 3_600
        _ = try await store.upsertWorkouts([workout(t, t + 600, sport: "Walking", source: "activity-file")],
                                           deviceId: "activity-file")
        _ = try await store.upsertWorkouts([workout(t + 1_000, t + 1_600, sport: "Squat", source: "lifting")],
                                           deviceId: "lifting")
        _ = try await store.upsertWorkouts([workout(t + 2_000, t + 2_600, sport: "Running", source: "manual")],
                                           deviceId: "old-five")
        _ = try await store.upsertWorkouts([workout(t + 3_000, t + 3_600, sport: "detected", source: "my-whoop-noop")],
                                           deviceId: "my-whoop-noop")
        services.dismissedWorkoutSpans = ["\(t + 3_000):\(t + 3_600)"]

        let spans = await DailyAnalysis.effortWorkoutSpans(services: services, from: t - 60, to: t + 4_000)

        XCTAssertEqual(Set(spans.map(\.lowerBound)), [t, t + 1_000, t + 2_000])
    }

    /// A workout imported after its day was scored reaches that day's stored Effort: the pass reads it
    /// (the activity-file namespace was never read for the stored day) and the day's signature sees it, so a
    /// pass allowed to reuse days re-derives this one instead of keeping the old Effort.
    func testAWorkoutImportedLaterReachesTheStoredDay() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, day) = try await seedYesterday(store, walk: false, lowHour: true)
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: true)
        let before = try await storedEffort(store, day)

        let lowStart = start + 18 * 3_600
        _ = try await store.upsertWorkouts([workout(lowStart, lowStart + 3_600, sport: "Walking",
                                                    source: "activity-file")], deviceId: "activity-file")
        host.lines.removeAll()
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: true)

        let after = try await storedEffort(store, day)
        XCTAssertGreaterThan(after, before,
                             "the hour below 50 % HRR counts once it is workout time")
        XCTAssertTrue(host.lines.contains {
            $0.hasPrefix("reuse day=\(day) reuse=false miss=") && $0.contains("semanticSignature")
        }, "the import must re-derive the day, not reuse it: \(host.lines)")
    }

    /// A changed workout derives the days it touches again and keeps the others, and the stored days are the ones
    /// a pass over every day stores. New data on a day it does not touch is scored by the same pass.
    func testAnEditedWorkoutDerivesOnlyItsDaysAgain() async throws {
        let store = try await WhoopStore.inMemory()
        // Eight nights and days, ending yesterday at 20:00, so no time of day changes the fixture.
        let first = Int(dayStart(8).timeIntervalSince1970), end = Int(dayStart(1).timeIntervalSince1970) + 20 * 3_600
        let hr = stride(from: first, to: end, by: 60).map { ts -> HRSample in
            let hour = (ts - first) / 3_600 % 24
            return HRSample(ts: ts, bpm: hour >= 23 || hour < 7 ? 50 : hour == 17 ? 140 : 70)
        }
        try await store.insert(Streams(hr: hr, gravity: hr.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }),
                               deviceId: "my-whoop")
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        func scanned(_ pass: () async -> Void) async throws -> Int {
            host.lines.removeAll()
            await pass()
            let line = try XCTUnwrap(host.lines.first { $0.contains("re-score: scanned ") }, "\(host.lines)")
            return try XCTUnwrap(line.split(separator: " ").compactMap { Int($0) }.first)
        }
        func stored() async throws -> [DailyMetric] {
            try await store.dailyMetrics(deviceId: "my-whoop-noop", from: dayKey(9), to: dayKey(0))
        }
        /// Every source label in the window (which device a day's scores and series points came from) and every point.
        func labels() async throws -> [String] {
            try await store.registryWriter.read { db in
                try String.fetchAll(db, sql: """
                    SELECT day || ' ' || key || '=' || sourceId FROM scoreInputProvenance
                    WHERE deviceId = 'my-whoop-noop' ORDER BY day, key
                    """) + String.fetchAll(db, sql: """
                    SELECT 'point ' || deviceId || ' ' || day || ' ' || key || '=' || value FROM metricSeries
                    ORDER BY deviceId, day, key
                    """)
            }
        }
        // Twice: the traits the first pass learns are scored with from the second on.
        for _ in 0..<2 { await engine.analyzeRecent(maxDays: 7, allowDayReuse: false) }

        let start = Int(dayStart(4).timeIntervalSince1970) + 17 * 3_600
        let added = workout(start, start + 3_600, sport: "Running", source: "manual")
        _ = try await store.upsertWorkouts([added], deviceId: "my-whoop")
        let afterAdd = try await scanned { await engine.analyzeRecent(maxDays: 7, editedWorkouts: [added]) }
        XCTAssertTrue((1...3).contains(afterAdd), "scanned \(afterAdd)")
        XCTAssertTrue(host.lines.contains { $0.hasPrefix("reuse day=\(dayKey(4)) reuse=false") }, "\(host.lines)")
        let scoped = try await stored()
        let scopedLabels = try await labels()
        await engine.analyzeRecent(maxDays: 7, allowDayReuse: false)
        let full = try await stored()
        XCTAssertEqual(scoped, full)
        let fullLabels = try await labels()
        XCTAssertTrue(fullLabels.contains { $0.hasPrefix("\(dayKey(6)) active_min") }, "\(fullLabels)")
        XCTAssertEqual(scopedLabels, fullLabels, "a reused day keeps the labels of the points it keeps")

        // The same workout with other calories: the day's signature does not see it, and the day is still derived again.
        let corrected = WorkoutRow(startTs: added.startTs, endTs: added.endTs, sport: added.sport, source: added.source,
                                   durationS: added.durationS, energyKcal: 480, avgHr: added.avgHr, maxHr: added.maxHr,
                                   strain: added.strain, distanceM: added.distanceM, zonesJSON: added.zonesJSON,
                                   notes: added.notes, steps: added.steps)
        _ = try await store.upsertWorkouts([corrected], deviceId: "my-whoop")
        // Meanwhile a late reading reached another day.
        let late = Int(dayStart(2).timeIntervalSince1970) + 12 * 3_600 + 30
        try await store.insert(Streams(hr: [HRSample(ts: late, bpm: 71)]), deviceId: "my-whoop")
        _ = try await scanned { await engine.analyzeRecent(maxDays: 7, editedWorkouts: [added, corrected]) }
        XCTAssertTrue(host.lines.contains { $0 == "reuse day=\(dayKey(4)) reuse=false miss=workoutEdited" }, "\(host.lines)")
        XCTAssertTrue(host.lines.contains { $0.hasPrefix("reuse day=\(dayKey(2)) reuse=false miss=inputRevision") },
                      "the late reading is scored, not passed over: \(host.lines)")
        XCTAssertFalse(host.lines.contains { $0.hasPrefix("reuse day=\(dayKey(6)) reuse=false") }, "\(host.lines)")

        // A workout changes, a reading arrives on another day, and motion cannot be read: the days that had to be
        // derived keep everything they had, as the reused ones do.
        let rowsBefore = try await stored(), labelsBefore = try await labels()
        let again = workout(start, start + 5_400, sport: "Running", source: "manual")
        _ = try await store.upsertWorkouts([again], deviceId: "my-whoop")
        try await store.insert(Streams(hr: [HRSample(ts: late + 60, bpm: 72)]), deviceId: "my-whoop")
        try await store.registryWriter.write { try $0.execute(sql: "ALTER TABLE gravitySample RENAME TO gravityGone") }
        await engine.analyzeRecent(maxDays: 7, editedWorkouts: [corrected, again])
        let owed = DailyAnalysis.owedDays(host.strings[DailyAnalysis.owedDaysKey])
        XCTAssertTrue(owed.isSuperset(of: [dayKey(4), dayKey(2)]), "\(owed)")
        XCTAssertFalse(owed.contains(dayKey(6)), "\(owed)")
        let unreadRows = try await stored(), unreadLabels = try await labels()
        XCTAssertEqual(unreadRows, rowsBefore)
        XCTAssertEqual(unreadLabels, labelsBefore)

        // Once motion is back, the next pass scores both days without being told of the workout again.
        try await store.registryWriter.write { try $0.execute(sql: "ALTER TABLE gravityGone RENAME TO gravitySample") }
        await engine.analyzeRecent(maxDays: 7)
        XCTAssertEqual(DailyAnalysis.owedDays(host.strings[DailyAnalysis.owedDaysKey]), [])
        let mendedRows = try await stored(), mendedLabels = try await labels()
        await engine.analyzeRecent(maxDays: 7, allowDayReuse: false)
        let finalRows = try await stored(), finalLabels = try await labels()
        XCTAssertEqual(mendedRows, finalRows)
        XCTAssertEqual(mendedLabels, finalLabels)
    }

    /// Training Load plan, phase 2, Q20 and AI-39: the pass stores each day's active minutes. The walk's twenty
    /// minutes at 155 bpm count as vigorous workout minutes; its warm-up at 100 bpm stays under 40 % of the
    /// reserve, and with no step stream nothing outside the workout counts as everyday movement.
    func testThePassStoresTheDaysActiveMinutes() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, day) = try await seedYesterday(store, walk: true, lowHour: false)
        let walkStart = start + 15 * 3_600
        _ = try await store.upsertWorkouts([workout(walkStart, walkStart + 35 * 60, sport: "Walking",
                                                    source: "activity-file")], deviceId: "activity-file")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let services = StoreServices(reader: reader)
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        let stored = await reader.storedActiveMinutesByDay(fromDay: day, toDay: day)
        let minutes = try XCTUnwrap(stored[day])
        XCTAssertGreaterThanOrEqual(minutes.sessionVigorous, 15, "\(minutes)")
        XCTAssertLessThanOrEqual(minutes.sessionVigorous, 20, "\(minutes)")
        XCTAssertEqual(minutes.everydayModerate + minutes.everydayVigorous, 0, "no steps, no everyday minutes")
    }

    /// With activity detection on, the pass stores the day's suggestions for the screens to read; off, it
    /// stores nothing. The walk-shaped bout of the fixture has no step stream, so it is a heart-rate span.
    func testThePassStoresActivitySuggestionsOnlyWhenDetectionIsOn() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, _) = try await seedYesterday(store, walk: true, lowHour: false)
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        let walkStart = start + 15 * 3_600
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        var stored = try await store.activityCandidates(deviceId: "my-whoop", from: start, to: start + 86_400)
        XCTAssertTrue(stored.isEmpty)

        host.bools[ActivitySuggestions.enabledKey] = true
        host.traces = [.workouts]
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        stored = try await store.activityCandidates(deviceId: "my-whoop", from: start, to: start + 86_400)
        let hit = try XCTUnwrap(stored.first { $0.track == "heartRate" && abs($0.startTs - walkStart) <= 120 },
                                "got \(stored)")
        XCTAssertEqual((hit.endTs - hit.startTs) / 60, 35, accuracy: 2)
        XCTAssertEqual(hit.ruleVersion, ActivityCandidates.ruleVersion)
        XCTAssertTrue(host.lines.contains { $0.hasPrefix("activityShadow") && $0.contains("track=heartRate rule=\(ActivityCandidates.ruleVersion)") },
                      "got \(host.lines.filter { $0.hasPrefix("activityShadow") })")
    }

    func testActivitySuggestionsFollowTheActiveStrapWhileDailyScoresKeepTheirCanonicalID() async throws {
        let store = try await WhoopStore.inMemory()
        let activeID = "whoop-repaired"
        let (start, day) = try await seedYesterday(store, walk: true, lowHour: false, deviceId: activeID)
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: activeID, brand: "WHOOP", model: "WHOOP 5.0", sourceKind: .liveBLE,
                                      capabilities: [], status: .paired, addedAt: start, lastSeenAt: start))
        try registry.setActive(activeID)
        let reader = StoreReader(store: store, activeDeviceId: activeID, registeredWhoopIds: [activeID])
        let host = Host()
        host.dayCycleMode = .midnight
        host.bools[ActivitySuggestions.enabledKey] = true
        let engine = DailyAnalysis(services: StoreServices(reader: reader), profile: Profile(),
                                   deviceId: "my-whoop", host: host, messages: { "\($0)" })

        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)

        let suggestions = try await store.activityCandidates(deviceId: activeID, from: start, to: start + 86_400)
        let scores = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day)
        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertNotNil(scores.first?.restingHr)
    }

    /// The Workouts test mode writes one shadow line per bout of the day, scored against the wearer's own
    /// entries; a confirmed suggestion is not ground truth, a hand-logged session is. Off, nothing is written.
    func testShadowLinesScoreEachBoutAgainstTheWearersOwnEntries() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, day) = try await seedYesterday(store, walk: true, lowHour: false)
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        let walkStart = start + 15 * 3_600
        let shadow = { host.lines.filter { $0.hasPrefix("activityShadow day=\(day) track=dayBout rule=v0") } }

        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        XCTAssertTrue(shadow().isEmpty, "the test mode is off")

        host.traces = [.workouts]
        _ = try await store.upsertWorkouts([workout(walkStart, walkStart + 35 * 60, sport: "Walking",
                                                    source: WorkoutSource.confirmedSuggestionSource)],
                                           deviceId: "my-whoop")
        host.lines.removeAll()
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        XCTAssertFalse(shadow().isEmpty, "got \(host.lines.filter { $0.hasPrefix("activityShadow") })")
        XCTAssertTrue(shadow().allSatisfy { $0.hasSuffix("result=unlabelled") },
                      "a confirmed suggestion is not an entry: \(shadow())")

        _ = try await store.upsertWorkouts([workout(walkStart, walkStart + 35 * 60, sport: "Walking",
                                                    source: "manual")], deviceId: "my-whoop")
        host.lines.removeAll()
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        XCTAssertTrue(shadow().contains { $0.hasSuffix("result=matched kind=walk") }, "got \(shadow())")
    }

    /// The activity refresh stores what the full pass stores from the same streams, detected bout included,
    /// and a dismissed bout leaves both. It never lowers the value already stored for the day.
    func testTheActivityRefreshScoresTheDayAsTheFullPassDoes() async throws {
        let store = try await WhoopStore.inMemory()
        let (start, day) = try await seedYesterday(store, walk: true, lowHour: false)
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let host = Host()
        host.dayCycleMode = .midnight
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: host,
                                   messages: { "\($0)" })
        let lateThatDay = Date(timeIntervalSince1970: TimeInterval(start + 23 * 3_600))

        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        let passed = try await storedEffort(store, day)
        // Clear the stored value so the refresh's own score is what lands.
        _ = try await store.updateDailyStrains([(day: day, strain: 0)], deviceId: "my-whoop-noop")
        _ = await engine.refreshCurrentDayActivity(now: lateThatDay)
        let refreshed = try await storedEffort(store, day)
        XCTAssertEqual(refreshed, passed, accuracy: 1e-9,
                       "the refresh counts the warm-up inside the detected bout, as the pass does")

        services.dismissedWorkoutSpans = ["\(start + 15 * 3_600):\(start + 15 * 3_600 + 60)"]
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        let dismissed = try await storedEffort(store, day)
        XCTAssertLessThan(dismissed, passed, "a dismissed bout's warm-up is not workout time")
        _ = try await store.updateDailyStrains([(day: day, strain: 0)], deviceId: "my-whoop-noop")
        _ = await engine.refreshCurrentDayActivity(now: lateThatDay)
        let refreshedDismissed = try await storedEffort(store, day)
        XCTAssertEqual(refreshedDismissed, dismissed, accuracy: 1e-9)

        _ = try await store.updateDailyStrains([(day: day, strain: dismissed + 5)], deviceId: "my-whoop-noop")
        _ = await engine.refreshCurrentDayActivity(now: lateThatDay)
        let floored = try await storedEffort(store, day)
        XCTAssertEqual(floored, dismissed + 5, accuracy: 1e-9,
                       "the refresh never lowers the stored value; the next full pass decides")
    }

    // MARK: - Rebuild

    /// The daily step returns only once the heal re-pass a pass queued for itself has finished. The queue
    /// resumes a pass's waiters and starts the queued re-pass in one synchronous stretch, so a check for a
    /// queued request after `analyzeRecent` returned found none and the later steps ran beside the re-pass.
    func testTheDailyHistoryStepWaitsForTheHealRepass() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })
        // The first pass queues a follow-up while it runs, as the #899 heal does.
        services.onStoreHandle = { [weak engine] in engine?.enqueueFollowup(maxDays: 3, reason: .semanticChange) }

        try await engine.runDailyHistoryPass(days: 3)

        XCTAssertGreaterThanOrEqual(services.storeHandleCalls, 2, "the step's pass and the queued re-pass both ran")
        XCTAssertFalse(engine.computing, "no pass is still running when the step returns")
    }

    // MARK: - Sleep marks bound the night without locking it (2026-12-11)

    /// A tester tapped "going to sleep" at 04:09 while the strap had synced only to 05:33. The old path wrote
    /// the tap as a hand correction at that moment, so the night stayed 78 minutes long while eleven hours of
    /// sleep arrived after it. Here the first pass sees the night only to 01:00, the rest arrives, and the
    /// second pass must give the whole night, still starting at the tap and still a detected row.
    func testABedtimeTapBeforeTheNightHasSyncedDoesNotLockIt() async throws {
        let store = try await WhoopStore.inMemory()
        let services = StoreServices(reader: StoreReader(store: store, activeDeviceId: "my-whoop",
                                                         registeredWhoopIds: []))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let start = Int(yesterday.timeIntervalSince1970)
        // Asleep (still, 50 bpm) from 23:00 the evening before until 07:00, awake (moving, 70 bpm) either side.
        func asleep(_ t: Int) -> Bool { t >= start - 3_600 && t < start + 7 * 3_600 }
        let hr = stride(from: start - 10 * 3_600, to: start + 16 * 3_600, by: 60).map {
            HRSample(ts: $0, bpm: asleep($0) ? 50 : 70)
        }
        let synced = start + 2 * 3_600
        func streams(_ rows: [HRSample]) -> Streams {
            Streams(hr: rows, gravity: rows.map {
                asleep($0.ts) ? GravitySample(ts: $0.ts, x: 0, y: 0, z: 1)
                              : GravitySample(ts: $0.ts, x: Double(($0.ts / 60) % 2) * 0.6, y: 0.3, z: 0.8)
            })
        }
        try await store.insert(streams(hr.filter { $0.ts < synced }), deviceId: "my-whoop")
        // The tap, to the second, off the whole minute like a real one.
        let bedtime = start - 3_600 + 20 * 60 + 7
        try await store.upsertMetricSeries([MetricPoint(day: StoreReader.localDayKey(
            Date(timeIntervalSince1970: TimeInterval(bedtime))), key: SleepMarkBounds.bedtimeKey,
            value: Double(bedtime))], deviceId: "my-whoop")

        let engine = DailyAnalysis(services: services, profile: Profile(), deviceId: "my-whoop", host: Host(),
                                   messages: { "\($0)" })
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        let first = try await store.sleepSessions(deviceId: "my-whoop-noop", from: start - 86_400,
                                                  to: start + 86_400, limit: 20)
        let partial = try XCTUnwrap(first.max { $0.endTs - $0.startTs < $1.endTs - $1.startTs },
                                    "the synced part of the night is detected")
        XCTAssertEqual(partial.effectiveStartTs, bedtime, "the tap bounds the night at once")
        XCTAssertFalse(partial.userEdited, "a tap is no hand correction: the night stays detected")
        XCTAssertLessThanOrEqual(partial.endTs, synced)

        try await store.insert(streams(hr.filter { $0.ts >= synced }), deviceId: "my-whoop")
        await engine.analyzeRecent(maxDays: 2, force: true, allowDayReuse: false)
        let second = try await store.sleepSessions(deviceId: "my-whoop-noop", from: start - 86_400,
                                                   to: start + 86_400, limit: 20)
        let night = try XCTUnwrap(second.max { $0.endTs - $0.startTs < $1.endTs - $1.startTs })
        XCTAssertEqual(night.effectiveStartTs, bedtime, "the tap still bounds the grown night")
        XCTAssertGreaterThan(night.endTs, start + 6 * 3_600, "the night grows with the data: \(second)")
        XCTAssertFalse(night.userEdited)
        XCTAssertFalse(second.contains { $0.userEdited }, "no locked twin is left beside it: \(second)")
    }

    /// The one-time repair hands a night the old path locked back to detection, and only that one: a night the
    /// wearer corrected in the picker keeps its correction, and the repair runs once.
    func testTheRepairReleasesOnlyNightsTheOldMarkPathLocked() async throws {
        let store = try await WhoopStore.inMemory()
        let base = 1_796_900_000 - 1_796_900_000 % 86_400
        let bedtime = base + 4 * 3_600 + 9 * 60 + 12
        let locked = CachedSleepSession(startTs: base + 4 * 3_600 + 3 * 60 + 1, endTs: base + 5 * 3_600 + 33 * 60 + 39,
                                        efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil,
                                        userEdited: true, startTsAdjusted: bedtime)
        // The wearer later corrected the wake in the picker: a whole-minute end. Theirs, so kept.
        let corrected = CachedSleepSession(startTs: base + 86_400 + 4 * 3_600 + 3 * 60 + 1,
                                           endTs: base + 86_400 + 11 * 3_600,
                                           efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil,
                                           userEdited: true, startTsAdjusted: bedtime + 86_400)
        _ = try await store.upsertSleepSessions([locked, corrected], deviceId: "my-whoop-noop")
        try await store.upsertMetricSeries([
            MetricPoint(day: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(bedtime))),
                        key: SleepMarkBounds.bedtimeKey, value: Double(bedtime)),
            MetricPoint(day: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(bedtime + 86_400))),
                        key: SleepMarkBounds.bedtimeKey, value: Double(bedtime + 86_400)),
        ], deviceId: "my-whoop")

        let now = base + 3 * 86_400
        let released = await SleepMarkBounds.repairMarkLocks(store: store, computedId: "my-whoop-noop", now: now)
        XCTAssertEqual(released, 1)
        let rows = try await store.sleepSessions(deviceId: "my-whoop-noop", from: 0, to: now, limit: 10)
        XCTAssertEqual(rows.first { $0.startTs == locked.startTs }?.userEdited, false)
        XCTAssertEqual(rows.first { $0.startTs == corrected.startTs }?.userEdited, true)
        let cursor = try await store.cursor(SleepMarkBounds.repairCursor)
        XCTAssertNotNil(cursor)

        _ = try await store.upsertSleepSessions([locked], deviceId: "my-whoop-noop")
        let again = await SleepMarkBounds.repairMarkLocks(store: store, computedId: "my-whoop-noop", now: now)
        XCTAssertEqual(again, 0, "the cursor keeps it to one run")
    }
}
