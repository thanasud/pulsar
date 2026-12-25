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

    /// A confirmed suggestion keeps where it came from, alone or as one of several parts, and an estimate is
    /// never stored as typed.
    func testAConfirmedPartKeepsItsSourceAndItsEstimate() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let found = [match(0, 1140, source: "detected-confirmed", kcal: 210), match(2160, 3480, source: "detected-confirmed")]
        let together = await repo.saveWorkoutParts(found, replacing: [])
        let alone = await repo.saveWorkoutParts([match(9000, 9900, source: "detected-confirmed", kcal: 120)], replacing: [])
        XCTAssertTrue(together && alone)
        let rows = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertEqual(Set(rows.map(\.source)), ["detected-confirmed"])
        let sources = try await store.workoutEnergySources(deviceId: deviceId, from: base, to: base + 86_400)
        XCTAssertEqual(Set(sources.values), [.computed])
        // Adding a part by hand and calories: the found ones keep their source, the calories are the wearer's.
        let edited = await repo.saveWorkoutParts(found + [match(4740, 5940)], replacing: found, typedKcal: 610)
        XCTAssertTrue(edited)
        let after = try await store.workouts(deviceId: deviceId, from: base, to: base + 8000, limit: 10)
        XCTAssertEqual(after.sorted { $0.startTs < $1.startTs }.map(\.source), ["detected-confirmed", "detected-confirmed", "manual"])
        XCTAssertEqual(after.compactMap(\.energyKcal).reduce(0, +), 610)
    }

    /// One workout with other times keeps typed calories and does not get its old effort back.
    func testOneWorkoutWithOtherTimesKeepsTypedCalories() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        await repo.saveWorkoutParts([match(0, 1800)], replacing: [], typedKcal: 300)
        let stored = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        let saved = await repo.saveWorkoutParts([match(600, 1800, kcal: 300)], replacing: stored)
        XCTAssertTrue(saved)
        let rows = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertEqual(rows.map(\.startTs), [base + 600])
        XCTAssertEqual(rows.map(\.energyKcal), [300])
        let sources = try await store.workoutEnergySources(deviceId: deviceId, from: base, to: base + 86_400)
        XCTAssertEqual(Array(sources.values), [.entered])
    }
}
