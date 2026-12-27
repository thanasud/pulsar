import XCTest
@testable import StrandAnalytics

/// The wrist alerts' rules (PR #124 by @Partixel, moved into the core): the repeat state machine with its hard stop,
/// and the policy that decides which post or cue may buzz.
final class WristAlertsTests: XCTestCase {

    // MARK: Repeat

    func testOnceAndCueUntilDismissedPlayOnce() {
        let once = WristAlertRepeat.plan(kind: .once, loops: 3, delaySeconds: 4, timeoutSeconds: 30, dismiss: true,
                                         source: .external)
        XCTAssertFalse(once.repeats)
        XCTAssertEqual(once.pulses, 3)
        XCTAssertFalse(once.dismissesOnTap)
        for source in [WristAlertSource.direct, .test] {
            XCTAssertFalse(WristAlertRepeat.plan(kind: .untilDismissed, loops: 3, delaySeconds: 4, timeoutSeconds: 30,
                                                 dismiss: false, source: source).repeats)
            XCTAssertTrue(WristAlertRepeat.plan(kind: .untilTapped, loops: 1, delaySeconds: 4, timeoutSeconds: 30,
                                                dismiss: false, source: source).repeats)
        }
        XCTAssertTrue(WristAlertRepeat.plan(kind: .untilDismissed, loops: 3, delaySeconds: 4, timeoutSeconds: 30,
                                            dismiss: false, source: .external).repeats)
    }

    func testPulsesAndTimingAreClampedAndTheHardStopHolds() {
        let p = WristAlertRepeat.plan(kind: .untilTapped, loops: 20, delaySeconds: 0, timeoutSeconds: 3600,
                                      dismiss: false, source: .own)
        XCTAssertEqual(p.pulses, WristAlertRepeat.maxPulses)
        XCTAssertEqual(p.intervalMs, 1000)
        XCTAssertEqual(p.timeoutMs, WristAlertRepeat.hardStopSeconds * 1000)
        XCTAssertEqual(WristAlertRepeat.plan(kind: .untilTapped, loops: 0, delaySeconds: 9, timeoutSeconds: 5,
                                             dismiss: false, source: .own).pulses, 1)
        // A delay longer than the timeout is cut to it, so at least the first repeat can come.
        XCTAssertEqual(WristAlertRepeat.plan(kind: .untilTapped, loops: 1, delaySeconds: 9, timeoutSeconds: 5,
                                             dismiss: false, source: .own).intervalMs, 5000)
    }

