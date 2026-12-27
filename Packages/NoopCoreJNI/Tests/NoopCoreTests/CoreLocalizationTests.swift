import Foundation
import StrandCore
import XCTest
@testable import NoopCore

/// The Android translation of text the shared code writes: the key must be the one Apple's String Catalog uses, and
/// the values must land where the translation puts them.
final class CoreLocalizationTests: XCTestCase {
    override func tearDown() {
        CoreLocalization.load(nil, language: nil)
        CoreLocalization.setConventions(region: nil, uses24Hour: nil)
        super.tearDown()
    }

    /// Foundation on Android answers `en_001` whatever the phone says, so the host's tag and region decide.
    func testTheLocaleOfCoreTextComesFromTheHost() {
        func locale(_ tag: String?, _ region: String?) -> Locale {
            CoreLocalization.load(nil, language: tag)
            CoreLocalization.setConventions(region: region, uses24Hour: nil)
            return CoreLocalization.locale
        }
        XCTAssertEqual(locale("de-DE", "DE").identifier, "de_DE")
        XCTAssertEqual(locale("de", "").decimalSeparator, ",", "no region is the language alone, not 001")
        XCTAssertEqual(locale("en-US", "US").decimalSeparator, ".")
        XCTAssertEqual(locale("zh-Hant-TW", "TW").language.maximalIdentifier, "zh-Hant-TW", "Foundation may shorten it to zh_TW")
        XCTAssertEqual(locale(nil, nil).identifier, "en")
        CoreLocalization.setConventions(region: "DE", uses24Hour: true)
        XCTAssertEqual(CoreLocalization.uses24Hour, true)
    }

    /// A format that names no locale takes the app's; one that names its own keeps it.
    func testUnnamedFormatsFollowTheAppAndNamedOnesStay() {
        XCTAssertEqual(CoreFormatLocale.resolved(.autoupdatingCurrent), AppLanguage.activeLocale)
        XCTAssertEqual(CoreFormatLocale.resolved(.autoupdatingCurrent, clock: true), AppClock.formattingLocale)
        XCTAssertEqual(CoreFormatLocale.resolved(Locale(identifier: "ja_JP")).identifier, "ja_JP")
        // Through shared code, where this module's overloads stand in front of Foundation's.
        let day = Date(timeIntervalSince1970: 1_798_000_000)
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(AppClock.formattingLocale)
        XCTAssertEqual(LongTermFormat.shortDate(day), style.format(day))
        XCTAssertEqual(HevyFormat.groupedKg(1_234), IntegerFormatStyle<Int>(locale: AppLanguage.activeLocale).format(1_234))
    }

    /// Foods are named in the host's language; German only where the host says so (discussion 70).
    func testTheFoodCatalogueFollowsTheHostsLanguage() {
        let saved = FoodCatalog.nameLanguage
        defer { FoodCatalog.nameLanguage = saved }
        CoreLocalization.load(nil, language: "en-US")
        XCTAssertEqual(FoodCatalog.nameLanguage, "en")
        CoreLocalization.load(nil, language: "de")
        XCTAssertEqual(FoodCatalog.nameLanguage, "de")
        CoreLocalization.load(nil, language: nil)
        XCTAssertEqual(FoodCatalog.nameLanguage, "en")
    }

    func testKeysMatchTheAppleCatalogForms() {
        let done = 2, total = 3
        let counted: AndroidLocalizedString = "\(done) of \(total) done"
        XCTAssertEqual(counted.key, "%lld of %lld done")
        let name = "Run"
        let named: AndroidLocalizedString = "“\(name)” measures the same kind of thing."
        XCTAssertEqual(named.key, "“%@” measures the same kind of thing.")
        let percent: AndroidLocalizedString = "Minutes at 40 to 80 % of your heart-rate reserve"
        XCTAssertEqual(percent.key, "Minutes at 40 to 80 % of your heart-rate reserve", "a literal keeps its % sign")
        let mixed: AndroidLocalizedString = "\(done) at 80 %"
        XCTAssertEqual(mixed.key, "%lld at 80 %%", "beside a value the % sign is escaped, as Apple does")
    }

