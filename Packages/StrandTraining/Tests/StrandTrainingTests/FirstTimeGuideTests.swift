import XCTest
@testable import StrandTraining

/// The line that helps with the weight of an exercise done for the first time (`FirstTimeGuide`).
final class FirstTimeGuideTests: XCTestCase {
    private func set(_ i: Int, kg: Double? = nil, reps: Int = 8, done: Bool = false, effort: TrainingEffortRating? = nil,
                     phase: TrainingSetPhase = .work) -> NativeWorkoutSet {
        NativeWorkoutSet(index: i, phase: phase, weightKg: kg, reps: reps, effort: effort, isCompleted: done)
    }

    private func hint(_ sets: [NativeWorkoutSet], mode: TrainingMeasurementMode = .weightReps, gear: [String] = ["dumbbell"],
                      before: Bool = false) -> FirstTimeGuide.Hint? {
        FirstTimeGuide.hint(sets: sets, mode: mode, equipmentIds: gear, doneBefore: before)
    }

    func testBeforeTheFirstSetABarbellStartsEmpty() {
        XCTAssertEqual(hint([set(0), set(1)], gear: ["barbell", "bench"]), .startWithBar)
        XCTAssertEqual(hint([set(0), set(1)]), .pickWeight)
    }

    func testNothingIsSaidForAKnownExerciseOrOneWithoutWeight() {
        XCTAssertNil(hint([set(0)], before: true))
        XCTAssertNil(hint([set(0)], mode: .bodyweightReps, gear: []))
        XCTAssertNil(hint([set(0, kg: 20, done: true)]), "every set is done")
        XCTAssertNil(hint([]))
    }

    /// Moves with the input: the same set reads differently as the effort rises.
    func testTheRatedEffortDecides() {
        func after(_ rir: Double) -> FirstTimeGuide.Hint? {
            hint([set(0, kg: 20, done: true, effort: .init(scale: .rir, value: rir)), set(1, kg: 20)])
        }
        XCTAssertEqual(after(5), .goUp)
        XCTAssertEqual(after(4), .goUp)
        XCTAssertNil(after(2))
        XCTAssertNil(after(1))
        XCTAssertEqual(after(0), .goDown)
        XCTAssertEqual(hint([set(0, kg: 20, done: true, effort: .init(scale: .rpe, value: 6)), set(1, kg: 20)]), .goUp)
    }

    func testWithoutARatingTheRepetitionsDecideOrTheQuestionIsAsked() {
        XCTAssertEqual(hint([set(0, kg: 20, reps: 12, done: true), set(1, kg: 20)]), .goUp)
        XCTAssertEqual(hint([set(0, kg: 20, reps: 5, done: true), set(1, kg: 20)]), .goDown)
        XCTAssertEqual(hint([set(0, kg: 20, done: true), set(1, kg: 20)]), .askYourself)
    }

    func testAChangedWeightEndsTheAdvice() {
        XCTAssertNil(hint([set(0, kg: 20, reps: 12, done: true), set(1, kg: 24)]))
    }

    func testAWarmupSaysNothingAboutTheWorkingWeight() {
        XCTAssertEqual(hint([set(0, kg: 10, done: true, phase: .warmup), set(1)]), .pickWeight)
    }
}
