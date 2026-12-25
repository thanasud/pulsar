import XCTest
import WhoopStore
import StrandAnalytics
import StrandCore
@testable import Strand

/// The app side of activity detection: a confirmation is stored under its own source with the answer that
/// points at it, "Not training" writes only an answer, a hand-logged session over a suggestion answers it,
/// and Undo opens it again and removes the session it saved.
@MainActor
final class ActivitySuggestionCenterTests: XCTestCase {
    private let deviceId = "my-whoop"

    /// A center of the test's own: the host app's screens attach their repository to `shared` while the
    /// suite runs, and a test on `shared` lost its store to them in a full run.
    private let center = ActivitySuggestionCenter()

    private func setUp(_ store: WhoopStore, start: Int) async throws -> Repository {
        try await store.replaceActivityCandidates(deviceId: deviceId, from: start - 86_400, to: start + 86_400, rows: [
            ActivityCandidateRow(deviceId: deviceId, track: "heartRate", startTs: start, endTs: start + 1_800,
                                 ruleVersion: ActivityCandidates.ruleVersion, avgBpm: 132, peakBpm: 150, load: 110,
                                 cadence: nil, locomotionShare: 0.1, kinds: ["strength", "cycle", "other"]),
            ActivityCandidateRow(deviceId: deviceId, track: "walk", startTs: start + 7_200, endTs: start + 9_000,
                                 ruleVersion: ActivityCandidates.ruleVersion, avgBpm: 104, peakBpm: 115, load: 30,
                                 cadence: 108, locomotionShare: 0.95, kinds: ["walk"]),
        ])
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        center.attach(repo)
        return repo
    }

