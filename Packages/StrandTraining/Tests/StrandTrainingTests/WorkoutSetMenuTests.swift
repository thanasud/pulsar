import XCTest
@testable import StrandTraining

/// The set and exercise menu rules both loggers share: a set's kind, a copy of a set, a warm-up ramp and an
/// exercise moved up or down. They used to live in the iPhone's session model; Android reaches them through the core.
final class WorkoutSetMenuTests: XCTestCase {
    private func draft(_ exercises: [NativeWorkoutExercise]) -> WorkoutDraft {
        WorkoutDraft(title: "Push", startedAt: 1, plannedDay: "1970-01-01", exercises: exercises)
    }

    private func bench(weight: Double? = 80, sets: Int = 3) -> NativeWorkoutExercise {
        NativeWorkoutExercise(exerciseId: "bench",
                              sets: (0..<sets).map { NativeWorkoutSet(index: $0, weightKg: weight, reps: 8) })
    }

    func testASetChangesItsPhaseAndIntensifier() throws {
        let exercise = bench()
        var d = draft([exercise])
        let set = exercise.sets[1]
        try NativeWorkoutEngine.setKind(set.id, ofExercise: exercise.id, phase: .work, intensifier: .amrap, in: &d)
        XCTAssertEqual(d.exercises[0].sets[1].intensifier, .amrap)
        try NativeWorkoutEngine.setKind(set.id, ofExercise: exercise.id, phase: .warmup, intensifier: .none, in: &d)
        XCTAssertEqual(d.exercises[0].sets[1].phase, .warmup)
        XCTAssertEqual(d.exercises[0].sets[1].intensifier, TrainingSetIntensifier.none)
    }

    func testAnUnknownSetOrExerciseIsRefused() {
        let exercise = bench()
        var d = draft([exercise])
        XCTAssertThrowsError(try NativeWorkoutEngine.setKind(UUID(), ofExercise: exercise.id, phase: .work,
                                                             intensifier: .none, in: &d))
        XCTAssertThrowsError(try NativeWorkoutEngine.duplicateSet(exercise.sets[0].id, ofExercise: UUID(), in: &d))
    }

    func testADuplicateSitsRightAfterItsSetWithItsNumbersButNotItsCompletion() throws {
        var exercise = bench()
        exercise.sets[0].isCompleted = true
        var d = draft([exercise])
        try NativeWorkoutEngine.duplicateSet(exercise.sets[0].id, ofExercise: exercise.id, in: &d)
        let sets = d.exercises[0].sets
        XCTAssertEqual(sets.count, 4)
        XCTAssertEqual(sets[1].weightKg, 80)
        XCTAssertEqual(sets[1].reps, 8)
        XCTAssertFalse(sets[1].isCompleted)
        XCTAssertEqual(sets.map(\.index), [0, 1, 2, 3])
    }

    func testADuplicatedSegmentBecomesAPlainSet() throws {
        let exercise = bench()
        var d = draft([exercise])
        try NativeWorkoutEngine.appendSegment(to: exercise.sets[0].id, intensifier: .dropSet, in: &d)
        let segment = d.exercises[0].sets[1]
        try NativeWorkoutEngine.duplicateSet(segment.id, ofExercise: exercise.id, in: &d)
        XCTAssertEqual(d.exercises[0].sets[2].intensifier, TrainingSetIntensifier.none)
        XCTAssertNil(d.exercises[0].sets[2].parentSetId)
    }

    func testAWarmupRampGoesInFrontOfTheFirstWorkingSetBelowItsLoad() throws {
        let exercise = bench(weight: 100)
        var d = draft([exercise])
        let added = try NativeWorkoutEngine.addWarmup(to: exercise.id, mode: .weightReps, in: &d)
        XCTAssertEqual(added, 3)
        let sets = d.exercises[0].sets
        XCTAssertEqual(sets.prefix(3).map(\.phase), [.warmup, .warmup, .warmup])
        XCTAssertTrue(sets.prefix(3).allSatisfy { ($0.weightKg ?? 0) < 100 })
        XCTAssertEqual(sets.dropFirst(3).map(\.phase), [.work, .work, .work])
        XCTAssertEqual(sets.map(\.index), Array(0..<6))
    }

    func testNoWarmupWithoutALoadToRampFrom() throws {
        let exercise = bench(weight: nil)
        var d = draft([exercise])
        XCTAssertEqual(try NativeWorkoutEngine.addWarmup(to: exercise.id, mode: .weightReps, in: &d), 0)
        XCTAssertEqual(d.exercises[0].sets.count, 3)
    }

    func testAnExerciseMovesByOnePlaceAndNeverOffTheList() throws {
        let a = bench(), b = NativeWorkoutExercise(exerciseId: "row", sets: bench().sets)
        var d = draft([a, b])
        try NativeWorkoutEngine.moveExercise(a.id, by: 1, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["row", "bench"])
        XCTAssertThrowsError(try NativeWorkoutEngine.moveExercise(a.id, by: 1, in: &d))
        try NativeWorkoutEngine.moveExercise(a.id, by: -1, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["bench", "row"])
        XCTAssertThrowsError(try NativeWorkoutEngine.moveExercise(a.id, by: -1, in: &d))
    }
}
