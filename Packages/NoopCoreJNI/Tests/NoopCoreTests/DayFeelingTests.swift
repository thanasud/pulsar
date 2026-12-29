import Foundation
import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// Tagged answers under a coach note, and the feeling of the day they leave.
final class DayFeelingTests: XCTestCase {
    private func read(_ stored: String) -> String {
        let answer = ForgeCoachNotes.spokenAnswer(stored)
        return answer.words + "/" + (answer.feeling?.rawValue ?? "-")
    }

    func testReadingTheTag() {
        XCTAssertEqual(read("Feeling good [fresh]"), "Feeling good/fresh")
        XCTAssertEqual(read("Quite tired [TIRED]"), "Quite tired/tired")
        XCTAssertEqual(read("Getting ill [Sick]."), "Getting ill/sick")
        XCTAssertEqual(read("Rather rest"), "Rather rest/-")
        XCTAssertEqual(read("Rather rest [sleepy]"), "Rather rest/-")
        XCTAssertEqual(read("เหนื่อย [เหนื่อย]."), "เหนื่อย/-")
        XCTAssertEqual(read("Run [easy] today"), "Run [easy] today/-")
        XCTAssertEqual(read("[tired]"), "/tired")
    }

    func testAnAnswerEmptyWithoutItsTagIsNotOffered() {
        let split = ForgeCoachNotes.splitReplies("A short night.\nREPLIES: [tired] | Fine [fresh]")
        XCTAssertEqual(split.replies, ["Fine [fresh]"])
    }

    func testTheCoachIsToldWhatTheAppDid() {
        XCTAssertFalse(ForgeCoachNotes.inlineAnswerInstruction("Tired").contains("noted"))
        XCTAssertFalse(ForgeCoachNotes.inlineAnswerInstruction("Tired", easier: false).contains("easier now"))
        XCTAssertTrue(ForgeCoachNotes.inlineAnswerInstruction("Tired", easier: true).contains("easier now"))
    }

    func testAnAnswerStandsUnderTheNoteItWasTappedOn() {
        func note(_ text: String, _ replies: [String]) -> ChatMessage {
            ChatMessage(role: .assistant, text: text, origin: .afterWorkout, replies: replies)
        }
        func said(_ text: String) -> [ChatMessage] {
            [ChatMessage(role: .user, text: text), ChatMessage(role: .assistant, text: "Re: \(text)")]
        }
        let thread = said("Hello") + [note("Older", ["Tired today [tired]", "Good"])] + said("Why?")
            + [note("Newer", ["Good", "Later"])] + said("Tired today") + said("Good") + said("And now?")
        func questions(_ index: Int) -> [String] { ForgeTimeline.followUps(in: thread, of: index).map(\.question) }
        XCTAssertEqual(questions(2), ["Why?", "Tired today"])
        XCTAssertEqual(questions(5), ["Good", "And now?"])
        XCTAssertEqual(ForgeTimeline.followUps(in: thread, of: 2, skipping: [thread[4].id.uuidString]).map(\.answer), ["Re: Tired today"])
        XCTAssertTrue(ForgeCoachNotes.inlineAnswerInstruction("Good", to: "Newer").contains("your note \"Newer\" with: \"Good\""))
    }

    func testYesterdaysFeelingHasNoEffectToday() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let suite = "day-feeling-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Int(Date().timeIntervalSince1970)
        func reason() async -> AdviceReason {
            await TrainingGuidanceReader.read(reader: reader, days: [], options: .init(maxHR: 190, sex: "male"),
                                              now: now, defaults: defaults).advice.reason
        }
        DayFeelingStore.save(.tired, day: StoreReader.localDayKey(Date().addingTimeInterval(-86_400)), defaults: defaults)
        var got = await reason()
        XCTAssertNotEqual(got, .feltTired)
        let today = StoreReader.localDayKey(Date())
        DayFeelingStore.save(.tired, day: today, defaults: defaults)
        got = await reason()
        XCTAssertEqual(got, .feltTired)
        DayFeelingStore.save(.fresh, day: today, defaults: defaults)
        got = await reason()
        XCTAssertNotEqual(got, .feltTired)
    }
}
