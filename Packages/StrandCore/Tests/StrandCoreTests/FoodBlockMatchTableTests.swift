import XCTest
@testable import StrandCore
import WhoopStore

/// Realistic chat lines against the real bundled BLS (simulator test, 2026-12-16): each line must choose the right
/// food, must never be green without check values, must be green on the right food with its real BLS values, and
/// yellow with values that clearly differ. Wrong foods marked green (rice as a chocolate bar, butter as a rusk) are
/// the one outcome the matcher must never produce.
final class FoodBlockMatchTableTests: XCTestCase {
    /// A line as "Name | Suche: query | amount", and the BLS id it must choose; nil where the table holds no right
    /// food (the line must then not be sure).
    static let table: [(line: String, id: String?)] = [
        // The probe of 2026-12-16.
        ("Vollkornreis | Suche: Reis Vollkorn roh | 500 g | trocken", "C351000"),
        ("Vollkornreis | Suche: Vollkornreis | 500 g | trocken", "C351000"),
        ("Basmatireis | Suche: Basmati Reis | 300 g | trocken", "C352000"),
        ("Vollkornnudeln | Suche: Vollkornnudeln trocken | 500 g | trocken", "E510000"),
        ("Spaghetti | Suche: Spaghetti trocken | 500 g", "E401000"),
        ("Haferflocken | Suche: Haferflocken | 80 g", "C133000"),
        ("Rinderhack | Suche: Rinderhackfleisch roh | 500 g | roh", "U010100"),
        ("Hackfleisch gemischt | Suche: Hackfleisch gemischt roh | 500 g | roh", "U040100"),
        ("Lachs | Suche: Lachsfilet roh | 300 g | roh", "T410100"),
        ("Kartoffeln | Suche: Kartoffeln roh | 1000 g | roh", "K110100"),
        ("Süßkartoffel | Suche: Süßkartoffel roh | 600 g | roh", "K420100"),
        ("Brokkoli | Suche: Brokkoli roh | 400 g", "G312100"),
        ("Paprika rot | Suche: Paprika rot roh | 300 g", "G543100"),
        ("Tomaten passiert | Suche: Tomaten passiert | 500 g", "R161200"),
        ("Kidneybohnen | Suche: Kidneybohnen Dose abgetropft | 400 g", "H742902"),
        ("Kichererbsen | Suche: Kichererbsen gekocht | 400 g", "G770432"),
        ("Linsen rot | Suche: Rote Linsen trocken | 250 g | trocken", "H730000"),
        ("Quark | Suche: Magerquark | 500 g", "M713100"),
        ("Griechischer Joghurt | Suche: Griechischer Joghurt 10% | 200 g", "M141500"),
        ("Gouda | Suche: Gouda | 100 g", "M402400"),
        ("Feta | Suche: Feta | 150 g", "M012200"),
        ("Ei | Suche: Hühnerei | 300 g", "E111100"),
        ("Kochschinken | Suche: Kochschinken | 100 g", "W424000"),
        ("Speck | Suche: Speck gewürfelt | 100 g", nil),
        ("Butter | Suche: Butter | 20 g", "Q630000"),
        ("Rapsöl | Suche: Rapsöl | 15 g", "Q180000"),
        ("Knoblauch | Suche: Knoblauch roh | 10 g", "G490100"),
        ("Spinat | Suche: Blattspinat TK | 450 g", "G211200"),
        ("Erbsen | Suche: Erbsen TK | 300 g", "G760200"),
        ("Mais | Suche: Mais Dose | 140 g", "G570902"),
        ("Kokosmilch | Suche: Kokosmilch | 400 ml", "H154000"),
        ("Sahne | Suche: Schlagsahne 30% | 200 g", "M173800"),
        ("Milch | Suche: Milch 1,5% | 300 ml", "M111200"),
        ("Vollkornbrot | Suche: Vollkornbrot | 100 g", "B101000"),
        ("Tortilla | Suche: Weizentortilla | 120 g", "B783012"),
        ("Banane | Suche: Banane | 120 g", "F503100"),
        ("Erdnussbutter | Suche: Erdnussmus | 30 g", "H110800"),
        ("Putenbrust | Suche: Putenbrust roh | 600 g | roh", "V486100"),
        ("Thunfisch | Suche: Thunfisch im eigenen Saft | 150 g", "T121902"),
        ("Zucchini | Suche: Zucchini roh | 400 g", "G582100"),
        // More everyday lines.
        ("Hähnchenschenkel | Suche: Hähnchenschenkel roh | 800 g | roh", "V4A5100"),
        ("Rinderhüfte | Suche: Rinderhüfte roh | 400 g | roh", "U284100"),
        ("Tofu | Suche: Tofu | 200 g", "H861000"),
        ("Skyr | Suche: Skyr | 250 g", "M710100"),
        ("Hüttenkäse | Suche: Hüttenkäse | 200 g", "M711100"),
        ("Mozzarella light | Suche: Mozzarella light | 125 g", "M0A1000"),
        ("Parmesan | Suche: Parmesan | 40 g", "M306400"),
        ("Tomaten Dose | Suche: Tomaten Dose | 400 g", "G568900|G560900"),
        ("Zwiebel | Suche: Zwiebel roh | 160 g | roh", "G480100"),
        ("Karotte | Suche: Karotte roh | 200 g | roh", "G620100"),
        ("Gurke | Suche: Gurke roh | 300 g", "G520100"),
        ("Avocado | Suche: Avocado | 150 g", "F502100"),
        ("Apfel | Suche: Apfel | 180 g", "F110100"),
        ("Mandeln | Suche: Mandeln | 30 g", "H210100"),
        ("Walnüsse | Suche: Walnüsse | 30 g", "H120100"),
        ("Chiasamen | Suche: Chiasamen | 20 g", "H480100"),
        ("Honig | Suche: Honig | 20 g", "S120000"),
        ("Sojasauce | Suche: Sojasauce | 30 ml", "R143000"),
        ("Gemüsebrühe | Suche: Gemüsebrühe | 500 ml", "X416243"),
        ("Beeren | Suche: Beeren TK | 200 g", nil),
        // The state a line names picks the row: boiled, tinned, frozen.
        ("Reis | Suche: Reis gekocht | 250 g", "C352032"),
        ("Naturreis | Suche: Vollkornreis gekocht | 250 g", "C351032"),
        ("Nudeln | Suche: Nudeln gekocht | 250 g", "E401032"),
        ("Lachs | Suche: Lachs TK | 250 g", "T410200"),
        ("Kichererbsen | Suche: Kichererbsen Dose | 240 g", "H720902"),
        ("Bohnen | Suche: Bohnen grün TK | 300 g", "G710200"),
        ("Eier | Suche: Eier | 180 g", "E111100"),
    ]

