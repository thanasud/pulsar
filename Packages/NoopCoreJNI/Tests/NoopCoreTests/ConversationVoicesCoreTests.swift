import XCTest
import StrandCore
@testable import WhoopStore
@testable import NoopCore

/// The voices page as Android reads it (op `conversation.voices`, plan "lebendig"): the JSON shape the Kotlin wrapper
/// parses, the words, and the switches and pause written back through `conversation.setVoice` / `conversation.pause`.
final class ConversationVoicesCoreTests: XCTestCase {
    private func object(_ json: String?) throws -> [String: Any] {
        let data = try XCTUnwrap(json?.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testThePageShapeTheWrapperParses() async throws {
        let store = try await WhoopStore.inMemory()
        let today = "2026-12-17"
        _ = await ConversationLedger.Book(store: store).ask(
            ConversationLedger.Candidate(id: "morningTalk.\(today)", kind: "morningTalk", topic: "night", moment: .morning,
                                         channel: .card), today: today, now: 1)
        let page = try object(await CoreConversation.run("conversation.voices", args: ["today": today, "now": 10],
                                                         store: store))
        XCTAssertEqual(page["level"] as? String, "companion")
        XCTAssertNil(page["pausedUntil"] as? Int)
        let voices = try XCTUnwrap(page["voices"] as? [[String: Any]])
        XCTAssertEqual(voices.map { $0["kind"] as? String }, ConversationVoices.catalogue.map(\.kind).filter { !["coach-note", "sync-reminder"].contains($0) },
                       "a voice Android has no sender for is not on its page")
        let talk = try XCTUnwrap(voices.first)
        XCTAssertEqual(talk["name"] as? String, "Morning talk")
        XCTAssertEqual(talk["line"] as? String, "Asks how you slept and says what the night was")
        XCTAssertEqual(talk["state"] as? String, "on")
        XCTAssertEqual(talk["stateTitle"] as? String, "On")
        XCTAssertEqual(talk["lastDay"] as? String, today)
        XCTAssertEqual(talk["last"] as? String, "Last: today")
        XCTAssertEqual(voices[1]["last"] as? String, "Has not spoken yet")
        let illness = try XCTUnwrap(voices.first { $0["kind"] as? String == "illness" })
        XCTAssertEqual(illness["state"] as? String, "alwaysOn")
        XCTAssertNil(illness["last"] as? String, "an urgent voice never claims it has not spoken")
    }

    func testSwitchesAndPauseWriteThroughTheBook() async throws {
        let store = try await WhoopStore.inMemory()
        let set = try object(await CoreConversation.run("conversation.setVoice",
                                                        args: ["kind": "workoutMoment", "state": "rarer"], store: store))
        XCTAssertEqual(set["ok"] as? Bool, true)
        _ = await CoreConversation.run("conversation.pause", args: ["on": true, "now": 1_000], store: store)
        var page = try object(await CoreConversation.run("conversation.voices", args: ["now": 2_000], store: store))
        XCTAssertEqual(page["pausedUntil"] as? Int, ConversationVoices.pauseEnd(now: 1_000))
        XCTAssertNotNil(page["paused"] as? String)
        let moment = try XCTUnwrap((page["voices"] as? [[String: Any]])?.first { $0["kind"] as? String == "workoutMoment" })
        XCTAssertEqual(moment["state"] as? String, "rarer")
        _ = await CoreConversation.run("conversation.pause", args: ["on": false], store: store)
        page = try object(await CoreConversation.run("conversation.voices", args: ["now": 2_000], store: store))
        XCTAssertNil(page["pausedUntil"] as? Int)
        let bad = try object(await CoreConversation.run("conversation.setVoice", args: ["kind": "illness"], store: store))
        XCTAssertEqual(bad["ok"] as? Bool, false)
    }
}
