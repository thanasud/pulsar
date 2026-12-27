import XCTest
@testable import WhoopProtocol

/// The trainer state machine: every state, every way in and out, and every refusal. A trainer is played by hand, one
/// answer at a time, so each test shows the bytes that leave and why.
final class FTMSTrainerControlTests: XCTestCase {
    typealias Control = FTMSTrainerControl
    private let erg = FTMSFeatures(machine: [.powerMeasurement], targets: [.power])
    private let range = FTMSPowerRange(minimum: 25, maximum: 800, step: 5)

    private func write(_ command: FTMSCommand) -> [Control.Action] { [.write(command.encoded)] }
    private func answer(_ op: FTMSOpCode, _ code: UInt8 = 1) -> [UInt8] { [0x80, op.rawValue, code] }

    private func connected() -> Control {
        var c = Control()
        c.connected(features: erg, powerRange: range, now: 0)
        return c
    }

    @discardableResult
    private func begin(_ c: inout Control, watts: Int = 200, at now: Double = 10,
                       file: StaticString = #filePath, line: UInt = #line) -> [Control.Action] {
        switch c.start(.init(pressedAt: now), watts: watts, now: now) {
        case .success(let actions): return actions
        case .failure(let refusal): XCTFail("refused: \(refusal)", file: file, line: line); return []
        }
    }

    /// A control that holds 200 W, everything answered.
    private func holding(watts: Int = 200) -> Control {
        var c = connected()
        begin(&c, watts: watts)
        _ = c.received(controlPoint: answer(.requestControl), now: 11)
        _ = c.received(controlPoint: answer(.startOrResume), now: 12)
        _ = c.received(controlPoint: answer(.setTargetPower), now: 13)
        XCTAssertEqual(c.phase, .holding)
        return c
    }

    // MARK: Beginning

