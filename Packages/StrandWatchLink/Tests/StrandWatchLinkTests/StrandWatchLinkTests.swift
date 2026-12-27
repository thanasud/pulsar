import XCTest
import StrandTraining
@testable import StrandWatchLink

final class EnvelopeTests: XCTestCase {
    func testBundleRoundTrip() throws {
        let bundle = WatchStateBundle(day: "2026-12-06", generatedAt: Date(timeIntervalSince1970: 1_000),
                                      hydration: .init(day: "2026-12-06", totalMl: 750, goalMl: 2500, presetsMl: [250]),
                                      mood: 4, appliedWriteIds: [UUID()])
        let data = try WatchLinkCoder.encode(WatchEnvelope(kind: WatchStateBundle.kind, payload: bundle))
        let back = try WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data)
        XCTAssertEqual(back.payload, bundle)
        XCTAssertEqual(back.schema, WatchLinkSchema.current)
    }

    func testNewerSchemaIsParked() throws {
        let env = WatchEnvelope(kind: WatchWrite.kind, schema: WatchLinkSchema.current + 1,
                                payload: WatchWrite(day: "2026-12-06", loggedAt: Date(), kind: .mood(value: 3)))
        let data = try WatchLinkCoder.encode(env)
        XCTAssertThrowsError(try WatchLinkCoder.decode(WatchWrite.self, kind: WatchWrite.kind, from: data)) {
            XCTAssertEqual($0 as? WatchLinkDecodeError, .newerSchema(WatchLinkSchema.current + 1))
        }
    }

    func testWrongKindAndGarbage() throws {
        let data = try WatchLinkCoder.encode(WatchEnvelope(kind: "x", payload: 1))
        XCTAssertThrowsError(try WatchLinkCoder.decode(Int.self, kind: "y", from: data))
        XCTAssertThrowsError(try WatchLinkCoder.decode(Int.self, kind: "x", from: Data("nope".utf8))) {
            XCTAssertEqual($0 as? WatchLinkDecodeError, .unreadable)
        }
    }

    func testEveryWriteKindRoundTrips() throws {
        let kinds: [WatchWrite.Kind] = [
            .hydration(ml: 250), .caffeine(drinkId: "espresso", mg: 63),
            .journal(questionId: "alcohol", yes: true, value: nil), .mood(value: 2), .activityStatus(id: "sick"),
            .weight(kg: 80.5), .breath(protocolId: "box", seconds: 120, start: Date(timeIntervalSince1970: 5)),
            .rawUtterance(text: "zwei Espresso", locale: "de-DE"),
        ]
        for k in kinds {
            let w = WatchWrite(day: "2026-12-06", loggedAt: Date(timeIntervalSince1970: 9), kind: k, source: "voice")
            let data = try WatchLinkCoder.encode(WatchEnvelope(kind: WatchWrite.kind, payload: w))
            XCTAssertEqual(try WatchLinkCoder.decode(WatchWrite.self, kind: WatchWrite.kind, from: data).payload, w)
            XCTAssertTrue(w.isPlausible, "\(k)")
        }
    }

    func testPlausibility() {
        func w(_ k: WatchWrite.Kind) -> WatchWrite { WatchWrite(day: "d", loggedAt: Date(), kind: k) }
        XCTAssertFalse(w(.hydration(ml: 0)).isPlausible)
        XCTAssertFalse(w(.hydration(ml: 9_000)).isPlausible)
        XCTAssertFalse(w(.mood(value: 6)).isPlausible)
        XCTAssertFalse(w(.weight(kg: 5)).isPlausible)
        XCTAssertFalse(w(.journal(questionId: "q", yes: nil, value: nil)).isPlausible)
        XCTAssertFalse(w(.rawUtterance(text: "  ", locale: "en")).isPlausible)
    }

    func testDayKeyUsesCalendarZone() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        let date = Date(timeIntervalSince1970: 1_796_515_200) // 2026-12-06 00:00 UTC
        XCTAssertEqual(WatchWrite.dayKey(for: date, calendar: cal), "2026-12-06")
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(WatchWrite.dayKey(for: date, calendar: cal), "2026-12-05")
    }

    func testBudgetDropsTracesFirstKeepsHeadline() throws {
        let big = WatchStateBundle.Trace(start: Date(timeIntervalSince1970: 0), step: 60,
                                         values: (0..<4000).map { Double($0) + 0.123456 })
        let bundle = WatchStateBundle(day: "2026-12-06", scoreSnapshot: Data("score".utf8), fitness: Data(count: 10),
                                      stressTrace: big, hrTrace: big)
        let data = try bundle.encodedWithinBudget()
        XCTAssertLessThanOrEqual(data.count, WatchStateBundle.contextBudgetBytes)
        let back = try WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data).payload
        // Dropping the heart-rate trace alone fits the budget; the stress trace stays.
        XCTAssertNil(back.hrTrace)
        XCTAssertNotNil(back.stressTrace)
        XCTAssertEqual(back.scoreSnapshot, Data("score".utf8))
        XCTAssertNotNil(back.fitness)
    }

    func testTraceThinning() {
        let t = WatchStateBundle.Trace(start: Date(timeIntervalSince1970: 0), step: 60,
                                       values: [1, 3, nil, nil, 5, nil])
        let thin = t.thinned(to: 3)
        XCTAssertEqual(thin.values, [2, nil, 5])
        XCTAssertEqual(thin.step, 120)
        XCTAssertEqual(thin.lastValue, 5)
        XCTAssertEqual(t.thinned(to: 10), t)
    }

    func testZones() {
        let p = WatchStateBundle.Profile(hrMax: 190, restingHr: 50,
                                         zones: [.init(index: 1, lowerBpm: 95, upperBpm: 114),
                                                 .init(index: 2, lowerBpm: 114, upperBpm: 133)],
                                         weightUnit: "kg", latestWeightKg: nil)
        XCTAssertNil(p.zone(forBpm: 80))
        XCTAssertEqual(p.zone(forBpm: 95), 1)
        XCTAssertEqual(p.zone(forBpm: 114), 2)
        XCTAssertEqual(p.zone(forBpm: 170), 2)
    }
}

