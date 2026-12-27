import XCTest
@testable import StrandCore

/// The app's search in the reader's language: rows carry a title in that language and English search words.
final class SearchWordsTests: XCTestCase {
    /// A few rows as the phones index them, with German titles.
    private let rows: [[String]] = [
        ["Körper", "photos", "waist", "measurements", "blood pressure"],          // 0
        ["Energie", "calories", "kcal", "food", "eaten"],                         // 1
        ["Wasser", "hydration", "drink"],                                         // 2
        ["Wecker", "alarm", "wake", "nap"],                                       // 3
        ["Verbundene Geräte", "heart-rate sensor", "Garmin", "bpm"],              // 4
        ["Herzfrequenz teilen", "broadcast"],                                     // 5
        ["Gewicht", "weigh-in", "kg", "scale"],                                   // 6
    ]
    private func hits(_ query: String, _ language: String = "de") -> [Int] {
        SearchWords(query, language: language).hits(in: rows)
    }

    func testTheReportedGermanWordsFindTheirPages() {
        XCTAssertEqual(hits("Blutdruck"), [0])
        XCTAssertEqual(hits("Kalorien"), [1])
    }

    func testARaceIsFoundInEveryOfferedLanguage() {
        let race = [["Your page", "race", "competition", "marathon", "triathlon"]]
        for (language, word) in ["de": "Wettkampf", "es": "maratón", "fr": "semi-marathon", "it": "gara", "pl": "zawody", "pt-PT": "prova",
                                 "ru": "забег", "zh-Hans": "马拉松", "zh-Hant": "馬拉松", "en": "race"] {
            XCTAssertEqual(SearchWords(word, language: language).hits(in: race), [0], "\(language): \(word)")
        }
    }

    func testEveryOfferedLanguageFindsBloodPressureAndCalories() {
        let words = ["de": ("Blutdruck", "Kalorien"), "es": ("presión arterial", "calorías"), "fr": ("tension artérielle", "calories"),
                     "it": ("pressione arteriosa", "calorie"), "pl": ("ciśnienie", "kalorie"), "pt-PT": ("tensão arterial", "calorias"),
                     "ru": ("давление", "калории"), "zh-Hans": ("血压", "卡路里"), "zh-Hant": ("血壓", "熱量"), "en": ("bp", "calories")]
        for (language, pair) in words {
            XCTAssertTrue(hits(pair.0, language).contains(0), "\(language): \(pair.0)")
            XCTAssertTrue(hits(pair.1, language).contains(1), "\(language): \(pair.1)")
        }
    }

    func testCaseAccentsAndSpecialLettersAreIgnored() {
        XCTAssertEqual(hits("blutDRUCK"), [0])
        XCTAssertTrue(hits("calorias", "es").contains(1))
        XCTAssertTrue(hits("cisnienie", "pl").contains(0))
        XCTAssertTrue(hits("körper").contains(0))
        XCTAssertTrue(hits("korper").contains(0))
        XCTAssertTrue(SearchWords("masse", language: "de").matches(["Maße"]))
    }

    /// The list fills while typing in the app's language; in another language the word has to be complete, so an
    /// English reader's "res" does not bring up the Spanish "restaurar".
    func testTheStartOfAWordCountsInTheAppsLanguageOnly() {
        XCTAssertTrue(hits("Blutd").contains(0))
        XCTAssertFalse(hits("Bl", "de").contains(1))
        XCTAssertFalse(hits("Blutd", "en").contains(0))
        XCTAssertTrue(hits("Blutdruck", "en").contains(0))
        XCTAssertFalse(SearchWords("resta", language: "en").matches(["Backup"]))
        XCTAssertTrue(SearchWords("resta", language: "es").matches(["Backup"]))
    }

    /// "Puls" also finds the row whose German title says "Herzfrequenz".
    func testAWordFindsATitleThatUsesAnotherWordForTheSameThing() {
        XCTAssertTrue(hits("Puls").contains(5))
        XCTAssertTrue(hits("Puls").contains(4))
    }

    func testAWordInsideALongerPhraseAndSeveralWords() {
        XCTAssertTrue(hits("Blutdruck messen").contains(0))
        // Every word typed has to land: one that means nothing here rejects the row, unless the phrase names it.
        XCTAssertFalse(SearchWords("strap bicycle", language: "en").matches(["Strap", "live activity"]))
        XCTAssertTrue(SearchWords("live activity", language: "en").matches(["Strap", "live", "activity log"]))
    }

    /// A word from the table is never looked for in the middle of another one.
    func testATableWordDoesNotLandInsideAnotherWord() {
        // "spanie" and "sen" both mean sleep; "sen" also begins "sensor", which has nothing to do with it.
        XCTAssertFalse(SearchWords("spanie", language: "pl").matches(["Czujnik", "sensor"]))
        XCTAssertTrue(SearchWords("spanie", language: "pl").matches(["Sen"]))
    }

    func testNothingTypedKeepsEverythingAndNonsenseFindsNothing() {
        XCTAssertEqual(hits("  ").count, rows.count)
        XCTAssertTrue(hits("qwertyuiop").isEmpty)
        XCTAssertTrue(hits("Blutdrcuk").isEmpty)
    }

    func testEveryGroupHasWordsInEveryLanguageAndNoEmptyOnes() {
        XCTAssertGreaterThan(SearchWordTable.concepts.count, 60)
        for concept in SearchWordTable.concepts {
            XCTAssertEqual(concept.others.count, 8, concept.english[0])
            for words in [concept.english] + concept.others.values {
                XCTAssertFalse(words.isEmpty, concept.english[0])
                for word in words {
                    XCTAssertEqual(word, word.trimmingCharacters(in: .whitespaces), concept.english[0])
                    XCTAssertFalse(SearchWords.words(SearchWords.fold(word)).isEmpty, concept.english[0])
                }
            }
        }
    }
}