    func testNothingIsWrittenWithoutThePress() {
        var c = connected()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertNil(c.startBlocker)
        XCTAssertEqual(c.setTarget(watts: 250, now: 1), [])
        XCTAssertEqual(c.pause(now: 2), [])
        XCTAssertEqual(c.resume(now: 3), [])
        XCTAssertEqual(c.stop(now: 4), [])
        XCTAssertEqual(c.received(status: FTMSStatus.started.encoded, now: 5), [])
        XCTAssertEqual(c.received(controlPoint: answer(.requestControl), now: 6), [])
        XCTAssertEqual(c.tick(now: 60), [])
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.log.contains { $0.kind == .sent })
    }

    func testStartAsksThenStartsThenSetsTheWatts() {
        var c = connected()
        XCTAssertEqual(begin(&c, watts: 203), write(.requestControl))
        XCTAssertEqual(c.phase, .requestingControl)
        XCTAssertEqual(c.received(controlPoint: answer(.requestControl), now: 11), write(.startOrResume))
        XCTAssertEqual(c.phase, .starting)
        XCTAssertEqual(c.received(controlPoint: answer(.startOrResume), now: 12), write(.setTargetPower(205)))
        XCTAssertEqual(c.phase, .holding)
        XCTAssertNil(c.acceptedWatts)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower), now: 13), [])
        XCTAssertEqual(c.acceptedWatts, 205)
    }

    private func refusal(_ c: inout Control, pressedAt: Double = 10, now: Double = 10) -> Control.StartRefusal? {
        if case .failure(let r) = c.start(.init(pressedAt: pressedAt), watts: 200, now: now) { return r }
        return nil
    }

    func testStartRefusals() {
        var none = Control()
        XCTAssertEqual(refusal(&none), .notConnected)
        var readOnly = Control()
        readOnly.connected(features: FTMSFeatures(machine: [.powerMeasurement], targets: [.resistance]),
                           powerRange: range, now: 0)
        XCTAssertEqual(refusal(&readOnly), .powerNotSupported)
        var silent = Control()
        silent.connected(features: nil, powerRange: range, now: 0)
        XCTAssertEqual(refusal(&silent), .powerNotSupported)
        var rangeless = Control()
        rangeless.connected(features: erg, powerRange: nil, now: 0)
        XCTAssertEqual(refusal(&rangeless), .powerRangeUnknown)

        var stale = connected()
        XCTAssertEqual(refusal(&stale, pressedAt: 10, now: 21), .pressNotFresh)
        XCTAssertEqual(refusal(&stale, pressedAt: 30, now: 21), .pressNotFresh)
        XCTAssertEqual(refusal(&stale, pressedAt: .nan, now: 21), .pressNotFresh)
        XCTAssertEqual(stale.phase, .ready)
        XCTAssertEqual(stale.log.last?.line, "21.0 startRefused pressNotFresh")

        var active = holding()
        XCTAssertEqual(refusal(&active, pressedAt: 14, now: 14), .alreadyControlling)
        XCTAssertEqual(active.phase, .holding)
    }

    func testAPressCountsOnce() {
        var c = connected()
        begin(&c, at: 10)
        _ = c.received(controlPoint: answer(.requestControl, 0x05), now: 11)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(refusal(&c, pressedAt: 10, now: 12), .pressNotFresh)
        XCTAssertEqual(begin(&c, at: 12), write(.requestControl))
    }

    func testControlRefusedByEveryCode() {
        for code: UInt8 in [0x02, 0x03, 0x04, 0x05, 0x42] {
            var c = connected()
            begin(&c)
            XCTAssertEqual(c.received(controlPoint: answer(.requestControl, code), now: 11), [])
            XCTAssertEqual(c.phase, .ready)
            XCTAssertEqual(c.ended, .controlRefused)
            XCTAssertEqual(c.lastRefusal?.result.code, code)
            XCTAssertTrue(c.log.contains { $0.kind == .answer && $0.code == Int(code) }, "the code is recorded")
        }
    }

    func testControlNeverAnswered() {
        var c = connected()
        begin(&c)
        XCTAssertEqual(c.tick(now: 14), [])
        XCTAssertEqual(c.phase, .requestingControl)
        XCTAssertEqual(c.tick(now: 15), [])
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.ended, .noAnswer)
        // The answer that comes too late begins nothing.
        XCTAssertEqual(c.received(controlPoint: answer(.requestControl), now: 16), [])
        XCTAssertEqual(c.phase, .ready)
    }

    func testARequestThatCannotBeWrittenEnds() {
        var c = connected()
        begin(&c)
        XCTAssertEqual(c.writeFailed(code: 0x80, now: 11), [])
        XCTAssertEqual(c.ended, .noAnswer)
        XCTAssertTrue(c.log.contains { $0.kind == .writeFailed && $0.code == 0x80 })
    }

    func testATrainerThatNeedsNoStartStillGetsItsWatts() {
        var c = connected()
        begin(&c)
        _ = c.received(controlPoint: answer(.requestControl), now: 11)
        XCTAssertEqual(c.received(controlPoint: answer(.startOrResume, 0x02), now: 12), write(.setTargetPower(200)))
        XCTAssertEqual(c.phase, .holding)
        XCTAssertEqual(c.lastRefusal?.result, .notSupported)
    }

    // MARK: Holding

    func testTargetsStayInsideTheTrainersRange() {
        var c = holding()
        XCTAssertEqual(c.setTarget(watts: 5_000, now: 20), write(.setTargetPower(800)))
        _ = c.received(controlPoint: answer(.setTargetPower), now: 21)
        XCTAssertEqual(c.setTarget(watts: -50, now: 22), write(.setTargetPower(25)))
        XCTAssertEqual(c.targetWatts, 25)
    }

    func testOneCommandAtATimeAndOnlyTheNewestTarget() {
        var c = holding()
        XCTAssertEqual(c.setTarget(watts: 210, now: 20), write(.setTargetPower(210)))
        XCTAssertEqual(c.setTarget(watts: 220, now: 20.1), [])
        XCTAssertEqual(c.setTarget(watts: 230, now: 20.2), [])
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower), now: 20.5), write(.setTargetPower(230)))
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower), now: 21), [])
        XCTAssertEqual(c.acceptedWatts, 230)
        XCTAssertEqual(c.setTarget(watts: 230, now: 22), [], "the same watts are not sent twice")
    }

    func testARefusedTargetKeepsTheOldOneAndIsNotRepeated() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower, 0x03), now: 21), [])
        XCTAssertEqual(c.phase, .holding)
        XCTAssertEqual(c.acceptedWatts, 200)
        XCTAssertEqual(c.lastRefusal?.result, .invalidParameter)
        XCTAssertEqual(c.setTarget(watts: 300, now: 22), [])
    }

    func testThreeRefusedTargetsInARowHandTheTrainerBack() {
        var c = holding()
        for watts in [300, 310] {
            _ = c.setTarget(watts: watts, now: 20)
            XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower, 0x04), now: 21), [])
        }
        _ = c.setTarget(watts: 320, now: 23)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower, 0x04), now: 24), write(.stop))
        XCTAssertEqual(c.phase, .releasing)
        _ = c.received(controlPoint: answer(.stopOrPause), now: 25)
        _ = c.received(controlPoint: answer(.reset), now: 26)
        XCTAssertEqual(c.ended, .powerRefused)
    }

    func testAnAcceptedTargetForgetsEarlierRefusals() {
        var c = holding()
        for (watts, code) in [(300, 4), (310, 4), (220, 1), (300, 4), (310, 4)] {
            _ = c.setTarget(watts: watts, now: 20)
            _ = c.received(controlPoint: answer(.setTargetPower, UInt8(code)), now: 20)
        }
        XCTAssertEqual(c.phase, .holding)
    }

    func testWattsNotSupportedHandsBackAtOnce() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower, 0x02), now: 21), write(.stop))
        XCTAssertEqual(c.phase, .releasing)
    }

    func testAnUnansweredTargetIsSentAgainAndThenGivenUp() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.tick(now: 24.9), [])
        XCTAssertEqual(c.tick(now: 25), write(.setTargetPower(300)))
        XCTAssertEqual(c.tick(now: 30), write(.setTargetPower(300)))
        XCTAssertEqual(c.tick(now: 35), write(.stop))
        XCTAssertEqual(c.phase, .releasing)
    }

    func testLosingThePermissionWhileHoldingEndsWithoutAnotherWrite() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower, 0x05), now: 21), [])
        XCTAssertEqual(c.ended, .controlLost)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.setTarget(watts: 100, now: 22), [])
    }

    func testAnAnswerToSomethingElseIsRecordedAndIgnored() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetResistance), now: 21), [])
        XCTAssertEqual(c.received(controlPoint: [0x80], now: 21), [])
        XCTAssertEqual(c.received(controlPoint: [], now: 21), [])
        XCTAssertEqual(c.acceptedWatts, 200)
        XCTAssertEqual(c.log.filter { $0.kind == .unexpected }.count, 3)
        _ = c.received(controlPoint: answer(.setTargetPower), now: 22)
        XCTAssertEqual(c.acceptedWatts, 300)
    }

    // MARK: Pausing

    func testPauseAndResume() {
        var c = holding()
        XCTAssertEqual(c.pause(now: 20), write(.pause))
        XCTAssertEqual(c.phase, .paused)
        XCTAssertEqual(c.received(controlPoint: answer(.stopOrPause), now: 21), [])
        XCTAssertEqual(c.setTarget(watts: 250, now: 22), [], "a paused trainer gets no new watts")
        XCTAssertEqual(c.resume(now: 23), write(.startOrResume))
        XCTAssertEqual(c.received(controlPoint: answer(.startOrResume), now: 24), write(.setTargetPower(250)))
        XCTAssertEqual(c.phase, .holding)
    }

    func testATrainerThatCannotPauseIsEasedAndGetsItsWattsBack() {
        for code: UInt8 in [0x02, 0x04] {
            var c = holding()
            _ = c.pause(now: 20)
            XCTAssertEqual(c.received(controlPoint: answer(.stopOrPause, code), now: 21), write(.setTargetPower(25)))
            XCTAssertEqual(c.phase, .paused)
            _ = c.received(controlPoint: answer(.setTargetPower), now: 22)
            _ = c.resume(now: 23)
            XCTAssertEqual(c.received(controlPoint: answer(.startOrResume), now: 24), write(.setTargetPower(200)))
        }
    }

    func testPauseWhileATargetWaits() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.pause(now: 20.1), [])
        XCTAssertEqual(c.received(controlPoint: answer(.setTargetPower), now: 20.5), write(.pause))
        XCTAssertEqual(c.phase, .paused)
    }

    // MARK: Stopping

    func testStopHandsTheTrainerBack() {
        var c = holding()
        XCTAssertEqual(c.stop(now: 20), write(.stop))
        XCTAssertEqual(c.phase, .releasing)
        XCTAssertEqual(c.stop(now: 20.1), [], "a second press sends nothing more")
        XCTAssertEqual(c.setTarget(watts: 400, now: 20.1), [])
        XCTAssertEqual(c.pause(now: 20.1), [])
        XCTAssertEqual(c.received(controlPoint: answer(.stopOrPause), now: 20.5), write(.reset))
        XCTAssertEqual(c.received(controlPoint: answer(.reset), now: 21), [])
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.ended, .stoppedByWearer)
        XCTAssertTrue(c.handedBack)
        XCTAssertNil(c.targetWatts)
    }

    /// Stop in every phase that controls the trainer: it always ends, and no target leaves after it.
    func testStopWorksInEveryPhase() {
        var requesting = connected(); begin(&requesting)
        var starting = connected(); begin(&starting)
        _ = starting.received(controlPoint: answer(.requestControl), now: 11)
        var waiting = holding(); _ = waiting.setTarget(watts: 300, now: 13)
        var paused = holding(); _ = paused.pause(now: 13)
        XCTAssertEqual([requesting, starting, waiting, paused].map(\.phase),
                       [.requestingControl, .starting, .holding, .paused])
        for var c in [requesting, starting, waiting, paused, holding()] {
            var written = c.stop(now: 14)
            for t in 1...8 where c.isActive { written += c.tick(now: 14 + Double(t)) }
            XCTAssertFalse(c.isActive)
            XCTAssertEqual(c.ended, .stoppedByWearer)
            XCTAssertTrue(written.contains(.write(FTMSCommand.stop.encoded)))
            XCTAssertEqual(written.last, .disconnect, "a silent trainer is let go")
            XCTAssertFalse(c.handedBack)
            XCTAssertFalse(written.contains { if case .write(let b) = $0 { return b.first == 0x05 }; return false })
        }
    }

    func testStopDoesNotWaitLongForTheCommandBefore() {
        var c = holding()
        _ = c.setTarget(watts: 300, now: 20)
        XCTAssertEqual(c.stop(now: 20.1), [])
        XCTAssertEqual(c.tick(now: 20.5), [])
        XCTAssertEqual(c.tick(now: 21), write(.stop))
    }

    func testStopRefusedStillHandsBack() {
        var c = holding()
        _ = c.stop(now: 20)
        XCTAssertEqual(c.received(controlPoint: answer(.stopOrPause, 0x02), now: 21), write(.reset))
        XCTAssertEqual(c.received(controlPoint: answer(.reset, 0x02), now: 22), [.disconnect])
        XCTAssertEqual(c.ended, .stoppedByWearer)
        XCTAssertFalse(c.handedBack)
    }

    func testStopBeforeTheControlWasGiven() {
        var c = connected()
        begin(&c)
        XCTAssertEqual(c.stop(now: 10.2), [])
        XCTAssertEqual(c.received(controlPoint: answer(.requestControl, 0x05), now: 10.4), [])
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.ended, .stoppedByWearer)
    }

    // MARK: What the trainer does on its own

    func testStatusThatEndsTheControl() {
        let silent: [(FTMSStatus, Control.EndReason)] = [(.controlLost, .controlLost), (.reset, .trainerReset)]
        for (status, reason) in silent {
            var c = holding()
            XCTAssertEqual(c.received(status: status.encoded, now: 20), [])
            XCTAssertEqual(c.phase, .ready)
            XCTAssertEqual(c.ended, reason)
        }
        let handBack: [(FTMSStatus, Control.EndReason)] = [(.stopped, .stoppedAtTrainer), (.safetyKey, .safetyKey)]
        for (status, reason) in handBack {
            var c = holding()
            XCTAssertEqual(c.received(status: status.encoded, now: 20), write(.reset))
            XCTAssertEqual(c.phase, .releasing)
            _ = c.received(controlPoint: answer(.reset), now: 21)
            XCTAssertEqual(c.ended, reason)
        }
    }

    func testPausedAtTheTrainer() {
        var c = holding()
        XCTAssertEqual(c.received(status: FTMSStatus.paused.encoded, now: 20), [])
        XCTAssertEqual(c.phase, .paused)
        XCTAssertEqual(c.setTarget(watts: 250, now: 21), [])
        XCTAssertEqual(c.received(status: FTMSStatus.started.encoded, now: 22), write(.setTargetPower(250)))
        XCTAssertEqual(c.phase, .holding)
        // A pause from the app is ended by the app only.
        var own = holding()
        _ = own.pause(now: 20)
        _ = own.received(controlPoint: answer(.stopOrPause), now: 21)
        XCTAssertEqual(own.received(status: FTMSStatus.paused.encoded, now: 21), [])
        XCTAssertEqual(own.received(status: FTMSStatus.started.encoded, now: 22), [])
        XCTAssertEqual(own.phase, .paused)
    }

    func testReportedWattsAreKeptApart() {
        var c = holding()
        _ = c.received(status: FTMSStatus.targetPower(180).encoded, now: 20)
        XCTAssertEqual(c.reportedWatts, 180)
        XCTAssertEqual(c.acceptedWatts, 200)
        XCTAssertEqual(c.received(status: [0x08, 0x01], now: 21), [], "a packet cut short changes nothing")
        XCTAssertEqual(c.reportedWatts, 180)
    }

    // MARK: The connection

    func testConnectionLossEndsTheControlAndReconnectingDoesNotBringItBack() {
        var requesting = connected(); begin(&requesting)
        var paused = holding(); _ = paused.pause(now: 13)
        for var c in [requesting, holding(), paused] {
            c.disconnected(now: 30)
            XCTAssertEqual(c.phase, .disconnected)
            XCTAssertEqual(c.ended, .connectionLost)
            XCTAssertEqual(c.setTarget(watts: 250, now: 31), [])
            c.connected(features: erg, powerRange: range, now: 40)
            XCTAssertEqual(c.phase, .ready)
            XCTAssertEqual(c.setTarget(watts: 250, now: 41), [])
            XCTAssertEqual(c.tick(now: 42), [])
            XCTAssertEqual(refusal(&c, pressedAt: 10, now: 43), .pressNotFresh)
        }
    }

    func testLossWhileStoppingKeepsTheReason() {
        var c = holding()
        _ = c.stop(now: 20)
        c.disconnected(now: 20.5)
        XCTAssertEqual(c.ended, .stoppedByWearer)
    }

    func testAReconnectWithoutANoticedLossAlsoEndsTheControl() {
        var c = holding()
        c.connected(features: erg, powerRange: range, now: 20)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.ended, .connectionLost)
    }

    // MARK: The record

    func testTheRecordTellsTheWholeStory() {
        var c = connected()
        begin(&c)
        _ = c.received(controlPoint: answer(.requestControl), now: 11)
        _ = c.received(controlPoint: answer(.startOrResume), now: 12)
        _ = c.received(controlPoint: answer(.setTargetPower, 0x04), now: 13)
        c.disconnected(now: 14)
        XCTAssertEqual(c.logText, """
            0.0 connected holdsPower 19 00 20 03 05 00
            10.0 sent requestControl 00
            11.0 answer requestControl success code=1 80 00 01
            11.0 sent startOrResume 07
            12.0 answer startOrResume success code=1 80 07 01
            12.0 sent setTargetPower(200) 05 c8 00
            13.0 answer setTargetPower failed code=4 80 05 04
            14.0 ended connectionLost
            """)
    }

    func testTheRecordIsBounded() {
        var c = holding()
        for i in 0..<2_000 { _ = c.received(status: FTMSStatus.targetPower(i).encoded, now: Double(i)) }
        XCTAssertEqual(c.log.count, Control.maxLogEntries)
    }
}
