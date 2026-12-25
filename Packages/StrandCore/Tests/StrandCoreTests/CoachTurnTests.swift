import XCTest
@testable import StrandCore

final class CoachTurnTests: XCTestCase {

    // MARK: - Queue draining

    func testQueueDrainedAfterUnaskedTurnCompleted() {
        XCTAssertEqual(CoachTurn.next(queue: ["q1", "q2"], asked: false, failed: false), "q1")
    }

    func testQueueDrainedAfterUnaskedTurnFailed() {
        XCTAssertEqual(CoachTurn.next(queue: ["q1"], asked: false, failed: true), "q1")
    }

    func testQueueDrainedAfterAskedTurnCompleted() {
        XCTAssertEqual(CoachTurn.next(queue: ["q1"], asked: true, failed: false), "q1")
    }

    func testQueueHeldAfterAskedTurnFailed() {
        XCTAssertNil(CoachTurn.next(queue: ["q1"], asked: true, failed: true))
    }

    func testEmptyQueueReturnsNil() {
        XCTAssertNil(CoachTurn.next(queue: [String](), asked: false, failed: false))
        XCTAssertNil(CoachTurn.next(queue: [String](), asked: true, failed: false))
    }

    func testShouldDrainByOutcome() {
        XCTAssertTrue(CoachTurn.shouldDrain(asked: true, outcome: .completed))
        XCTAssertTrue(CoachTurn.shouldDrain(asked: false, outcome: .completed))
        XCTAssertFalse(CoachTurn.shouldDrain(asked: true, outcome: .stopped))
        XCTAssertFalse(CoachTurn.shouldDrain(asked: false, outcome: .stopped))
        XCTAssertFalse(CoachTurn.shouldDrain(asked: true, outcome: .cutOff))
        XCTAssertFalse(CoachTurn.shouldDrain(asked: false, outcome: .cutOff))
        XCTAssertFalse(CoachTurn.shouldDrain(asked: true, outcome: .failed))
        XCTAssertTrue(CoachTurn.shouldDrain(asked: false, outcome: .failed))
    }

    // MARK: - Phase labels

    func testPhaseLabelsForAskedTurn() {
        XCTAssertEqual(CoachTurn.label(phase: .idle, asked: true, elapsed: 0), "")
        XCTAssertEqual(CoachTurn.label(phase: .readingData, asked: true, elapsed: 0), "Reading your data…")
        XCTAssertEqual(CoachTurn.label(phase: .thinking, asked: true, elapsed: 2), "Thinking…")
        XCTAssertEqual(CoachTurn.label(phase: .using(toolKey: "sleep"), asked: true, elapsed: 3), "Looking at: %@")
        XCTAssertEqual(CoachTurn.label(phase: .writing, asked: true, elapsed: 4), "Writing…")
        XCTAssertEqual(CoachTurn.label(phase: .listening, asked: true, elapsed: 5), "Listening…")
    }

    func testPhaseLabelsForUnaskedTurn() {
        XCTAssertEqual(CoachTurn.label(phase: .readingData, asked: false, elapsed: 0), "Writing your note…")
        XCTAssertEqual(CoachTurn.label(phase: .thinking, asked: false, elapsed: 1), "Writing your note…")
        XCTAssertEqual(CoachTurn.label(phase: .writing, asked: false, elapsed: 2), "Writing your note…")
        XCTAssertEqual(CoachTurn.label(phase: .using(toolKey: "sleep"), asked: false, elapsed: 2), "Looking at: %@")
    }

    func testSlowThresholdSwitchesAtTenSeconds() {
        XCTAssertEqual(CoachTurn.label(phase: .thinking, asked: true, elapsed: 9.9), "Thinking…")
        XCTAssertEqual(CoachTurn.label(phase: .thinking, asked: true, elapsed: 10.0), "Still working, this one takes longer…")
        XCTAssertEqual(CoachTurn.label(phase: .readingData, asked: false, elapsed: 10.0), "Still working, this one takes longer…")
        XCTAssertEqual(CoachTurn.label(phase: .using(toolKey: "workouts"), asked: true, elapsed: 12.0), "Still working, this one takes longer…")
        XCTAssertEqual(CoachTurn.label(phase: .writing, asked: true, elapsed: 15.0), "Still working, this one takes longer…")
        XCTAssertEqual(CoachTurn.label(phase: .listening, asked: true, elapsed: 15.0), "Listening…")
        XCTAssertEqual(CoachTurn.label(phase: .idle, asked: true, elapsed: 30.0), "")
    }

    func testTurnStateStoresFields() {
        let id = UUID()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var state = CoachTurnState(id: id, asked: true, phase: .readingData, since: now)
        XCTAssertEqual(state.id, id)
        XCTAssertTrue(state.asked)
        XCTAssertEqual(state.phase, .readingData)
        state.phase = .thinking
        XCTAssertEqual(state.phase, .thinking)
        state.phase = .using(toolKey: "sleep")
        XCTAssertEqual(state.phase, .using(toolKey: "sleep"))
        state.phase = .writing
        XCTAssertEqual(state.phase, .writing)
    }
}
