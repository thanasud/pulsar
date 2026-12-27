import XCTest
import StrandImport
import StrandTraining
import WhoopStore
@testable import StrandCore

/// The parts of the training overhaul's stage 5 that need more than one package: a FIT workout read back with the
/// repository's own reader, the plan on the intervals.icu calendar, and what the coach may see.
final class TrainerExportCoreTests: XCTestCase {

    // MARK: FIT, written by one half of the core and read by the other

    private func athlete() -> AthleteProfile {
        var p = AthleteProfile(computedFor: "2026-12-22")
        p.criticalPower = StudioEstimate(value: 250, basis: .personal)
        p.criticalSwimSpeed = StudioEstimate(value: 1.25, basis: .personal)
        return p
    }

    private func ride(_ id: String = "s1", weekday: TrainingWeekday = .monday) -> StudioSession {
        StudioSession(id: id, family: .cycling, effort: .hard, title: "Intervals", weekday: weekday, minutes: 45,
                      content: .endurance(StudioEndurance(steps: [
                          StudioStep(id: "w", role: .warmup, length: .seconds(600), target: .effort(.easy)),
                          StudioStep(role: .work, length: .open, children: [
                              StudioStep(role: .work, length: .seconds(240), target: .criticalPowerShare(low: 1.06, high: 1.20)),
                              StudioStep(role: .recover, length: .untilHeartRateBelow(bpm: 120, maxSeconds: 180)),
                          ], repeats: 4),
                          StudioStep(role: .cooldown, length: .open),
                      ])))
    }

    private func written(_ s: StudioSession, _ values: SessionFile.Values = .absolute, pool: Int = 25) throws -> FitWorkoutFile {
        let out = try SessionFile.write(s, as: .fit, profile: athlete(), options: .init(
            values: values, name: "Fünf Hügel", stepText: ["w": "Locker"], poolLengthM: pool, createdAt: 1_798_000_000)).get()
        return try XCTUnwrap(FitWorkoutFile.read(Data(out.bytes)))
    }

    func testAFitWorkoutReadsBackWithTheRepositorysReader() throws {
        let file = try written(ride())
        XCTAssertTrue(file.intact, "both checksums and the step count hold")
        XCTAssertEqual(file.name, "Fünf Hügel")
        XCTAssertEqual(file.sport, 2)
        XCTAssertEqual(file.steps.map(\.durationType), [0, 0, 2, 6, 5])
        XCTAssertEqual(file.steps[0].durationValue, 600_000)
        XCTAssertEqual(file.steps[0].name, "Locker")
        XCTAssertEqual(file.steps[1].targetType, 4)
        XCTAssertEqual([file.steps[1].low, file.steps[1].high], [1_265, 1_300])
        XCTAssertEqual(file.steps[2].durationValue, 220)
        XCTAssertEqual([file.steps[3].durationValue, file.steps[3].targetValue], [1, 4])
        XCTAssertEqual(file.steps.map(\.intensity), [2, 0, 1, nil, 3])
        let percent = try written(ride(), .percent)
        XCTAssertEqual([percent.steps[1].low, percent.steps[1].high], [106, 120])
    }

    func testASwimKeepsItsPool() throws {
        let swim = StudioSession(id: "sw", family: .swimming, effort: .hard, title: "CSS", weekday: .monday, minutes: 40,
                                 content: .endurance(StudioEndurance(steps: [
                                     StudioStep(role: .work, length: .meters(100), target: .cssShare(low: 0.97, high: 1.01)),
                                 ])))
        let file = try written(swim, pool: 50)
        XCTAssertTrue(file.intact)
        XCTAssertEqual([file.sport, file.subSport, file.poolLengthCm], [5, 17, 5_000])
        XCTAssertEqual(file.steps.first?.durationValue, 10_000)
    }

    func testADamagedFileIsNotIntact() throws {
        let out = try SessionFile.write(ride(), as: .fit, profile: athlete(), options: .init(createdAt: 1_798_000_000)).get()
        var bytes = out.bytes
        bytes[bytes.count - 40] ^= 1
        XCTAssertEqual(FitWorkoutFile.read(Data(bytes))?.intact, false)
        _ = FitWorkoutFile.read(Data(bytes.prefix(60)))
    }

    // MARK: The plan on the calendar

    private var on: IntervalsICUSettings { IntervalsICUSettings(athleteID: "i1", sendsPlannedSessions: true) }

