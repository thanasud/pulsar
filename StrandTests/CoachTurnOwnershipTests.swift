import XCTest
@testable import Strand

/// Which question the app is answering.
///
/// A second question supersedes the first. `startSend` cancels it, but cancellation is cooperative: the
/// superseded turn keeps running to its next suspension point and then runs its own cleanup, which used
/// to turn off the spinner the new turn had just turned on, discard the new turn's pending charts,
/// clear its deep flag and present its own failure as if the live question had failed.
///
/// These assert the RESOLVER rather than counting its gated call sites: a count passes while a fourth
/// reader decides for itself who the live turn is, which is the failure mode the house rules name.
@MainActor
final class CoachTurnOwnershipTests: XCTestCase {

    private func makeEngine() -> AICoachEngine {
        AICoachEngine(repo: Repository(deviceId: "test-turn-\(UUID().uuidString)"))
    }

    func testTheTurnJustBegunIsTheLiveOne() {
        let engine = makeEngine()
        let turn = engine.beginTurn()
        XCTAssertTrue(engine.isLiveTurn(turn))
    }

    func testASupersededTurnIsNoLongerTheLiveOne() {
        let engine = makeEngine()
        let first = engine.beginTurn()
        let second = engine.beginTurn()

        XCTAssertFalse(engine.isLiveTurn(first),
                       "the first question has been replaced and owns no shared state any more")
        XCTAssertTrue(engine.isLiveTurn(second))
    }

    /// Two engines must not be able to answer for each other's turn: the id says which question, and
    /// the engine says whose.
    func testATurnFromAnotherEngineIsNeverLiveHere() {
        let engine = makeEngine()
        let elsewhere = makeEngine().beginTurn()
        _ = engine.beginTurn()

        XCTAssertFalse(engine.isLiveTurn(elsewhere))
    }

    func testEndTurnWithStaleIdLeavesLiveTurnAlone() {
        let engine = makeEngine()
        let first = engine.beginTurn(asked: true)
        let second = engine.beginTurn(asked: true)
        engine.setPhase(.thinking, for: second)

        engine.endTurn(first, outcome: .failed)

        XCTAssertTrue(engine.isLiveTurn(second))
        XCTAssertTrue(engine.sending)
        XCTAssertEqual(engine.phase, .thinking)
    }

    func testEndTurnClearsLiveTurnState() {
        let engine = makeEngine()
        let turn = engine.beginTurn(asked: true)
        engine.setPhase(.writing, for: turn)

        engine.endTurn(turn, outcome: .completed)

        XCTAssertFalse(engine.sending)
        XCTAssertNil(engine.activeTool)
        XCTAssertEqual(engine.phase, .idle)
        XCTAssertEqual(engine.lastTurnOutcome, .completed)
    }

    func testStopBeforeTheFirstWordMarksTheQuestion() {
        let engine = makeEngine()
        let question = ChatMessage(role: .user, text: "How did I sleep?")
        engine.messages = [question, ChatMessage(role: .assistant, text: "")]
        _ = engine.beginTurn()

        engine.stop()

        XCTAssertEqual(engine.stoppedAfterUserMessageID, question.id)
        XCTAssertFalse(engine.sending)
    }

    func testStopAfterSomeWordsKeepsThemWithoutTheMark() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "How did I sleep?"),
                           ChatMessage(role: .assistant, text: "You slept")]
        _ = engine.beginTurn()

        engine.stop()

        XCTAssertNil(engine.stoppedAfterUserMessageID)
        XCTAssertEqual(engine.messages.last?.text, "You slept")
    }

    func testASecondTryThatFailsBringsTheEarlierAnswerBack() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "How did I sleep?")]
        engine.pendingVersions = ["Seven hours."]
        let turn = engine.beginTurn()

        engine.endTurn(turn, outcome: .failed)

        XCTAssertEqual(engine.messages.last?.text, "Seven hours.")
        XCTAssertTrue(engine.pendingVersions.isEmpty)
    }

    func testOnlyAChatAnswerIsReadyInTheChat() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "Why?"), ChatMessage(role: .assistant, text: "Because.")]
        engine.endTurn(engine.beginTurn(asked: true, inline: true), outcome: .completed)
        XCTAssertNil(engine.readyConversationId)

        engine.endTurn(engine.beginTurn(asked: true), outcome: .completed)
        XCTAssertEqual(engine.readyConversationId, engine.activeConversationID)
    }

    func testFailedOrStoppedTurnClearsPendingCardContext() {
        let engine = makeEngine()
        engine.pendingCardContext = CoachCardContext(title: "HRV", summary: "60 ms")
        let stoppedTurn = engine.beginTurn(asked: true)
        engine.endTurn(stoppedTurn, outcome: .stopped)
        XCTAssertNil(engine.pendingCardContext)

        engine.pendingCardContext = CoachCardContext(title: "Sleep", summary: "7h 30m")
        let failedTurn = engine.beginTurn(asked: true)
        engine.endTurn(failedTurn, outcome: .failed)
        XCTAssertNil(engine.pendingCardContext)

        engine.pendingCardContext = CoachCardContext(title: "Recovery", summary: "78%")
        let cutTurn = engine.beginTurn(asked: true)
        engine.endTurn(cutTurn, outcome: .cutOff)
        XCTAssertNil(engine.pendingCardContext)

        engine.pendingCardContext = CoachCardContext(title: "Strain", summary: "12.4")
        let unaskedFailed = engine.beginTurn(asked: false)
        engine.endTurn(unaskedFailed, outcome: .failed)
        XCTAssertNil(engine.pendingCardContext)
    }

    func testMarkCoachMessagesSeenKeepsDifferentReadyConversation() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "Q1"), ChatMessage(role: .assistant, text: "A1")]
        engine.endTurn(engine.beginTurn(asked: true), outcome: .completed)
        let readyID = engine.readyConversationId
        XCTAssertEqual(readyID, engine.activeConversationID)

        engine.newConversation()
        engine.markCoachMessagesSeen()
        XCTAssertEqual(engine.readyConversationId, readyID)

        if let readyID { engine.switchTo(readyID) }
        engine.markCoachMessagesSeen()
        XCTAssertNil(engine.readyConversationId)
    }
}
