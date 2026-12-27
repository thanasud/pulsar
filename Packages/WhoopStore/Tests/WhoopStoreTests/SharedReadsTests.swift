import Foundation
import GRDB
import StrandTraining
import WhoopProtocol
import XCTest
@testable import WhoopStore

/// The reads an operation shares (`SharedReads`) answer exactly what the plain read answers, reach the database
/// less often, and never survive a write. The rows are varied by a fixed generator, so a failure repeats.
final class SharedReadsTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private let ids = ["strap", "my-whoop", "apple-health", "lifting"]
    private let base = 1_800_000_000

    private func day(_ n: Int) -> String { String(format: "2026-%02d-%02d", n / 28 + 1, n % 28 + 1) }

    private func filled(_ seed: UInt64) async throws -> WhoopStore {
        var g = Generator(state: seed)
        let store = try await WhoopStore.inMemory()
        func maybe(_ value: Double) -> Double? { Bool.random(using: &g) ? value : nil }
        for id in ids {
            var daily: [DailyMetric] = [], series: [MetricPoint] = [], apple: [AppleDaily] = [], workouts: [WorkoutRow] = []
            var sleeps: [CachedSleepSession] = []
            for n in 0..<90 where Int.random(in: 0..<4, using: &g) > 0 {
                daily.append(DailyMetric(day: day(n), totalSleepMin: maybe(400.5), efficiency: maybe(0.91), deepMin: maybe(80),
                                         remMin: maybe(90), lightMin: nil, disturbances: Bool.random(using: &g) ? 4 : nil,
                                         restingHr: Int.random(in: 45..<65, using: &g), avgHrv: maybe(61.25), recovery: maybe(70),
                                         strain: maybe(11.5), exerciseCount: 1, steps: Int.random(in: 0..<9000, using: &g),
                                         sleepHrOnly: Bool.random(using: &g) ? true : nil))
                for key in ["hrv", "steps"] where Bool.random(using: &g) {
                    series.append(MetricPoint(day: day(n), key: key, value: Double.random(in: 0..<100, using: &g)))
                }
                apple.append(AppleDaily(day: day(n), steps: Int.random(in: 0..<9000, using: &g), activeKcal: maybe(300),
                                        basalKcal: nil, vo2max: maybe(44.1), avgHr: 70, maxHr: nil, walkingHr: nil,
                                        weightKg: maybe(80.4)))
                // Several workouts at the same second, so the order within one is held too.
                for sport in ["Walking", "Running", "Cycling"].shuffled(using: &g).prefix(Int.random(in: 0..<3, using: &g)) {
                    workouts.append(WorkoutRow(startTs: base + n * 86_400, endTs: base + n * 86_400 + 1800, sport: sport,
                                               source: id, durationS: 1800, energyKcal: maybe(210), avgHr: 130, maxHr: nil,
                                               strain: maybe(9), distanceM: maybe(5000), zonesJSON: nil,
                                               notes: Bool.random(using: &g) ? "n\(n)" : nil, steps: nil))
                }
                sleeps.append(CachedSleepSession(startTs: base + n * 86_400 - 28_000, endTs: base + n * 86_400,
                                                 efficiency: maybe(0.9), restingHr: 50, avgHrv: maybe(60), stagesJSON: nil))
            }
            _ = try await store.upsertDailyMetrics(daily, deviceId: id)
            _ = try await store.upsertMetricSeries(series, deviceId: id)
            _ = try await store.upsertAppleDaily(apple, deviceId: id)
            _ = try await store.upsertWorkouts(workouts, deviceId: id)
            _ = try await store.upsertSleepSessions(sleeps, deviceId: id)
        }
        try await store.upsertNativeWorkouts((0..<70).map { n in
            let sets = { (count: Int) in (0..<count).map { i in
                NativeWorkoutSet(index: i, phase: i == 0 ? .warmup : .work, weightKg: maybe(60.5), reps: Int.random(in: 1..<12, using: &g),
                                 durationS: Bool.random(using: &g) ? 40 : nil,
                                 effort: Bool.random(using: &g) ? TrainingEffortRating(scale: .rpe, value: 8) : nil,
                                 isCompleted: Bool.random(using: &g))
            } }
            let exercises = (0..<Int.random(in: 0..<4, using: &g)).map { i in
                NativeWorkoutExercise(exerciseId: "e\(i)", sets: sets(Int.random(in: 0..<5, using: &g)), restSeconds: 90 + i,
                                      note: Bool.random(using: &g) ? "note" : nil)
            }
            // Every third pair shares its start.
            return NativeWorkout(id: UUID(), title: "W\(n)", startedAt: base + (n - (n % 6 == 1 ? 1 : 0)) * 100_000,
                                 endedAt: base + n * 100_000 + 3600, plannedDay: day(n), routineIds: [UUID()],
                                 exercises: exercises, tracker: nil, sessionRPE: maybe(7))
        })
        _ = try await store.saveFoodLogEntries((0..<200).map { n in
            FoodLogEntry(id: "f\(n)", loggedAt: base + (n % 50) * 40_000, day: day((n % 50) / 2), foodId: "x\(n % 7)", name: "F\(n)",
                         grams: 100, per100g: ["energy_kcal": 100], totals: ["energy_kcal": Double(n)], origin: .search,
                         createdAt: base + n % 3, updatedAt: base)
        })
        return store
    }

    /// Counts the statements that read rows.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var n = 0
        init(_ store: WhoopStore) throws {
            try store.registryWriter.write { db in
                db.trace(options: .statement) { [weak self] event in
                    guard let self, "\(event)".hasPrefix("SELECT"), !"\(event)".contains("sqlite_master") else { return }
                    self.lock.lock(); self.n += 1; self.lock.unlock()
                }
            }
        }
        func take() -> Int { lock.lock(); defer { n = 0; lock.unlock() }; return n }
    }

    func testCutRangesEqualTheirOwnQuery() async throws {
        for seed in 1...6 as ClosedRange<UInt64> {
            let store = try await filled(seed)
            var g = Generator(state: seed &* 977)
            // Bounds in no order: some inside an earlier one, some beside it, some empty or reversed.
            let windows = (0..<25).map { _ in (Int.random(in: -3..<95, using: &g), Int.random(in: -3..<95, using: &g)) }
            for sharing in [false, true] {
                let answers = { () async throws -> [[String]] in
                    var all: [[String]] = []
                    for (a, b) in windows {
                        let from = self.day(max(0, a)), to = self.day(max(0, b))
                        let lo = self.base + a * 86_400, hi = self.base + b * 86_400
                        var one: [String] = []
                        for id in self.ids {
                            one.append("\(try await store.dailyMetrics(deviceId: id, from: from, to: to))")
                            one.append("\(try await store.metricSeries(deviceId: id, key: "hrv", from: from, to: to))")
                            one.append("\(try await store.metricSeries(deviceId: id, key: "steps", from: from, to: to))")
                            one.append("\(try await store.appleDaily(deviceId: id, from: from, to: to))")
                            one.append("\(try await store.sleepSessions(deviceId: id, from: lo, to: hi, limit: 4000))")
                            one.append("\(try await store.sleepSessions(deviceId: id, from: lo, to: hi, limit: 7))")
                        }
                        let bySource = try await store.workouts(deviceIds: self.ids, from: lo, to: hi)
                        one.append(contentsOf: bySource.sorted { $0.key < $1.key }.map { "\($0)" })
                        one.append("\(try await store.nativeWorkouts(from: lo, to: hi, limit: 500))")
                        for offset in [0, 5, 60] { one.append("\(try await store.nativeWorkouts(from: lo, to: hi, limit: 9, offset: offset))") }
                        one.append("\(try await store.foodLogEntries(from: from, to: to))")
                        all.append(one)
                    }
                    return all
                }
                let got = sharing ? try await WhoopStore.sharingReads { try await answers() } : try await answers()
                let plain = try await answers()
                XCTAssertEqual(got, plain, "seed \(seed), sharing \(sharing)")
            }
        }
    }

    func testTheSameQuestionReachesTheDatabaseOnce() async throws {
        let store = try await filled(3)
        let counter = try Counter(store)
        try await WhoopStore.sharingReads {
            _ = try await store.dailyMetrics(deviceId: "strap", from: day(0), to: day(80))
            _ = try await store.dailyMetrics(deviceId: "strap", from: day(10), to: day(20))
            // Inside another scope it joins the outer one.
            _ = try await WhoopStore.sharingReads { try await store.dailyMetrics(deviceId: "strap", from: day(0), to: day(80)) }
            XCTAssertEqual(counter.take(), 1)
            _ = try await store.dailyMetrics(deviceId: "my-whoop", from: day(10), to: day(20))
            _ = try await store.dailyMetrics(deviceId: "strap", from: day(10), to: day(89))
            XCTAssertEqual(counter.take(), 2, "another source, and a range that reaches past what was read")
            // Asked at the same moment, as `async let` does.
            async let a = store.trainingSessionLinks()
            async let b = store.trainingSessionLinks()
            _ = try await (a, b)
            XCTAssertEqual(counter.take(), 1)
            _ = try await store.nativeWorkouts(from: 0, to: .max, limit: 500)
            XCTAssertEqual(counter.take(), 3)
            _ = try await store.nativeWorkouts(from: base, to: base + 40 * 86_400, limit: 500)
            XCTAssertEqual(counter.take(), 0)
        }
        _ = try await store.dailyMetrics(deviceId: "strap", from: day(0), to: day(80))
        XCTAssertEqual(counter.take(), 1, "nothing outlives the operation")
    }

    func testAPageThatStoppedShortIsNeverCutFrom() async throws {
        let store = try await filled(4)
        let all = try await store.nativeWorkouts(from: 0, to: .max, limit: 500)
        try await WhoopStore.sharingReads {
            _ = try await store.nativeWorkouts(from: 0, to: .max, limit: 10)
            let inner = try await store.nativeWorkouts(from: 0, to: base + 30 * 100_000, limit: 500)
            XCTAssertEqual(inner, all.filter { $0.startedAt <= base + 30 * 100_000 })
        }
    }

    func testAWriteIsSeenAtOnce() async throws {
        let store = try await filled(5)
        try await WhoopStore.sharingReads {
            let before = try await store.metricSeries(deviceId: "strap", key: "hrv", from: "2027-01-01", to: "2027-01-31")
            XCTAssertTrue(before.isEmpty)
            _ = try await store.upsertMetricSeries([MetricPoint(day: "2027-01-05", key: "hrv", value: 7)], deviceId: "strap")
            let after = try await store.metricSeries(deviceId: "strap", key: "hrv", from: "2027-01-01", to: "2027-01-31")
            XCTAssertEqual(after.map(\.value), [7])
        }
    }

    func testACancelledOperationAsksNothingMore() async throws {
        let store = try await filled(6)
        let task = Task {
            try await WhoopStore.sharingReads {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await store.dailyMetrics(deviceId: "strap", from: "2026-01-01", to: "2026-12-31")
            }
        }
        do { _ = try await task.value; XCTFail("a cancelled read answered") } catch is CancellationError {}
    }

    /// The counter the shared reads trust sees every table, also the ones no `DataRevisions` kind covers.
    func testEveryCommitCountsAlsoARawStreams() async throws {
        let store = try await WhoopStore.inMemory()
        // The observer guards its own count; only the reference lives on the actor.
        let observer = await store.revisionObserver
        let start = observer.commits
        _ = try await store.insert(Streams(hr: [HRSample(ts: base, bpm: 60)]), deviceId: "strap")
        let afterStream = observer.commits
        XCTAssertGreaterThan(afterStream, start)
        XCTAssertEqual(store.dataRevisions, DataRevisions(), "a raw stream moves no kind")
        try await store.registryWriter.write { try $0.execute(sql: "CREATE TABLE scratch (a INTEGER PRIMARY KEY) WITHOUT ROWID") }
        let created = observer.commits
        try await store.registryWriter.write { try $0.execute(sql: "INSERT INTO scratch VALUES (1)") }
        XCTAssertGreaterThan(observer.commits, created)
        try? await store.registryWriter.write { db in
            try db.execute(sql: "INSERT INTO scratch VALUES (2)")
            throw CancellationError()
        }
        XCTAssertEqual(observer.commits, created + 1, "a rolled-back write changed nothing")
    }

    /// The one query over all sources gives each source what its own paged query gave.
    func testWorkoutsOfAllSourcesEqualEachSourcesOwnPages() async throws {
        for seed in 11...14 as ClosedRange<UInt64> {
            let store = try await filled(seed)
            let all = try await store.workouts(deviceIds: ids + ["nobody", "strap"], from: base + 86_400, to: base + 70 * 86_400)
            for id in ids + ["nobody"] {
                var paged: [WorkoutRow] = [], offset = 0
                while true {
                    let page = try await store.workouts(deviceId: id, from: base + 86_400, to: base + 70 * 86_400, limit: 13, offset: offset)
                    paged += page
                    guard page.count == 13 else { break }
                    offset += 13
                }
                XCTAssertEqual(all[id] ?? [], paged)
            }
        }
    }

    /// Decoding from the running statement gives what decoding copied rows gave, for the table with the most columns
    /// and optional values. The session reader is held against what was written.
    func testDecodingFromTheStatementEqualsDecodingCopiedRows() async throws {
        let store = try await filled(21)
        let direct = try await store.dailyMetrics(deviceId: "strap", from: day(0), to: day(89))
        let copied = try await store.registryWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM dailyMetric WHERE deviceId = 'strap' ORDER BY day").map { r in
                DailyMetric(day: r["day"], totalSleepMin: r["totalSleepMin"], efficiency: r["efficiency"], deepMin: r["deepMin"],
                            remMin: r["remMin"], lightMin: r["lightMin"], disturbances: r["disturbances"],
                            restingHr: r["restingHr"], avgHrv: r["avgHrv"], recovery: r["recovery"], strain: r["strain"],
                            exerciseCount: r["exerciseCount"], spo2Pct: r["spo2Pct"], skinTempDevC: r["skinTempDevC"],
                            respRateBpm: r["respRateBpm"], steps: r["steps"], activeKcalEst: r["activeKcalEst"],
                            spo2Red: r["spo2Red"], spo2Ir: r["spo2Ir"], avgSdnn: r["avgSdnn"],
                            energyCoverageSeconds: r["energyCoverageSeconds"], skinTempC: r["skinTempC"],
                            sleepHrOnly: r["sleepHrOnly"])
            }
        }
        XCTAssertFalse(direct.isEmpty)
        XCTAssertEqual(direct, copied)
        for workout in try await store.nativeWorkouts(from: 0, to: .max) {
            try await store.upsertNativeWorkouts([workout])
            let again = try await store.nativeWorkouts(from: workout.startedAt, to: workout.startedAt)
            XCTAssertEqual(again.first { $0.id == workout.id }, workout)
        }
    }
}
