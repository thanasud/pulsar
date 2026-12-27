import Foundation
import StrandTraining
import XCTest
@testable import NoopCore
@testable import WhoopStore

/// The reads of Today and the other tabs share their rows inside one operation (`SharedReads`): the answer is the
/// one the plain reads give, and the database is asked less often.
@MainActor
final class CoreReadSharingTests: XCTestCase {
    private func start() async throws -> WhoopStore {
        CoreReadFixture.forgetHeldAdvice(after: self)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("readshare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { ShadowSession.stop(); try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(ShadowSession.start(path: dir.appendingPathComponent("core.sqlite").path,
                                           deviceId: CoreReadFixture.deviceId), 0)
        let store = try XCTUnwrap(ShadowSession.storeAndPath?.0)
        try await CoreReadFixture.seed(store)
        return store
    }

    /// Where two answers differ. The moment an answer was made (`updatedAt`) is left out, and the figures that move
    /// with the clock (muscle fatigue fading, a forecast's date, a goal's pace) may move by what a few seconds change.
    /// Sums over a dictionary's values may differ in the last digit and `schedule`, a dictionary written as a list of
    /// key and value, in its order: a dictionary's order is new each time, with the plain reads too.
    private func differences(_ a: Any?, _ b: Any?, at path: String = "", drift: Double = 1e-12) -> [String] {
        if let a = a as? [String: Any], let b = b as? [String: Any] {
            return Set(a.keys).union(b.keys).sorted().filter { $0 != "updatedAt" }.flatMap { key -> [String] in
                let allowed = key == "targetDate" ? 60
                    : ["fatigue", "muscleLoad", "paceFraction", "projected"].contains(key) ? 0.01 : drift
                if key == "schedule", let a = a[key] as? [Any], let b = b[key] as? [Any] {
                    func pairs(_ list: [Any]) -> [String] {
                        stride(from: 0, to: list.count - 1, by: 2).map { "\(list[$0]) \(list[$0 + 1])" }.sorted()
                    }
                    return a.count == b.count && pairs(a) == pairs(b) ? [] : ["\(path).schedule"]
                }
                return differences(a[key], b[key], at: "\(path).\(key)", drift: allowed)
            }
        }
        if let a = a as? [Any], let b = b as? [Any] {
            guard a.count == b.count else { return ["\(path): \(a.count) and \(b.count) entries"] }
            return zip(a, b).enumerated().flatMap { differences($1.0, $1.1, at: "\(path)[\($0)]", drift: drift) }
        }
        if let a = a as? Double, let b = b as? Double, abs(a - b) <= drift * max(1, drift == 60 ? 1 : abs(a)) { return [] }
        switch (a, b) {
        case (nil, nil): return []
        case let (a as NSObject, b as NSObject) where a == b: return []
        default: return ["\(path): \(String(describing: a)) and \(String(describing: b))"]
        }
    }

    private func parsed(_ json: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
    }

    func testEveryOperationAnswersAsWithPlainReads() async throws {
        _ = try await start()
        // Once each, so what an operation stores on its first run (session links, priced loads) is there for both.
        for (_, op, args) in CoreReadFixture.operations { _ = await CoreCall.run(op, args) }
        for (name, op, args) in CoreReadFixture.operations {
            let shared = await CoreCall.run(op, args)
            let plain = await SharedReads.$isOff.withValue(true) { await CoreCall.run(op, args) }
            XCTAssertEqual(differences(try parsed(shared), try parsed(plain)), [], name)
            XCTAssertFalse(shared.contains(#""error""#), name)
        }
    }

    /// A ceiling on how often the reads of a cold start ask, so a loop that comes back is noticed. The figures are
    /// those of 2026-12-22 with a little room; before, `momentum.feed` asked 195 times and `goals.snapshot` 156.
    func testAColdStartAsksTheDatabaseLess() async throws {
        let store = try await start()
        for (_, op, args) in CoreReadFixture.operations { _ = await CoreCall.run(op, args) }
        let log = try StatementLog(store)
        for (name, op, args) in CoreReadFixture.operations {
            guard let ceiling = Self.ceilings[name] else { continue }
            _ = await CoreCall.run(op, args)
            let asked = log.take()
            XCTAssertLessThanOrEqual(asked.count, ceiling, name)
            // Every logged set of a long span is the dearest read there is. At most two passes: a page may ask for its
            // short window before the long one, and only a longer one read first can be cut. A read of the single newest
            // session (LIMIT 1) is no pass.
            let passes = asked.filter { $0.sql.contains("SELECT * FROM trainingWorkoutNative") && !$0.full.contains("LIMIT 1 ") }
            XCTAssertLessThanOrEqual(passes.count, 2, "\(name)\n\(passes.map { $0.full.suffix(110) }.joined(separator: "\n"))")
        }
    }

    static let ceilings = ["food.day": 4, "food.week": 3, "momentum.feed": 105, "goals.snapshot": 75, "today.snapshot": 12,
                           "today.stateLine": 14, "today.status": 50, "read.tileHistory steps": 22, "read.workouts": 11,
                           "training.snapshot": 31, "training.week": 52, "training.guidance": 50, "training.load": 54,
                           "training.history": 50, "training.strength": 39, "training.cardio": 63, "training.instruments": 52]

    /// A kilometre's pulse is cut from the trace its session read; the cut is what the store answers for the range.
    func testACutTraceIsWhatTheStoreAnswers() async throws {
        let store = try await start()
        let newest = try await store.latestHRSampleTs(deviceId: CoreReadFixture.deviceId)
        let end = try XCTUnwrap(newest)
        let whole = try await store.hrSamples(deviceId: CoreReadFixture.deviceId, from: end - 7200, to: end, limit: .max)
        XCTAssertGreaterThan(whole.count, 100)
        for (from, to) in [(end - 7200, end), (end - 3601, end - 1799), (end - 300, end - 300), (end - 7, end - 6), (end - 9000, end - 8000),
                           (end - 100, end + 500), (end - 60, end - 120)] {
            let asked = try await store.hrSamples(deviceId: CoreReadFixture.deviceId, from: max(from, end - 7200), to: to, limit: .max)
            XCTAssertEqual(TrainingInstrumentsReader.cut(whole, from: from, to: to), asked, "\(from - end) \(to - end)")
        }
    }

    /// The library resolves each exercise's muscles once for its nineteen groups; the groups stay the ones the single
    /// question gives.
    func testTheLibraryGroupsAreThoseOfTheSingleQuestion() async throws {
        let store = try await start()
        _ = await CoreCall.run("training.library", "{}")
        let exercises = try await store.trainingExercises()
        XCTAssertGreaterThan(exercises.count, 100)
        let groups = CoreTrainingLibrary.groups(exercises)
        XCTAssertEqual(groups.map(\.id), ExerciseMuscleGroup.allCases.map(\.rawValue))
        for (group, built) in zip(ExerciseMuscleGroup.allCases, groups) {
            func ids(_ wanted: ExerciseMuscleGroup.Involvement) -> [String] {
                exercises.filter { exercise in
                    let anatomy = TrainingMuscleProjection.anatomy(for: exercise)
                    let primary = Set([exercise.primaryMuscleId].compactMap { $0 } + (anatomy?.primaryMuscleIds ?? []))
                    if !primary.isDisjoint(with: group.muscleIds) { return wanted == .primary }
                    let secondary = Set(exercise.secondaryMuscleIds + (anatomy?.secondaryMuscleIds ?? []))
                    return !secondary.isDisjoint(with: group.muscleIds) && wanted == .secondary
                }.map(\.id)
            }
            XCTAssertEqual(built.primary, ids(.primary), group.rawValue)
            XCTAssertEqual(built.secondary, ids(.secondary), group.rawValue)
        }
    }
}
