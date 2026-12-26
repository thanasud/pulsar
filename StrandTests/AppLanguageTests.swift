import XCTest
@testable import Strand

final class AppLanguageTests: XCTestCase {
    func testUnknownStoredValueFallsBackToSystem() {
        XCTAssertEqual(AppLanguage.resolve("unsupported"), .system)
    }

    func testPulsarOffersEnglishAndThai() {
        XCTAssertEqual(AppLanguage.allCases, [.system, .english, .thai])
        XCTAssertEqual(AppLanguage.resolve("th"), .thai)
        XCTAssertEqual(AppLanguage.resolve("de"), .system, "a language chosen in an older build follows the phone")
    }

    func testExplicitLanguageWritesAndSystemRemovesAppleOverride() throws {
        let suiteName = "AppLanguageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        AppLanguage.apply(AppLanguage.thai.rawValue, defaults: defaults)
        // Read the suite's OWN persisted domain here for the same reason the removal check below does,
        // plus one specific to this fork: the Strand test scheme pins `language: en` (project.yml), so
        // the test host launches with `-AppleLanguages (en)` in NSArgumentDomain — which outranks any
        // suite domain. `stringArray(forKey:)` would answer "en" no matter what `apply` wrote.
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?["AppleLanguages"] as? [String], ["th"])

        AppLanguage.apply(AppLanguage.system.rawValue, defaults: defaults)
        // Read the suite's OWN persisted domain, not object(forKey:): the latter falls through to
        // NSGlobalDomain, where a CI runner (and most devices) has AppleLanguages set to the system
        // language — so the app-override removal must be checked against this suite alone.
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLanguages"])
    }

    func testGregorianOverrideForEnglishInThailandOnly() {
        XCTAssertEqual(AppLanguage.overriddenLocaleIdentifier(language: "en", region: "TH", calendar: .buddhist),
                       "en_TH@calendar=gregorian")
        XCTAssertNil(AppLanguage.overriddenLocaleIdentifier(language: "th", region: "TH", calendar: .buddhist))
        XCTAssertNil(AppLanguage.overriddenLocaleIdentifier(language: "en", region: "US", calendar: .gregorian))
    }

    func testProcessLocaleFollowsTheGlobalIdentifier() throws {
        let suiteName = "AppLanguageTests.locale.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        AppLanguage.applyProcessLocale(defaults: defaults, globalIdentifier: "en_TH@calendar=buddhist", appLanguage: "en")
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?["AppleLocale"] as? String,
                       "en_TH@calendar=gregorian")

        AppLanguage.applyProcessLocale(defaults: defaults, globalIdentifier: "th_TH", appLanguage: "en")
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?["AppleLocale"] as? String,
                       "en_TH@calendar=gregorian")

        AppLanguage.applyProcessLocale(defaults: defaults, globalIdentifier: "th_TH", appLanguage: "th")
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLocale"])

        AppLanguage.applyProcessLocale(defaults: defaults, globalIdentifier: "en_US", appLanguage: "en")
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLocale"])
    }

    func testHydrationDayKeyStaysGregorianUnderABuddhistCalendar() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(secondsFromGMT: 0)!
        let wearing = DateFormatter()
        wearing.calendar = buddhist
        wearing.locale = Locale(identifier: "en_US_POSIX")
        wearing.timeZone = TimeZone(secondsFromGMT: 0)
        wearing.dateFormat = "yyyy-MM-dd"
        let asBuddhist = wearing.date(from: "2026-12-26")
        let parsed = try XCTUnwrap(HydrationView.dayKeyParser.date(from: "2026-12-26"))
        XCTAssertNotEqual(parsed, asBuddhist)
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone.current
        let parts = gregorian.dateComponents([.year, .month, .day], from: parsed)
        XCTAssertEqual([parts.year, parts.month, parts.day], [2026, 12, 26])
    }
}