final class OutboxTests: XCTestCase {
    func write(_ ml: Double = 250, day: String = "2026-12-06") -> WatchWrite {
        // A whole-second time: JSON keeps seconds as a Double, so a sub-second Date() can come back one
        // ulp off and break a value comparison (the code itself compares ids, never dates).
        WatchWrite(day: day, loggedAt: Date(timeIntervalSince1970: 1_796_515_200), kind: .hydration(ml: ml))
    }

    func testEnqueueIsIdempotentAndPersists() {
        let storage = InMemoryOutboxStorage()
        let box = WatchOutbox(storage: storage)
        let w = write()
        box.enqueue(w)
        box.enqueue(w)
        XCTAssertEqual(box.pending, [w])
        XCTAssertEqual(WatchOutbox(storage: storage).pending, [w])
    }

    func testRetryBackoff() {
        let box = WatchOutbox(storage: InMemoryOutboxStorage())
        let w = write()
        box.enqueue(w)
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(box.due(now: t0), [w])
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(30)), [])
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(60)), [w])
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(200)), [])
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(360)), [w])
    }

    func testAckSettles() {
        let box = WatchOutbox(storage: InMemoryOutboxStorage())
        let a = write(), b = write(500), c = write(100)
        [a, b, c].forEach(box.enqueue)
        let removed = box.settle(WatchAck(applied: [a.id], rejected: [.init(id: b.id, reason: "implausible")]))
        XCTAssertEqual(Set(removed.map(\.id)), [a.id, b.id])
        XCTAssertEqual(box.pending, [c])
    }

    func testLedgerNeverCountsTwice() {
        var ledger = WatchOptimisticLedger()
        let w = write(300)
        ledger.add(w)
        ledger.add(w)
        let before = WatchStateBundle(day: "2026-12-06",
                                      hydration: .init(day: "2026-12-06", totalMl: 500, goalMl: nil, presetsMl: []))
        XCTAssertEqual(ledger.hydrationMl(bundle: before, day: "2026-12-06"), 800)
        // The phone stored it: its total now includes the 300 and it lists the id.
        let after = WatchStateBundle(day: "2026-12-06",
                                     hydration: .init(day: "2026-12-06", totalMl: 800, goalMl: nil, presetsMl: []),
                                     appliedWriteIds: [w.id])
        ledger.reconcile(with: after)
        XCTAssertEqual(ledger.hydrationMl(bundle: after, day: "2026-12-06"), 800)
        XCTAssertFalse(ledger.isWaiting)
    }

    func testLedgerIgnoresOtherDaysBundle() {
        var ledger = WatchOptimisticLedger()
        ledger.add(write(250, day: "2026-12-07"))
        let yesterday = WatchStateBundle(day: "2026-12-06",
                                         hydration: .init(day: "2026-12-06", totalMl: 2000, goalMl: nil, presetsMl: []))
        XCTAssertEqual(ledger.hydrationMl(bundle: yesterday, day: "2026-12-07"), 250)
        var old = WatchOptimisticLedger()
        old.add(write(250, day: "2026-12-05"))
        old.reconcile(with: yesterday)
        XCTAssertFalse(old.isWaiting)
    }

    func testLedgerMoodAndStatus() {
        var ledger = WatchOptimisticLedger()
        let bundle = WatchStateBundle(day: "d", mood: 2, activityStatusId: "normal")
        XCTAssertEqual(ledger.mood(bundle: bundle, day: "d"), 2)
        ledger.add(WatchWrite(day: "d", loggedAt: Date(), kind: .mood(value: 5)))
        ledger.add(WatchWrite(day: "d", loggedAt: Date(), kind: .activityStatus(id: "sick")))
        XCTAssertEqual(ledger.mood(bundle: bundle, day: "d"), 5)
        XCTAssertEqual(ledger.activityStatusId(bundle: bundle, day: "d"), "sick")
    }

    func testRegistryDedupesAndForgets() {
        var reg = WatchAppliedWriteRegistry()
        let id = UUID()
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(reg.record(id, at: t))
        XCTAssertFalse(reg.record(id, at: t.addingTimeInterval(10)))
        XCTAssertEqual(reg.recent(), [id])
        reg.prune(now: t.addingTimeInterval(WatchAppliedWriteRegistry.retention + 1))
        XCTAssertFalse(reg.contains(id))
    }
}

