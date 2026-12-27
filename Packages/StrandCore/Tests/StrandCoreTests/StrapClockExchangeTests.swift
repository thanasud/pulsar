import XCTest
import WhoopProtocol
@testable import StrandCore

/// The clock exchange against a scripted strap (`ScriptedStrap`): DX23876/noop#165, where a WHOOP 4.0 that had been
/// empty for a long time stayed at 1971 and stored nothing, and the firmware differences reported in #120 and
/// ryanbr/noop#2976.
final class StrapClockExchangeTests: XCTestCase {
    private let now: Double = 1_790_000_000
    /// The strap's clock after its battery was empty: an hour and a half into 1971.
    private let lost: Double = 31_541_335
    private let set = StrapClockExchange.setClock, get = StrapClockExchange.getClock

    private func connect(_ strap: ScriptedStrap, last: StrapClockVerdict = .unchecked) -> ScriptedLink {
        let link = ScriptedLink(strap, now: now, last: last)
        link.begin()
        link.run()
        return link
    }

    // MARK: - The fault

    func testTheOldBurstLosesTheClockCommandsAndTheStrapStoresNothing() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.losesCommandsWhileBusy = true
        let link = ScriptedLink(strap, now: now)
        for command in ScriptedLink.leadIn { link.send(command) }
        let time = (0..<4).map { UInt8(truncatingIfNeeded: Int(now) >> (8 * $0)) }
        link.send(set, time + [0, 0, 0, 0])
        link.send(set, time + [0, 0, 0, 0, 0])
        link.send(get, [])
        link.send(get, [0])
        XCTAssertEqual(strap.count(set), 0)
        XCTAssertFalse(strap.storesHistory(at: now), "the script must show the fault, or the next test proves nothing")
    }

    func testOneCommandAtATimeSetsTheClockOfTheSameStrap() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.losesCommandsWhileBusy = true
        let link = connect(strap)
        XCTAssertEqual(strap.lost, 0)
        XCTAssertTrue(strap.storesHistory(at: link.now))
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertEqual(link.exchange.verdict.evidence, .readBack)
        XCTAssertEqual(link.offloadDue(), .go)
    }

    // MARK: - Firmware differences

    func testAHealthyStrapIsAskedOnceAndSoonGetsItsOffload() {
        let link = connect(ScriptedStrap(now: now))
        XCTAssertEqual(link.exchange.verdict, StrapClockVerdict(standing: .good, evidence: .readBack,
                                                                observedAt: Int(link.now), strapTime: Int(link.now)))
        XCTAssertEqual(link.strap.received.map(\.command), ScriptedLink.leadIn + [set, set, get, get])
        XCTAssertEqual(link.strap.received.filter { $0.command == set }.map(\.body.count), [8, 9])
        XCTAssertEqual(link.endings, 1)
        XCTAssertLessThan(link.now - now, 2)
        XCTAssertEqual(link.correlations.count, 1)
    }

    func testOnlyTheNineByteFormLatchesAndTheEmptyQuestionIsNeverAnswered() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.latches = [9]
        strap.acknowledgesOnly = []
        strap.answersGet = [1]
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertFalse(strap.received.contains { $0.command == get && $0.body.isEmpty })
        XCTAssertTrue(strap.storesHistory(at: link.now))
    }

    func testOnlyTheEightByteFormLatches() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.acknowledgesOnly = []
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertTrue(strap.storesHistory(at: link.now))
    }

    func testAStrapThatNeverTellsItsTimeStillGetsItsOffloadAfterAShortWait() {
        let strap = ScriptedStrap(now: now)
        strap.answersGet = []
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .unknown)
        XCTAssertEqual(link.exchange.verdict.evidence, .noAnswer)
        XCTAssertEqual(link.endings, 1)
        XCTAssertLessThan(link.now - now, 7)
        XCTAssertEqual(link.offloadDue(), .go, "one exchange is enough for the offload that waited for it")
        // Asked again before the next three offloads, then no more: the link is not kept busy for ever.
        for _ in 0..<3 {
            XCTAssertEqual(link.offloadDue(), .checkFirst)
            link.begin(leadIn: [])
            XCTAssertEqual(link.offloadDue(), .wait)
            link.run()
            XCTAssertEqual(link.offloadDue(), .go)
        }
        XCTAssertEqual(link.offloadDue(), .go)
        let sent = strap.received.count
        link.begin(leadIn: [])
        XCTAssertEqual(strap.received.count, sent)
        XCTAssertEqual(strap.count(set), 8)
    }

    func testAStrapThatAnswersNothingAtAllEndsTheExchangeToo() {
        let strap = ScriptedStrap(now: now)
        strap.replyDelay = .infinity
        let link = connect(strap)
        XCTAssertEqual(link.endings, 1)
        XCTAssertLessThan(link.now - now, 7)
        XCTAssertEqual(link.exchange.verdict.evidence, .noAnswer)
    }

    // MARK: - It does not take

    func testAnAcknowledgedSetThatDoesNotLatchIsKnownToBeWrong() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.latches = []
        strap.acknowledgesOnly = [8, 9]
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .wrong)
        XCTAssertEqual(link.exchange.verdict.evidence, .readBack)
        XCTAssertLessThan(try XCTUnwrap(link.exchange.verdict.strapTime), Int(lost) + 60)
        // Both forms together, then each on its own with a read after it.
        XCTAssertEqual(strap.received.filter { $0.command == set }.map(\.body.count), [8, 9, 8, 9])
        XCTAssertEqual(link.endings, 1)
        XCTAssertEqual([link.offloadDue(), link.offloadDue()], [.go, .checkFirst])
        XCTAssertTrue(link.log.contains("Clock: still wrong after setting it in both forms"))
    }

    func testAFormThatUndoesTheOtherIsFoundByReadingAfterEach() {
        let strap = UndoingStrap(strapTime: lost, now: now)
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertEqual(strap.received.last?.command, get)
    }

    func testTheCorrelationFollowsAClockThatWasSetLater() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.latches = []
        strap.acknowledgesOnly = [8, 9]
        let link = connect(strap)
        strap.latches = [8]
        link.begin(leadIn: [])
        link.run()
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertEqual(link.correlations.count, 2)
        XCTAssertLessThan(abs(link.correlations[1].wall - link.correlations[1].device), 3)
    }

    // MARK: - Links and late replies

    func testADisconnectInTheMiddleChangesNothingAndTheNextLinkStartsAfresh() {
        let last = StrapClockVerdict(standing: .wrong, evidence: .readBack, observedAt: 1_789_000_000, strapTime: 31_600_000)
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.disconnectsOn = get
        let link = connect(strap, last: last)
        XCTAssertEqual(link.endings, 0)
        XCTAssertEqual(link.exchange.verdict, last)
        let next = connect(ScriptedStrap(strapTime: lost, now: now), last: link.exchange.verdict)
        XCTAssertEqual(next.exchange.verdict.standing, .good)
    }

    func testAReplyAfterTheTimeoutStillCounts() {
        for echoes in [true, false] {
            let strap = ScriptedStrap(strapTime: lost, now: now)
            strap.getDelay = 4
            strap.echoesSequence = echoes
            let link = connect(strap)
            XCTAssertEqual(link.endings, 1, "the offload was released at the timeout and only then")
            XCTAssertEqual(link.exchange.verdict.standing, .good)
            XCTAssertEqual(link.offloadDue(), .go)
        }
    }

    func testALateWrongReplyFromBeforeTheSetIsNotHeldAgainstTheStrap() {
        var exchange = StrapClockExchange()
        var writes = exchange.begin(now: now).writes                                     // set, 8 bytes
        writes += exchange.reply(command: set, number: 1, now: now).writes                // set, 9 bytes
        writes += exchange.reply(command: set, number: 2, now: now).writes                // get [0]
        writes += exchange.reply(command: get, number: 3, clock: Int(lost), now: now + 1).writes   // wrong: 8 bytes again
        XCTAssertEqual(writes.map(\.command), [set, set, get, set])
        let late = exchange.reply(command: get, number: 3, clock: Int(lost), now: now + 1.2)
        XCTAssertEqual(late.writes, [])
        XCTAssertTrue(exchange.isBusy)
    }

    func testRepliesWithoutASequenceNumberWork() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.echoesSequence = false
        XCTAssertEqual(connect(strap).exchange.verdict.standing, .good)
    }

    func testAPhoneClockThatJumpsBackDoesNotHangTheExchange() {
        var exchange = StrapClockExchange()
        _ = exchange.begin(now: now)
        XCTAssertEqual(exchange.tick(now: now - 86_400).writes.count, 1)
    }

    // MARK: - What the strap says by itself

    func testAnEventNamesTheWrongClockOfAStrapThatDoesNotAnswer() {
        let strap = ScriptedStrap(strapTime: lost, now: now)
        strap.latches = []
        strap.answersGet = []
        let link = connect(strap)
        XCTAssertEqual(link.exchange.verdict.standing, .unknown)
        link.wait(10)
        strap.reportEvent(at: link.now)
        link.run()
        XCTAssertEqual(link.exchange.verdict.standing, .wrong)
        XCTAssertEqual(link.exchange.verdict.evidence, .liveTime)
        XCTAssertTrue(link.correlations.isEmpty, "an event can be an old one, so it is never decoded with")
    }

    func testAnEventWithTheRightTimeEndsTheQuestionsEarly() {
        let strap = ScriptedStrap(now: now)
        strap.answersGet = []
        strap.reportEvent(at: now + 0.5)
        let link = ScriptedLink(strap, now: now)
        link.begin()
        link.run()
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertEqual(link.exchange.verdict.evidence, .liveTime)
        XCTAssertLessThan(link.now - now, 1)
    }

    func testAnOldEventDoesNotOverruleAReadBack() {
        let link = connect(ScriptedStrap(now: now))
        link.wait(10)
        link.strap.reportEvent(at: link.now, dated: Int(now) - 3 * 86_400)
        link.run()
        XCTAssertEqual(link.exchange.verdict.standing, .good)
    }

    func testAFreshNewestEntryProvesTheClockAndAnOldOneProvesNothing() {
        let strap = ScriptedStrap(now: now)
        strap.answersGet = []
        let link = connect(strap)
        link.newestRecord(Int(now) - 40 * 86_400)
        XCTAssertEqual(link.exchange.verdict.standing, .unknown)
        link.newestRecord(Int(now) - 120)
        XCTAssertEqual(link.exchange.verdict.standing, .good)
        XCTAssertEqual(link.exchange.verdict.evidence, .newestRecord)
        XCTAssertEqual(link.offloadDue(), .go)
    }

    // MARK: - Kept between links

    func testTheVerdictSurvivesBeingStored() {
        let verdict = StrapClockVerdict(standing: .wrong, evidence: .liveTime, observedAt: 1_790_000_000, strapTime: 31_541_335)
        XCTAssertEqual(StrapClockVerdict(stored: verdict.stored), verdict)
        XCTAssertEqual(StrapClockVerdict(stored: nil), .unchecked)
        XCTAssertEqual(StrapClockVerdict(stored: "{"), .unchecked)
    }
}

/// A strap whose clock the 8-byte form sets and the 9-byte form throws back. Not seen in a log: it is here so that the
/// round that sets and reads one form at a time has a reason to exist.
private final class UndoingStrap: ScriptedStrap {
    private let lostError: Double
    init(strapTime: Double, now: Double) {
        lostError = strapTime - now
        super.init(strapTime: strapTime, now: now)
    }
    override func write(_ frame: [UInt8], at now: Double) {
        super.write(frame, at: now)
        if frame[6] == StrapClockExchange.setClock, frame.count - 11 == 9 { clockError = lostError }
    }
}
