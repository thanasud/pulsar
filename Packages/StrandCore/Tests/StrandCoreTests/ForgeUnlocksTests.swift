import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

/// What Forge newly learned (Forge rounds, wave 2): "What works" per behaviour from the stored comparisons, the record
/// of capabilities that unlocked, the one announcement a day through the ledger, and what is still missing.
final class ForgeUnlocksTests: XCTestCase {
    typealias W = JournalWhatWorks
    typealias U = ForgeUnlocks
    let today = "2026-12-18"

    func row(_ id: String, outcome: String = "recovery", kind: String = "occurrence", window: String = "all",
             nWith: Int = 12, nWithout: Int = 30, delta: Double = -6, d: Double = -0.5, stage: String,
             shown: Bool = false, days: Int? = nil, side: String? = nil, unchanged: Bool = false) -> BehaviourEffectRow {
        BehaviourEffectRow(behaviourId: id, outcome: outcome, kind: kind, window: window, lag: 1, nWith: nWith,
                           nWithout: nWithout, delta: delta, cohensD: d, stage: stage, shown: shown,
                           daysToNextStage: days, needsSide: side, unchanged30: unchanged, computedDay: today)
    }

    // MARK: - What works per behaviour

    func testEachLoggedBehaviourGetsOneVerdictByTheEnginesOwnStages() {
        let all = [
            row("alcohol", outcome: "sleep_performance", stage: "clear", shown: true),
            row("alcohol", stage: "tendency", shown: false, days: 2, side: "with"),
            row("caffeine", d: -0.3, stage: "tendency", shown: true, days: 3, side: "with"),
            row("sauna", stage: "tendency", shown: false),
            row("magnesium", nWith: 2, stage: "collecting", days: 3, side: "with"),
            row("stretching", stage: "tendency", unchanged: true),
            // A feeling is an outcome, never a behaviour here.
            row("mood", stage: "clear", shown: true),
            // Only the body's outcomes count.
            row("reading", outcome: "energy", stage: "clear", shown: true),
        ]
        let s = W.summaries(effects: all, all: all, logged: ["vitaminD"])
        XCTAssertEqual(s.map(\.behaviourId), ["alcohol", "caffeine", "sauna", "stretching", "magnesium", "vitaminD"])
        XCTAssertEqual(s.map(\.verdict), [.clear, .tendency, .noDifference, .unchanged, .tooFew, .tooFew])
        // A result rests on the strongest shown comparison.
        XCTAssertEqual(s[0].row?.outcome, "sleep_performance")
        // Still collecting: the days the progress lines name, on their side.
        XCTAssertEqual(s[4].daysNeeded, 3)
        XCTAssertEqual(s[4].side, "with")
        // Logged but never compared: the first stage's days with it.
        XCTAssertEqual(s[5].daysNeeded, JournalEffectEngine.tendencyPairs)
        XCTAssertNil(s[5].row)
    }

    func testArchivedBehavioursAndFeelingsAreLeftOut() {
        let all = [row("alcohol", stage: "clear", shown: true), row("old", stage: "clear", shown: true)]
        let s = W.summaries(effects: all, all: all, logged: ["energy"], excluded: ["old"])
        XCTAssertEqual(s.map(\.behaviourId), ["alcohol"])
    }

    // MARK: - What holds