final class PackTests: XCTestCase {
    func pack() -> WatchTrainingPack {
        WatchTrainingPack(revision: "", generatedAt: Date(), routines: [], exercises: [], history: [],
                          plannedRoutineIds: [UUID(uuidString: "00000000-0000-0000-0000-000000000001")!],
                          settings: .init(weightUnit: "kg", defaultRestSeconds: 90, autoStartRest: true),
                          cardioSports: [.init(id: "running", name: "Run", symbol: "figure.run", activityTypeRaw: 37,
                                               isOutdoor: true, tracksDistance: true)])
    }

    func testRevisionIsStableAndContentSensitive() {
        let a = pack().stamped()
        var later = pack()
        later.generatedAt = Date(timeIntervalSince1970: 99)
        XCTAssertEqual(a.revision, later.stamped().revision)
        XCTAssertEqual(a.revision.count, 16)
        var changed = pack()
        changed.settings.defaultRestSeconds = 120
        XCTAssertNotEqual(a.revision, changed.stamped().revision)
    }

    private func studioRun() -> StudioSession {
        StudioSession(id: "easy-run", family: .running, effort: .easy, title: "Easy run", weekday: .thursday,
                      minutes: 40, content: .endurance(StudioEndurance(steps: [
                        StudioStep(id: "w", role: .warmup, length: .seconds(600), target: .effort(.recovery)),
                        StudioStep(id: "m", role: .steady, length: .seconds(1500), target: .effort(.easy)),
                      ])))
    }

    /// A newer phone's pack with the Studio fields reaches a newer watch intact.
    func testStudioFieldsRoundTrip() throws {
        var p = pack()
        p.generatedAt = Date(timeIntervalSince1970: 1_765_400_000)
        p.studioDay = "2026-12-10"
        p.studioSessions = [studioRun()]
        p.athleteProfile = AthleteProfile(maxHeartRate: StudioEstimate(value: 188, basis: .measured),
                                          restingHeartRate: StudioEstimate(value: 52, basis: .personal),
                                          computedFor: "2026-12-10")
        let stamped = p.stamped()
        let data = try WatchLinkCoder.encode(WatchEnvelope(kind: WatchTrainingPack.kind, payload: stamped))
        let back = try WatchLinkCoder.decode(WatchTrainingPack.self, kind: WatchTrainingPack.kind, from: data).payload
        XCTAssertEqual(back, stamped)
        XCTAssertEqual(back.studioSessions(on: "2026-12-10").map(\.id), ["easy-run"])
        XCTAssertTrue(back.studioSessions(on: "2026-12-11").isEmpty)
        XCTAssertNotEqual(stamped.revision, pack().stamped().revision)
    }