    private func withDetection(_ body: () async throws -> Void) async throws {
        let d = UserDefaults.standard
        let keys = [ActivitySuggestions.enabledKey, ActivitySuggestions.notificationsKey]
        let saved = keys.map { ($0, d.object(forKey: $0)) }
        defer { for (k, v) in saved { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } } }
        d.set(true, forKey: ActivitySuggestions.enabledKey)
        d.set(false, forKey: ActivitySuggestions.notificationsKey)
        try await body()
    }

    func testConfirmNotTrainingAndUndo() async throws {
        try await withDetection {
            let store = try await WhoopStore.inMemory()
            let start = Int(Date().timeIntervalSince1970) - 6 * 3_600
            // The center holds the repository weakly, as the app's lives for the whole run; keep it alive here.
            let repo = try await setUp(store, start: start)
            defer { withExtendedLifetime(repo) {} }
            await center.reload()
            XCTAssertEqual(center.toAsk.map(\.track), [.walk, .heartRate])

            let lift = try XCTUnwrap(center.toAsk.first { $0.track == .heartRate })
            await center.confirm(lift, parts: ActivitySuggestionCenter.prefill(lift), origin: .today)
            let rows = try await store.workouts(deviceId: deviceId, from: start - 1, to: start + 1, limit: 10)
            XCTAssertEqual(rows.map(\.source), [WorkoutSource.confirmedSuggestionSource])
            XCTAssertEqual(rows.first?.sport, "Strength Training")
            var answers = try await store.activitySuggestionAnswers(from: start - 1, to: start + 86_400)
            XCTAssertEqual(answers.first?.answer, .sport)
            XCTAssertEqual(answers.first?.workout?.startTs, start)

            let walk = try XCTUnwrap(center.toAsk.first)
            await center.answer(walk, .everyday, origin: .notification)
            XCTAssertTrue(center.toAsk.isEmpty)
            let walkRows = try await store.workouts(deviceId: deviceId, from: start + 7_000, to: start + 9_000, limit: 10)
            XCTAssertTrue(walkRows.isEmpty, "Not training never writes a workout")

            // The inbox keeps only spans that still wait (2026-12-07); an answered one is reached through `all`.
            XCTAssertFalse(center.inbox.contains { $0.track == .heartRate })
            let confirmed = try XCTUnwrap(center.all.first { $0.track == .heartRate })
            await center.undo(confirmed)
            answers = try await store.activitySuggestionAnswers(from: start - 1, to: start + 86_400)
            XCTAssertEqual(answers.map(\.answer), [.everyday])
            let afterUndo = try await store.workouts(deviceId: deviceId, from: start - 1, to: start + 1, limit: 10)
            XCTAssertTrue(afterUndo.isEmpty, "Undo removes the session the confirmation saved")
            XCTAssertEqual(center.toAsk.map(\.track), [.heartRate])
        }
    }

    /// Three matches with rests of 17 and 21 minutes, all of them hours ago.
    private func evening(_ store: WhoopStore) async throws -> (repo: Repository, starts: [Int]) {
        let start = Int(Date().timeIntervalSince1970) - 6 * 3_600
        let spans = [(start, 19), (start + 36 * 60, 22), (start + 79 * 60, 20)]
        try await store.replaceActivityCandidates(deviceId: deviceId, from: start - 86_400, to: start + 86_400, rows: spans.map {
            ActivityCandidateRow(deviceId: deviceId, track: "heartRate", startTs: $0.0, endTs: $0.0 + $0.1 * 60,
                                 ruleVersion: ActivityCandidates.ruleVersion, avgBpm: 150, peakBpm: 178, load: 110,
                                 cadence: nil, locomotionShare: 0.4, kinds: ["strength", "cycle", "other"])
        })
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        center.attach(repo)
        await center.reload()
        return (repo, spans.map(\.0))
    }

    /// The day of activity suggestions begins at 04:00; an evening made up around that hour is two.
    private func skipAroundFour(_ starts: [Int]) throws {
        let days = Set([starts[0], starts[2]].map { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0 - 4 * 3_600))) })
        try XCTSkipIf(days.count > 1, "the made-up evening crosses 04:00")
    }

    func testAnEveningIsSavedLinkedAndUndoneAsOne() async throws {
        try await withDetection {
            let store = try await WhoopStore.inMemory()
            let (repo, starts) = try await evening(store)
            defer { withExtendedLifetime(repo) {} }
            try skipAroundFour(starts)
            let group = try XCTUnwrap(center.toAsk.first)
            XCTAssertEqual(center.toAsk.count, 1)
            XCTAssertEqual(group.members.map(\.start), starts)

            let saved = await center.confirm(group, parts: ActivitySuggestionCenter.prefill(group, sport: "Soccer"), origin: .today)
            XCTAssertTrue(saved)
            let shown = await repo.workoutRows(days: 2)
            XCTAssertEqual(shown.map(\.sport), ["Soccer"], "one workout")
            XCTAssertTrue(center.toAsk.isEmpty)
            var answers = try await store.activitySuggestionAnswers(from: starts[0], to: starts[2] + 86_400)
            XCTAssertEqual(answers.map(\.workout?.startTs), starts)

            // One match gets another start, so the key in its answer no longer fits.
            var parts = await repo.workoutParts(of: try XCTUnwrap(shown.first))
            let second = parts[1]
            parts[1] = WorkoutRow(startTs: second.startTs + 120, endTs: second.endTs, sport: second.sport, source: second.source,
                                  durationS: 1_200, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                                  zonesJSON: nil, notes: nil, steps: nil)
            let edited = await repo.saveWorkoutParts(parts, replacing: await repo.workoutParts(of: shown[0]), answersSuggestions: false)
            XCTAssertTrue(edited)

            await center.undo(try XCTUnwrap(center.all.first { $0.start == starts[1] }))
            let left = try await store.workouts(deviceId: deviceId, from: starts[0] - 1, to: starts[2] + 86_400, limit: 10)
            XCTAssertTrue(left.isEmpty, "undo from any stretch removes them all")
            answers = try await store.activitySuggestionAnswers(from: starts[0], to: starts[2] + 86_400)
            XCTAssertTrue(answers.isEmpty)
            XCTAssertEqual(center.toAsk.first?.members.count, 3)
        }
    }

    func testAStretchTakenOutInTheEditorStaysOpenAndNoAnswersAll() async throws {
        try await withDetection {
            let store = try await WhoopStore.inMemory()
            let (repo, starts) = try await evening(store)
            defer { withExtendedLifetime(repo) {} }
            try skipAroundFour(starts)
            let group = try XCTUnwrap(center.toAsk.first)
            var parts = ActivitySuggestionCenter.prefill(group, sport: "Soccer")
            parts.remove(at: 1)
            await center.confirm(group, parts: parts, origin: .today)
            XCTAssertEqual(center.toAsk.map { $0.members.map(\.start) }, [[starts[1]]])
            await center.answer(try XCTUnwrap(center.toAsk.first), .everyday, origin: .today)
            XCTAssertTrue(center.toAsk.isEmpty)
            let rows = try await store.workouts(deviceId: deviceId, from: starts[0], to: starts[2] + 1, limit: 10)
            XCTAssertEqual(rows.map(\.startTs).sorted(), [starts[0], starts[2]])
        }
    }

    func testAHandLoggedSessionOverASuggestionAnswersIt() async throws {
        try await withDetection {
            let store = try await WhoopStore.inMemory()
            let start = Int(Date().timeIntervalSince1970) - 6 * 3_600
            let repo = try await setUp(store, start: start)
            await center.reload()
            let manual = WorkoutRow(startTs: start + 7_100, endTs: start + 9_100, sport: "Walking", source: "manual",
                                    durationS: 2_000, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                    distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
            await center.noteLogged([manual])
            withExtendedLifetime(repo) {}
            let answers = try await store.activitySuggestionAnswers(from: start - 1, to: start + 86_400)
            XCTAssertEqual(answers.map(\.answer), [.walk])
            XCTAssertEqual(answers.first?.origin, .sheet)
        }
    }
}
