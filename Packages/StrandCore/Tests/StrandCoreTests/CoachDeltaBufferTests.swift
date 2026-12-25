import XCTest
@testable import StrandCore

final class CoachDeltaBufferTests: XCTestCase {

    func testAppendAndFlushPreservesOrder() {
        var buffer = CoachDeltaBuffer()
        let turn = UUID()
        let conv = UUID()
        let reply = UUID()

        buffer.beginTurn(id: turn)
        XCTAssertNil(buffer.append("Hello ", turnID: turn, conversationID: conv, replyID: reply))
        XCTAssertNil(buffer.append("world", turnID: turn, conversationID: conv, replyID: reply))
        XCTAssertTrue(buffer.hasPending)

        let flushed = buffer.flush(turnID: turn)
        XCTAssertEqual(flushed, CoachDeltaFlush(
            key: CoachDeltaKey(turnID: turn, conversationID: conv, replyID: reply),
            text: "Hello world"
        ))
        XCTAssertFalse(buffer.hasPending)
        XCTAssertNil(buffer.flush(turnID: turn))
    }

    func testStaleTurnIsIgnored() {
        var buffer = CoachDeltaBuffer()
        let oldTurn = UUID()
        let newTurn = UUID()
        let conv = UUID()
        let reply = UUID()

        buffer.beginTurn(id: oldTurn)
        buffer.append("old", turnID: oldTurn, conversationID: conv, replyID: reply)

        buffer.beginTurn(id: newTurn)
        XCTAssertFalse(buffer.hasPending)
        XCTAssertNil(buffer.append("stale", turnID: oldTurn, conversationID: conv, replyID: reply))
        XCTAssertNil(buffer.flush(turnID: oldTurn))
        XCTAssertNil(buffer.endTurn(id: oldTurn))

        XCTAssertNil(buffer.append("fresh", turnID: newTurn, conversationID: conv, replyID: reply))
        let flushed = buffer.endTurn(id: newTurn)
        XCTAssertEqual(flushed?.text, "fresh")
        XCTAssertNil(buffer.currentTurnID)
    }

    func testSwitchingReplyFlushesPreviousChunkFirst() {
        var buffer = CoachDeltaBuffer()
        let turn = UUID()
        let conv = UUID()
        let reply1 = UUID()
        let reply2 = UUID()

        buffer.beginTurn(id: turn)
        XCTAssertNil(buffer.append("first", turnID: turn, conversationID: conv, replyID: reply1))
        let prev = buffer.append("second", turnID: turn, conversationID: conv, replyID: reply2)
        XCTAssertEqual(prev, CoachDeltaFlush(
            key: CoachDeltaKey(turnID: turn, conversationID: conv, replyID: reply1),
            text: "first"
        ))
        let last = buffer.flush(turnID: turn)
        XCTAssertEqual(last, CoachDeltaFlush(
            key: CoachDeltaKey(turnID: turn, conversationID: conv, replyID: reply2),
            text: "second"
        ))
    }

    func testStopFlushAndEndClearsBuffer() {
        var buffer = CoachDeltaBuffer()
        let turn = UUID()
        let conv = UUID()
        let reply = UUID()

        buffer.beginTurn(id: turn)
        buffer.append("partial", turnID: turn, conversationID: conv, replyID: reply)
        let stopFlush = buffer.endTurn(id: turn)
        XCTAssertEqual(stopFlush?.text, "partial")
        XCTAssertFalse(buffer.hasPending)
        XCTAssertNil(buffer.append("late", turnID: turn, conversationID: conv, replyID: reply))
    }

    func testEmptyDeltaIsIgnored() {
        var buffer = CoachDeltaBuffer()
        let turn = UUID()
        let conv = UUID()
        let reply = UUID()

        buffer.beginTurn(id: turn)
        XCTAssertNil(buffer.append("", turnID: turn, conversationID: conv, replyID: reply))
        XCTAssertFalse(buffer.hasPending)
    }
}
