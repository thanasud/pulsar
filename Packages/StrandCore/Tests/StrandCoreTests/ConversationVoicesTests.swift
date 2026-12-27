import XCTest
import WhoopStore
@testable import StrandCore

/// The voices page "How much should Forge say?" (plan "lebendig"): switches, last sayings and the writes behind them.
final class ConversationVoicesTests: XCTestCase {
    typealias V = ConversationVoices
    typealias L = ConversationLedger
    let today = "2026-12-17"

    func entry(_ id: String, kind: String, day: String) -> ConversationEntryRow {
        ConversationEntryRow(id: id, kind: kind, topic: "t", moment: "morning", channel: "card", day: day, saidAt: 0)
    }

    func row(_ rows: [V.Row], _ kind: String) -> V.Row? { rows.first { $0.kind == kind } }

    func testTheCatalogueNamesTheVoicesThatAskTheLedger() {
        let kinds = V.catalogue.map(\.kind)
        XCTAssertEqual(Set(kinds).count, kinds.count, "one row per voice")
        for kind in ["morningTalk", "workoutMoment", "morning-letter", "evening-letter", "morningAdvice"] {
            XCTAssertTrue(V.catalogue.contains { $0.kind == kind && $0.switchable }, kind)
        }
        XCTAssertTrue(V.catalogue.filter { !$0.switchable }.map(\.kind).contains("illness"))
        // Switchable voices come first, the urgent ones after them.
        let firstUrgent = V.catalogue.firstIndex { !$0.switchable }!
        XCTAssertTrue(V.catalogue[firstUrgent...].allSatisfy { !$0.switchable })
    }

    func testStatesFollowThePreferencesOffWinsOverRarer() {
        let p = L.Preferences(voicesOff: ["morningTalk", "illness"], voicesRarer: ["morningTalk", "workoutMoment"])
        let rows = V.rows(preferences: p, entries: [])
        XCTAssertEqual(row(rows, "morningTalk")?.state, .off)
        XCTAssertEqual(row(rows, "workoutMoment")?.state, .rarer)
        XCTAssertEqual(row(rows, "morning-letter")?.state, .on)
        // An urgent voice has no switch, whatever is stored.
        XCTAssertEqual(row(rows, "illness")?.state, .alwaysOn)
        XCTAssertEqual(rows.map(\.kind), V.catalogue.map(\.kind))
    }

    func testLastSaidIsTheNewestDayOfAnyOfTheVoicesKinds() {
        let entries = [entry("morningTalk.2026-12-10", kind: "morningTalk", day: "2026-12-10"),
                       entry("morningTalk.2026-12-16", kind: "morningTalk", day: "2026-12-16"),
                       entry("battery.1", kind: "battery-bedtime", day: "2026-12-12"),
                       entry("battery.2", kind: "battery-critical", day: "2026-12-14")]
        let rows = V.rows(preferences: .init(), entries: entries)
        XCTAssertEqual(row(rows, "morningTalk")?.lastDay, "2026-12-16")
        XCTAssertEqual(row(rows, "battery")?.lastDay, "2026-12-14")
        XCTAssertNil(row(rows, "workoutMoment")?.lastDay)
    }

    func testWritesSetOneSwitchAndNeverAnUrgentOne() {
        func pairs(_ w: [(key: String, value: String?)]) -> [String] { w.map { "\($0.key)=\($0.value ?? "nil")" } }
        XCTAssertEqual(pairs(V.writes(kind: "morningTalk", state: .off)),
                       ["voice.off.morningTalk=1", "voice.rarer.morningTalk=nil"])
        XCTAssertEqual(pairs(V.writes(kind: "morningTalk", state: .rarer)),
                       ["voice.off.morningTalk=nil", "voice.rarer.morningTalk=1"])
        XCTAssertEqual(pairs(V.writes(kind: "morningTalk", state: .on)),
                       ["voice.off.morningTalk=nil", "voice.rarer.morningTalk=nil"])
        XCTAssertTrue(V.writes(kind: "illness", state: .off).isEmpty)
        XCTAssertTrue(V.writes(kind: "notOnThePage", state: .off).isEmpty)
        XCTAssertTrue(V.writes(kind: "morningTalk", state: .alwaysOn).isEmpty)
    }

