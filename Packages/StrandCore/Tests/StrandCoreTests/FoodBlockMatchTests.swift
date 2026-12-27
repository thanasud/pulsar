import XCTest
@testable import StrandCore
import WhoopStore

/// Which food each line of a food block is, against the real bundled BLS (plan "Topf aus Zutaten", Q4, Q5, Q6, N3).
/// No coach anywhere: the match must work without one.
final class FoodBlockMatchTests: XCTestCase {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("food-block-\(UUID().uuidString)")
    static var prepared: FoodCatalog?

    static func catalog() async throws -> FoodCatalog {
        if let prepared { return prepared }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let catalog = FoodCatalog(directory: directory)
        try await catalog.prepareBundled()
        prepared = catalog
        return catalog
    }

    override class func tearDown() {
        // Other suites share this catalogue: forget it with its folder, so the next caller prepares it again.
        prepared = nil
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func line(_ text: String) throws -> FoodBlock.Line {
        try XCTUnwrap(FoodBlockFormat.ingredient(text), text)
    }

    private func match(_ text: String, own: [CustomFood] = []) async throws -> FoodBlockMatch.Result {
        let store = try await WhoopStore.inMemory()
        for food in own { _ = try await store.saveCustomFood(food) }
        return await FoodBlockMatch.match(try line(text), store: store, catalog: try await Self.catalog())
    }

    // MARK: Own products first

    func testAnOwnProductComesBeforeTheTableAndIsSure() async throws {
        let pudding = CustomFood(id: "own:pudding", name: "High Protein Pudding Schoko", brand: "Ehrmann",
                                 barcode: "4002334113452", per100g: ["energy_kcal": 75, "protein_g": 10],
                                 origin: .label, createdAt: 1, updatedAt: 1)
        let result = try await match("- High Protein Pudding Schoko | Suche: Pudding Schokolade | 200 g | Marke: Ehrmann | pro 100 g: 75 kcal",
                                     own: [pudding])
        XCTAssertEqual(result.item?.id, "own:pudding")
        XCTAssertEqual(result.status, .sure)
        XCTAssertEqual(result.reasons, [.ownProduct])
    }

    /// An own product found by its name is only sure when nothing the line states contradicts it (review finding 3):
    /// figures are left out of the name search, so "Milch 3,5 % Fett" finds an own "Milch 1,5 % Fett".
    func testAnOwnMilkWithAnotherFatFigureIsOneToCheck() async throws {
        let milk = CustomFood(id: "own:milk15", name: "Milch 1,5 % Fett", per100g: ["energy_kcal": 47, "fat_g": 1.5],
                              origin: .label, createdAt: 1, updatedAt: 1)
        let result = try await match("- Milch 3,5 % Fett | Suche: Vollmilch 3,5 % Fett | 200 ml", own: [milk])
        XCTAssertEqual(result.status, .check)
        XCTAssertTrue(result.reasons.contains(.figuresDiffer), "\(result.reasons)")
    }

    /// With both milks kept, the one whose figure the line names is chosen and sure.
    func testTheOwnProductWithTheNamedFigureWins() async throws {
        let low = CustomFood(id: "own:milk15", name: "Milch 1,5 % Fett", per100g: ["energy_kcal": 47, "fat_g": 1.5],
                             origin: .label, createdAt: 1, updatedAt: 1)
        let full = CustomFood(id: "own:milk35", name: "Milch 3,5 % Fett", per100g: ["energy_kcal": 64, "fat_g": 3.5],
                              origin: .label, createdAt: 2, updatedAt: 2)
        let result = try await match("- Milch 3,5 % Fett | 200 ml", own: [low, full])
        XCTAssertEqual(result.item?.id, "own:milk35")
        XCTAssertEqual(result.status, .sure)
    }

    func testAnOwnMinceWithAnotherFatShareIsOneToCheck() async throws {
        let mince = CustomFood(id: "own:hack20", name: "Rinderhack 20 % Fett", per100g: ["energy_kcal": 254, "fat_g": 20],
                               origin: .label, createdAt: 1, updatedAt: 1)
        let result = try await match("- Rinderhack 10 % Fett | Suche: Rind Hackfleisch roh | 500 g | roh", own: [mince])
        XCTAssertEqual(result.status, .check)
        XCTAssertTrue(result.reasons.contains(.figuresDiffer), "\(result.reasons)")
        XCTAssertFalse(result.alternatives.isEmpty, "the table's foods are offered beside it")
    }

    /// An own product without a figure in its name is held to its fat value.
    func testAFatFigureIsHeldToTheOwnProductsFat() async throws {
        let milk = CustomFood(id: "own:milk", name: "Frische Milch", brand: "Weide", per100g: ["energy_kcal": 47, "fat_g": 1.5],
                              origin: .label, createdAt: 1, updatedAt: 1)
        let result = try await match("- Frische Milch | Produkt: Frische Milch 3,5 % Fett | Marke: Weide | 200 ml", own: [milk])
        XCTAssertEqual(result.item?.id, "own:milk")
        XCTAssertEqual(result.status, .check)
    }

    /// The chat's values hold an own product to account as they hold a table food.
    func testTheChatsValuesCheckAnOwnProductToo() async throws {
        let pudding = CustomFood(id: "own:pudding", name: "High Protein Pudding Schoko", brand: "Ehrmann",
                                 per100g: ["energy_kcal": 75, "protein_g": 10], origin: .label, createdAt: 1, updatedAt: 1)
        let result = try await match("- High Protein Pudding Schoko | Marke: Ehrmann | 200 g | pro 100 g: 150 kcal",
                                     own: [pudding])
        XCTAssertEqual(result.item?.id, "own:pudding")
        XCTAssertEqual(result.status, .check)
        XCTAssertTrue(result.reasons.contains(.checkDiffers))
    }

    /// Chat 3 without the scanned pudding: the BLS chocolate pudding has about 110 kcal, so the chat's 75 kcal
    /// makes the line one to check, never a quiet swap.
    func testAChecklessSwapIsNeverQuiet() async throws {
        let result = try await match("- High Protein Pudding Schoko | Suche: Pudding Schokolade | 200 g | Marke: Ehrmann | pro 100 g: 75 kcal")
        XCTAssertNotNil(result.item)
        XCTAssertEqual(result.status, .check)
        XCTAssertTrue(result.reasons.contains(.checkDiffers))
    }

    func testAnOwnFoodIsFoundByWholeWordsOnly() async throws {
        let baguette = CustomFood(id: "own:b", name: "Zwiebelbaguette", per100g: ["energy_kcal": 260], origin: .own,
                                  createdAt: 1, updatedAt: 1)
        let result = try await match("- Zwiebeln | Suche: Zwiebel roh | 160 g | roh", own: [baguette])
        XCTAssertNotEqual(result.item?.id, "own:b")
        XCTAssertEqual(result.item?.id, "bls:G480100", result.item?.name ?? "")
    }

    // MARK: The table

    func testLeanMinceFindsBeefMinceAndTheCheckConfirmsIt() async throws {
        let result = try await match("- lean ground beef 10 % fat | Suche: Rinderhackfleisch mager roh | 800 g | roh | pro 100 g: 175 kcal")
        XCTAssertEqual(result.item?.id, "bls:U010100", result.item?.name ?? "")
        XCTAssertEqual(result.status, .sure)
        XCTAssertEqual(result.reasons, [.checked])
    }

    func testMixedMinceValuesMakeTheLineOneToCheck() async throws {
        let result = try await match("- Rinderhack | Suche: Rinderhackfleisch roh | 500 g | roh | pro 100 g: 100 kcal")
        XCTAssertEqual(result.status, .check)
        XCTAssertTrue(result.reasons.contains(.checkDiffers))
    }

    func testRawAndCookedFindTheirOwnRows() async throws {
        let raw = try await match("- Naturreis | Suche: Reis unpoliert trocken | 400 g | trocken")
        XCTAssertEqual(raw.item?.id, "bls:C351000", raw.item?.name ?? "")
        XCTAssertEqual(raw.status, .check, "no check values: a table match is yellow")
        let cooked = try await match("- Naturreis | Suche: Reis unpoliert gekocht | 400 g | gekocht")
        XCTAssertEqual(cooked.item?.id, "bls:C351032", cooked.item?.name ?? "")
    }

    func testEnglishAndItalianOriginalsAreFoundByTheirGermanSearchName() async throws {
        let pasta = try await match("- spaghetti integrale | Suche: Teigwaren Vollkorn trocken | 500 g | trocken | Marke: Barilla")
        XCTAssertEqual(pasta.item?.id, "bls:E510000", pasta.item?.name ?? "")
        XCTAssertEqual(pasta.line.original, "spaghetti integrale", "the chat's own name stays what the preview shows")
        let chicken = try await match("- petto di pollo | Suche: Hähnchenbrust roh | 240 g | roh")
        // The BLS keeps breast fillet and skinless breast apart; both are raw chicken breast.
        XCTAssertTrue(["bls:V416100", "bls:V4A6100"].contains(chicken.item?.id ?? ""), chicken.item?.name ?? "")
        let onion = try await match("- onion | Search: Zwiebel roh | 150 g | raw")
        XCTAssertEqual(onion.item?.id, "bls:G480100", onion.item?.name ?? "")
    }

    func testAWordTheTableSpellsOtherwiseIsStillTheName() async throws {
        let result = try await match("- Brokkoli | Suche: Brokkoli roh | 400 g | roh")
        XCTAssertEqual(result.item?.id, "bls:G312100", result.item?.name ?? "")
        XCTAssertEqual(result.reasons, [.nameMatched], "the respelling counts as the name, not as a loose match")
    }

    /// The spec (docs/FOOD_BLOCK_FORMAT.md, Matching): a table food is green only when the chat's values agree with
    /// it. A name alone, however exact, asks to be checked: a wrong food marked green is the one thing the preview
    /// must never show.
    func testATableMatchWithoutCheckValuesIsYellow() async throws {
        let result = try await match("- Haferflocken | Suche: Haferflocken | 80 g")
        XCTAssertEqual(result.item?.id, "bls:C133000", result.item?.name ?? "")
        XCTAssertEqual(result.status, .check)
        XCTAssertEqual(result.reasons, [.nameMatched])
        XCTAssertFalse(result.alternatives.isEmpty, "the preview offers the other foods found")
    }

    func testWithoutASearchNameTheOriginalIsSearched() async throws {
        let result = try await match("- Champignons | 500 g | roh")
        XCTAssertEqual(result.item?.id, "bls:K701100", result.item?.name ?? "")
    }

    // MARK: Red and yellow

    func testNothingFoundIsRed() async throws {
        let result = try await match("- Glibberquark | Suche: Glibberquark Xyz | 100 g")
        XCTAssertNil(result.item)
        XCTAssertEqual(result.status, .unresolved)
    }

    func testAPieceIsYellowAndAMissingAmountRed() async throws {
        let piece = try await match("- Öl | Suche: Rapsöl | 1 EL")
        XCTAssertEqual(piece.status, .check)
        XCTAssertTrue(piece.reasons.contains(.pieceAmount))
        let none = try await match("- Brokkoli")
        XCTAssertEqual(none.status, .unresolved)
        XCTAssertTrue(none.reasons.contains(.noAmount))
    }

    // MARK: The chat's values as a last way out

    func testTheChatsValuesBecomeAnOwnFoodMarkedAsEstimated() throws {
        let food = try XCTUnwrap(FoodBlockMatch.chatValuesFood(try line(
            "- High Protein Pudding Schoko | 200 g | Marke: Ehrmann | pro 100 g: 75 kcal, 10 g Eiweiß, 1,5 g Fett, 8 g KH")))
        XCTAssertEqual(food.source, .own)
        XCTAssertEqual(food.name, "High Protein Pudding Schoko")
        XCTAssertEqual(food.brand, "Ehrmann")
        XCTAssertEqual(food.per100g[.energyKcal], 75)
        XCTAssertEqual(food.per100g[.fatG], 1.5)
        XCTAssertEqual(food.estimatedFrom, FoodEstimate.aiSource)
        XCTAssertEqual(food.estimatedKeys, ["ai:carbs_g", "ai:energy_kcal", "ai:fat_g", "ai:protein_g"])
        XCTAssertNil(FoodBlockMatch.chatValuesFood(try line("- Reis | 100 g")), "no values, nothing to keep")
    }

    func testTheToleranceSeparatesLeanFromMixedMince() {
        let beef = FoodItem(id: "bls:U010100", source: .bls, name: "Rind Hackfleisch, roh",
                            per100g: NutrientAmounts([.energyKcal: 224]))
        XCTAssertTrue(FoodBlockMatch.agrees(FoodBlock.Check(kcal: 175), with: beef))
        XCTAssertFalse(FoodBlockMatch.agrees(FoodBlock.Check(kcal: 150), with: beef))
        let paprika = FoodItem(id: "bls:G543100", source: .bls, name: "Gemüsepaprika rot, roh",
                               per100g: NutrientAmounts([.energyKcal: 37]))
        XCTAssertTrue(FoodBlockMatch.agrees(FoodBlock.Check(kcal: 30), with: paprika), "a few kcal never fail")
    }
}