    func testAbilitiesFollowTheRulesThatShowThem() {
        let works = [W.Summary(behaviourId: "alcohol", verdict: .clear, row: row("alcohol", nWith: 8, stage: "clear")),
                     W.Summary(behaviourId: "sauna", verdict: .noDifference, row: row("sauna", stage: "tendency"))]
        let found = HiddenPatternRow(id: "p1", feature: "day.short_night", outcome: "hrv", lag: 1, condition: nil,
                                     effect: -4, standardized: -0.4, pairs: 11, p: 0.01, foundDay: "2026-11-01",
                                     forward: "[]", state: "confirmed", suggestable: true, computedDay: today)
        let checking = HiddenPatternRow(id: "p0", feature: "day.hard_day", outcome: "hrv", lag: 1, condition: nil,
                                        effect: -4, standardized: -0.4, pairs: 9, p: 0.01, foundDay: "2026-10-01",
                                        forward: "[]", state: "hypothesis", suggestable: true, computedDay: today)
        let felt = LivelyMoments.FeltSleep(answered: 12, poorNights: 5, restedNights: 6, poorMinutes: 380, restedMinutes: 450)
        let a = U.abilities(firstCharge: LifeEvents.FirstCharge(day: "2026-10-05", pct: 60, baselineNights: 4, floor: nil),
                            whatWorks: works, patterns: [checking, found], felt: felt)
        XCTAssertEqual(a.map(\.id), ["baseline", "whatWorks.alcohol", "pattern", "sleepComparison"])
        XCTAssertEqual(a.map(\.basis), [4, 8, 11, 11])
        XCTAssertEqual(a[1].aspect, "recovery")
        // A pattern only while the wearer shows patterns; a comparison only once both sides have their nights.
        let hidden = U.abilities(firstCharge: nil, whatWorks: [], patterns: nil,
                                 felt: LivelyMoments.FeltSleep(answered: 3, poorNights: 2, restedNights: 1,
                                                               poorMinutes: nil, restedMinutes: nil))
        XCTAssertTrue(hidden.isEmpty)
    }

    // MARK: - The record and the one announcement a day

    func ability(_ id: String, _ c: U.Capability = .whatWorks) -> U.Ability {
        U.Ability(id: id, capability: c, subject: c == .whatWorks ? id : nil, aspect: nil, basis: 8)
    }

    func testTheFirstReadRecordsWhatAlreadyHoldsWithoutAnnouncingIt() {
        let first = U.record([ability("whatWorks.alcohol")], into: [:], today: today, first: true)
        XCTAssertEqual(first["whatWorks.alcohol"]?.before, true)
        XCTAssertNil(U.toAnnounce(first, holding: ["whatWorks.alcohol"], today: today))
        // A later one is learned on its day and announced; the earlier record stays as it was.
        let later = U.record([ability("whatWorks.alcohol"), ability("whatWorks.sauna")], into: first,
                             today: "2026-12-20", first: false)
        XCTAssertEqual(later["whatWorks.alcohol"], first["whatWorks.alcohol"])
        XCTAssertEqual(later["whatWorks.sauna"]?.day, "2026-12-20")
        XCTAssertEqual(later["whatWorks.sauna"]?.before, false)
        XCTAssertEqual(U.toAnnounce(later, holding: ["whatWorks.alcohol", "whatWorks.sauna"], today: "2026-12-20")?.id,
                       "whatWorks.sauna")
    }

    func testAtMostOneADayOldestFirstAndNeverTheBaselineOrStaleNews() {
        var records = U.record([ability("whatWorks.b"), ability("pattern", .pattern), ability("baseline", .baseline)],
                               into: [:], today: "2026-12-16", first: false)
        records = U.record([ability("whatWorks.a")], into: records, today: "2026-12-17", first: false)
        let holding: Set<String> = ["whatWorks.a", "whatWorks.b", "pattern", "baseline"]
        // Oldest first; equal days by id.
        XCTAssertEqual(U.toAnnounce(records, holding: holding, today: today)?.id, "pattern")
        // Once one is said today, it keeps the day and nothing else is said.
        records["pattern"]?.announcedDay = today
        XCTAssertEqual(U.toAnnounce(records, holding: holding, today: today)?.id, "pattern")
        // The next day the next one, never the baseline (the first Charge says it).
        XCTAssertEqual(U.toAnnounce(records, holding: holding, today: "2026-12-19")?.id, "whatWorks.b")
        records["whatWorks.b"]?.announcedDay = "2026-12-19"
        records["whatWorks.a"]?.announcedDay = "2026-12-20"
        XCTAssertNil(U.toAnnounce(records, holding: holding, today: "2026-12-21"))
        // Something that stopped holding is not announced, nor anything learned too long ago.
        let fresh = U.record([ability("whatWorks.c")], into: [:], today: "2026-12-01", first: false)
        XCTAssertNil(U.toAnnounce(fresh, holding: [], today: "2026-12-02"))
        XCTAssertNotNil(U.toAnnounce(fresh, holding: ["whatWorks.c"], today: "2026-12-15"))
        XCTAssertNil(U.toAnnounce(fresh, holding: ["whatWorks.c"], today: "2026-12-16"))
    }

