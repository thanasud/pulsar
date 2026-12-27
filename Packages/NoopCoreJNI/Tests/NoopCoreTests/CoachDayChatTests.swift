import XCTest
@testable import NoopCore

/// Pins which chat a day's talk with the coach lives in (`CoachDayChat`): when it is over, where a letter goes and which
/// one "Continue the last chat" opens. The coach once kept answering today's question inside yesterday's chat (#1542).
final class CoachDayChatTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func message(_ role: ChatMessage.Role, _ text: String = "x", at date: Date,
                         origin: ChatMessage.Origin = .reply) -> ChatMessage {
        ChatMessage(id: UUID(), role: role, text: text, date: date, origin: origin)
    }

    private func chat(_ messages: ChatMessage..., updated: Date? = nil, isPrivate: Bool = false,
                      archived: Bool = false) -> CoachConversation {
        var c = CoachConversation()
        c.messages = messages
        c.updatedAt = updated ?? messages.last?.date ?? Date()
        c.isPrivate = isPrivate
        c.archived = archived
        return c
    }

    func testAnEmptyChatIsNeverOver() {
        XCTAssertFalse(CoachDayChat.isOver(chat(), touchedAt: nil, now: at(12, 9)))
    }

    func testTheDayTurnsAtFourNotAtMidnight() {
        let evening = chat(message(.user, at: at(11, 23)))
        XCTAssertFalse(CoachDayChat.isOver(evening, touchedAt: nil, now: at(12, 1)))
        XCTAssertTrue(CoachDayChat.isOver(evening, touchedAt: nil, now: at(12, 4)))
        XCTAssertTrue(CoachDayChat.isOver(evening, touchedAt: nil, now: at(20, 9)))
    }

    func testATalkGoingOnOverFourIsNotCutOff() {
        let late = chat(message(.user, at: at(12, 3, 50)))
        XCTAssertFalse(CoachDayChat.isOver(late, touchedAt: nil, now: at(12, 4, 10)))
        XCTAssertTrue(CoachDayChat.isOver(late, touchedAt: nil, now: at(12, 4, 51)))
    }

    func testAChatOpenedFromTheHistoryIsTodays() {
        let old = chat(message(.user, at: at(2, 9)))
        XCTAssertFalse(CoachDayChat.isOver(old, touchedAt: at(12, 9), now: at(12, 22)))
        XCTAssertTrue(CoachDayChat.isOver(old, touchedAt: at(12, 9), now: at(13, 8)))
    }

    func testAClockMovingBackNeverEndsAChat() {
        XCTAssertFalse(CoachDayChat.isOver(chat(message(.user, at: at(12, 9))), touchedAt: nil, now: at(11, 9)))
    }

    func testALetterGoesToTheVisibleChatWhenItIsEmptyOrFromToday() {
        let empty = chat(), today = chat(message(.user, at: at(12, 5)))
        XCTAssertEqual(CoachDayChat.forLetter([empty], active: empty.id, now: at(12, 8)), empty.id)
        XCTAssertEqual(CoachDayChat.forLetter([today], active: today.id, now: at(12, 8)), today.id)
    }

    func testALetterNeverGoesToAPrivateOrOlderChat() {
        let secret = chat(isPrivate: true), old = chat(message(.user, at: at(11, 20)))
        XCTAssertNil(CoachDayChat.forLetter([secret], active: secret.id, now: at(12, 8)))
        XCTAssertNil(CoachDayChat.forLetter([old], active: old.id, now: at(12, 8)))
        XCTAssertNil(CoachDayChat.forLetter([], active: nil, now: at(12, 8)))
    }

    func testTheEveningLetterJoinsTheMorningOnes() {
        let morning = chat(message(.assistant, at: at(12, 8), origin: .brief))
        let visible = chat(message(.user, at: at(12, 15)))
        XCTAssertEqual(CoachDayChat.forLetter([visible, morning], active: visible.id, now: at(12, 21)), morning.id)
        XCTAssertEqual(CoachDayChat.forLetter([visible, morning], active: visible.id, now: at(13, 21)), nil)
    }

    func testALetterLeavesAnArchivedChatAlone() {
        let stored = chat(message(.assistant, at: at(12, 8), origin: .brief), archived: true)
        XCTAssertNil(CoachDayChat.forLetter([stored], active: nil, now: at(12, 21)))
    }

    func testAStartShowsTheNewestChatWithSomethingInIt() {
        let talk = chat(message(.user, at: at(11, 9)))
        let stored = chat(message(.user, at: at(12, 9)), archived: true)
        let start = CoachDayChat.atStart([talk, chat(updated: at(12, 10)), stored])
        XCTAssertEqual(start.chats.map(\.id), [stored.id, talk.id])
        XCTAssertEqual(start.active, talk.id)
    }

    /// A backup brings older talks back as archived chats with a summary and no messages; the coach's memory of them
    /// went with the blank ones once.
    func testAStartKeepsTheSummariesABackupBroughtBack() {
        var digest = chat(updated: at(10, 9), archived: true)
        digest.summary = "Talked about sleep."
        let start = CoachDayChat.atStart([digest])
        XCTAssertTrue(start.chats.contains { $0.id == digest.id })
        XCTAssertEqual(start.chats.count, 2)
        XCTAssertNotEqual(start.active, digest.id)
        XCTAssertEqual(CoachDayChat.atStart([]).chats.count, 1)
    }

    func testALetterIsFoundInTheChatThatHoldsIt() {
        let letter = message(.assistant, "Today's brief\n\nYou slept well.", at: at(12, 8), origin: .brief)
        let quoted = message(.user, "You slept well.", at: at(12, 9))
        let chats = [chat(quoted), chat(letter)]
        XCTAssertEqual(CoachDayChat.holding("You slept well.", in: chats), letter.id)
        XCTAssertEqual(CoachDayChat.holding("You slept\n\nwell.", in: chats), letter.id, "other line breaks")
        XCTAssertNil(CoachDayChat.holding("Another letter.", in: chats))
        XCTAssertNil(CoachDayChat.holding("", in: chats))
    }

    func testContinueOffersTheNewestChatTheWearerSpokeIn() {
        let older = chat(message(.user, at: at(10, 9))), newer = chat(message(.user, at: at(11, 9)))
        let onlyCoach = chat(message(.assistant, at: at(12, 8), origin: .brief))
        let secret = chat(message(.user, at: at(12, 9)), isPrivate: true)
        let stored = chat(message(.user, at: at(12, 9)), archived: true)
        XCTAssertEqual(CoachDayChat.toContinue([older, newer, onlyCoach, secret, stored, chat()])?.id, newer.id)
        XCTAssertNil(CoachDayChat.toContinue([onlyCoach, chat()]))
    }
}
