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

    // MARK: - Merging, editing and rating linked workouts

    private func rate(_ store: WhoopStore, id: String, sessionId: String?, at start: Int, rpe: Double) async throws {
        try await store.upsertTrainingSessionRating(.init(id: id, sessionId: sessionId, workoutStartTs: base + start, ratedAtTs: nil,
                                                          rpe: rpe, sport: "soccer", source: TrainingSessionRating.manualSource))
    }

    /// The merged row stands on the first part's key: retiring the other part must not take the group with it.
    func testALinkedPairMergedWithAnOverlappingWorkoutLeavesOneRow() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let pair = [match(0, 1140), match(2160, 3480)], third = match(3000, 5940)
        await repo.saveWorkoutParts(pair, replacing: [])
        await repo.saveManualWorkout(third)
        let first = await repo.canonicalTrainingSession(containingStartTs: base)
        try await rate(store, id: "r", sessionId: first?.id, at: 0, rpe: 7)
        let merged = match(0, 5940)
        await repo.mergeWorkouts([WorkoutParts.folded(pair), third], into: merged)
        let rows = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertEqual(rows, [merged])
        let links = try await store.workoutParts(from: base, to: base + 86_400)
        XCTAssertTrue(links.isEmpty)
        let ratings = try await store.trainingSessionRatings(from: base, to: base + 86_400)
        XCTAssertEqual(ratings.map(\.rpe), [7])
        XCTAssertEqual(ratings.map(\.workoutStartTs), [base])
        XCTAssertNil(ratings.first?.sessionId, "no longer the group's")
    }

    /// The lists hand over the one row they show for an evening; editing it must not write it over match 1.
    func testEditingTheShownRowOfAnEveningEditsItsParts() async throws {
        let (repo, store, parts) = try await evening()
        let shownRows = await repo.workoutRows(days: 10)
        let shown = try XCTUnwrap(shownRows.first)
        let typed = WorkoutRow(startTs: shown.startTs, endTs: shown.endTs, sport: shown.sport, source: "manual",
                               durationS: Double(shown.endTs - shown.startTs), energyKcal: 610, avgHr: nil, maxHr: nil, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let saved = await repo.saveManualWorkout(typed, replacing: shown)
        XCTAssertTrue(saved)
        let stored = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
            .sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(stored.map(\.endTs), parts.map(\.endTs))
        XCTAssertEqual(stored.compactMap(\.energyKcal), [190, 220, 200])
        // Another start and sport: still one workout of three parts.
        let again = await repo.workoutRows(days: 10)
        let before = try XCTUnwrap(again.first)
        let moved = WorkoutRow(startTs: before.startTs + 300, endTs: before.endTs, sport: "futsal", source: "manual",
                               durationS: nil, energyKcal: before.energyKcal, avgHr: nil, maxHr: nil, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let movedSaved = await repo.saveManualWorkout(moved, replacing: before)
        XCTAssertTrue(movedSaved)
        let after = await repo.workoutRows(days: 10)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.durationS, 56 * 60)
        XCTAssertEqual(after.first?.sport, "futsal")
        // An edge that does not fit its part changes nothing.
        let current = try XCTUnwrap(after.first)
        let impossible = WorkoutRow(startTs: current.startTs + 3000, endTs: current.endTs, sport: "futsal", source: "manual",
                                    durationS: nil, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                    distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        let refused = await repo.saveManualWorkout(impossible, replacing: current)
        XCTAssertFalse(refused)
        let unchanged = await repo.workoutRows(days: 10)
        XCTAssertEqual(unchanged, after)
    }

    func testAStrengthSessionLoggedInTheAppIsNotMerged() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let native = [match(0, 1800, source: "native-training:a"), match(2700, 4800, source: "native-training:b")]
        XCTAssertFalse(WorkoutMerge.canMerge(native))
        XCTAssertTrue(native.allSatisfy(WorkoutMerge.isSelectable), "they can still be selected and deleted")
        await repo.mergeWorkouts(native, into: match(0, 4800))
        let rows = try await store.workouts(deviceId: deviceId, from: base, to: base + 86_400, limit: 10)
        XCTAssertTrue(rows.isEmpty, "no copy beside the sessions")
    }

    func testARatingComesAlongWhereverTheRatedWorkoutStands() async throws {
        let repo = Repository(deviceId: deviceId)
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let pair = [match(0, 1140), match(2160, 3480)], third = match(4740, 5940)
        await repo.saveWorkoutParts(pair, replacing: [])
        await repo.saveManualWorkout(third)
        try await rate(store, id: "r", sessionId: "session|manual|\(base + 4740)|soccer", at: 4740, rpe: 7)
        await repo.mergeWorkouts([WorkoutParts.folded(pair), third], into: match(0, 5940))
        let session = await repo.canonicalTrainingSession(containingStartTs: base)
        let ratings = try await store.trainingSessionRatings(from: base, to: base + 86_400)
        XCTAssertEqual(ratings.map(\.sessionId), [session?.id])
        XCTAssertEqual(ratings.map(\.workoutStartTs), [base])

        // A group that has its own rating keeps it; the other one is not put on top.
        let late = match(7000, 7900)
        await repo.saveManualWorkout(late)
        try await rate(store, id: "late", sessionId: "session|manual|\(base + 7000)|soccer", at: 7000, rpe: 3)
        await repo.mergeWorkouts([WorkoutParts.folded(pair + [third]), late], into: match(0, 7900))
        let kept = try await store.trainingSessionRatings(from: base, to: base + 86_400).filter { $0.sessionId == session?.id }
        XCTAssertEqual(kept.map(\.rpe), [7])
    }
}
