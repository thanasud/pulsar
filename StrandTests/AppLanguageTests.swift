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
}
