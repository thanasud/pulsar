import XCTest
@testable import StrandTraining

/// What a session changed in a routine's shape, taken over one by one and taken back again (S2.4, S5.6).
final class RoutineStructureTests: XCTestCase {
    private func line(_ id: String, _ sets: Int = 3) -> RoutineExercise {
        RoutineExercise(exerciseId: id, sets: (0..<sets).map { _ in RoutineSetPlan(targetWeightKg: 50, repsMin: 5, repsMax: 5) })
    }
    private lazy var routine = TrainingRoutine(title: "A", exercises: [line("bench"), line("row"), line("curl")], createdAt: 1, updatedAt: 1)

    private func workout(_ entries: [(String, Int, Bool)]) -> NativeWorkout {
        NativeWorkout(id: UUID(), title: "A", startedAt: 0, endedAt: 1, plannedDay: "2026-12-22", routineIds: [routine.id],
                      exercises: entries.map { id, sets, planned in
            NativeWorkoutExercise(exerciseId: id, routineId: planned ? routine.id : nil, sets: (0..<sets).map {
                NativeWorkoutSet(index: $0, weightKg: 30, reps: 8, isCompleted: true)
            })
        }, tracker: nil)
    }
    private func update(_ w: NativeWorkout, eased: Bool = false) -> RoutineStructureUpdate {
        RoutineStructureUpdate.make(workout: w, routines: [routine], setsAreEased: eased)
    }

    func testTheSameSessionOffersNothing() {
        XCTAssertTrue(update(workout([("bench", 3, true), ("row", 3, true), ("curl", 3, true)])).isEmpty)
    }

    func testASwapKeepsPlaceAndSetsAndTakesTheNewWeight() {
        let w = workout([("bench", 3, true), ("pulldown", 3, true), ("curl", 3, true)])
        let u = update(w)
        XCTAssertEqual(u.changes.map(\.kind), [.swapped])
        XCTAssertEqual(u.changes[0].newExerciseId, "pulldown")
        let after = u.apply([u.changes[0].id], workout: w, routines: [routine], now: 9)
        XCTAssertEqual(after[0].exercises.map(\.exerciseId), ["bench", "pulldown", "curl"])
        XCTAssertEqual(after[0].exercises[1].sets.map(\.targetWeightKg), [30, 30, 30])
        XCTAssertEqual(after[0].exercises[1].sets.map(\.repsMin), [5, 5, 5])
        XCTAssertEqual(u.apply([], workout: w, routines: [routine], now: 9), [])
    }

    /// A swap made because the machine was taken is offered, but not ticked: tomorrow it may be free again.
    func testAStandInIsNotSuggestedForTheRoutine() throws {
        let other = try XCTUnwrap(TrainingStarterCatalog.exercises.last)
        for standIn in [false, true] {
            var draft = WorkoutDraft(title: "A", startedAt: 0, plannedDay: "2026-12-24", routineIds: [routine.id],
                                     exercises: [NativeWorkoutExercise(exerciseId: "bench", routineId: routine.id, sets: [NativeWorkoutSet(index: 0, reps: 8)])],
                                     tracker: nil)
            NativeWorkoutEngine.replaceExercise(draft.exercises[0].id, with: other, standIn: standIn, in: &draft)
            draft.exercises[0].sets[0].isCompleted = true
            let done = NativeWorkout(id: UUID(), title: "A", startedAt: 0, endedAt: 1, plannedDay: "2026-12-24",
                                     routineIds: [routine.id], exercises: draft.exercises, tracker: nil)
            let stored = try JSONDecoder().decode(NativeWorkout.self, from: JSONEncoder().encode(done))
            XCTAssertEqual(update(stored).changes.first { $0.kind == .swapped }?.isSuggested, !standIn)
        }
    }

    func testTwoSwapsAreToldApartByTheirPlace() {
        let u = update(workout([("press", 3, true), ("row", 3, true), ("hammer", 3, true)]))
        XCTAssertEqual(u.changes.map(\.exerciseId), ["bench", "curl"])
        XCTAssertEqual(u.changes.map(\.newExerciseId), ["press", "hammer"])
    }

    func testAddedRemovedSetsAndOrderAreSeparateChoices() {
        let w = workout([("row", 3, true), ("dips", 2, false), ("bench", 4, true)])
        let u = update(w)
        XCTAssertEqual(Set(u.changes.map(\.kind)), [.added, .removed, .sets, .order])
        XCTAssertEqual(u.changes.first { $0.kind == .removed }?.isSuggested, false)
        let sets = u.changes.first { $0.kind == .sets }!
        XCTAssertEqual([sets.setsBefore, sets.setsAfter], [3, 4])
        let only = u.apply([sets.id], workout: w, routines: [routine], now: 9)[0]
        XCTAssertEqual(only.exercises.map { $0.sets.count }, [4, 3, 3])
        let all = u.apply(Set(u.changes.map(\.id)), workout: w, routines: [routine], now: 9)[0]
        XCTAssertEqual(all.exercises.map(\.exerciseId), ["row", "dips", "bench"])
        XCTAssertEqual(all.exercises.map { $0.sets.count }, [3, 2, 4])
    }

    func testAnEasedSessionSaysNothingAboutSetCounts() {
        XCTAssertTrue(update(workout([("bench", 2, true), ("row", 2, true), ("curl", 2, true)]), eased: true).isEmpty)
    }

    func testFewerSetsTakeTheirDropsWithThem() {
        let drop = RoutineSetPlan(intensifier: .dropSet)
        XCTAssertEqual(RoutineStructureUpdate.withWorkSets(1, [RoutineSetPlan(), RoutineSetPlan(), drop]).count, 1)
    }

    // MARK: Taking back

    func testAChangeIsTakenBackOnlyWhileNothingElseTouchedIt() {
        var changed = routine; changed.title = "B"; changed.updatedAt = 5
        let made = TrainingRoutine(title: "New")
        let change = TrainingChange(at: 5, source: .coach, routinesBefore: [routine], routinesAfter: [changed, made])
        guard case .restore(let back, let delete, nil) = change.undo(routines: [changed, made], plan: nil, planIsDraft: false, now: 7)
        else { return XCTFail() }
        XCTAssertEqual(back.map(\.title), ["A"])
        XCTAssertEqual(back.map(\.updatedAt), [7])
        XCTAssertEqual(delete, [made.id])
        var edited = changed; edited.exercises.removeLast()
        XCTAssertEqual(change.undo(routines: [edited, made], plan: nil, planIsDraft: false, now: 7), .changedSince)
        XCTAssertEqual(change.undo(routines: [changed], plan: nil, planIsDraft: false, now: 7), .changedSince)
    }

    func testAPlanDraftOfTheCoachIsTakenBackUntilItWasStarted() {
        let revised = TrainingChange(at: 1, source: .coach, planId: "p", planBefore: "{1}", planAfter: "{2}")
        XCTAssertEqual(revised.undo(routines: [], plan: "{2}", planIsDraft: true, now: 2),
                       .restore(routines: [], delete: [], plan: .write(id: "p", json: "{1}")))
        XCTAssertEqual(revised.undo(routines: [], plan: "{2}", planIsDraft: false, now: 2), .changedSince)
        XCTAssertEqual(revised.undo(routines: [], plan: "{3}", planIsDraft: true, now: 2), .changedSince)
        let new = TrainingChange(at: 1, source: .coach, planId: "p", planAfter: "{2}")
        XCTAssertEqual(new.undo(routines: [], plan: "{2}", planIsDraft: true, now: 2),
                       .restore(routines: [], delete: [], plan: .delete(id: "p")))
    }
}
