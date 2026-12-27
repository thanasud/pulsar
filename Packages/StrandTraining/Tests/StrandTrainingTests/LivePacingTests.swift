import XCTest
@testable import StrandTraining

final class LivePacingTests: XCTestCase {
    private func step(_ i: Int, _ length: StudioStepLength, role: StudioStep.Role = .work, pace: ClosedRange<Int>? = nil,
                      watts: ClosedRange<Int>? = nil, pulse: ClosedRange<Int>? = nil,
                      effort: StudioEffort? = nil) -> GuidedStep {
        GuidedStep(index: i, role: role, length: length, paceBand: pace, heartRateBand: pulse, powerBand: watts,
                   effort: effort)
    }
    private func player(_ steps: [GuidedStep]) -> GuidedPlayer {
        GuidedPlayer(steps: steps + [GuidedStep(index: steps.count, length: .seconds(0), startCue: .done)])
    }

    func testTheRangeNowTheNextChangeAndTheWatts() {
        var p = player([step(0, .seconds(240), watts: 265...300, pulse: 160...175, effort: .hard),
                        step(1, .seconds(120), role: .recover, watts: 112...138, effort: .recovery)])
        _ = p.tick(seconds: 60)
        let now = LivePacing.now(p, reading: .init(watts: 250, heartRate: 170))
        XCTAssertEqual(now.band, .init(measure: .power, low: 265, high: 300))
        XCTAssertEqual(now.value, 250)
        XCTAssertEqual(now.position, .below)
        XCTAssertEqual(now.change, .seconds(180))
        XCTAssertEqual(now.next?.band, .init(measure: .power, low: 112, high: 138))
        XCTAssertEqual(now.next?.direction, .easier)
        XCTAssertEqual(now.trainerWatts, 282)
        XCTAssertEqual([now.stepIndex, now.stepCount], [0, 2])
        XCTAssertNil(now.standing, "watts have no ahead or behind")
        _ = p.tick(seconds: 180)
        let last = LivePacing.now(p, reading: .init(watts: 120))
        XCTAssertEqual(last.position, .inside)
        XCTAssertNil(last.next)
        _ = p.tick(seconds: 120)
        let done = LivePacing.now(p, reading: .init(watts: 120), criticalPower: 250)
        XCTAssertTrue(done.finished)
        XCTAssertNil(done.band)
        XCTAssertNil(done.change)
        XCTAssertNil(done.trainerWatts, "a finished session asks nothing of the trainer")
    }

    func testAFasterPaceIsAboveTheRange() {
        let p = player([step(0, .meters(1000), pace: 250...263)])
        func position(_ pace: Double) -> LivePacing.Position? {
            LivePacing.now(p, reading: .init(paceSecondsPerKm: pace)).position
        }
        XCTAssertEqual(position(240), .above)
        XCTAssertEqual(position(250), .inside)
        XCTAssertEqual(position(263), .inside)
        XCTAssertEqual(position(280), .below)
        XCTAssertNil(position(0))
        XCTAssertNil(position(.infinity))
        XCTAssertNil(LivePacing.now(p, reading: .init()).position, "nothing measured, nothing said")
    }

    func testWhatEndsAStep() {
        func change(_ l: StudioStepLength) -> LivePacing.Change? { LivePacing.now(player([step(0, l)]), reading: .init()).change }
        XCTAssertEqual(change(.meters(400)), .meters(400))
        XCTAssertEqual(change(.untilHeartRateBelow(bpm: 120, maxSeconds: 90)), .pulseBelow(bpm: 120, atMostSeconds: 90))
        XCTAssertEqual(change(.open), .wearer)
    }

    func testDirectionAcrossKindsReadsTheEffort() {
        let hard = step(0, .seconds(60), pace: 250...260, effort: .hard)
        XCTAssertEqual(LivePacing.now(player([hard, step(1, .seconds(60), pace: 240...250)]), reading: .init()).next?.direction,
                       .harder)
        XCTAssertEqual(LivePacing.now(player([hard, step(1, .seconds(60), pulse: 110...130, effort: .easy)]),
                                      reading: .init()).next?.direction, .easier)
        XCTAssertNil(LivePacing.now(player([hard, step(1, .seconds(60))]), reading: .init()).next?.direction)
    }

    func testAheadOnPlanAndBehind() {
        let s = step(0, .meters(5000), pace: 250...260)
        func check(_ seconds: Int, _ meters: Double, _ standing: LivePacing.Standing, _ by: Int, line: UInt = #line) {
            var ledger = LivePacing.Ledger()
            ledger.add(seconds: seconds, meters: meters, step: s)
            let now = LivePacing.now(player([s]), reading: .init(), ledger: ledger)
            XCTAssertEqual(now.standing, standing, line: line)
            XCTAssertEqual(now.standingSeconds, by, line: line)
        }
        // 2 km take 500 to 520 s inside the range.
        check(510, 2000, .onPlan, 0)
        check(480, 2000, .ahead, 20)
        check(550, 2000, .behind, 30)
    }

    /// Time won in one step pays for time lost in the next; steps without a pace leave the count alone.
    func testTheStandingAddsUpOverSteps() {
        var ledger = LivePacing.Ledger()
        XCTAssertNil(ledger.seconds)
        ledger.add(seconds: 240, meters: 1000, step: step(0, .meters(1000), pace: 260...260))
        XCTAssertEqual(ledger.seconds, 20)
        ledger.add(seconds: 90, meters: 100, step: step(1, .seconds(90), role: .recover))
        ledger.add(seconds: 600, meters: 0, step: nil)
        XCTAssertEqual(ledger.seconds, 20)
        ledger.add(seconds: 290, meters: 1000, step: step(2, .meters(1000), pace: 260...260))
        XCTAssertEqual(ledger.seconds, -10)
    }

    func testTrainerWattsFromTheEffort() {
        let easy = step(0, .seconds(60), effort: .threshold)
        XCTAssertNil(LivePacing.trainerWatts(for: easy, criticalPower: nil))
        // Middle of 0.95 to 1.02 of 200 W.
        XCTAssertEqual(LivePacing.trainerWatts(for: easy, criticalPower: 200), 197)
        XCTAssertNil(LivePacing.trainerWatts(for: step(0, .open), criticalPower: 200))
    }
}
