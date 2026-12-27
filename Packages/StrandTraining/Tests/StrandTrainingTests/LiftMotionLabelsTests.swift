import XCTest
@testable import StrandTraining

final class LiftMotionLabelsTests: XCTestCase {
    private func labels() -> LiftMotionLabels {
        LiftMotionLabels(sessionId: "lift-1", startedAtTs: 1_000)
    }

    private func draft(_ sets: [NativeWorkoutSet]) -> WorkoutDraft {
        WorkoutDraft(title: "Session", startedAt: 1_000, plannedDay: "2026-12-27",
                     exercises: [NativeWorkoutExercise(exerciseId: "bench", sets: sets)])
    }

    private func set(id: UUID, reps: Int? = 8, left: Int? = nil, right: Int? = nil,
                     weight: Double? = 60, duration: Int? = nil, phase: TrainingSetPhase = .work,
                     completed: Bool = true) -> NativeWorkoutSet {
        NativeWorkoutSet(id: id, index: 0, phase: phase, weightKg: weight, reps: reps,
                         leftReps: left, rightReps: right, durationS: duration, isCompleted: completed)
    }

    func testNewlyCompletedSetGetsNow() {
        let done = UUID(), open = UUID()
        var stored = labels()
        XCTAssertTrue(stored.update(from: draft([
            set(id: done, reps: 8, weight: 60, phase: .warmup),
            set(id: open, completed: false)
        ]), titles: ["bench": "Bench Press"], now: 500))
        XCTAssertEqual(stored.sets.count, 1)
        XCTAssertEqual(stored.sets[0].setId, done)
        XCTAssertEqual(stored.sets[0].exerciseId, "bench")
        XCTAssertEqual(stored.sets[0].exerciseTitle, "Bench Press")
        XCTAssertEqual(stored.sets[0].phase, .warmup)
        XCTAssertEqual(stored.sets[0].completedAtTs, 500)
        XCTAssertEqual(stored.sets[0].reps, 8)
        XCTAssertEqual(stored.sets[0].weightKg, 60)
    }

    func testStillCompletedSetKeepsItsTimeAndTakesLatestNumbers() {
        let id = UUID()
        var stored = labels()
        XCTAssertTrue(stored.update(from: draft([set(id: id, reps: 8, weight: 60)]),
                                    titles: ["bench": "Bench"], now: 500))
        XCTAssertTrue(stored.update(from: draft([set(id: id, reps: 9, weight: 62.5)]),
                                    titles: ["bench": "Bench"], now: 800))
        XCTAssertEqual(stored.sets.count, 1)
        XCTAssertEqual(stored.sets[0].completedAtTs, 500)
        XCTAssertEqual(stored.sets[0].reps, 9)
        XCTAssertEqual(stored.sets[0].weightKg, 62.5)
        XCTAssertFalse(stored.update(from: draft([set(id: id, reps: 9, weight: 62.5)]),
                                     titles: ["bench": "Bench"], now: 900))
        XCTAssertEqual(stored.sets[0].completedAtTs, 500)
    }

    func testUntickedSetLosesItsLabel() {
        let stay = UUID(), leave = UUID()
        var stored = labels()
        XCTAssertTrue(stored.update(from: draft([set(id: stay, reps: 5), set(id: leave, reps: 5)]),
                                    titles: ["bench": "Bench"], now: 100))
        XCTAssertTrue(stored.update(from: draft([
            set(id: stay, reps: 5),
            set(id: leave, reps: 5, completed: false)
        ]), titles: ["bench": "Bench"], now: 300))
        XCTAssertEqual(stored.sets.map(\.setId), [stay])
        XCTAssertEqual(stored.sets[0].completedAtTs, 100)
    }

    func testRemovedSetLosesItsLabel() {
        let stay = UUID(), gone = UUID()
        var stored = labels()
        XCTAssertTrue(stored.update(from: draft([set(id: stay, reps: 5), set(id: gone, reps: 5)]),
                                    titles: ["bench": "Bench"], now: 100))
        XCTAssertTrue(stored.update(from: draft([set(id: stay, reps: 5)]),
                                    titles: ["bench": "Bench"], now: 300))
        XCTAssertEqual(stored.sets.map(\.setId), [stay])
        XCTAssertEqual(stored.sets[0].completedAtTs, 100)
    }

    func testTypingNumbersAfterTheTickChangesNumbersButNotTheTime() {
        let id = UUID()
        var stored = labels()
        XCTAssertTrue(stored.update(from: draft([set(id: id, reps: 5, weight: 40)]),
                                    titles: ["bench": "Bench"], now: 100))
        XCTAssertTrue(stored.update(
            from: draft([set(id: id, reps: 6, left: 3, right: 3, weight: 42.5, duration: 30)]),
            titles: ["bench": "Bench"], now: 250))
        let label = stored.sets[0]
        XCTAssertEqual(label.completedAtTs, 100)
        XCTAssertEqual(label.reps, 6)
        XCTAssertEqual(label.leftReps, 3)
        XCTAssertEqual(label.rightReps, 3)
        XCTAssertEqual(label.weightKg, 42.5)
        XCTAssertEqual(label.durationS, 30)
    }
}
