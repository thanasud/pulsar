import XCTest
@testable import StrandTraining

/// "Go easy on my knee" (Q73).
final class BodyCareTests: XCTestCase {
    func testMarksEndOnTheirDayAndReplacePerPart() {
        var marks = BodyCare.setting([], .init(part: .knee, until: "2026-12-07"))
        marks = BodyCare.setting(marks, .init(part: .knee, until: nil))
        marks = BodyCare.setting(marks, .init(part: .shoulder, until: "2026-12-01"))
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(BodyCare.active(marks, today: "2026-12-01").map(\.part), [.knee, .shoulder])
        XCTAssertEqual(BodyCare.active(marks, today: "2026-12-02").map(\.part), [.knee], "an end day is the last spared")
        XCTAssertEqual(BodyCare.decode(BodyCare.encode(marks)), marks)
        XCTAssertTrue(BodyCare.decode("nonsense").isEmpty)
    }

    func testAPartSparesTheExercisesThatWorkItAndHoldsTheStepPlans() {
        let knee = [BodyCare.Mark(part: .knee, until: nil)]
        XCTAssertTrue(BodyCare.spares(primaryMuscle: "quadriceps", secondary: ["glutes"], active: knee))
        XCTAssertFalse(BodyCare.spares(primaryMuscle: "chest", secondary: ["triceps"], active: knee))
        XCTAssertTrue(BodyCare.holdsSteps(knee))
        XCTAssertFalse(BodyCare.holdsSteps([.init(part: .shoulder, until: nil)]))
    }

    func testTwoPainfulSessionsInTwoWeeksSuggestACheck() {
        XCTAssertTrue(BodyCare.suggestCheck(painfulDays: ["2026-11-20", "2026-12-01"], today: "2026-12-02"))
        XCTAssertFalse(BodyCare.suggestCheck(painfulDays: ["2026-11-10", "2026-12-01"], today: "2026-12-02"))
        XCTAssertFalse(BodyCare.suggestCheck(painfulDays: ["2026-12-01"], today: "2026-12-02"))
    }
}

/// Swapping an exercise in a session (Q29), the one rule both platforms use.
final class ReplaceExerciseTests: XCTestCase {
    private let squat = TrainingExercise(id: "squat", title: "Squat", mode: .weightReps, equipmentIds: ["barbell"])
    private let press = TrainingExercise(id: "legpress", title: "Leg press", mode: .weightReps, equipmentIds: ["machine"])

    private func draft(completed: Bool) -> WorkoutDraft {
        var d = WorkoutDraft(title: "Legs", startedAt: 1, plannedDay: "1970-01-01", exercises: [])
        NativeWorkoutEngine.addExercise(squat.id, to: &d, sets: [NativeWorkoutSet(index: 0, weightKg: 60, reps: 5,
                                                                               isCompleted: completed)],
                                        definition: squat)
        return d
    }

    func testNothingLoggedSwapsInPlace() {
        var d = draft(completed: false)
        NativeWorkoutEngine.replaceExercise(d.exercises[0].id, with: press, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["legpress"])
    }

    /// 60 kg on a squat say nothing about a leg press: its own last weight, or an empty field.
    func testTheReplacementNeverKeepsTheOldWeight() {
        var d = draft(completed: false)
        d.exercises[0].sets.insert(NativeWorkoutSet(index: 0, phase: .warmup, weightKg: 30, reps: 5), at: 0)
        d.exercises[0].progressionReason = .successfulSession
        var known = d
        NativeWorkoutEngine.replaceExercise(d.exercises[0].id, with: press, in: &d)
        XCTAssertEqual(d.exercises[0].sets.map(\.weightKg), [nil, nil])
        XCTAssertNil(d.exercises[0].progressionReason)
        NativeWorkoutEngine.replaceExercise(known.exercises[0].id, with: press, lastWeightKg: 125, in: &known)
        XCTAssertEqual(known.exercises[0].sets.map(\.weightKg), [62.5, 125])
        var logged = draft(completed: true)
        NativeWorkoutEngine.replaceExercise(logged.exercises[0].id, with: press, in: &logged)
        XCTAssertEqual(logged.exercises[0].sets.first?.weightKg, 60)
        XCTAssertEqual(logged.exercises[1].sets.map(\.weightKg), [nil])
    }

    /// The guided page shows one set: after a swap it goes on with the replacement, for as many sets as were left.
    func testTheGuidedPageMovesOnToTheReplacement() throws {
        var d = draft(completed: true)
        d.exercises[0].sets += [NativeWorkoutSet(index: 1, weightKg: 60, reps: 10), NativeWorkoutSet(index: 2, weightKg: 60, reps: 10)]
        d.cursor = .init(exerciseId: d.exercises[0].id, setId: d.exercises[0].sets[1].id)
        var full = d
        NativeWorkoutEngine.replaceExercise(d.exercises[0].id, with: press, lastWeightKg: 90, movesOn: true, in: &d)
        XCTAssertEqual(d.exercises.map { $0.sets.count }, [1, 2])
        XCTAssertEqual(d.exercises[1].sets.map(\.reps), [10, 10])
        XCTAssertEqual(d.exercises[1].sets.map(\.weightKg), [90, 90])
        let step = try XCTUnwrap(GuidedLogStep(d))
        XCTAssertEqual([step.exerciseIndex, step.setIndex, step.number, step.of], [1, 0, 1, 2])
        NativeWorkoutEngine.replaceExercise(full.exercises[0].id, with: press, in: &full)
        XCTAssertEqual(full.exercises.map { $0.sets.count }, [3, 1], "elsewhere the entry keeps its open sets")
    }

    func testWarmUpsOfAReplacementMoveInTheWearersSteps() {
        let pound = 0.45359237
        var d = draft(completed: false)
        d.exercises[0].sets.insert(NativeWorkoutSet(index: 0, phase: .warmup, weightKg: 30, reps: 5), at: 0)
        NativeWorkoutEngine.replaceExercise(d.exercises[0].id, with: press, lastWeightKg: 185 * pound, incrementKg: 5 * pound, in: &d)
        XCTAssertEqual((d.exercises[0].sets[0].weightKg ?? 0) / pound, 90, accuracy: 0.001)
    }

    func testATakenMachineIsDoneAtTheEndAndASupersetMovesWhole() throws {
        var d = draft(completed: false)
        for e in ["a", "b", "c"] {
            NativeWorkoutEngine.addExercise(e, to: &d, sets: [NativeWorkoutSet(index: 0, weightKg: 10, reps: 8)])
        }
        NativeWorkoutEngine.postponeExercise(d.exercises[0].id, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["a", "b", "c", "squat"])
        XCTAssertEqual(d.cursor?.exerciseId, d.exercises[0].id)
        XCTAssertFalse(NativeWorkoutEngine.canPostpone(d.exercises[3].id, in: d))
        try NativeWorkoutEngine.formSuperset([d.exercises[0].id, d.exercises[1].id], in: &d)
        NativeWorkoutEngine.postponeExercise(d.exercises[1].id, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["c", "squat", "a", "b"])
        XCTAssertEqual(d.cursor?.exerciseId, d.exercises[0].id)
    }

    func testALoggedEntryStaysAndTheReplacementFollows() {
        var d = draft(completed: true)
        NativeWorkoutEngine.replaceExercise(d.exercises[0].id, with: press, in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["squat", "legpress"])
    }
}