    func testRarerIsOfferedOnlyWhereItCanBeKept() {
        let journal = NotificationVoice.journal.rawValue
        XCTAssertTrue(V.writes(kind: journal, state: .rarer).isEmpty)
        XCTAssertFalse(V.writes(kind: journal, state: .off).isEmpty)
        let rows = V.rows(preferences: L.Preferences(voicesRarer: [journal, "morningTalk"]), entries: [])
        XCTAssertEqual(row(rows, journal)?.state, .on, "a rarer left from before reads as on")
        XCTAssertEqual(row(rows, journal)?.offersRarer, false)
        XCTAssertEqual(row(rows, "morningTalk")?.state, .rarer)
        XCTAssertEqual(row(rows, "morningTalk")?.offersRarer, true)
        for voice in [NotificationVoice.windDown, .food, .weight, .trainingPlan, .coachCheckIn, .cycle] {
            XCTAssertEqual(row(rows, voice.rawValue)?.offersRarer, false, voice.rawValue)
        }
        XCTAssertEqual(row(rows, "illness")?.offersRarer, false)
    }

    func testAPauseShowsOnlyWhileItRuns() {
        XCTAssertEqual(V.pauseEnd(now: 100), 100 + 7 * 86_400)
        XCTAssertEqual(V.activePause(L.Preferences(pausedUntil: 500), now: 400), 500)
        XCTAssertNil(V.activePause(L.Preferences(pausedUntil: 500), now: 500))
        XCTAssertNil(V.activePause(L.Preferences(), now: 0))
    }

    func testTheBookRoundTripsTheSwitchesTheLedgerReads() async throws {
        let store = try await WhoopStore.inMemory()
        let book = L.Book(store: store)
        let spoke = await book.ask(L.Candidate(id: "workoutMoment.1", kind: "workoutMoment", topic: "workout",
                                               moment: .afterWorkout, channel: .card), today: today, now: 1)
        XCTAssertEqual(spoke, .speak)
        await book.setVoice("morningTalk", state: .rarer)
        await book.setVoice("illness", state: .off)
        await book.pauseForAWeek(now: 1_000)
        // While paused, a voice that is only nice to know stays silent.
        let paused = await book.peek(L.Candidate(id: "morningTalk.\(today)", kind: "morningTalk", topic: "night",
                                                 moment: .morning, channel: .card), today: today, now: 2_000)
        XCTAssertEqual(paused, .silent(.paused))
        var page = await book.voicesPage(today: today, now: 2_000)
        XCTAssertEqual(page.level, .companion)
        XCTAssertEqual(page.pausedUntil, V.pauseEnd(now: 1_000))
        XCTAssertEqual(row(page.rows, "morningTalk")?.state, .rarer)
        XCTAssertEqual(row(page.rows, "illness")?.state, .alwaysOn)
        XCTAssertEqual(row(page.rows, "workoutMoment")?.lastDay, today)
        // The ledger reads what the page wrote: off silences the voice.
        await book.setVoice("morningTalk", state: .off)
        await book.pause(until: nil)
        let prefs = await book.preferences()
        XCTAssertTrue(prefs.voicesOff.contains("morningTalk"))
        XCTAssertFalse(prefs.voicesRarer.contains("morningTalk"))
        XCTAssertFalse(prefs.voicesOff.contains("illness"))
        page = await book.voicesPage(today: today, now: 2_000)
        XCTAssertNil(page.pausedUntil)
        XCTAssertEqual(row(page.rows, "morningTalk")?.state, .off)
    }
}
