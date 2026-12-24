import XCTest
import StrandCore
@testable import Strand

/// The shared core's list of languages. Pulsar's own picker offers English and Thai (`AppLanguageTests`).
final class AppLanguageCatalogTests: XCTestCase {

    /// "Follow the phone" is an affordance, not a language, so it has no entry and no autonym of its own.
    func testTheSystemChoiceIsNotALanguage() {
        XCTAssertNil(AppLanguageCatalog.language(tag: "system"))
        XCTAssertEqual(AppLanguage.system.autonym, "")
    }

    /// Every tag is one Foundation reads back unchanged, since it is stored, handed to
    /// `AppleLanguages`, and resolved by the coach. A tag the platform rewrites would break all three.
    func testEveryTagSurvivesTheRoundTripThroughFoundation() {
        for language in AppLanguageCatalog.offered {
            XCTAssertEqual(Locale(identifier: language.tag).identifier.replacingOccurrences(of: "_", with: "-"),
                           language.tag, "\(language.tag) is not the spelling Foundation keeps")
        }
    }
}
