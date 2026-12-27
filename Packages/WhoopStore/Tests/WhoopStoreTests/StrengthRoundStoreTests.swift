import XCTest
import GRDB
import StrandTraining
@testable import WhoopStore

/// The store half of the second strength round (v129): old rows read as before, new fields come back as written,
/// muscle feedback follows its workout, and a change can be taken back until something else touched it.
final class StrengthRoundStoreTests: XCTestCase {
    private let exercise = TrainingExercise(id: "bench", title: "Bench", mode: .weightReps)

    private func store() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertTrainingExercises([exercise], nowTs: 0)
        return store
    }

    private func routine() -> TrainingRoutine {
        let group = UUID()
        return TrainingRoutine(title: "A", exercises: [
            RoutineExercise(exerciseId: "bench", sets: [RoutineSetPlan(targetWeightKg: 40, repsMin: 5, holdPerRepS: 10)],
                            supersetId: group,
                            progression: ProgressionConfiguration(policy: .trainingMax,
                                                                  trainingMax: TrainingMaxPlan(trainingMaxKg: 90, from: "2026-12-01", incrementKg: 2.5)),
                            warmupSteps: [WarmupStep(share: 0.5, reps: 5)]),
        ], circuits: [CircuitPlan(groupId: group, kind: .roundsForTime, rounds: 4)], createdAt: 1, updatedAt: 1)
    }

    func testRowsFromBeforeTheMigrationReadWithoutTheNewFields() throws {
        let queue = try DatabaseQueue()
        let migrator = WhoopStore.makeMigrator()
        try migrator.migrate(queue, upTo: "v128-apple-watch-device-id")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO trainingWorkoutNative
                  (id, title, startedAtTs, endedAtTs, plannedDay, routineIdsJSON, source)
                VALUES ('old', 'Old', 100, 200, '1970-01-01', '[]', 'noop_native')
                """)
        }
        try migrator.migrate(queue)
        let row = try queue.read { try Row.fetchOne($0, sql: "SELECT * FROM trainingWorkoutNative WHERE id = 'old'") }
        XCTAssertEqual(row?["title"] as String?, "Old")
        XCTAssertNil(row?["circuitsJSON"] as String?)
    }

    func testARoutineAndAWorkoutKeepTheirNewFields() async throws {
        let store = try await store()
        let routine = routine()
        try await store.upsertTrainingRoutine(routine)
        let read = try await store.trainingRoutines()
        XCTAssertEqual(read.first?.circuits, routine.circuits)
        XCTAssertEqual(read.first?.exercises, routine.exercises)
        let workout = try await saveWorkout(store, routine: routine)
        let back = try await store.nativeWorkouts(from: 0, to: 10_000).first
        XCTAssertEqual(back?.circuits, workout.circuits)
        XCTAssertEqual(back?.exercises, workout.exercises)
    }

    private func saveWorkout(_ store: WhoopStore, routine: TrainingRoutine) async throws -> NativeWorkout {
        var workout = NativeWorkout(id: UUID(), title: "A", startedAt: 100, endedAt: 200, plannedDay: "1970-01-01",
                                    routineIds: [routine.id], exercises: [
            NativeWorkoutExercise(exerciseId: "bench", routineId: routine.id,
                                  sets: [NativeWorkoutSet(index: 0, weightKg: 40, reps: 5, isCompleted: true, holdPerRepS: 10)],
                                  progressionReason: .easierDay)], tracker: nil)
        workout.circuits = [CircuitRun(plan: CircuitPlan(groupId: UUID(), kind: .roundsInTime), startedAtTs: 100, endedAtTs: 190, roundsDone: 3)]
        try await store.completeNativeWorkout(workout)
        return workout
    }

    func testMuscleFeedbackReplacesItselfAndGoesWithItsWorkout() async throws {
        let store = try await store()
        let routine = routine()
        try await store.upsertTrainingRoutine(routine)
        let workout = try await saveWorkout(store, routine: routine)
        var answer = MuscleSessionFeedback(workoutId: workout.id, day: "1970-01-01", muscleId: "chest", jointPain: .some, load: .hard, pump: 2)
        var stored = try await store.saveMuscleFeedback(answer)
        XCTAssertTrue(stored)
        answer.load = .right
        try await store.saveMuscleFeedback(answer)
        var all = try await store.muscleFeedback()
        XCTAssertEqual(all, [answer])
        stored = try await store.saveMuscleFeedback(.init(workoutId: UUID(), day: "1970-01-01", muscleId: "chest", load: .right))
        XCTAssertFalse(stored)
        try await store.deleteNativeWorkout(id: workout.id)
        all = try await store.muscleFeedback()
        XCTAssertEqual(all, [])
    }

    func testAChangeToARoutineIsTakenBackOnce() async throws {
        let store = try await store()
        try await store.upsertTrainingRoutine(routine())
        let before = try await store.trainingRoutines()[0]
        var after = before; after.title = "B"; after.updatedAt = 5
        let change = TrainingChange(at: 5, source: .workout, routinesBefore: [before], routinesAfter: [after])
        try await store.applyTrainingChange(change)
        var title = try await store.trainingRoutines()[0].title
        XCTAssertEqual(title, "B")
        var undone = try await store.undoTrainingChange(id: change.id, now: 9)
        XCTAssertTrue(undone)
        title = try await store.trainingRoutines()[0].title
        XCTAssertEqual(title, "A")
        undone = try await store.undoTrainingChange(id: change.id, now: 9)
        XCTAssertFalse(undone, "it was taken back already")
        let listed = try await store.trainingChanges()
        XCTAssertEqual(listed.map(\.undoneAt), [9], "it stays in the list and says so")
    }

    func testAnEditSinceStopsTheUndo() async throws {
        let store = try await store()
        try await store.upsertTrainingRoutine(routine())
        let before = try await store.trainingRoutines()[0]
        var after = before; after.title = "B"
        let change = TrainingChange(at: 5, source: .workout, routinesBefore: [before], routinesAfter: [after])
        try await store.applyTrainingChange(change)
        after.title = "C"
        try await store.upsertTrainingRoutine(after)
        let undone = try await store.undoTrainingChange(id: change.id, now: 9)
        XCTAssertFalse(undone)
        let title = try await store.trainingRoutines()[0].title
        XCTAssertEqual(title, "C")
    }

    func testACoachDraftIsTakenBackAndOnlyTheNewestChangesAreKept() async throws {
        let store = try await store()
        try await store.upsertStudioPlan(.init(id: "p", json: "{2}", status: .draft, createdAt: 1, updatedAt: 1))
        let revised = TrainingChange(at: 1, source: .coach, planId: "p", planBefore: "{1}", planAfter: "{2}")
        try await store.recordTrainingChange(revised)
        var undone = try await store.undoTrainingChange(id: revised.id, now: 9)
        XCTAssertTrue(undone)
        var row = try await store.studioPlan(id: "p")
        XCTAssertEqual(row?.json, "{1}")
        let made = TrainingChange(at: 2, source: .coach, planId: "p", planAfter: "{1}")
        try await store.recordTrainingChange(made)
        undone = try await store.undoTrainingChange(id: made.id, now: 9)
        XCTAssertTrue(undone)
        row = try await store.studioPlan(id: "p")
        XCTAssertNil(row)
        for i in 0..<25 { try await store.recordTrainingChange(.init(at: i, source: .offer)) }
        let kept = try await store.trainingChanges()
        XCTAssertEqual(kept.map(\.at), Array((5..<25).reversed()))
    }
}
