import XCTest
@testable import StrandCore
import WhoopStore

/// The four test chats of the plan (N8, `docs/food-block-chats/`), pasted whole as a wearer would, against the real
/// bundled BLS and without the coach: the final version only, the colours, the portions and the score groups.
/// Nutrient values are never written here; they come from the catalogue rows the lines matched.
final class FoodBlockChatTests: XCTestCase {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("food-chats-\(UUID().uuidString)")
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
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    static func chat(_ name: String) throws -> String {
        try String(contentsOf: FoodBlockFormatDocTests.repoRoot.appendingPathComponent("docs/food-block-chats/\(name)"),
                   encoding: .utf8)
    }

    /// 2026-12-12 12:00 in Berlin.
    let now = Date(timeIntervalSince1970: 1_797_073_200)
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    private func preview(_ chat: String, store: WhoopStore) async throws -> FoodBlockPreview {
        await FoodBlockImport.preview(text: try Self.chat(chat), store: store, catalog: try await Self.catalog(),
                                      now: now, calendar: calendar)
    }

    private func describe(_ block: FoodBlockPreview.Block) -> String {
        block.lines.map { "\($0.line.original) -> \($0.item?.name ?? "nothing") [\($0.status.rawValue) \($0.reasons)]" }
            .joined(separator: "\n")
    }

    private func groups(_ entries: [FoodLogEntry]) -> [String: [FoodScore.Group]] {
        var out: [String: [FoodScore.Group]] = [:]
        for entry in entries { out[entry.name] = FoodScore.groups(of: entry, facts: [:]).map(\.0) }
        return out
    }

    // MARK: Chat 1

    func testChat1MealPrepIsTheFinalVersionAllSureInFivePortions() async throws {
        let store = try await WhoopStore.inMemory()
        let preview = try await preview("chat1-meal-prep.txt", store: store)
        XCTAssertEqual(preview.blocks.count, 1)
        let block = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(block.block.servings, 5)
        let originals = block.lines.map(\.line.original)
        XCTAssertFalse(originals.contains { $0.contains("Sahne") || $0.contains("Basmati") }, "\(originals)")
        XCTAssertTrue(block.allSure, describe(block))
        XCTAssertTrue(preview.skipsPreview(switchOn: true))
        XCTAssertFalse(preview.skipsPreview(switchOn: false), "the switch is off by default and the preview opens")

        let loggedResult = await FoodBlockImport.log(block, servings: 1, store: store, now: now)

        let logged = try XCTUnwrap(loggedResult)
        let chicken = try XCTUnwrap(logged.entries.first { $0.foodId?.hasPrefix("bls:V") == true })
        XCTAssertEqual(chicken.grams!, 240, accuracy: 1e-9)
        let rice = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:C351000" }, describe(block))
        XCTAssertEqual(rice.grams!, 80, accuracy: 1e-9)
        XCTAssertEqual(logged.pot?.servingsLeft, 4)

        let byName = groups(logged.entries)
        for entry in logged.entries where ["bls:K", "bls:G"].contains(where: { entry.foodId?.hasPrefix($0) == true }) {
            XCTAssertEqual(byName[entry.name], [.vegetables], entry.name)
        }
        XCTAssertEqual(FoodScore.wholeGrainShare(rice, facts: nil), 1, "brown rice is whole grain")
        XCTAssertEqual(byName[chicken.name], [], "chicken is not red meat")

        // A second portion the same day is its own; deleting it gives it back.
        let pot = try XCTUnwrap(logged.pot)
        let secondResult = await FoodPot.log(store: store, recipe: pot, servings: 1,
                                             at: now.addingTimeInterval(6 * 3_600), meal: .dinner, now: now)
        let second = try XCTUnwrap(secondResult)
        XCTAssertNotEqual(second.first?.portionId, logged.entries.first?.portionId)
        let afterTwo = try await store.foodRecipes().first { $0.id == pot.id }?.servingsLeft
        XCTAssertEqual(afterTwo ?? -1, 3, accuracy: 1e-9)
        _ = await FoodPot.deletePortion(store: store, portionId: second.first!.portionId!)
        let afterDelete = try await store.foodRecipes().first { $0.id == pot.id }?.servingsLeft
        XCTAssertEqual(afterDelete ?? -1, 4, accuracy: 1e-9)
    }