    /// Starts Monday 2026-12-21, the same week every week.
    private func plan(_ sessions: [StudioSession]) -> StudioPlan {
        StudioPlan(id: "p", title: "T", goals: StudioGoalStack([StudioGoal(id: "g", kind: .endurance)]),
                   availability: StudioAvailability(days: [.init(weekday: .monday, minutes: 60)]), setup: StudioSetup(),
                   startDay: "2026-12-21", phases: [], overrides: [:], createdAt: 0)
            .withWeeks(sessions)
    }

    private func changes(_ p: StudioPlan?, today: String = "2026-12-21", settings: IntervalsICUSettings? = nil,
                         ledger: [IntervalsICULinkRow] = []) -> IntervalsICUPlanOut.Changes {
        IntervalsICUPlanOut.changes(plan: p, today: today, settings: settings ?? on, ledger: ledger, profile: athlete())
    }

    private func ledger(_ c: IntervalsICUPlanOut.Changes) -> [IntervalsICULinkRow] {
        let ids = Dictionary(uniqueKeysWithValues: c.send.enumerated().map { ($1.uid, 100 + $0) })
        return IntervalsICUPlanOut.links(sent: c.send.map(IntervalsICUPlanOut.Sent.init), answer: ids, now: 1)
    }

    func testOffByDefaultAndThenNothingHappensAtAll() {
        XCTAssertFalse(IntervalsICUSettings().sendsPlannedSessions)
        XCTAssertEqual(IntervalsICUSettings.decode(Data(#"{"athleteID":"i1"}"#.utf8))?.sendsPlannedSessions, false,
                       "a copy from before the switch stays off")
        XCTAssertEqual(IntervalsICUSettings.decode(on.encoded)?.sendsPlannedSessions, true)
        let p = plan([ride()])
        XCTAssertEqual(changes(p, settings: IntervalsICUSettings(athleteID: "i1"), ledger: ledger(changes(p))), .init())
    }

    func testTwoWeeksGoOutOnceAndUnchangedOnesStay() {
        let p = plan([ride()])
        let first = changes(p)
        XCTAssertEqual(first.send.map(\.day), ["2026-12-21", "2026-12-28"])
        XCTAssertEqual(first.send.map(\.uid), ["forge-plan-p-0-s1", "forge-plan-p-1-s1"])
        XCTAssertEqual(first.send.map(\.type), ["Ride", "Ride"])
        XCTAssertTrue(first.send.allSatisfy { $0.file != nil })
        let again = changes(p, ledger: ledger(first))
        XCTAssertEqual(again.send, [])
        XCTAssertEqual(again.remove, [])
        XCTAssertEqual(again.unchanged, 2, "a session already there is recognised")
    }

    func testAMovedSessionChangesItsEntryAndADroppedOneIsTakenOff() {
        let sent = ledger(changes(plan([ride()])))
        let moved = changes(plan([ride(weekday: .wednesday)]), ledger: sent)
        XCTAssertEqual(moved.send.map(\.uid), ["forge-plan-p-0-s1", "forge-plan-p-1-s1"], "the same entries, a new day")
        XCTAssertEqual(moved.send.map(\.day), ["2026-12-23", "2026-12-30"])
        XCTAssertEqual(moved.remove, [])
        let dropped = changes(plan([]), ledger: sent)
        XCTAssertEqual(dropped.remove.map(\.eventID), [100, 101])
        XCTAssertEqual(changes(nil, today: "2026-12-22", ledger: sent).remove.map(\.eventID), [101],
                       "yesterday's entry is history and stays")
        XCTAssertEqual(IntervalsICUPlanOut.removals(today: "2026-12-21", ledger: sent).map(\.eventID), [100, 101])
    }

    func testWhatDoesNotGo() {
        let rest = StudioSession(id: "r", family: .mobility, effort: .recovery, title: "M", weekday: .monday, minutes: 10,
                                 content: .mobility([]))
        let lift = StudioSession(id: "l", family: .strength, effort: .hard, title: "Full body A", weekday: .monday, minutes: 60,
                                 content: .strength(StudioStrength(exercises: [])))
        let c = changes(plan([rest, lift]))
        XCTAssertEqual(c.skipped, ["forge-plan-p-0-r": .notAWorkout, "forge-plan-p-1-r": .notAWorkout])
        XCTAssertEqual(c.send.map(\.type), ["WeightTraining", "WeightTraining"])
        XCTAssertNil(c.send.first?.file, "strength has no steps a device guides")
        XCTAssertEqual(c.withoutSteps, [:])
    }

    func testAnUnansweredSessionGoesAgain() {
        let c = changes(plan([ride()]))
        let rows = IntervalsICUPlanOut.links(sent: c.send.map(IntervalsICUPlanOut.Sent.init),
                                             answer: ["forge-plan-p-0-s1": 5], now: 9)
        XCTAssertEqual(rows.map(\.remoteID), ["5"])
        XCTAssertEqual(changes(plan([ride()]), ledger: rows).send.map(\.uid), ["forge-plan-p-1-s1"])
    }

    func testOneLedgerRowCanBeForgotten() async throws {
        let store = try await WhoopStore.inMemory()
        for key in ["a", "b"] {
            try await store.upsertIntervalsICULink(kind: .planOut, localKey: key, remoteID: "1", day: nil, payloadHash: nil,
                                                   updatedAt: 1)
        }
        try await store.deleteIntervalsICULink(kind: .planOut, localKey: "a")
        let left = try await store.intervalsICULinks(kind: .planOut).map(\.localKey)
        XCTAssertEqual(left, ["b"])
    }

    // MARK: The send itself

    private func sync(_ store: WhoopStore, _ transport: IntervalsICUFacadeTests.ScriptedTransport, on: Bool = true,
                      key: String = "k") -> IntervalsICUSync {
        IntervalsICUSync(transport: transport, credentials: .init(athleteID: "i1", apiKey: key),
                         reader: StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: []),
                         settings: IntervalsICUSettings(athleteID: "i1", sendsPlannedSessions: on),
                         clock: { StoreReader.localDay(fromKey: "2026-12-21")!.addingTimeInterval(12 * 3_600) })
    }

    /// A plan written by a newer version cannot be read here. That is not "no plan": nothing comes off the calendar.
    func testAPlanThatCannotBeReadTakesNothingOffTheCalendar() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertStudioPlan(StoredStudioPlan(id: "p", json: "{}", status: .active, createdAt: 0, updatedAt: 0))
        try await store.upsertIntervalsICULink(kind: .planOut, localKey: "forge-plan-p-0-s1", remoteID: "7",
                                               day: "2099-12-21", payloadHash: "h", updatedAt: 0)
        let wire = IntervalsICUFacadeTests.ScriptedTransport([:])
        do {
            _ = try await sync(store, wire).sendPlan(IntervalsICUPlanOutInput(profile: athlete()) { _ in "Ride" })
            XCTFail("an unreadable plan must not be sent as an empty one")
        } catch {}
        XCTAssertEqual(wire.keys, [])
    }