    func testStepsKeepTheRhythmAndEndAtTheDeadline() {
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 0, nowMs: 0, remainingMs: 30_000, intervalMs: 4000, valid: true),
                       .buzz(nextDueMs: 4000))
        // A late tick keeps the beat instead of echoing.
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 4000, nowMs: 5900, remainingMs: 30_000, intervalMs: 4000, valid: true),
                       .buzz(nextDueMs: 8000))
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 4000, nowMs: 6100, remainingMs: 30_000, intervalMs: 4000, valid: true),
                       .buzz(nextDueMs: 12_000))
        // The last tick lands on the deadline.
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 0, nowMs: 0, remainingMs: 1500, intervalMs: 4000, valid: true),
                       .buzz(nextDueMs: 1500))
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 0, nowMs: 0, remainingMs: 0, intervalMs: 4000, valid: true), .timedOut)
        XCTAssertEqual(WristAlertRepeat.step(dueMs: 0, nowMs: 0, remainingMs: 1, intervalMs: 4000, valid: false), .gone)
        XCTAssertEqual(WristAlertRepeat.nextPulseAt(dueMs: 1000, nowMs: 0, intervalMs: 500), 1500)
    }

    func testTapStopsOnlyUntilTappedAndDismissesOnlyWhenAsked() {
        func plan(_ kind: WristBuzzKind, _ dismiss: Bool) -> WristAlertRepeat.Plan {
            WristAlertRepeat.plan(kind: kind, loops: 1, delaySeconds: 4, timeoutSeconds: 30, dismiss: dismiss,
                                  source: .external)
        }
        XCTAssertEqual(WristAlertRepeat.tap(plan(.untilTapped, false)), .init(stop: true, dismiss: false))
        XCTAssertEqual(WristAlertRepeat.tap(plan(.untilTapped, true)), .init(stop: true, dismiss: true))
        XCTAssertEqual(WristAlertRepeat.tap(plan(.untilDismissed, true)), .init(stop: false, dismiss: true))
        XCTAssertFalse(WristAlertRepeat.tap(plan(.untilDismissed, false)).handled)
        XCTAssertFalse(WristAlertRepeat.tap(plan(.once, true)).handled)
    }

    func testOnlyPostsUpdatedInPlaceRememberASilencedAlert() {
        XCTAssertTrue(WristAlertRepeat.remembersSilence(source: .external, fresh: true))
        XCTAssertTrue(WristAlertRepeat.remembersSilence(source: .phone, fresh: true))
        XCTAssertTrue(WristAlertRepeat.remembersSilence(source: .own, fresh: false))
        XCTAssertFalse(WristAlertRepeat.remembersSilence(source: .own, fresh: true))
        XCTAssertFalse(WristAlertRepeat.remembersSilence(source: .direct, fresh: false))
        XCTAssertFalse(WristAlertRepeat.remembersSilence(source: .test, fresh: false))
    }

    // MARK: Policy

    private func facts(_ change: (inout WristAlertPolicy.Facts) -> Void = { _ in }) -> WristAlertPolicy.Facts {
        var f = WristAlertPolicy.Facts(master: true, channelEnabled: true, strapReady: true, worn: true)
        change(&f)
        return f
    }

    func testTheGatesInOrder() {
        XCTAssertEqual(WristAlertPolicy.decide(facts()), .buzz)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.strapReady = false }), .notReady)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.channelEnabled = false }), .channelOff)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.master = false }), .off)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.hidden = true }), .hidden)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.worn = false }), .notWorn)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.worn = false; $0.onlyWhenWorn = false }), .buzz)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.quiet = true }), .quiet)
    }

    func testQuietHoursSpareTheCuesTheWearerStartedAndTheSmartAlarm() {
        for cue in WristAlertPolicy.quietExemptCues {
            XCTAssertEqual(WristAlertPolicy.decide(facts { $0.quiet = true; $0.cue = cue }), .buzz, cue)
        }
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.quiet = true; $0.cue = "noop_goals" }), .quiet)
        // Wear still counts for a cue.
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.worn = false; $0.cue = "haptics.breathing" }), .notWorn)
    }

    func testATestIgnoresQuietHoursWearAndPostsButNeedsTheMasterAndAVisibleChannel() {
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.test = true; $0.quiet = true; $0.worn = false }), .buzz)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.test = true; $0.master = false }), .off)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.test = true; $0.hidden = true }), .hidden)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.test = true; $0.strapReady = false }), .notReady)
    }

    func testSummariesNeverAndStatusUpdatesOnlyAtFirst() {
        typealias Post = WristAlertPolicy.Post
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(groupSummary: true) }), .keep)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(update: true, groupSummary: true) }), .keep)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(ongoing: true) }), .buzz)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(update: true, ongoing: true) }), .keep)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(onlyAlertOnce: true) }), .buzz)
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(update: true, onlyAlertOnce: true) }), .keep)
        // An ordinary update (a new message in the same conversation) alerts again.
        XCTAssertEqual(WristAlertPolicy.decide(facts { $0.post = Post(update: true) }), .buzz)
        XCTAssertTrue(WristAlertPolicy.Decision.buzz.buzzes)
        XCTAssertFalse(WristAlertPolicy.Decision.keep.buzzes)
    }

    func testACallRingsBeforeItsMessage() {
        XCTAssertTrue(WristAlertPolicy.waitsForPhone(incomingCall: true, untypedCall: false, phoneCallAlerts: true))
        XCTAssertTrue(WristAlertPolicy.waitsForPhone(incomingCall: false, untypedCall: true, phoneCallAlerts: true))
        XCTAssertFalse(WristAlertPolicy.waitsForPhone(incomingCall: true, untypedCall: false, phoneCallAlerts: false))
        XCTAssertFalse(WristAlertPolicy.waitsForPhone(incomingCall: false, untypedCall: false, phoneCallAlerts: true))
        XCTAssertFalse(WristAlertPolicy.mayBuzzBesideCall(waitedForPhone: true, ringing: true, phoneCallAlerts: true))
        XCTAssertTrue(WristAlertPolicy.mayBuzzBesideCall(waitedForPhone: true, ringing: false, phoneCallAlerts: true))
        XCTAssertTrue(WristAlertPolicy.mayBuzzBesideCall(waitedForPhone: true, ringing: true, phoneCallAlerts: false))
        XCTAssertTrue(WristAlertPolicy.mayBuzzBesideCall(waitedForPhone: false, ringing: true, phoneCallAlerts: true))
    }

    func testTheDefaultUntilTappedRunsEightPulsesInsideThirtySeconds() {
        let plan = WristAlertRepeat.plan(kind: .untilTapped, loops: 2,
                                         delaySeconds: WristAlertRepeat.defaultDelaySeconds,
                                         timeoutSeconds: WristAlertRepeat.defaultTimeoutSeconds,
                                         dismiss: false, source: .own)
        var due = 0, pulses = 0
        while true {
            let step = WristAlertRepeat.step(dueMs: due, nowMs: due, remainingMs: plan.timeoutMs - due,
                                             intervalMs: plan.intervalMs, valid: true)
            guard case .buzz(let next) = step else { XCTAssertEqual(step, .timedOut); break }
            pulses += 1
            due = next
        }
        XCTAssertEqual(pulses, 8)
        XCTAssertTrue(WristAlertRepeat.tap(plan).stop)
    }
}
