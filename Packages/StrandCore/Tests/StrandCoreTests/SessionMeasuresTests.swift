import StrandTraining
import WhoopProtocol
import WhoopStore
import XCTest
@testable import StrandCore

/// One physical session out of several stored copies, and what is learned from it.
final class SessionMeasuresTests: XCTestCase {

    private let start = 1_790_000_000

    private func row(_ start: Int, minutes: Int = 60, sport: String = "Cycling", source: String = "manual",
                     hr: Int? = nil, meters: Double? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + minutes * 60, sport: sport, source: source, durationS: Double(minutes * 60),
                   energyKcal: nil, avgHr: hr, maxHr: nil, strain: nil, distanceM: meters, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func key(_ device: String, _ r: WorkoutRow) -> WorkoutKey {
        WorkoutKey(deviceId: device, startTs: r.startTs, sport: r.sport)
    }

    @discardableResult
    private func add(_ r: WorkoutRow, _ device: String, _ store: WhoopStore, watts: Double? = nil,
                     source: MeasureSource = .bluetooth, seconds: Int? = nil) async throws -> WorkoutKey {
        try await store.upsertWorkouts([r], deviceId: device)
        let k = key(device, r)
        if let watts {
            let grid = SecondGrid(firstTs: r.startTs, values: Array(repeating: watts, count: seconds ?? r.endTs - r.startTs))
            try await store.saveSessionSeries([SessionSeries(kind: .power, source: source, grid: grid)], for: k)
        }
        return k
    }

    func testARideFromThreeSourcesIsOneSessionWithTheBestSeriesAndItsSource() async throws {
        let store = try await WhoopStore.inMemory()
        let own = try await add(row(start), "strap", store, watts: 200, seconds: 900)          // the sensor dropped out
        let file = try await add(row(start + 20, sport: "Road Cycling", source: "activity-file", meters: 30_000), "activity-file",
                                 store, watts: 201, source: .file)
        let health = try await add(row(start + 5, source: "apple-health"), "apple-health", store, watts: 199,
                                   source: .appleHealth, seconds: 700)
        try await add(row(start + 7_200), "strap", store, watts: 150)                           // another ride
        try await add(row(start + 600, minutes: 20, sport: "Strength Training"), "strap", store)
        let sessions = await SessionMeasures.sessions(store: store, from: start - 100, to: start + 86_400, families: [.cycling])
        XCTAssertEqual(sessions.count, 2)
        let first = try XCTUnwrap(sessions.first)
        XCTAssertEqual(Set(first.keys), [own, file, health])
        XCTAssertEqual(first.series[.power]?.source, .file)
        XCTAssertEqual(first.series[.power]?.grid.measuredSeconds, 3_600, "one ride, not three added up")
        XCTAssertEqual(Set(first.unused.map(\.source)), [.bluetooth, .appleHealth])
        for k in [own, file, health] {
            let same = await SessionMeasures.session(store: store, key: k)
            XCTAssertEqual(same?.startTs, first.startTs, "whichever copy is asked for")
        }
    }

    func testTheHealthStoreIsAskedOnceForEachRide() async throws {
        let store = try await WhoopStore.inMemory()
        let own = try await add(row(start), "strap", store, watts: 200)
        try await add(row(start + 5, source: "health-connect"), "health-connect", store)
        try await add(row(start + 90_000, sport: "Strength Training"), "strap", store)
        let read = try await add(row(start + 180_000), "strap", store, watts: 180, source: .healthConnect)
        let asked = await SessionMeasures.forHealthStore(store: store, from: start - 10, to: start + 300_000)
        XCTAssertEqual(asked.map(\.key), [read, own], "one ride each, newest first, and no strength session")
    }

    func testDeletingTheImportLeavesTheOwnRecording() async throws {
        let store = try await WhoopStore.inMemory()
        let own = try await add(row(start), "strap", store, watts: 200, seconds: 900)
        try await add(row(start), "activity-file", store, watts: 201, source: .file)
        _ = try await store.deleteWorkouts(deviceId: "activity-file", sport: "Cycling", from: start, to: start)
        let s = await SessionMeasures.session(store: store, key: own)
        XCTAssertEqual(s?.series[.power]?.source, .bluetooth)
        XCTAssertEqual(s?.unused, [])
    }

    func testPowerOnFootIsStoredAsRunningPowerAndTheNeighboursStayOut() async throws {
        let store = try await WhoopStore.inMemory()
        let run = row(start, minutes: 30, sport: "Running")
        let k = try await add(run, "health-connect", store)
        let kinds = try await SessionMeasures.save([.power: [MeasuredSample(ts: Double(start + 5), value: 280),
                                                             MeasuredSample(ts: Double(start + 20_000), value: 900)]],
                                                   source: .healthConnect, for: k, endTs: run.endTs, store: store)
        XCTAssertEqual(kinds, [.runningPower])
        let stored = try await store.sessionSeries(for: k)
        XCTAssertEqual(stored.first?.grid.values, [280])
    }

    /// The whole way: hard rides with a power meter, an offer, the wearer's yes, the plan's profile, and taking it back.
    @MainActor
    func testAnAcceptedThresholdReachesTheProfileAndNothingElseDoes() async throws {
        let store = try await WhoopStore.inMemory()
        let now = Date(timeIntervalSince1970: Double(start))
        let today = StoreReader.localDayKey(now)
        try await AthleteModelPass.save(AthleteProfile(experience: .intermediate, computedFor: today), store: store, now: now)
        let (cp, reserve) = (240.0, 18_000.0)
        for (i, seconds) in [180, 360, 720].enumerated() {
            let from = start - (i * 5 + 2) * 86_400
            let r = row(from, minutes: 30)
            let k = try await add(r, "strap", store)
            let effort = 600..<(600 + seconds)
            let watts = (0..<1_800).map { Double?(effort.contains($0) ? cp + reserve / Double(seconds) : 110) }
            try await store.saveSessionSeries([SessionSeries(kind: .power, source: .bluetooth,
                                                             grid: SecondGrid(firstTs: from, values: watts))], for: k)
            try await store.insert(Streams(hr: (0..<1_800).map { HRSample(ts: from + $0, bpm: effort.contains($0) ? 182 : 125) }),
                                   deviceId: "strap")
        }
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let learned = await SessionMeasures.learn(reader: reader, maxHeartRate: 190, weightKg: 80, now: now)
        XCTAssertEqual(learned.map(\.kind), [.cyclingPower, .swimSpeed])
        XCTAssertEqual(learned[1].refusal, .noSessions)
        let offer = try XCTUnwrap(learned[0].offer)
        XCTAssertEqual(offer.learned.value, cp, accuracy: 0.03 * cp)
        var profile = await AthleteModelPass.latest(store: store)
        XCTAssertNil(profile?.criticalPower, "an offer alone changes nothing")

        let kept = await SessionMeasures.answer(offer, .accepted, store: store, now: now)
        XCTAssertTrue(kept)
        profile = await AthleteModelPass.latest(store: store)
        XCTAssertEqual(profile?.criticalPower?.value, offer.learned.value)
        let stored = await AthleteModelPass.stored(store: store, onOrBefore: nil)
        XCTAssertNil(stored?.criticalPower, "the computed row stays as it was")
        let again = await SessionMeasures.learn(reader: reader, maxHeartRate: 190, weightKg: 80, now: now)
        XCTAssertNil(again[0].offer, "the same number is not offered twice")
        XCTAssertEqual(again[0].accepted?.value, offer.learned.value)

        let cleared = await SessionMeasures.clear(.cyclingPower, store: store, now: now)
        XCTAssertTrue(cleared)
        profile = await AthleteModelPass.latest(store: store)
        XCTAssertNil(profile?.criticalPower)
    }

    func testTheAnalysisNamesSourcesValuesAndReasons() async throws {
        let store = try await WhoopStore.inMemory()
        let k = try await add(row(start), "strap", store, watts: 200)
        try await store.insert(Streams(hr: (0..<3_600).map { HRSample(ts: start + $0, bpm: $0 < 1_800 ? 140 : 147) }), deviceId: "strap")
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let found = await SessionMeasures.analysis(for: k, reader: reader, maxHeartRate: 190)
        let a = try XCTUnwrap(found)
        XCTAssertEqual(a.series.map(\.kind), [.power])
        XCTAssertEqual(a.series[0].source, .bluetooth)
        XCTAssertEqual(a.series[0].points.count, SessionMeasures.chartPoints)
        XCTAssertEqual(a.bestEfforts.last?.seconds, 3_600)
        XCTAssertEqual(try XCTUnwrap(a.decoupling.value).percent, (1 - 140.0 / 147) * 100, accuracy: 1e-6)
        XCTAssertNil(a.longRun)
        let gone = await SessionMeasures.analysis(for: WorkoutKey(deviceId: "x", startTs: 1, sport: "Cycling"), reader: reader,
                                                  maxHeartRate: 190)
        XCTAssertNil(gone)
        XCTAssertNoThrow(try JSONEncoder().encode(a))
    }

    func testTwoCopiesOfOneRideAreOneAttemptOnTheRoute() async throws {
        let store = try await WhoopStore.inMemory()
        let line = (0...200).map { RouteFix(lat: 52 + Double($0) * 0.0002, lon: 13) }
        let today = try await add(row(start, minutes: 50, hr: 140, meters: 4_400), "strap", store)
        let earlier = row(start - 7 * 86_400, minutes: 55, hr: 145, meters: 4_400)
        let a = try await add(earlier, "strap", store), b = try await add(earlier, "activity-file", store)
        let run = try await add(row(start - 86_400, sport: "Running", meters: 4_400), "strap", store)
        let found = await SessionMeasures.sameRoute(today, routes: [today: line, a: line, b: line, run: line], store: store)
        let c = try XCTUnwrap(found)
        XCTAssertEqual(c.attempts.count, 2)
        XCTAssertEqual(c.rank, 1)
        XCTAssertEqual(c.secondsToPrevious, -300)
    }

    /// The radar reads the threshold that was in force then, not today's.
    @MainActor
    func testTheRadarComparesWithTheThresholdOfFourWeeksAgo() async throws {
        let store = try await WhoopStore.inMemory()
        let now = Date(timeIntervalSince1970: Double(start))
        for (days, watts) in [(60, 200.0), (3, 240)] {
            try await store.saveThresholdDecision(ThresholdDecision(
                kind: .cyclingPower, answer: .accepted, value: watts, low: watts, high: watts, method: .powerMeter,
                decidedAt: start - days * 86_400))
        }
        let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
        let race = RadarRace(sport: .cycling, seconds: 4 * 3_600, distanceM: 120_000, watts: 190)
        let picture = await SessionMeasures.radar(race, reader: reader, maxHeartRate: 190, weightKg: 75, now: now)
        let axis = try XCTUnwrap(picture.axes.first)
        XCTAssertEqual(axis.measured?.value, 240)
        XCTAssertEqual(try XCTUnwrap(axis.before) / XCTUnwrap(axis.ratio), 200.0 / 240, accuracy: 1e-9)
        XCTAssertEqual(picture.axes.filter { $0.gap != nil }.count, 4)
    }
}
