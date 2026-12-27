import XCTest
@testable import StrandCore
import WhoopStore

/// Logging a settled block (plan "Topf aus Zutaten", review finding 6): a single plate is logged without a pot, and
/// a block that is a pot already kept is cooked again in that pot, never saved twice.
final class FoodBlockImportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_073_200)

    private func food(_ id: String, _ name: String, kcal: Double) -> FoodItem {
        FoodItem(id: id, source: .bls, name: name, per100g: NutrientAmounts([.energyKcal: kcal]))
    }

    private func block(name: String, servings: Double, stated: Bool = true) -> FoodBlockPreview.Block {
        let lines = [
            FoodBlockMatch.Result(line: .init(original: "Hack", amount: 500, unit: .g), item: food("bls:U010100", "Rind Hackfleisch, roh", kcal: 224),
                                  status: .sure, reasons: [.nameMatched]),
            FoodBlockMatch.Result(line: .init(original: "Nudeln", amount: 400, unit: .g), item: food("bls:E510000", "Teigwaren, roh", kcal: 356),
                                  status: .sure, reasons: [.nameMatched]),
        ]
        return FoodBlockPreview.Block(block: FoodBlock(name: name, servings: servings, servingsStated: stated,
                                                       lines: lines.map(\.line)),
                                      lines: lines, eatenAt: nil)
    }

    /// A single plate is one named dish, like a pot portion, under a hidden recipe no list shows (owner, 2026-12-16).
    func testASinglePlateIsOneNamedDishUnderAHiddenRecipe() async throws {
        let store = try await WhoopStore.inMemory()
        let loggedResult = await FoodBlockImport.log(block(name: "Teller", servings: 1, stated: false), store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        XCTAssertNil(logged.pot, "a plate is no pot")
        XCTAssertEqual(logged.entries.map(\.grams), [500, 400])
        XCTAssertEqual(FoodLog.dishes(logged.entries).count, 1, "one dish")
        XCTAssertEqual(Set(logged.entries.compactMap(\.portionId)).count, 1)
        let shown = try await store.foodRecipes()
        XCTAssertTrue(shown.isEmpty, "never in the pot or recipe lists")
        let all = try await store.foodRecipes(includingHidden: true)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.hidden, true)
        XCTAssertEqual(logged.entries.first?.recipeId, all.first?.id)
        let names = await FoodPot.dishNames(store: store)
        XCTAssertEqual(names[all.first!.id], "Teller", "the diary and Health name the dish")
    }

    /// The same plate pasted again is logged under the same hidden recipe, and its counters stay untouched.
    func testTheSamePlatePastedAgainReusesItsHiddenRecipe() async throws {
        let store = try await WhoopStore.inMemory()
        let first = await FoodBlockImport.log(block(name: "Teller", servings: 1), store: store, now: now)
        let second = await FoodBlockImport.log(block(name: "teller ", servings: 1), store: store,
                                               now: now.addingTimeInterval(86_400))
        XCTAssertEqual(first?.entries.first?.recipeId, second?.entries.first?.recipeId)
        XCTAssertNotEqual(first?.entries.first?.portionId, second?.entries.first?.portionId)
        let all = try await store.foodRecipes(includingHidden: true)
        XCTAssertEqual(all.count, 1)
        XCTAssertNil(all.first?.servingsLeft, "a plate counts nothing")
        let portions = await FoodPot.loggedPortions(store: store, recipeId: all.first!.id)
        XCTAssertEqual(portions, 0, "the counters ignore a plate")

        let removed = await FoodPot.delete(store: store, ids: [second!.entries[0].id], now: now)
        XCTAssertEqual(removed.count, 2, "the dish goes whole")
        let after = try await store.foodRecipes(includingHidden: true)
        XCTAssertNil(after.first?.servingsLeft, "nothing given back")

        let copies = FoodLog.copies(of: first!.entries, toDays: ["2026-12-30"], now: now)
        XCTAssertEqual(FoodLog.dishes(copies).count, 1, "a copied plate is still one dish")
        XCTAssertTrue(copies.allSatisfy { !FoodPot.takenFromPot($0) }, "and detached")
    }

    /// Kept from the diary, the plate becomes a dish of its own in the lists: the wearer names it and says how many
    /// plates it makes; the plate eaten was one of them.
    func testAPlateKeptFromTheDiaryBecomesADishOrPot() async throws {
        let store = try await WhoopStore.inMemory()
        let loggedResult = await FoodBlockImport.log(block(name: "Teller", servings: 1), store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        let keptResult = await FoodPot.keepDish(store: store, entries: logged.entries, name: "Bowl", servings: 3, now: now)
        let kept = try XCTUnwrap(keptResult)
        XCTAssertFalse(kept.hidden)
        XCTAssertEqual(kept.name, "Bowl")
        XCTAssertEqual(kept.servings, 3)
        XCTAssertEqual(kept.items.map(\.grams), [1_500, 1_200], "three plates like this one")
        XCTAssertEqual(kept.servingsLeft, 2, "the plate eaten was one of them")
        let shown = try await store.foodRecipes()
        XCTAssertEqual(shown.map(\.id), [kept.id])
        XCTAssertEqual(FoodPot.servings(of: logged.entries, in: kept), 1, accuracy: 1e-9)

        var mixed = logged.entries
        mixed[1].portionId = nil
        let withOther = await FoodPot.keepDish(store: try await WhoopStore.inMemory(), entries: mixed, name: "x", servings: 1, now: now)
        XCTAssertNil(withOther, "a meal with other foods is not the plate")
        let notAPlate = await FoodPot.keepDish(store: store, entries: logged.entries, name: "Again", servings: 2, now: now)
        XCTAssertNil(notAPlate, "only a hidden plate is kept this way")
    }

    /// Review 2026-12-17: half a plate eaten leaves two and a half of three plates, not two.
    func testHalfAPlateKeptLeavesTheRestOfTheDish() async throws {
        let store = try await WhoopStore.inMemory()
        let loggedResult = await FoodBlockImport.log(block(name: "Teller", servings: 1), servings: 0.5, store: store, now: now)
        let logged = try XCTUnwrap(loggedResult)
        let keptResult = await FoodPot.keepDish(store: store, entries: logged.entries, name: "Bowl", servings: 3, now: now)
        let kept = try XCTUnwrap(keptResult)
        XCTAssertEqual(try XCTUnwrap(kept.servingsLeft), 2.5, accuracy: 1e-9)
    }

    func testTheSamePotPastedAgainIsCookedAgainInItsPot() async throws {
        let store = try await WhoopStore.inMemory()
        let first = await FoodBlockImport.log(block(name: "Bolognese", servings: 4), store: store, now: now)
        XCTAssertNotNil(first?.pot)
        let second = await FoodBlockImport.log(block(name: " bolognese ", servings: 4), store: store,
                                               now: now.addingTimeInterval(7 * 86_400))
        let pots = try await store.foodRecipes()
        XCTAssertEqual(pots.count, 1, "the same pot is not saved twice")
        XCTAssertEqual(second?.pot?.id, first?.pot?.id)
        XCTAssertEqual(pots.first?.servingsLeft, 3, "cooked again: full, less the portion eaten now")

        _ = await FoodBlockImport.log(block(name: "Bolognese", servings: 6), store: store, now: now)
        let afterOther = try await store.foodRecipes()
        XCTAssertEqual(afterOther.count, 2, "other portions make another pot")
    }
}