    /// An older phone's pack (no Studio keys) decodes on a newer watch with the fields nil, and leaving them nil
    /// keeps the revision the older phone computed.
    func testOlderPackWithoutStudioFieldsDecodes() throws {
        let old = pack().stamped()
        let json = try XCTUnwrap(String(data: try WatchLinkCoder.encoder().encode(old), encoding: .utf8))
        XCTAssertFalse(json.contains("studio"))
        XCTAssertFalse(json.contains("athleteProfile"))
        let back = try WatchLinkCoder.decoder().decode(WatchTrainingPack.self, from: Data(json.utf8))
        XCTAssertNil(back.studioDay)
        XCTAssertNil(back.studioSessions)
        XCTAssertNil(back.athleteProfile)
        XCTAssertTrue(back.studioSessions(on: "2026-12-10").isEmpty)
        XCTAssertEqual(WatchTrainingPack.revision(of: back), old.revision)
    }

    /// The pack shape a watch built before the Studio fields reads.
    private struct OlderWatchPack: Codable {
        var revision: String
        var generatedAt: Date
        var routines: [TrainingRoutine]
        var exercises: [TrainingExercise]
        var history: [NativeWorkout]
        var plannedRoutineIds: [UUID]
        var settings: WatchTrainingPack.Settings
        var cardioSports: [WatchTrainingPack.CardioSport]
        var progress: WatchStrengthProgress?
    }

    /// A newer phone's pack still decodes on an older watch, which ignores the Studio keys.
    func testNewerPackDecodesOnAnOlderWatch() throws {
        var p = pack()
        p.studioDay = "2026-12-10"
        p.studioSessions = [studioRun()]
        p.athleteProfile = AthleteProfile(computedFor: "2026-12-10")
        let data = try WatchLinkCoder.encoder().encode(p.stamped())
        let older = try WatchLinkCoder.decoder().decode(OlderWatchPack.self, from: data)
        XCTAssertEqual(older.plannedRoutineIds, p.plannedRoutineIds)
        XCTAssertEqual(older.cardioSports.map(\.id), ["running"])
    }

    func testFnvKnownValue() {
        XCTAssertEqual(WatchLinkHash.fnv1a64(Data()), 0xcbf2_9ce4_8422_2325)
        XCTAssertEqual(WatchLinkHash.fnv1a64(Data("a".utf8)), 0xaf63_dc4c_8601_ec8c)
    }

    func testMediaFramesRoundTrip() throws {
        let frames = [Data([1, 2, 3]), Data([4])]
        XCTAssertEqual(try WatchMediaFrames.decode(WatchMediaFrames.encode(frames)), frames)
    }

    func testMediaBudgetSelection() {
        let items = (0..<5).map {
            WatchMediaManifest.Item(exerciseId: "e\($0)", fileName: "e\($0).heic", bytes: 10, frameCount: 8,
                                    frameDuration: 0.1)
        }
        let chosen = WatchMediaManifest.selecting(items + [items[0]], budget: 35)
        XCTAssertEqual(chosen.map(\.exerciseId), ["e0", "e1", "e2"])
        let manifest = WatchMediaManifest(revision: "r", items: chosen, enabled: true)
        XCTAssertEqual(manifest.stale(stored: ["e0.heic", "old.heic"]), ["old.heic"])
        XCTAssertEqual(WatchMediaManifest(revision: "r", items: chosen, enabled: false).stale(stored: ["e0.heic"]),
                       ["e0.heic"])
    }
}