    // MARK: Chat 2

    func testChat2EnglishBologneseUsesTheGermanSearchNamesAndLeanMince() async throws {
        let store = try await WhoopStore.inMemory()
        let preview = try await preview("chat2-bolognese-english.txt", store: store)
        let block = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(block.block.servings, 4.5)
        XCTAssertEqual(block.lines.map(\.line.original).first, "lean ground beef 10 % fat")
        let mince = block.lines[0]
        XCTAssertEqual(mince.item?.id, "bls:U010100", describe(block))
        XCTAssertEqual(mince.status, .sure)
        XCTAssertTrue(block.allSure, describe(block))
        let pasta = try XCTUnwrap(block.lines.first { $0.line.original == "spaghetti integrale" }?.item)
        XCTAssertEqual(pasta.id, "bls:E510000")

        let loggedResult = await FoodBlockImport.log(block, servings: 1, store: store, now: now)

        let logged = try XCTUnwrap(loggedResult)
        let beef = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:U010100" })
        XCTAssertEqual(beef.grams!, 800 / 4.5, accuracy: 1e-9)
        XCTAssertEqual(groups([beef])[beef.name], [.redMeat])
        let pastaEntry = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:E510000" })
        XCTAssertEqual(FoodScore.wholeGrainShare(pastaEntry, facts: nil), 1)
        for id in ["bls:G480100", "bls:G620100"] {
            let entry = try XCTUnwrap(logged.entries.first { $0.foodId == id }, id)
            XCTAssertEqual(groups([entry])[entry.name], [.vegetables], entry.name)
        }
        var pot = try XCTUnwrap(logged.pot)
        let half = FoodPot.portion(of: pot, servings: 0.5, at: now, meal: nil, now: now)
        XCTAssertEqual(half.first { $0.foodId == "bls:U010100" }!.grams!, 800 / 9, accuracy: 1e-9)
        pot.servingsLeft = 4.5
        XCTAssertEqual(FoodPot.left(after: 4, in: pot), 0.5, accuracy: 1e-9)
    }

    /// With the wearer's own Barilla product, that product is taken, and it still counts as whole grain.
    func testChat2AnOwnBarillaProductIsTaken() async throws {
        let store = try await WhoopStore.inMemory()
        let classification = FoodClassification(wholeGrainShare: 1, author: .wearer).json
        _ = try await store.saveCustomFood(CustomFood(
            id: "own:barilla", name: "Spaghetti Integrale", brand: "Barilla",
            per100g: ["energy_kcal": 352, "protein_g": 13], origin: .label, createdAt: 1, updatedAt: 1,
            classification: classification))
        let preview = try await preview("chat2-bolognese-english.txt", store: store)
        let pasta = try XCTUnwrap(preview.blocks.first?.lines.first { $0.line.original == "spaghetti integrale" })
        XCTAssertEqual(pasta.item?.id, "own:barilla")
        XCTAssertEqual(pasta.status, .sure)
        let facts = try XCTUnwrap(pasta.item).scoreFacts
        let entry = FoodLog.entry(for: try XCTUnwrap(pasta.item), grams: 100, at: now, origin: .recipe, now: now)
        XCTAssertEqual(FoodScore.wholeGrainShare(entry, facts: facts), 1)
    }

    // MARK: Chat 3

    func testChat3WithTheScannedPuddingIsSureAtHalfPastSeven() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.saveCustomFood(CustomFood(
            id: "own:pudding", name: "High Protein Pudding Schoko", brand: "Ehrmann", barcode: "4002334113452",
            per100g: ["energy_kcal": 75, "protein_g": 10], origin: .label, createdAt: 1, updatedAt: 1))
        let preview = try await preview("chat3-single-plate.txt", store: store)
        let block = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(block.lines.first?.item?.id, "own:pudding")
        XCTAssertTrue(block.allSure, describe(block))
        let loggedResult = await FoodBlockImport.log(block, store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        let eaten = Date(timeIntervalSince1970: TimeInterval(logged.entries[0].loggedAt))
        XCTAssertEqual(calendar.component(.hour, from: eaten), 7)
        XCTAssertEqual(calendar.component(.minute, from: eaten), 30)
        XCTAssertTrue(logged.entries.allSatisfy { $0.meal == "breakfast" })
        let oats = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:C133000" }, describe(block))
        XCTAssertEqual(FoodScore.wholeGrainShare(oats, facts: nil), 1)
        let banana = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:F503100" }, describe(block))
        XCTAssertEqual(groups([banana])[banana.name], [.fruit])
        let pots = try await store.foodRecipes()
        XCTAssertTrue(pots.isEmpty, "a single plate adds no pot to the list")
    }