    private func match(_ text: String, catalog: FoodCatalog, store: WhoopStore) async throws -> FoodBlockMatch.Result {
        let line = try XCTUnwrap(FoodBlockFormat.ingredient("- " + text), text)
        return await FoodBlockMatch.match(line, store: store, catalog: catalog)
    }

    private func expected(_ id: String?) -> [String] {
        (id ?? "").split(separator: "|").map { "bls:" + $0 }
    }

    /// "pro 100 g: …" from a food's values, scaled by `factor` and shifted by `shift` grams or kcal.
    private func checkText(_ food: FoodItem, factor: Double = 1, shift: Double = 0) -> String {
        func value(_ nutrient: FoodNutrient) -> String {
            let v = (food.per100g[nutrient] ?? 0) * factor + shift
            return String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
        }
        return "pro 100 g: \(value(.energyKcal)) kcal, \(value(.proteinG)) g Eiweiß, \(value(.fatG)) g Fett, "
            + "\(value(.carbsG)) g KH"
    }

    func testEveryLineChoosesTheRightFoodAndIsNeverGreenWithoutCheckValues() async throws {
        let catalog = try await FoodBlockMatchTests.catalog()
        let store = try await WhoopStore.inMemory()
        var failures: [String] = []
        for (text, id) in Self.table {
            let result = try await match(text, catalog: catalog, store: store)
            let chosen = result.item?.id ?? "-"
            if id != nil, !expected(id).contains(chosen) {
                failures.append("\(text) -> \(result.item?.name ?? "-") [\(chosen)], expected \(id!)")
            }
            if result.status == .sure {
                failures.append("\(text) is green without check values: \(result.item?.name ?? "-") [\(chosen)]")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    func testTheRealValuesMakeTheRightFoodGreenAndClearlyOtherValuesYellow() async throws {
        let catalog = try await FoodBlockMatchTests.catalog()
        let store = try await WhoopStore.inMemory()
        var failures: [String] = []
        for (text, id) in Self.table {
            guard let first = expected(id).first else { continue }
            let found = await catalog.item(id: first)
            let food = try XCTUnwrap(found, first)
            let agreeing = try await match(text + " | " + checkText(food), catalog: catalog, store: store)
            if !expected(id).contains(agreeing.item?.id ?? "") || agreeing.status != .sure {
                failures.append("\(text) with its values -> \(agreeing.item?.name ?? "-") [\(agreeing.item?.id ?? "-")] "
                                + "\(agreeing.status) \(agreeing.reasons)")
            }
            let differing = try await match(text + " | " + checkText(food, factor: 3, shift: 30), catalog: catalog, store: store)
            if differing.status != .check || !differing.reasons.contains(.checkDiffers) {
                failures.append("\(text) with other values -> \(differing.item?.name ?? "-") \(differing.status) "
                                + "\(differing.reasons)")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// The rice and pasta the matcher now chooses count as whole grain on the score.
    func testBrownRiceAndWholemealPastaAreWholeGrain() {
        XCTAssertEqual(FoodScore.blsWholeGrainShare(name: "reis unpoliert, roh", id: "bls:C351000"), 1)
        XCTAssertEqual(FoodScore.blsWholeGrainShare(name: "vollkornteigwaren eifrei, roh", id: "bls:E510000"), 1)
        XCTAssertEqual(FoodScore.blsWholeGrainShare(name: "reis poliert, roh", id: "bls:C352000"), 0)
        XCTAssertEqual(FoodScore.blsWholeGrainShare(name: "teigwaren eifrei, roh", id: "bls:E401000"), 0)
    }

    /// Each chat word the synonym table rewrites reaches its BLS row.
    func testEverySynonymReachesItsRow() async throws {
        let catalog = try await FoodBlockMatchTests.catalog()
        let store = try await WhoopStore.inMemory()
        var failures: [String] = []
        for synonym in FoodBlockMatch.synonyms {
            let query = synonym.from.joined(separator: " ")
            let result = try await match("\(query) | Suche: \(query) | 100 g", catalog: catalog, store: store)
            if result.item?.id != "bls:" + synonym.id {
                failures.append("\(query) -> \(result.item?.name ?? "-") [\(result.item?.id ?? "-")], expected \(synonym.id)")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }
}
