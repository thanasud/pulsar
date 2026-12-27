import XCTest
import StrandTraining
import WhoopStore
@testable import NoopCore

/// The guided logger on Android asks the core for its one set and its steps.
final class CoreWorkoutDetailTests: XCTestCase {
    private func store() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertTrainingExercises(["qa-a", "qa-b"].map {
            TrainingExercise(id: $0, title: $0, mode: .weightReps, primaryMuscleId: "quadriceps")
        }, nowTs: 1)
        var draft = WorkoutDraft(title: "A", startedAt: 1_000, plannedDay: "2026-12-24")
        draft.exercises = ["qa-a", "qa-b"].map { id in
            NativeWorkoutExercise(exerciseId: id, sets: [
                NativeWorkoutSet(index: 0, weightKg: 40, reps: 8), NativeWorkoutSet(index: 1, weightKg: 40, reps: 8),
            ])
        }
        try await store.saveWorkoutDraft(draft)
        return store
    }

    func testTheStepLeadsFromSetToSetAndEnds() async throws {
        let store = try await store()
        let first = try await unwrap(await CoreWorkoutDetail.step(store: store))
        XCTAssertTrue(first.leads)
        XCTAssertNotNil(first.set)
        XCTAssertNotNil(first.next)
        var draft = try await unwrap(try await store.workoutDraft())
        for e in draft.exercises.indices { for s in draft.exercises[e].sets.indices { draft.exercises[e].sets[s].isCompleted = true } }
        try await store.saveWorkoutDraft(draft)
        let last = try await unwrap(await CoreWorkoutDetail.step(store: store))
        XCTAssertNil(last.set)
    }

    func testPlusAndMinusStepTheStoredSet() async throws {
        let store = try await store()
        let id = try await unwrap(await CoreWorkoutDetail.step(store: store)?.set)
        let prefs = CoreGymCoach.StepPrefs.from(["stepKg": 2.5, "unit": "kilograms"])
        _ = await CoreWorkoutDetail.adjust(store: store, set: id, field: "weight", up: true, prefs: prefs)
        let draft = try await unwrap(await CoreWorkoutDetail.adjust(store: store, set: id, field: "reps", up: false, prefs: prefs))
        XCTAssertEqual(draft.exercises[0].sets[0].weightKg, 42.5)
        XCTAssertEqual(draft.exercises[0].sets[0].reps, 7)
        let missing = await CoreWorkoutDetail.adjust(store: store, set: "nothing", field: "reps", up: true, prefs: prefs)
        XCTAssertNil(missing)
    }

    func testTheOfferCarriesWhatTheHostStores() async throws {
        let store = try await store()
        let new = await CoreWorkoutDetail.page(store: store, stored: nil, offered: nil, guidedSince: 0)
        XCTAssertEqual(new.level, "full")
        XCTAssertEqual(new.offer?.key, "guided")
        let after = await CoreWorkoutDetail.page(store: store, stored: nil, offered: new.offer?.offered, guidedSince: 0)
        XCTAssertNil(after.offer)
        XCTAssertEqual(after.guidedSince, 0)
        let start = try await unwrap(await store.workoutDraft()).startedAt
        let guided = await CoreWorkoutDetail.page(store: store, stored: "guided", offered: "guided", guidedSince: 0)
        XCTAssertEqual(guided.guidedSince, start, "counted from the workout being opened")
        let later = await CoreWorkoutDetail.page(store: store, stored: "guided", offered: "guided", guidedSince: 5)
        XCTAssertEqual(later.guidedSince, 5)
    }

    private func unwrap<T>(_ value: @autoclosure () async throws -> T?) async throws -> T {
        let read = try await value()
        return try XCTUnwrap(read)
    }
}
