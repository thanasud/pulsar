import XCTest
import WhoopStore
import StrandCore
@testable import Strand

/// One session in several parts, through the Repository: saving, reading, editing and deleting.
@MainActor
final class WorkoutPartsRepositoryTests: XCTestCase {
    private let deviceId = "my-whoop"
    private let base = (Int(Date().timeIntervalSince1970) / 86_400 - 3) * 86_400

    private func match(_ start: Int, _ end: Int, source: String = "manual", kcal: Double? = nil) -> WorkoutRow {
        WorkoutRow(startTs: base + start, endTs: base + end, sport: "soccer", source: source, durationS: Double(end - start),
                   energyKcal: kcal, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func evening() async throws -> (Repository, WhoopStore, [WorkoutRow]) {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let parts = [match(0, 1140), match(2160, 3480), match(4740, 5940)]
        let saved = await repo.saveWorkoutParts(parts, replacing: [])
        XCTAssertTrue(saved)
        return (repo, store, parts)
    }

    func testAnEveningIsOneWorkoutAndDeletingItRemovesEveryPart() async throws {
        let (repo, store, _) = try await evening()
        let shown = await repo.workoutRows(days: 10)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?.durationS, 61 * 60)
        XCTAssertEqual(shown.first?.endTs, base + 5940)
        let first = try XCTUnwrap(shown.first)
        let parts = await repo.workoutParts(of: first)
        XCTAssertEqual(parts.map(\.startTs), [0, 2160, 4740].map { base + $0 })
        await repo.deleteWorkout(first)
        let left = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertTrue(left.isEmpty)
    }

    func testRemovingOnePartAndAddingAnotherKeepsTheRest() async throws {
        let (repo, store, parts) = try await evening()
        let saved = await repo.saveWorkoutParts([parts[1], parts[2], match(7000, 7600)], replacing: parts)
        XCTAssertTrue(saved)
        let left = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertEqual(left.map(\.startTs).sorted(), [2160, 4740, 7000].map { base + $0 })
        let shown = await repo.workoutRows(days: 10)
        XCTAssertEqual(shown.count, 1)
    }

    func testTheRatingFollowsASingleWorkoutThatBecomesParts() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let whole = match(0, 5940)
        await repo.saveManualWorkout(whole)
        try await store.upsertTrainingSessionRating(.init(id: "r", sessionId: "session|manual|\(whole.startTs)|soccer",
                                                          workoutStartTs: whole.startTs, ratedAtTs: nil, rpe: 8, sport: "soccer",
                                                          source: TrainingSessionRating.manualSource))
        let saved = await repo.saveWorkoutParts([match(300, 1140), match(2160, 5940)], replacing: [whole])
        XCTAssertTrue(saved)
        let ratings = try await store.trainingSessionRatings(from: base, to: base + 86_400)
        let session = await repo.canonicalTrainingSession(containingStartTs: base + 300)
        XCTAssertEqual(ratings.map(\.sessionId), [session?.id])
        XCTAssertEqual(ratings.first?.workoutStartTs, base + 300)
    }

    func testTypedCaloriesAreSharedByMinutes() async throws {
        let (repo, store, parts) = try await evening()
        let saved = await repo.saveWorkoutParts(parts, replacing: parts, typedKcal: 610)
        XCTAssertTrue(saved)
        let left = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertEqual(left.sorted { $0.startTs < $1.startTs }.compactMap(\.energyKcal), [190, 220, 200])
    }
}
