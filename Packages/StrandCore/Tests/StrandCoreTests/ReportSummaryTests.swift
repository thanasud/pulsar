import XCTest
@testable import StrandCore

/// When the morning and the workout summary go out: once, never late, never beside the coach.
final class ReportSummaryTests: XCTestCase {
    private func morning(night: String? = "2026-12-23", last: String? = "2026-12-22", minute: Int = 7 * 60,
                         awake: Int = 3600, unsettled: Bool = false, quiet: Bool = false, taken: Bool = false) -> ReportSummary.Verdict {
        ReportSummary.morning(nightDay: night, today: "2026-12-23", lastDay: last, minuteOfDay: minute, secondsAwake: awake,
                              unsettled: unsettled, quiet: quiet, taken: taken)
    }

    func testTheMorningSummaryGoesOutOncePerNight() {
        XCTAssertEqual(morning(), .send)
        XCTAssertEqual(morning(last: nil), .send)
        XCTAssertEqual(morning(last: "2026-12-23"), .wait)
    }

    func testAnOldNightIsNeverAnnounced() {
        XCTAssertEqual(morning(night: "2026-12-22", last: "2026-12-20"), .wait)
        XCTAssertEqual(morning(night: nil), .wait)
    }

    func testItKeepsToTheMorningAndTheQuietHours() {
        XCTAssertEqual(morning(minute: 40), .wait)
        XCTAssertEqual(morning(minute: 5 * 60 - 1), .wait)
        XCTAssertEqual(morning(minute: 5 * 60), .send)
        XCTAssertEqual(morning(minute: 12 * 60), .wait)
        XCTAssertEqual(morning(quiet: true), .wait)
    }

    func testHalfANightIsNotAnnounced() {
        XCTAssertEqual(morning(awake: 5 * 60), .wait)
        XCTAssertEqual(morning(awake: 20 * 60), .send)
        XCTAssertEqual(morning(unsettled: true), .wait)
    }

    /// The night is settled, so a coach switched off at ten does not bring a second word about it.
    func testAnotherMorningVoiceSettlesTheNight() {
        XCTAssertEqual(morning(taken: true), .done)
        XCTAssertEqual(morning(quiet: true, taken: true), .done)
    }

    private struct W: Equatable { var start: Int; var end: Int }
    private func due(_ w: [W], covered: Int = 0, now: Int) -> W? {
        ReportSummary.workoutDue(w, coveredUntil: covered, now: now, start: \.start, end: \.end)
    }

    func testAWorkoutIsDueOnceAndOnlyWhileItIsFresh() {
        let run = W(start: 100_000, end: 103_600)
        XCTAssertEqual(due([run], now: 103_600), run)
        XCTAssertEqual(due([run], now: run.end + ReportSummary.workoutWindow), run)
        XCTAssertNil(due([run], now: run.end + ReportSummary.workoutWindow + 1))
        XCTAssertNil(due([run], covered: run.end, now: 103_700))
        // Still running, or a clock that ran ahead.
        XCTAssertNil(due([run], now: 103_000))
    }

    func testTheSameWorkoutFromASecondSourceIsNotAnnouncedAgain() {
        let run = W(start: 100_000, end: 103_600), copy = W(start: 100_030, end: 103_650)
        XCTAssertNil(due([run, copy], covered: run.end, now: 103_700))
        let next = W(start: 104_000, end: 105_000)
        XCTAssertEqual(due([run, copy, next], covered: run.end, now: 105_100), next)
    }

    func testOnlyTheNewestOfABacklogSpeaks() {
        let old = W(start: 90_000, end: 91_000), new = W(start: 100_000, end: 101_000)
        XCTAssertEqual(due([new, old], now: 101_010), new)
        XCTAssertNil(due([new, old], covered: new.end, now: 101_010))
    }

    func testTheCoachSpeaksInsteadOfTheWorkoutSummary() {
        XCTAssertEqual(ReportSummary.workout(quiet: false, coachSpeaks: false), .send)
        XCTAssertEqual(ReportSummary.workout(quiet: true, coachSpeaks: false), .wait)
        XCTAssertEqual(ReportSummary.workout(quiet: true, coachSpeaks: true), .done)
    }
}