    func testChat3WithoutTheScannedPuddingTheLineIsYellowAndThePreviewOpens() async throws {
        let store = try await WhoopStore.inMemory()
        let preview = try await preview("chat3-single-plate.txt", store: store)
        let block = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(block.lines.first?.status, .check, describe(block))
        XCTAssertTrue(block.lines.first?.reasons.contains(.checkDiffers) == true)
        XCTAssertFalse(preview.skipsPreview(switchOn: true), "a yellow line always opens the preview")
        // Settled with the chat's values: kept as an own food marked as estimated, then sure.
        let chat = try XCTUnwrap(FoodBlockMatch.chatValuesFood(block.lines[0].line))
        let settled = block.resolving(0, item: chat, grams: 200)
        XCTAssertTrue(settled.allSure, describe(settled))
        let loggedResult = await FoodBlockImport.log(settled, store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        let pudding = try XCTUnwrap(logged.entries.first)
        XCTAssertTrue(pudding.foodId?.hasPrefix("own:") == true)
        XCTAssertTrue(pudding.estimatedKeys.contains("ai:energy_kcal"), "\(pudding.estimatedKeys)")
    }

    // MARK: Chat 4

    func testChat4OffersBothBlocksWithTheCorrectionChosen() async throws {
        let store = try await WhoopStore.inMemory()
        let preview = try await preview("chat4-two-blocks.txt", store: store)
        XCTAssertEqual(preview.blocks.count, 2)
        XCTAssertEqual(preview.chosen, 1)
        XCTAssertFalse(preview.skipsPreview(switchOn: true), "two blocks always show the choice")

        let first = preview.blocks[0]
        let pieces = first.lines.filter { $0.line.unit == .piece }
        XCTAssertEqual(pieces.count, 3)
        XCTAssertTrue(pieces.allSatisfy { $0.status == .check }, describe(first))
        XCTAssertEqual(first.lines.last?.status, .unresolved)
        XCTAssertFalse(first.loggable)
        let refused = await FoodBlockImport.log(first, store: store, now: now)
        XCTAssertNil(refused, "nothing is logged while a line is red")
        let none = try await store.foodRecipes()
        XCTAssertTrue(none.isEmpty)

        // The correction states no values per 100 g, so every table food in it asks to be checked (spec, Matching):
        // yellow, still loggable, never quietly green.
        let second = preview.blocks[1]
        XCTAssertTrue(second.lines.allSatisfy { $0.status == .check && $0.reasons == [.nameMatched] }, describe(second))
        XCTAssertTrue(second.loggable, describe(second))
        let loggedResult = await FoodBlockImport.log(second, store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        let eaten = Date(timeIntervalSince1970: TimeInterval(logged.entries[0].loggedAt))
        XCTAssertEqual(calendar.component(.hour, from: eaten), 19)
        XCTAssertEqual(calendar.dateComponents([.day], from: calendar.startOfDay(for: eaten),
                                               to: calendar.startOfDay(for: now)).day, 1)
        XCTAssertTrue(logged.entries.allSatisfy { $0.meal == "dinner" })

        let ham = try XCTUnwrap(logged.entries.first { $0.foodId?.hasPrefix("bls:W") == true }, describe(second))
        XCTAssertEqual(groups([ham])[ham.name], [.processedMeat])
        let penne = try XCTUnwrap(logged.entries.first { $0.foodId?.hasPrefix("bls:E4") == true }, describe(second))
        XCTAssertEqual(FoodScore.wholeGrainShare(penne, facts: nil), 0, "penne is not whole grain")
        let broccoli = try XCTUnwrap(logged.entries.first { $0.foodId == "bls:G312100" }, describe(second))
        XCTAssertEqual(groups([broccoli])[broccoli.name], [.vegetables])
    }
}
