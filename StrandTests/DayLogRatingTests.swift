import XCTest
@testable import Strand

/// A thumb under a note on Today reaches the note's own thread, whatever chat is open.
@MainActor
final class DayLogRatingTests: XCTestCase {
    func testRatingANoteInAnotherThreadLeavesThePrivateChatOpen() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-daylog-\(UUID().uuidString)"))
        engine.newConversation()
        let note = ChatMessage(role: .assistant, text: "A short night.")
        engine.messages = [note]
        let noteThread = engine.activeConversationID!
        engine.newPrivateConversation()
        let open = engine.activeConversationID!
        XCTAssertNotEqual(open, noteThread)

        func rating() -> Int? { engine.conversations.first { $0.id == noteThread }?.messages.first?.rating }
        engine.rate(note.id, -1)
        XCTAssertEqual(rating(), -1)
        XCTAssertEqual(engine.activeConversationID, open)
        engine.rate(note.id, nil)
        XCTAssertNil(rating())
    }
}