final class WorkoutSettingsTests: XCTestCase {
    func testSettingsRideInTheBundle() throws {
        var bundle = WatchStateBundle(day: "2026-12-06", generatedAt: Date(timeIntervalSince1970: 1_000))
        bundle.workoutSettings = WatchWorkoutSettings(startPage: .today, zoneAlerts: true, splitAlerts: false,
                                                      showsZones: false)
        let data = try WatchLinkCoder.encode(WatchEnvelope(kind: WatchStateBundle.kind, payload: bundle))
        let back = try WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data)
        XCTAssertEqual(back.payload.workoutSettings, bundle.workoutSettings)
    }

    /// A bundle from a phone without the setting still decodes, with no settings.
    func testOlderBundleHasNoSettings() throws {
        let bundle = WatchStateBundle(day: "2026-12-06", generatedAt: Date(timeIntervalSince1970: 1_000))
        let data = try WatchLinkCoder.encode(WatchEnvelope(kind: WatchStateBundle.kind, payload: bundle))
        let back = try WatchLinkCoder.decode(WatchStateBundle.self, kind: WatchStateBundle.kind, from: data)
        XCTAssertNil(back.payload.workoutSettings)
    }

    /// Missing and unknown values fall back to the defaults: zone taps stay off.
    func testPartialAndUnknownValuesFallBack() throws {
        let json = #"{"startPage":"somewhere","splitAlerts":false}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(WatchWorkoutSettings.self, from: json)
        XCTAssertEqual(settings.startPage, .workouts)
        XCTAssertFalse(settings.zoneAlerts)
        XCTAssertFalse(settings.splitAlerts)
        XCTAssertTrue(settings.showsZones)
    }
}

final class DeepLinkTests: XCTestCase {
    func testEveryLinkRoundTrips() {
        let links: [WatchDeepLink] = [.today(detail: nil), .today(detail: "charge"), .today(detail: "heartRate"),
                                      .log, .workouts, .breathe(start: false), .breathe(start: true)]
        for link in links {
            XCTAssertEqual(WatchDeepLink(url: link.url), link, link.url.absoluteString)
        }
    }

    func testForeignLinksAreRefused() {
        XCTAssertNil(WatchDeepLink(url: URL(string: "https://example.com/today")!))
        XCTAssertNil(WatchDeepLink(url: URL(string: "noopwatch://somewhere")!))
    }
}

final class PendingLinkTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "pending-link-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testPendingLinkIsReadOnce() {
        let d = defaults()
        let now = Date(timeIntervalSince1970: 10_000)
        WatchDeepLink.breathe(start: true).storePending(in: d, now: now)
        XCTAssertEqual(WatchDeepLink.takePending(from: d, now: now.addingTimeInterval(5)), .breathe(start: true))
        XCTAssertNil(WatchDeepLink.takePending(from: d, now: now.addingTimeInterval(6)))
    }

    func testStalePendingLinkIsDropped() {
        let d = defaults()
        let now = Date(timeIntervalSince1970: 10_000)
        WatchDeepLink.workouts.storePending(in: d, now: now)
        XCTAssertNil(WatchDeepLink.takePending(from: d, now: now.addingTimeInterval(120)))
        XCTAssertNil(d.string(forKey: WatchDeepLink.pendingKey))
    }
}

