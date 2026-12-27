import XCTest
@testable import WhoopStore

/// The conversation ledger's rows (v125): saying the same thing again never wipes the wearer's reaction, a reaction
/// on something never said is a no-op, preferences set and clear.
final class ConversationStoreTests: XCTestCase {
    func testSayingAgainKeepsTheReaction() async throws {
        let store = try await WhoopStore.inMemory()
        let row = ConversationEntryRow(id: "morningTalk.2026-12-17", kind: "morningTalk", topic: "night",
                                       moment: "morning", channel: "card", day: "2026-12-17", saidAt: 100)
        try await store.recordConversation(row)
        try await store.markConversation(id: row.id, seenAt: 110, answeredAt: 120, answer: "2")
        try await store.recordConversation(row)
        let back = try await store.conversationEntry(id: row.id)
        XCTAssertEqual(back?.seenAt, 110)
        XCTAssertEqual(back?.answer, "2")
        XCTAssertEqual(back?.answeredAt, 120)
        // The first seen time stays; a later one does not move it.
        try await store.markConversation(id: row.id, seenAt: 500)
        let again = try await store.conversationEntry(id: row.id)
        XCTAssertEqual(again?.seenAt, 110)
    }

    func testAReactionOnSomethingNeverSaidIsANoOp() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.markConversation(id: "nothing", dismissedAt: 1)
        let rows = try await store.conversationEntries(fromDay: "2000-01-01")
        XCTAssertTrue(rows.isEmpty)
    }

    func testWindowAndPrune() async throws {
        let store = try await WhoopStore.inMemory()
        for (i, day) in ["2026-10-01", "2026-12-16", "2026-12-17"].enumerated() {
            try await store.recordConversation(ConversationEntryRow(id: "x.\(day)", kind: "x", topic: "t", moment: "day",
                                                                    channel: "card", day: day, saidAt: i))
        }
        let recent = try await store.conversationEntries(fromDay: "2026-12-16")
        XCTAssertEqual(recent.map(\.day), ["2026-12-16", "2026-12-17"])
        try await store.pruneConversation(beforeDay: "2026-12-17")
        let left = try await store.conversationEntries(fromDay: "2000-01-01")
        XCTAssertEqual(left.map(\.day), ["2026-12-17"])
    }

    func testPreferencesSetAndClear() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.setConversationPreference("level", "quiet")
        try await store.setConversationPreference("voice.off.morningTalk", "1")
        var prefs = try await store.conversationPreferences()
        XCTAssertEqual(prefs, ["level": "quiet", "voice.off.morningTalk": "1"])
        try await store.setConversationPreference("voice.off.morningTalk", nil)
        prefs = try await store.conversationPreferences()
        XCTAssertEqual(prefs, ["level": "quiet"])
    }
}