    func testThePlanGoesOnlyWithTheSwitchIsRememberedAndComesOffAgain() async throws {
        let store = try await WhoopStore.inMemory()
        let saved = try await store.saveStudioPlan(plan([ride()]), status: .active)
        XCTAssertTrue(saved)
        let bulk = "POST /api/v1/athlete/i1/events/bulk", delete = "PUT /api/v1/athlete/i1/events/bulk-delete"
        let input = IntervalsICUPlanOutInput(profile: athlete()) { _ in "Ride" }
        let wire = IntervalsICUFacadeTests.ScriptedTransport(
            [bulk: .init(status: 200, body: Data(#"[{"id":7,"uid":"forge-plan-p-0-s1"},{"id":8,"uid":"forge-plan-p-1-s1"}]"#.utf8))])

        let preview = try await sync(store, wire, on: false).previewPlanOut(input)
        XCTAssertEqual(preview.rows.map(\.day), ["2026-12-21", "2026-12-28"])
        XCTAssertEqual(preview.rows.map(\.minutes), [45, 45])
        XCTAssertEqual(preview.rows.map(\.stepsMissing), [false, false])
        let off = try await sync(store, wire, on: false).sendPlan(input)
        XCTAssertNil(off)
        XCTAssertEqual(wire.keys, [], "a preview and a send without the switch touch nothing")

        let first = try await sync(store, wire).sendPlan(input)
        XCTAssertEqual(first, .init(sent: 2, removed: 0))
        let again = try await sync(store, wire).sendPlan(input)
        XCTAssertEqual(again, .init(sent: 0, removed: 0))
        XCTAssertEqual(wire.keys, [bulk], "an unchanged plan is not sent twice")

        wire.answer(delete, .init(status: 401, body: Data()))
        do { _ = try await sync(store, wire).clearPlan(); XCTFail("a refused removal throws") }
        catch { XCTAssertEqual(error as? IntervalsICUError, .unauthorized) }
        let kept = try await sync(store, wire).planOutRemovals()
        XCTAssertEqual(kept.count, 2, "what is still there is still remembered")
        wire.answer(delete, .init(status: 200, body: Data()))
        let removed = try await sync(store, wire, on: false).clearPlan()
        XCTAssertEqual(removed, 2, "taking off works after the switch went off")
        let left = try await sync(store, wire).planOutRemovals()
        XCTAssertEqual(left, [])
    }

    func testTheSendKeepsItsOwnStatus() {
        let failing = IntervalsICUDirectionStatus().failed(.network, now: 10).failed(.network, now: 20)
        XCTAssertEqual([failing.failingSince, failing.lastAttemptAt], [10, 20])
        let good = failing.succeeded(count: 2, now: 30)
        XCTAssertNil(good.lastError)
        XCTAssertEqual([good.lastSentAt, good.lastCount], [30, 2])
        XCTAssertEqual(good.succeeded(count: 0, now: 40).lastSentAt, 30)
    }

    // MARK: Strava never reaches the coach

    private func row(_ start: Int, source: String, sport: String = "Running") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 600, sport: sport, source: source, durationS: 600, energyKcal: nil,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }
    private func writer(_ start: Int, _ bundle: String?, sport: String = "Running") -> WorkoutSourceMetadataRow {
        WorkoutSourceMetadataRow(componentKey: "k\(start)", source: "apple-health", startTs: start, sport: sport,
                                 externalId: nil, sourceBundleId: bundle, rawActivityType: nil, activitiesJSON: nil, updatedAtTs: 0)
    }

    func testStravaIsHeldBackFromTheCoach() {
        let rows = [row(1, source: "my-whoop"), row(2, source: "apple-health"), row(3, source: "apple_health"),
                    row(4, source: "strava"), row(5, source: "activity-file"), row(6, source: "apple-health")]
        let seen = CoachWorkouts(rows, writers: [writer(2, "com.strava.stravaride"), writer(3, "com.apple.health.ABC"),
                                                 writer(6, nil)])
        XCTAssertEqual(seen.rows.map(\.startTs), [1, 3, 5, 6])
        XCTAssertEqual(seen.withheld, 2)
        // Another sport at the same second is another workout.
        XCTAssertEqual(CoachWorkouts([row(2, source: "apple-health")], writers: [writer(2, "com.strava", sport: "Cycling")]).withheld, 0)
        XCTAssertFalse(CoachWorkouts.isStrava("com.stravaganza.app"), "a name that only begins the same is someone else")
    }

    /// Health Connect: only a known writer other than Strava reaches the coach (G8).
    func testAHealthConnectWorkoutNeedsAKnownWriter() async throws {
        let store = try await WhoopStore.inMemory()
        for (start, writer) in [(1, "com.garmin.android.apps.connectmobile"), (2, "com.strava"), (3, nil)] as [(Int, String?)] {
            try await WorkoutHeartRateFills.fileHealthConnectMinutes(store: store, startTs: start, sport: "Running",
                                                                     samples: [], writer: writer)
        }
        let rows = (1...4).map { row($0, source: "health-connect") } + [row(5, source: "my-whoop")]
        let seen = await CoachWorkouts.read(rows, store: store)
        XCTAssertEqual(seen.rows.map(\.startTs), [1, 5], "Strava's and the unknown ones stay in the app, not with the coach")
        XCTAssertEqual(seen.withheld, 3)
        // The next import names the writer, and the workout is there again.
        try await WorkoutHeartRateFills.fileHealthConnectMinutes(store: store, startTs: 3, sport: "Running", samples: [],
                                                                 writer: "com.polar.polarflow")
        let later = await CoachWorkouts.read(rows, store: store)
        XCTAssertEqual(later.rows.map(\.startTs), [1, 3, 5])
    }

    func testUnreadableWritersHoldAppleHealthBack() {
        let rows = [row(1, source: "my-whoop"), row(2, source: "apple-health")]
        XCTAssertEqual(CoachWorkouts(rows, writers: nil).rows.map(\.startTs), [1])
    }

    func testTheWriterComesFromTheStore() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertWorkoutSourceMetadata([writer(2, "com.strava.stravaride"), writer(3, "com.garmin.connect.mobile")])
        let rows = [row(1, source: "my-whoop"), row(2, source: "apple-health"), row(3, source: "apple-health")]
        let seen = await CoachWorkouts.read(rows, store: store)
        XCTAssertEqual(seen.rows.map(\.startTs), [1, 3])
        let blind = await CoachWorkouts.read(rows, store: nil)
        XCTAssertEqual(blind.rows.map(\.startTs), [1])
    }
}

private extension StudioPlan {
    /// The same sessions in each of four weeks.
    func withWeeks(_ sessions: [StudioSession]) -> StudioPlan {
        var p = self
        p.phases = [StudioPhase(kind: .base, weeks: 4, template: sessions)]
        return p
    }
}