final class SportListTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private let t1 = Date(timeIntervalSince1970: 2_000)

    func testNewerEditWins() {
        let watch = WatchSportList.Version(ids: ["a"], changedAt: t1)
        let phone = WatchSportList.Version(ids: ["b"], changedAt: t0)
        XCTAssertEqual(WatchSportList.resolve(watch: watch, phone: phone), watch)
        XCTAssertEqual(WatchSportList.resolve(watch: phone, phone: watch), watch)
    }

    func testChosenListBeatsDefaultAndTieGoesToPhone() {
        let chosen = WatchSportList.Version(ids: ["a"], changedAt: t0)
        let standard = WatchSportList.Version(ids: ["b"], changedAt: nil)
        XCTAssertEqual(WatchSportList.resolve(watch: chosen, phone: standard), chosen)
        let same = WatchSportList.Version(ids: ["c"], changedAt: t0)
        XCTAssertEqual(WatchSportList.resolve(watch: chosen, phone: same), same)
        XCTAssertNil(WatchSportList.resolve(watch: nil, phone: nil))
    }

    func testRecentlyUsedFirstThenListOrder() {
        let order = WatchSportList.ordered(["run", "walk", "ride", "yoga", "ghost", "walk"],
                                           lastUsed: ["ride": t0, "yoga": t1],
                                           known: ["run", "walk", "ride", "yoga"])
        XCTAssertEqual(order, ["yoga", "ride", "run", "walk"])
    }

    func testAddAndRemove() {
        XCTAssertEqual(WatchSportList.adding("swim", to: ["run"]), ["swim", "run"])
        XCTAssertEqual(WatchSportList.adding("run", to: ["walk", "run"]), ["walk", "run"])
        XCTAssertEqual(WatchSportList.removing("run", from: ["walk", "run"]), ["walk"])
    }

    func testSettingsCarryTheListAndOldBundlesStillDecode() throws {
        let settings = WatchWorkoutSettings(sportIds: ["Running"], sportListChangedAt: t1)
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(WatchWorkoutSettings.self, from: data), settings)
        let old = try JSONDecoder().decode(WatchWorkoutSettings.self, from: Data(#"{"startPage":"today"}"#.utf8))
        XCTAssertNil(old.sportIds)
        XCTAssertEqual(old.startPage, .today)
    }

    func testSportListWriteIsPlausible() {
        XCTAssertTrue(WatchWrite(day: "2026-12-06", loggedAt: t0, kind: .sportList(ids: ["Running"])).isPlausible)
        XCTAssertTrue(WatchWrite(day: "2026-12-06", loggedAt: t0, kind: .sportList(ids: [])).isPlausible)
        XCTAssertFalse(WatchWrite(day: "2026-12-06", loggedAt: t0, kind: .sportList(ids: [""])).isPlausible)
    }
}

final class MediaBackdropTests: XCTestCase {
    /// A 7×7 white image with a red ring (3×3 at the centre) holding one white pixel.
    private func image() -> [UInt8] {
        var px = [UInt8](repeating: 255, count: 7 * 7 * 4)
        for y in 2...4 {
            for x in 2...4 where !(x == 3 && y == 3) {
                let i = (y * 7 + x) * 4
                px[i] = 200; px[i + 1] = 20; px[i + 2] = 20
            }
        }
        return px
    }

    private func pixel(_ px: [UInt8], _ x: Int, _ y: Int) -> [UInt8] { Array(px[(y * 7 + x) * 4..<(y * 7 + x) * 4 + 3]) }

    func testSurroundingWhiteTurnsBlackAndFigureStays() {
        var px = image()
        WatchMediaBackdrop.blackenBackground(rgba: &px, width: 7, height: 7)
        XCTAssertEqual(pixel(px, 0, 0), [0, 0, 0])
        XCTAssertEqual(pixel(px, 6, 3), [0, 0, 0])
        XCTAssertEqual(pixel(px, 1, 1), [0, 0, 0])
        XCTAssertEqual(pixel(px, 2, 2), [200, 20, 20])
        // A one-pixel speck inside the figure is too small to be paper: it stays.
        XCTAssertEqual(pixel(px, 3, 3), [255, 255, 255])
    }

    func testEnclosedPaperPocketTurnsBlackAndShadedWhiteStays() {
        // 20×20 white, a red frame from 2 to 17 enclosing white; inside, a 4×4 shaded (235) patch walled
        // off by red from the paper pocket.
        let n = 20
        var px = [UInt8](repeating: 255, count: n * n * 4)
        func paint(_ x: Int, _ y: Int, _ c: [UInt8]) { let i = (y * n + x) * 4; px[i] = c[0]; px[i + 1] = c[1]; px[i + 2] = c[2] }
        for i in 2...17 { for c in [(i, 2), (i, 17), (2, i), (17, i)] { paint(c.0, c.1, [200, 20, 20]) } }
        for i in 4...9 { for c in [(i, 4), (i, 9), (4, i), (9, i)] { paint(c.0, c.1, [200, 20, 20]) } }
        for y in 5...8 { for x in 5...8 { paint(x, y, [235, 235, 235]) } }
        WatchMediaBackdrop.blackenBackground(rgba: &px, width: n, height: n)
        func at(_ x: Int, _ y: Int) -> [UInt8] { Array(px[(y * n + x) * 4..<(y * n + x) * 4 + 3]) }
        XCTAssertEqual(at(0, 0), [0, 0, 0])
        XCTAssertEqual(at(13, 13), [0, 0, 0])
        XCTAssertEqual(at(6, 6), [235, 235, 235])
    }

