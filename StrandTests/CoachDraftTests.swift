import XCTest
@testable import Strand

/// The half-typed question of the coach chat: kept between visits, written once typing pauses.
@MainActor
final class CoachDraftTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "CoachDraftTests"

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testTypingIsNotWrittenLetterByLetter() async throws {
        let id = UUID()
        let key = "coach.chat.draft.\(id.uuidString)"
        let draft = CoachDraft(defaults: defaults)
        draft.adopt(conversationID: id, isPrivate: false)
        draft.text = "ก"
        draft.text = "กา"
        XCTAssertNil(defaults.string(forKey: key))
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(defaults.string(forKey: key), "กา")
    }

    func testLeavingKeepsTheTextAndSendingClearsIt() {
        let id = UUID()
        let draft = CoachDraft(defaults: defaults)
        draft.adopt(conversationID: id, isPrivate: false)
        draft.text = "How did I sleep?"
        draft.save()
        let next = CoachDraft(defaults: defaults)
        next.adopt(conversationID: id, isPrivate: false)
        XCTAssertEqual(next.text, "How did I sleep?")
        next.text = ""
        next.save()
        let last = CoachDraft(defaults: defaults)
        last.adopt(conversationID: id, isPrivate: false)
        XCTAssertEqual(last.text, "")
    }
}
