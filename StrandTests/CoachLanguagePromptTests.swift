import XCTest
import StrandCore
@testable import Strand

/// Nothing in `systemPrompt` used to say what language to reply in, so the coach defaulted to English
/// regardless of the app's own (fully localized) language — a user running NOOP in German or Japanese
/// still got English chat replies, check-ins and briefs. `languageClause` closes that: it names the
/// app's current UI language (from the bundle's resolved preferred localization) and rides every
/// user-visible completion, universal like the citation/voice clauses.
@MainActor
final class CoachLanguagePromptTests: XCTestCase {

    private func makeEngine() -> AICoachEngine {
        UserDefaults.standard.removeObject(forKey: AICoachEngine.systemPromptKey)
        UserDefaults.standard.removeObject(forKey: CoachPersona.defaultsKey)
        UserDefaults.standard.removeObject(forKey: CoachChatPrefs.replyLanguageKey)
        return AICoachEngine(repo: Repository(deviceId: "test-language-clause-\(UUID().uuidString)"))
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: AICoachEngine.systemPromptKey)
        UserDefaults.standard.removeObject(forKey: CoachPersona.defaultsKey)
        UserDefaults.standard.removeObject(forKey: CoachChatPrefs.replyLanguageKey)
        super.tearDown()
    }

    func testLanguageClauseWithoutOverrideFollowsLatestMessageAndAppLanguageFallback() {
        let engine = makeEngine()
        let expected = CoachReplyLanguage.current
        XCTAssertFalse(expected.strict)
        XCTAssertTrue(engine.languageClause.contains(expected.englishName))
        XCTAssertTrue(engine.languageClause.contains(expected.identifier))
        XCTAssertTrue(engine.languageClause.contains("latest chat message"))
        XCTAssertTrue(engine.languageClause.contains("coaching briefs"))
        XCTAssertTrue(engine.languageClause.contains("tool's arguments"))
        XCTAssertTrue(engine.languageClause.contains("never translated"))
        XCTAssertFalse(engine.languageClause.contains("Do not switch languages"))
    }

    func testLanguageClauseWithOverrideUsesStrictContract() {
        let engine = makeEngine()
        UserDefaults.standard.set("de", forKey: CoachChatPrefs.replyLanguageKey)
        let current = CoachReplyLanguage.current
        XCTAssertTrue(current.strict)
        XCTAssertEqual(current.identifier, "de")
        XCTAssertEqual(current.englishName, "German")
        XCTAssertTrue(engine.languageClause.contains("Always reply in German (de)"))
        XCTAssertTrue(engine.languageClause.contains("Do not switch languages"))
        XCTAssertTrue(engine.languageClause.contains("tool's arguments"))
        XCTAssertTrue(engine.languageClause.contains("never translated"))
    }

    func testLanguageClauseIsPresentInBothToolModes() {
        let withTools = makeEngine()
        withTools.provider = .anthropic; withTools.dataConsent = true
        XCTAssertTrue(withTools.toolCallingActive)
        XCTAssertTrue(withTools.systemPrompt.contains(withTools.languageClause))

        let withoutTools = makeEngine()
        withoutTools.provider = .custom; withoutTools.dataConsent = true
        XCTAssertFalse(withoutTools.toolCallingActive)
        XCTAssertTrue(withoutTools.systemPrompt.contains(withoutTools.languageClause))
    }

    /// Same hole the tool/citation/voice clauses were already pinned against: a custom `ai.systemPrompt`
    /// override must not silently drop a universal clause that's appended in `systemPrompt`, not baked
    /// into `defaultSystemPrompt`.
    func testLanguageClauseSurvivesACustomSystemPromptOverride() {
        let engine = makeEngine()
        engine.provider = .anthropic; engine.dataConsent = true
        engine.customSystemPrompt = "Be brief."
        XCTAssertTrue(engine.systemPrompt.contains("Be brief."), "premise: the override is in effect")
        XCTAssertTrue(engine.systemPrompt.contains(engine.languageClause),
                      "a custom prompt must not silently drop the reply-language instruction")
    }

    /// Regression nail: the default prompt text itself must never hardcode a language, so the single
    /// `languageClause` insertion stays the only place that decides it.
    func testTheDefaultPromptTextItselfNeverMentionsAReplyLanguage() {
        XCTAssertFalse(AICoachEngine.defaultSystemPrompt.lowercased().contains("reply in"),
                       "the reply-language instruction belongs in languageClause, not the default prompt")
    }

    func testAppleUpstreamLanguageMatrixAndFallbacks() {
        let cases: [([String], String)] = [
            (["en"], "en"),
            (["de-DE"], "de"),
            (["es-MX"], "es"),
            (["fr-CA"], "fr"),
            (["it-IT"], "it"),
            (["pt-PT"], "pt-PT"),
            (["ru-RU"], "ru"),
            (["zh-Hans-CN"], "zh-Hans"),
            (["zh-TW"], "zh-Hant"),
            (["th"], "th"),
            (["th-TH"], "th"),
            (["ja-JP"], "en"),
            (["pt-BR"], "en"),
            ([], "en"),
        ]
        for (preferred, expected) in cases {
            XCTAssertEqual(CoachReplyLanguage.resolve(preferredLocalizations: preferred).identifier,
                           expected, "\(preferred)")
        }
    }

    func testLanguageClauseIsTheFinalUniversalInstruction() {
        let engine = makeEngine()
        engine.customSystemPrompt = "Réponds toujours en français."
        XCTAssertTrue(engine.systemPrompt.hasSuffix(engine.languageClause))
        XCTAssertEqual(engine.systemPrompt.components(separatedBy: engine.languageClause).count - 1, 1)
    }

    /// Every language Settings offers has to be one the coach can answer in.
    ///
    /// The gate that was missing. `CoachReplyLanguage` described its set as mirroring the upstream
    /// String Catalog, so nothing failed when this fork added Polish to `AppLanguage`: Settings offered
    /// it, the UI was translated, and the coach quietly fell through to English. A language added here
    /// now fails this test until the coach knows it, which is the point — the app's own list is the
    /// authority, and it is the thing that changes.
    func testEveryLanguageTheAppOffersIsOneTheCoachCanAnswerIn() {
        for language in AppLanguageCatalog.offered {
            let resolved = CoachReplyLanguage.resolve(preferredLocalizations: [language.tag])
            guard language.tag != "en" else {
                XCTAssertEqual(resolved.identifier, "en")
                continue
            }
            XCTAssertNotEqual(
                resolved.identifier, "en",
                "the app offers \(language.tag), and the coach would answer in English")
            // Same language, region or script left to the resolver: the generic "zh" is answered in
            // Simplified, which is the catalogue it resolves to as well.
            XCTAssertEqual(resolved.identifier.prefix(2), language.tag.prefix(2),
                           "\(language.tag) is answered in \(resolved.identifier)")
            // And the model is told the language by the name the core gives it, so the instruction and
            // the picker cannot name the same language two ways.
            XCTAssertEqual(resolved.englishName, language.englishName, language.tag)
        }
    }

    func testThaiResolvesToThaiInCoachPickerWithoutJoiningAppLanguageCatalog() {
        let th = CoachReplyLanguage.resolve(preferredLocalizations: ["th"])
        XCTAssertEqual(th.identifier, "th")
        XCTAssertEqual(th.englishName, "Thai")

        let thRegion = CoachReplyLanguage.resolve(preferredLocalizations: ["th-TH"])
        XCTAssertEqual(thRegion.identifier, "th")
        XCTAssertEqual(thRegion.englishName, "Thai")

        XCTAssertEqual(CoachReplyLanguage.resolve(preferredLocalizations: ["ja-JP"]).identifier, "en")
        XCTAssertTrue(CoachChatPrefs.replyLanguageChoices.contains("th"))
        XCTAssertFalse(AppLanguageCatalog.offered.contains { $0.tag == "th" })
    }

    func testCardAnalysisUsesTheSameStrictLanguageContract() {
        let language = CoachReplyLanguage(identifier: "de", englishName: "German")
        let prompt = AICoachEngine.cardAnalysisSystem(persona: .friend, replyLanguage: language)
        XCTAssertTrue(prompt.hasSuffix(language.promptClause))
        XCTAssertTrue(prompt.contains("Do not switch languages"))
    }

    func testClockLineAndProposalDateIgnoreThaiBuddhistCalendar() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = utc
        let expectedDate = try XCTUnwrap(gregorian.date(from: DateComponents(
            year: 2026, month: 12, day: 24, hour: 8, minute: 30)))

        var thaiBuddhist = Calendar(identifier: .buddhist)
        thaiBuddhist.locale = Locale(identifier: "th_TH@calendar=buddhist")
        thaiBuddhist.timeZone = utc

        let line = AICoachEngine.clockLine(now: expectedDate, calendar: thaiBuddhist)
        XCTAssertEqual(line, "Right now: Thursday, 2026-12-24, morning.")

        let parsed = try XCTUnwrap(AICoachEngine.parseProposalDate(
            dayKey: "2026-12-24", time: "08:30", calendar: thaiBuddhist))
        XCTAssertEqual(parsed, expectedDate)
    }
}
