import XCTest
@testable import StrandTraining

final class SavedSetEditTests: XCTestCase {
    private func workout(_ sets: [[NativeWorkoutSet]]) -> NativeWorkout {
        NativeWorkout(id: UUID(), title: "Test", startedAt: 1_000, endedAt: 2_000, plannedDay: "2026-01-01",
                      routineIds: [], exercises: sets.map { NativeWorkoutExercise(exerciseId: "x", sets: $0) },
                      tracker: nil)
    }

    func testRIRStaysRIRAndQuarterKilosStay() {
        let set = NativeWorkoutSet(index: 0, weightKg: 12.25, reps: 8,
                                   effort: .init(scale: .rir, value: 2), isCompleted: true)
        var edited = set
        edited.reps = 9
        let saved = SavedSetEdit.updatingSet(in: workout([[set]]), exerciseIndex: 0, setIndex: 0, to: edited)
            .exercises[0].sets[0]
        XCTAssertEqual(saved.effort, .init(scale: .rir, value: 2))
        XCTAssertEqual(saved.weightKg, 12.25)
        XCTAssertEqual(saved.reps, 9)
    }

    func testAUnilateralSetKeepsSidesAndNoPlainReps() {
        let set = NativeWorkoutSet(index: 0, weightKg: 10, leftReps: 8, rightReps: 7, isCompleted: true)
        XCTAssertEqual(SavedSetEdit.inputs(for: set, mode: .weightReps, semantics: nil, unilateral: false),
                       [.weight, .left, .right])
        var edited = set
        edited.leftReps = 9
        edited.reps = 9
        let saved = SavedSetEdit.updatingSet(in: workout([[set]]), exerciseIndex: 0, setIndex: 0, to: edited)
            .exercises[0].sets[0]
        XCTAssertNil(saved.reps)
        XCTAssertEqual([saved.leftReps, saved.rightReps], [9, 7])
    }

    func testTimedAndDistanceSetsGetTheirOwnFields() {
        let timed = NativeWorkoutSet(index: 0, durationS: 60)
        XCTAssertEqual(SavedSetEdit.inputs(for: timed, mode: .duration, semantics: nil, unilateral: false), [.seconds])
        let walk = NativeWorkoutSet(index: 0, durationS: 60, distanceM: 1_000)
        XCTAssertEqual(SavedSetEdit.inputs(for: walk, mode: nil, semantics: nil, unilateral: false),
                       [.distance, .seconds])
    }

    func testEffortCyclesThroughTheHalfAndOff() {
        let seven = SavedSetEdit.effort(tapping: 7, current: nil, scale: .rpe)
        let half = SavedSetEdit.effort(tapping: 7, current: seven, scale: .rpe)
        XCTAssertEqual(half?.value, 7.5)
        XCTAssertNil(SavedSetEdit.effort(tapping: 7, current: half, scale: .rpe))
        let ten = SavedSetEdit.effort(tapping: 10, current: nil, scale: .rpe)
        XCTAssertNil(SavedSetEdit.effort(tapping: 10, current: ten, scale: .rpe))
    }

    func testDeletingASetRenumbersAndTheLastOfAnExerciseRemovesIt() {
        let base = workout([[NativeWorkoutSet(index: 0), NativeWorkoutSet(index: 1)], [NativeWorkoutSet(index: 0)]])
        let one = SavedSetEdit.deletingSet(from: base, exerciseIndex: 0, setIndex: 0)
        XCTAssertEqual(one?.exercises[0].sets.map(\.index), [0])
        let gone = SavedSetEdit.deletingSet(from: base, exerciseIndex: 1, setIndex: 0)
        XCTAssertEqual(gone?.exercises.count, 1)
        XCTAssertEqual(base.exercises.count, 2, "the stored value is untouched")
    }

    func testTheLastSetOfAWorkoutCannotBeDeleted() {
        XCTAssertNil(SavedSetEdit.deletingSet(from: workout([[NativeWorkoutSet(index: 0)]]),
                                              exerciseIndex: 0, setIndex: 0))
    }
}
