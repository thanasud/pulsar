import XCTest
@testable import StrandTraining

final class WorkoutDetailTests: XCTestCase {
    func testWithoutAChoiceEverythingStaysAsItWas() {
        XCTAssertEqual(WorkoutDetail.resolve(nil), .full)
        XCTAssertEqual(WorkoutDetail.resolve("nonsense"), .full)
        XCTAssertEqual(WorkoutDetail.resolve("guided"), .guided)
    }

    func testALevelIsOfferedOnceAndOnlyWhereItFits() {
        func offer(_ stored: String?, _ offered: String?, _ count: Int, since: Int? = nil) -> WorkoutDetail? {
            WorkoutDetail.offer(stored: stored, offered: offered, starts: Array(1..<(count + 1)), guidedSince: since)
        }
        XCTAssertEqual(offer(nil, nil, 0), .guided)
        XCTAssertNil(offer(nil, "guided", 0), "asked before")
        XCTAssertNil(offer(nil, nil, 40), "a settled lifter is not asked")
        XCTAssertNil(offer("full", nil, 0), "chosen")
        XCTAssertNil(offer("guided", "guided", 3, since: 1))
        XCTAssertEqual(offer("guided", "guided", 8, since: 1), .normal)
        XCTAssertNil(offer("guided", "guided", 50, since: 44), "seven guided ones, whatever came before")
        XCTAssertNil(offer("guided", "guided", 50), "the first guided one")
        XCTAssertNil(offer("guided", WorkoutDetail.adding(.normal, to: "guided"), 9, since: 1))
        XCTAssertNil(offer("normal", nil, 90))
    }

    func testGuidedWorkoutsAreCountedFromTheFirstOne() {
        XCTAssertEqual(WorkoutDetail.guidedSince(stored: "guided", kept: nil, start: 50), 50)
        XCTAssertEqual(WorkoutDetail.guidedSince(stored: "guided", kept: 0, start: 50), 50)
        XCTAssertEqual(WorkoutDetail.guidedSince(stored: "guided", kept: 20, start: 50), 20)
        XCTAssertNil(WorkoutDetail.guidedSince(stored: "normal", kept: 20, start: 50), "left: counted anew next time")
        XCTAssertNil(WorkoutDetail.guidedSince(stored: nil, kept: nil, start: 50))
    }

    private func draft(_ done: [[Bool]], warmup: Bool = false) -> WorkoutDraft {
        var d = WorkoutDraft(title: "A", startedAt: 1, plannedDay: "2026-12-24")
        d.exercises = done.enumerated().map { i, sets in
            var e = NativeWorkoutExercise(exerciseId: "e\(i)", sets: sets.enumerated().map { k, isDone in
                var s = NativeWorkoutSet(index: k, phase: warmup && i == 0 && k == 0 ? .warmup : .work, reps: 8)
                s.isCompleted = isDone
                return s
            })
            e.restSeconds = 60
            return e
        }
        return d
    }

    func testTheStepIsTheNextOpenSetAndNamesWhatFollows() throws {
        let first = try XCTUnwrap(GuidedLogStep(draft([[true, false, false], [false]])))
        XCTAssertEqual([first.exerciseIndex, first.setIndex, first.number, first.of], [0, 1, 2, 3])
        XCTAssertEqual([first.done, first.total, first.next], [1, 4, 1])
        let last = try XCTUnwrap(GuidedLogStep(draft([[true], [true, false]])))
        XCTAssertEqual([last.exerciseIndex, last.setIndex, last.next], [1, 1, nil])
        XCTAssertNil(GuidedLogStep(draft([[true], [true]])), "nothing left")
        XCTAssertTrue(GuidedLogStep.leads(draft([[true], [true]])))
        XCTAssertFalse(GuidedLogStep.leads(draft([])), "an empty workout is not a finished one")
    }

    func testAWarmUpHasNoNumberAndIsNotCounted() throws {
        let step = try XCTUnwrap(GuidedLogStep(draft([[false, false, false]], warmup: true)))
        XCTAssertNil(step.number)
        XCTAssertEqual(step.of, 2)
    }
}