    func testTheAnnouncementFollowsTheDial() {
        let r = U.Record(ability("whatWorks.alcohol"), day: today, before: false)
        let c = U.candidate(r)
        XCTAssertEqual(c.kind, MomentumKind.learnedNew.rawValue)
        func admit(_ level: ConversationLedger.Level) -> ConversationLedger.Verdict {
            ConversationLedger.admit(c, entries: [], preferences: .init(level: level), today: today, now: 0)
        }
        XCTAssertEqual(admit(.companion), .speak)
        XCTAssertEqual(admit(.important), .silent(.dial))
        XCTAssertEqual(admit(.quiet), .silent(.dial))
        // A voice the wearer can switch on the dial page.
        XCTAssertTrue(ConversationVoices.catalogue.contains { $0.kind == c.kind && $0.switchable })
    }

    // MARK: - Not yet

    func testMissingSaysWhatTheSameRuleStillNeeds() {
        let works = [W.Summary(behaviourId: "magnesium", verdict: .tooFew, row: nil, daysNeeded: 3, side: "with"),
                     W.Summary(behaviourId: "coffee", verdict: .tooFew, row: nil, daysNeeded: 2, side: "without"),
                     W.Summary(behaviourId: "alcohol", verdict: .clear, row: row("alcohol", stage: "clear"))]
        let m = U.missing(whatWorks: works, patternHistoryDays: 100, patternFound: false)
        XCTAssertEqual(m.map(\.id), ["whatWorks.magnesium", "whatWorks.coffee", "pattern"])
        XCTAssertEqual(m.map(\.need), [.daysWith, .daysWithout, .historyDays])
        XCTAssertEqual(m.last?.count, HiddenPatterns.firstCutoffDays + 1 - 100)
        // With the history the first search needs, only "nothing held up yet" remains; a find, or patterns not
        // shown, say nothing.
        XCTAssertEqual(U.missing(whatWorks: [], patternHistoryDays: 400, patternFound: false).map(\.need), [.search])
        XCTAssertTrue(U.missing(whatWorks: [], patternHistoryDays: 400, patternFound: true).isEmpty)
        XCTAssertTrue(U.missing(whatWorks: [], patternHistoryDays: nil, patternFound: false).isEmpty)
        XCTAssertEqual(HiddenPatterns.daysUntilFirstSearch(historyDays: HiddenPatterns.firstCutoffDays + 1), 0)
    }

    // MARK: - Over the store

    func testAnnouncedOnceThroughTheLedgerAndKeptForTheDay() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "A", registeredWhoopIds: ["A"])
        let day1 = Date(timeIntervalSince1970: 1_797_580_800)  // 2026-12-18 08:00 UTC
        try await store.replaceBehaviourEffects([row("alcohol", stage: "clear", shown: true)])
        // The first look only records what already holds.
        let first = await U.announcement(reader: reader, now: day1, patternsShown: false)
        XCTAssertNil(first)
        let prefs = try await store.conversationPreferences()
        XCTAssertEqual(U.records(prefs)["whatWorks.alcohol"]?.before, true)

        // A new result, read after the check interval, is said once.
        try await store.replaceBehaviourEffects([row("alcohol", stage: "clear", shown: true),
                                                 row("sauna", stage: "tendency", shown: true)])
        let later = day1.addingTimeInterval(TimeInterval(U.checkSeconds + 60))
        let said = await U.announcement(reader: reader, now: later, patternsShown: false)
        XCTAssertEqual(said?.id, "whatWorks.sauna")
        // Read again the same day, it is the same one, without another read.
        let again = await U.announcement(reader: reader, now: later.addingTimeInterval(60), patternsShown: false)
        XCTAssertEqual(again?.id, "whatWorks.sauna")
        let entries = try await store.conversationEntries(fromDay: "2026-12-01")
        XCTAssertEqual(entries.filter { $0.kind == U.kind }.count, 1)

        // Put away, it stays away that day.
        await ConversationLedger.Book(store: store).putAway("\(U.kind).whatWorks.sauna")
        let away = await U.announcement(reader: reader, now: later.addingTimeInterval(120), patternsShown: false)
        XCTAssertNil(away)
    }
}