    func testLightFringeIsDarkened() {
        var px = [UInt8](repeating: 255, count: 3 * 1 * 4)
        // A light grey pixel between white and a dark one: fringe.
        px[4] = 200; px[5] = 200; px[6] = 200
        px[8] = 10; px[9] = 10; px[10] = 10
        WatchMediaBackdrop.blackenBackground(rgba: &px, width: 3, height: 1)
        XCTAssertEqual(Array(px[0..<3]), [0, 0, 0])
        XCTAssertLessThan(px[4], 200)
        XCTAssertEqual(Array(px[8..<11]), [10, 10, 10])
    }

    func testImageWithoutWhiteBorderIsUntouched() {
        var px = [UInt8](repeating: 40, count: 4 * 4 * 4)
        let before = px
        WatchMediaBackdrop.blackenBackground(rgba: &px, width: 4, height: 4)
        XCTAssertEqual(px, before)
    }
}

final class StrengthProgressTests: XCTestCase {
    private func workout(_ day: Int, _ sets: [(Double, Int)], done: Bool = true) -> NativeWorkout {
        let ts = 1_760_000_000 + day * 86_400
        return NativeWorkout(
            id: UUID(), title: "Push", startedAt: ts, endedAt: ts + 3_600, plannedDay: "", routineIds: [],
            exercises: [NativeWorkoutExercise(exerciseId: "bench", sets: sets.enumerated().map { i, s in
                NativeWorkoutSet(index: i, weightKg: s.0, reps: s.1, isCompleted: done)
            })], tracker: nil)
    }

    func testRecordsAndPointsFollowTheWorkouts() {
        let epley: (Double?, Int?) -> Double? = { w, r in
            guard let w, let r, r > 0 else { return nil }
            return r == 1 ? w : w * (1 + Double(r) / 30)
        }
        let p = WatchStrengthProgress.build(
            workouts: [workout(7, [(80, 5), (80, 5)]), workout(0, [(70, 10)]), workout(14, [(60, 1)], done: false)],
            definitions: [], exerciseIds: ["bench"], now: Date(timeIntervalSince1970: 1_760_000_000 + 30 * 86_400),
            oneRepMax: epley)
        let bench = try! XCTUnwrap(p.exercise("bench"))
        // The unfinished workout counts for nothing; points are oldest first.
        XCTAssertEqual(bench.sessions, 2)
        XCTAssertEqual(bench.points.map(\.topWeightKg), [70, 80])
        XCTAssertEqual(bench.heaviest?.value, 80)
        XCTAssertEqual(bench.heaviest?.reps, 5)
        XCTAssertEqual(bench.mostReps?.value, 10)
        XCTAssertEqual(bench.mostVolume?.value, 800)
        XCTAssertEqual(bench.bestE1RM?.value ?? 0, 93.333, accuracy: 0.01)
        XCTAssertNil(p.exercise("squat"))
    }

    /// A watch that spent the night away from the phone still holds yesterday's pack.
    func testRoutinesPlannedForAnotherDayAreNotTodays() {
        let id = UUID()
        func pack(_ day: String?) -> WatchTrainingPack {
            WatchTrainingPack(revision: "", routines: [], exercises: [], history: [], plannedRoutineIds: [id],
                              settings: .init(weightUnit: "kg", defaultRestSeconds: 120, autoStartRest: true),
                              cardioSports: [], plannedDay: day)
        }
        XCTAssertEqual(pack("2026-12-24").plannedRoutineIds(on: "2026-12-24"), [id])
        XCTAssertEqual(pack("2026-12-24").plannedRoutineIds(on: "2026-12-25"), [])
        XCTAssertEqual(pack(nil).plannedRoutineIds(on: "2026-12-25"), [id], "an older phone names no day")
        XCTAssertNotEqual(WatchTrainingPack.revision(of: pack("2026-12-24")),
                          WatchTrainingPack.revision(of: pack("2026-12-25")), "the next day has to be sent again")
    }
}