    func testTranslationsFillValuesInOrderAndByPosition() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode([
            "%lld of %lld done": "%1$lld von %2$lld erledigt",
            "Week %lld/%lld on course": "%2$lld Ziele, %1$lld auf Kurs",
            "Needs %@ h a night from here": "Ab jetzt %@ h pro Nacht nötig",
            "Steps": "Schritte",
        ]).write(to: file)
        CoreLocalization.load(file, language: "de")
        let done = 2, total = 3
        XCTAssertEqual(AndroidLocalizedString("\(done) of \(total) done").resolved, "2 von 3 erledigt")
        XCTAssertEqual(AndroidLocalizedString("Week \(done)/\(total) on course").resolved, "3 Ziele, 2 auf Kurs")
        XCTAssertEqual(AndroidLocalizedString("Needs \("7.5") h a night from here").resolved, "Ab jetzt 7.5 h pro Nacht nötig")
        XCTAssertEqual(AndroidLocalizedString("Steps").resolved, "Schritte")
        XCTAssertEqual(AndroidLocalizedString("Not in the table \(done)").resolved, "Not in the table 2")
        CoreLocalization.load(nil, language: nil)
        XCTAssertEqual(AndroidLocalizedString("\(done) of \(total) done").resolved, "2 of 3 done")
    }

    /// The language is a fact the host supplies, and the coach's reply language reads it from here.
    ///
    /// It has to be held beside the table rather than derived from it: the table is keyed by English
    /// source text and carries nothing that says which language it holds, and on Android there is no
    /// bundle to ask. That gap is what let the coach answer a Spanish wearer in English while every
    /// line of UI around it was Spanish (reported 2026-11-22). English ships no table at all, so
    /// "no table" and "nobody told us" have to stay distinguishable.
    func testTheHostsLanguageIsKeptBesideTheTable() throws {
        XCTAssertNil(CoreLocalization.language, "nothing was named yet")
        CoreLocalization.load(nil, language: "en")
        XCTAssertEqual(CoreLocalization.language, "en", "English has no table and is still a named language")
        CoreLocalization.load(nil, language: "")
        XCTAssertNil(CoreLocalization.language, "an empty tag is not a language")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(["Steps": "Pasos"]).write(to: file)
        CoreLocalization.load(file, language: "es")
        XCTAssertEqual(CoreLocalization.language, "es")
        XCTAssertEqual(AndroidLocalizedString("Steps").resolved, "Pasos", "the table and the tag are one call")
        // What the coach then asks the model for. The resolver is shared with Apple, so this pins the
        // handover rather than the mapping, which `CoachLanguagePromptTests` covers language by language.
        XCTAssertEqual(
            CoachReplyLanguage.resolve(preferredLocalizations: [CoreLocalization.language ?? "en"]).englishName,
            "Spanish")
    }

    // MARK: - Texts that vary by number

    /// The CLDR category each language's rule gives a number, written out from CLDR `plurals.xml` rather than
    /// computed, so a slip in the rule shows here. Polish and Russian are the ones with few and many.
    func testThePluralRulesPickTheCLDRCategory() {
        let expected: [String: String] = [
            "en": "0:other 1:one 2:other 5:other 21:other 101:other 1000000:other",
            "de": "0:other 1:one 2:other 5:other 21:other 101:other 1000000:other",
            "fr": "0:one 1:one 2:other 5:other 21:other 101:other 1000000:many 2000000:many 1000001:other",
            "es": "0:other 1:one 2:other 5:other 21:other 101:other 1000000:many 2000000:many 1000001:other",
            "it": "0:other 1:one 2:other 5:other 21:other 101:other 1000000:many 2000000:many 1000001:other",
            "pt": "0:other 1:one 2:other 5:other 21:other 101:other 1000000:many 2000000:many 1000001:other",
            "pl": "0:many 1:one 2:few 3:few 4:few 5:many 10:many 11:many 12:many 13:many 14:many 15:many 20:many "
                + "21:many 22:few 24:few 25:many 101:many 102:few 111:many 112:many 114:many 122:few 1000000:many",
            "ru": "0:many 1:one 2:few 3:few 4:few 5:many 10:many 11:many 12:many 13:many 14:many 15:many 20:many "
                + "21:one 22:few 24:few 25:many 101:one 102:few 111:many 112:many 114:many 121:one 1000000:many "
                + "1000001:one",
            "zh": "0:other 1:other 2:other 5:other 21:other 1000000:other",
        ]
        XCTAssertEqual(Set(expected.keys), CorePluralRules.languages, "a rule for every language with a table")
        for (language, pairs) in expected {
            for pair in pairs.split(separator: " ") {
                let parts = pair.split(separator: ":")
                let n = UInt64(parts[0])!
                XCTAssertEqual(CorePluralRules.category(integer: n, language: language).rawValue, String(parts[1]),
                               "\(language) \(n)")
            }
        }
        // A negative number is read by its absolute value, a region or script subtag by its language.
        XCTAssertEqual(CorePluralRules.category(of: .int(-21), language: "ru-RU"), .one)
        XCTAssertEqual(CorePluralRules.category(of: .int(-1), language: "en"), .one)
        XCTAssertEqual(CorePluralRules.category(of: .uint(22), language: "pl_PL"), .few)
        XCTAssertEqual(CorePluralRules.category(of: .int(0), language: "pt-PT"), .other, "pt-PT, not Brazil's one")
        XCTAssertEqual(CorePluralRules.category(of: .int(1), language: nil), .one, "no language is English")
        // A fraction asks for v > 0: only French counts 0.5 and 1.5 as one; a whole-valued Double is a whole number.
        XCTAssertEqual(CorePluralRules.category(of: .double(1.5), language: "fr"), .one)
        XCTAssertEqual(CorePluralRules.category(of: .double(2.5), language: "fr"), .other)
        XCTAssertEqual(CorePluralRules.category(of: .double(1.5), language: "ru"), .other)
        XCTAssertEqual(CorePluralRules.category(of: .double(1.5), language: "en"), .other)
        XCTAssertEqual(CorePluralRules.category(of: .double(22), language: "pl"), .few)
        XCTAssertEqual(CorePluralRules.category(of: .text("1"), language: "en"), .other)
    }

    /// A table entry with plural forms, as `buildCoreLocalization` writes it beside the plain ones, reads the form
    /// the host's language picks for the text's number; the same entry under another language's rule picks
    /// another form. Plain entries read as they always did.
    func testAPluralEntryReadsTheFormTheLanguagePicks() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).l10n")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("""
        {"Steps": "Kroki",
         "%lld weeks in a row": {"few": "%lld tygodnie z rzędu", "many": "%lld tygodni z rzędu",
                                 "one": "%lld tydzień z rzędu", "other": "%lld tygodnia z rzędu"},
         "Consistency, %lld weeks": {"one": "Regularność, %lld tydzień", "other": "Regularność, %lld tygodnia"},
         "%lld notes": {"zero": "No notes", "one": "%lld note", "other": "%lld notes"},
         "%@: %lld days": {"one": "%1$@: %2$lld dzień", "other": "%1$@: %2$lld dni"}}
        """.utf8).write(to: file)
        func weeks(_ n: Int) -> String { AndroidLocalizedString("\(n) weeks in a row").resolved }

        CoreLocalization.load(file, language: "pl")
        XCTAssertEqual(AndroidLocalizedString("Steps").resolved, "Kroki", "a plain entry reads as before")
        XCTAssertEqual(weeks(1), "1 tydzień z rzędu")
        XCTAssertEqual(weeks(2), "2 tygodnie z rzędu")
        XCTAssertEqual(weeks(5), "5 tygodni z rzędu")
        XCTAssertEqual(weeks(12), "12 tygodni z rzędu")
        XCTAssertEqual(weeks(21), "21 tygodni z rzędu")
        XCTAssertEqual(weeks(22), "22 tygodnie z rzędu")
        XCTAssertEqual(AndroidLocalizedString("Consistency, \(5) weeks").resolved, "Regularność, 5 tygodnia",
                       "a category the catalogue left out reads the other form")
        XCTAssertEqual(AndroidLocalizedString("\("Run"): \(1) days").resolved, "Run: 1 dzień",
                       "the form follows the first number, not the first value")
        XCTAssertEqual(AndroidLocalizedString("\(0) notes").resolved, "No notes", "a zero form is used for 0")
        XCTAssertEqual(AndroidLocalizedString("\(2) notes").resolved, "2 notes")
        XCTAssertEqual(CoreLocalization.lookup("%lld weeks in a row"), "%lld tygodnia z rzędu",
                       "a reader without a number gets the other form")

        CoreLocalization.load(file, language: "ru")
        XCTAssertEqual(weeks(21), "21 tydzień z rzędu", "the host's language chooses the rule: 21 is one in Russian")
        XCTAssertEqual(weeks(0), "0 tygodni z rzędu")

        CoreLocalization.load(nil, language: nil)
        XCTAssertEqual(weeks(1), "1 weeks in a row", "no table, the English source as before")
    }

    /// Every plural form the Apple catalogues hold for a language the Android core ships is one that language's
    /// rule can pick, or reads exactly like the `other` form it then falls back to. Xcode offers a language only
    /// the categories its CLDR data gives it, so a form the rule here never reaches means the rule is wrong, and
    /// on Android that form would never show.
    func testEveryCataloguePluralFormIsOneTheRuleCanPick() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let catalogs = ["Strand/Resources/Localizable.xcstrings",
                        "Packages/StrandDesign/Sources/StrandDesign/Resources/Localizable.xcstrings",
                        "Strand/Resources/ScoreNames.xcstrings"]
        // Apple's localization against the Android table it fills, as in `buildCoreLocalization`.
        let languages = ["en": "en", "de": "de", "fr": "fr", "es": "es", "pt-PT": "pt", "pl": "pl", "it": "it",
                         "ru": "ru", "zh-Hans": "zh"]
        var reachable: [String: Set<String>] = [:]
        for language in Set(languages.values) {
            var categories: Set<String> = ["zero"]
            for n in UInt64(0)...1_000 { categories.insert(CorePluralRules.category(integer: n, language: language).rawValue) }
            for n: UInt64 in [1_000_000, 2_000_000, 1_000_001] {
                categories.insert(CorePluralRules.category(integer: n, language: language).rawValue)
            }
            for x in [0.5, 1.5, 2.5] { categories.insert(CorePluralRules.category(fraction: x, language: language).rawValue) }
            reachable[language] = categories
        }
        var checked = 0
        for catalog in catalogs {
            let data = try Data(contentsOf: root.appendingPathComponent(catalog))
            let strings = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"]
                as? [String: Any])
            for (key, entry) in strings {
                let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
                for (apple, language) in languages {
                    guard let plural = ((localizations[apple] as? [String: Any])?["variations"] as? [String: Any])?["plural"]
                        as? [String: Any] else { continue }
                    func value(_ category: String) -> String? {
                        ((plural[category] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                    }
                    XCTAssertNotNil(value("other"), "\(catalog) \(apple) \(key): no other form")
                    for category in plural.keys where !reachable[language, default: []].contains(category) {
                        XCTAssertEqual(value(category), value("other"),
                                       "\(catalog) \(apple) \(key): \(category) is never picked in \(language)")
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 400, "the catalogues were read")
    }
}
