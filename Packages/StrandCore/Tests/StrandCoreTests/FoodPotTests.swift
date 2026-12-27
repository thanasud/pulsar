import XCTest
@testable import StrandCore
import WhoopStore

/// A pot: ingredients with a number of portions, logged as the share of every ingredient, never as the dish
/// (plan "Topf aus Zutaten", "Topf", N1, N2, Q16 "Portionen").
final class FoodPotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func bolognese(servings: Double = 4.5, left: Double? = nil) -> FoodRecipe {
        FoodRecipe(id: "pot", name: "Bolognese Vollkorn", servings: servings, items: [
            .init(foodId: "bls:U010100", name: "Rind Hackfleisch, roh", grams: 800,
                  per100g: ["energy_kcal": 224, "protein_g": 19.1, "fat_g": 16.4]),
            .init(foodId: "bls:G480100", name: "Speisezwiebel roh", grams: 150, per100g: ["energy_kcal": 34]),
            .init(foodId: "bls:E510000", name: "Vollkornteigwaren eifrei, roh", grams: 500,
                  per100g: ["energy_kcal": 356, "protein_g": 14.3]),
        ], createdAt: 1, updatedAt: 1, servingsLeft: left)
    }

    func testAPortionIsTheShareOfEveryIngredientUnderOnePortionId() {
        let entries = FoodPot.portion(of: bolognese(), servings: 1, at: now, meal: .lunch, portionId: "p1", now: now)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map(\.foodId), ["bls:U010100", "bls:G480100", "bls:E510000"])
        XCTAssertEqual(entries[0].grams!, 800 / 4.5, accuracy: 1e-9)
        XCTAssertEqual(entries[2].grams!, 500 / 4.5, accuracy: 1e-9)
        XCTAssertEqual(entries[0].totals["energy_kcal"]!, 224 * 800 / 4.5 / 100, accuracy: 1e-9)
        XCTAssertTrue(entries.allSatisfy { $0.recipeId == "pot" && $0.portionId == "p1" && $0.meal == "lunch" })
        XCTAssertTrue(entries.allSatisfy { $0.loggedAt == Int(now.timeIntervalSince1970) && $0.origin == .recipe })
        XCTAssertTrue(entries.allSatisfy { !($0.foodId ?? "").hasPrefix("recipe:") }, "the dish itself is never logged")
    }

    func testHalfAPortionIsAHalfShare() {
        let half = FoodPot.portion(of: bolognese(), servings: 0.5, at: now, meal: nil, now: now)
        XCTAssertEqual(half[0].grams!, 800 / 9, accuracy: 1e-9)
    }

    func testAllPortionsTogetherAreExactlyThePot() {
        var pot = bolognese()
        var logged: [FoodLogEntry] = []
        for servings in [1.0, 1, 0.5, 1, 1] {
            logged += FoodPot.portion(of: pot, servings: servings, at: now, meal: nil, now: now)
            pot.servingsLeft = FoodPot.left(after: servings, in: pot)
        }
        XCTAssertEqual(pot.servingsLeft, 0)
        for item in pot.items {
            let sum = logged.filter { $0.foodId == item.foodId }.reduce(0) { $0 + ($1.grams ?? 0) }
            XCTAssertEqual(sum, item.grams, accuracy: 1e-9, item.name)
        }
    }

    func testTheRestCountsDownAndNeverBelowNothing() {
        let pot = bolognese()
        XCTAssertEqual(FoodPot.left(in: pot), 4.5, "a pot never eaten from is full")
        XCTAssertEqual(FoodPot.left(after: 4, in: pot), 0.5)
        XCTAssertEqual(FoodPot.left(after: 1, in: bolognese(left: 0.5)), 0)
    }

    /// What the wearer ate is what is logged: a whole portion from a pot with half a portion left is a whole
    /// portion, and only the count stops at none (review 2026-12-16, finding 5).
    func testAPortionIsLoggedAsAskedEvenWhenThePotHoldsLess() async throws {
        let pot = bolognese(left: 0.5)
        let last = FoodPot.portion(of: pot, servings: 1, at: now, meal: nil, now: now)
        XCTAssertEqual(last[0].grams!, 800 / 4.5, accuracy: 1e-9)
        XCTAssertEqual(FoodPot.servings(of: last, in: pot), 1, accuracy: 1e-9)

        let store = try await WhoopStore.inMemory()
        _ = try await store.saveFoodRecipe(pot)
        let logged = await FoodPot.log(store: store, recipe: pot, servings: 1, at: now, meal: nil, now: now)
        XCTAssertEqual(logged?[0].grams ?? 0, 800 / 4.5, accuracy: 1e-9)
        let left = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(left, 0)
    }

    func testLoggingASavedPotAgainGivesTheSameIngredientEntries() {
        let pot = bolognese()
        let first = FoodPot.portion(of: pot, servings: 1, at: now, meal: nil, now: now)
        let again = FoodPot.portion(of: pot, servings: 1, at: now.addingTimeInterval(86_400), meal: nil, now: now)
        XCTAssertEqual(first.map(\.foodId), again.map(\.foodId))
        XCTAssertEqual(first.map(\.grams), again.map(\.grams))
        XCTAssertEqual(first.map(\.totals), again.map(\.totals))
        XCTAssertNotEqual(first[0].portionId, again[0].portionId, "every logged portion is its own")
    }

    /// How many portions a logged portion was, read back from its entries; one ingredient changed by hand does not
    /// move it.
    func testAPortionKnowsHowManyServingsItWas() {
        let pot = bolognese()
        var entries = FoodPot.portion(of: pot, servings: 0.5, at: now, meal: nil, now: now)
        XCTAssertEqual(FoodPot.servings(of: entries, in: pot), 0.5, accuracy: 1e-9)
        entries[1].grams = 200
        XCTAssertEqual(FoodPot.servings(of: entries, in: pot), 0.5, accuracy: 1e-9)
    }

    // MARK: Store

    func testTwoPortionsOnOneDayStayApartAndDeletingOneGivesItBack() async throws {
        let store = try await WhoopStore.inMemory()
        var pot = bolognese(servings: 5)
        pot.servingsLeft = 5
        _ = try await store.saveFoodRecipe(pot)
        let first = await FoodPot.log(store: store, recipe: pot, servings: 1, at: now, meal: .lunch, now: now)
        let saved = try await store.foodRecipes().first!
        let second = await FoodPot.log(store: store, recipe: saved, servings: 1, at: now.addingTimeInterval(3_600),
                                       meal: .dinner, now: now)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first?.first?.portionId, second?.first?.portionId)
        let afterTwo = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(afterTwo, 3)

        let removed = await FoodPot.deletePortion(store: store, portionId: second!.first!.portionId!)
        XCTAssertEqual(removed.count, 3)
        let afterDelete = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(afterDelete, 4)
        let left = try await store.foodLogEntries(recipeId: "pot")
        XCTAssertEqual(Set(left.map(\.portionId)), [first!.first!.portionId])
    }

    /// Deleting by entry ids, as a meal card or an entry's own delete does on both platforms: one ingredient of a
    /// portion takes the whole portion with it and gives it back to the pot; a plain entry goes alone (N1, N4).
    func testDeletingOneIngredientOfAPortionDeletesTheWholePortion() async throws {
        let store = try await WhoopStore.inMemory()
        var pot = bolognese(servings: 5)
        pot.servingsLeft = 5
        _ = try await store.saveFoodRecipe(pot)
        let logged = await FoodPot.log(store: store, recipe: pot, servings: 1, at: now, meal: .lunch, now: now)
        let portion = try XCTUnwrap(logged)
        let apple = FoodLogEntry(id: "apple", loggedAt: Int(now.timeIntervalSince1970), day: portion[0].day, meal: "lunch",
                                 foodId: "bls:F110100", name: "Apfel", grams: 150, per100g: ["energy_kcal": 53],
                                 totals: ["energy_kcal": 80], origin: .search, createdAt: 1, updatedAt: 1)
        _ = await FoodLog.save(store: store, [apple])

        let removed = await FoodPot.delete(store: store, ids: [portion[0].id, "apple"], now: now)

        XCTAssertEqual(Set(removed.map(\.id)), Set(portion.map(\.id) + ["apple"]))
        let rest = try await store.foodLogEntries(recipeId: "pot")
        XCTAssertTrue(rest.isEmpty)
        let left = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(left, 5)
    }

    func testCookingAgainFillsThePot() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.saveFoodRecipe(bolognese(left: 0))
        await FoodPot.refill(store: store, recipeId: "pot")
        let refilled = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(refilled, 4.5)
    }

    /// The second way to a pot: ingredients logged as cooked, then shared into portions. They stop being what was
    /// eaten today and become the pot.
    func testLoggedIngredientsBecomeAPot() async throws {
        let store = try await WhoopStore.inMemory()
        let pasta = FoodItem(id: "bls:E401000", source: .bls, name: "Teigwaren eifrei, roh",
                             per100g: NutrientAmounts([.energyKcal: 346]))
        let cheese = FoodItem(id: "bls:M402500", source: .bls, name: "Gouda mind. 40 % Fett i. Tr.",
                              per100g: NutrientAmounts([.energyKcal: 313]))
        let cooked = [FoodLog.entry(for: pasta, grams: 500, at: now, origin: .search, now: now),
                      FoodLog.entry(for: cheese, grams: 200, at: now, origin: .search, now: now)]
        _ = try await store.saveFoodLogEntries(cooked)
        let split = await FoodPot.split(store: store, name: "Nudelauflauf", entries: cooked, servings: 4, now: now)
        XCTAssertEqual(split?.pot.servings, 4)
        XCTAssertEqual(split?.pot.servingsLeft, 4)
        XCTAssertEqual(split?.pot.items.map(\.grams), [500, 200])
        XCTAssertEqual(split?.removed.count, 2, "the removed entries go back to the host for Health")
        let today = try await store.foodLogEntries(from: cooked[0].day, to: cooked[0].day)
        XCTAssertTrue(today.isEmpty)
    }

    // MARK: Changing a pot (N2)

    func testChangingAPotRestatesEveryLoggedPortionWithItsShare() {
        let old = bolognese(servings: 5)
        let p1 = FoodPot.portion(of: old, servings: 1, at: now, meal: nil, portionId: "p1", now: now)
        let p2 = FoodPot.portion(of: old, servings: 0.5, at: now, meal: nil, portionId: "p2", now: now)
        var new = old
        new.items[0].grams = 1000                              // more mince
        new.items.remove(at: 1)                                 // no onion
        new.items.append(.init(foodId: "bls:G620100", name: "Karotte/Möhre, roh", grams: 200,
                               per100g: ["energy_kcal": 40]))   // carrots
        let change = FoodPot.restate(p1 + p2, from: old, to: new, now: now)
        XCTAssertEqual(Set(change.removed.map(\.foodId)), ["bls:G480100"])
        XCTAssertEqual(change.removed.count, 2)
        let mince = change.saved.filter { $0.foodId == "bls:U010100" }
        XCTAssertEqual(mince.first { $0.portionId == "p1" }?.grams ?? 0, 200, accuracy: 1e-9)
        XCTAssertEqual(mince.first { $0.portionId == "p2" }?.grams ?? 0, 100, accuracy: 1e-9)
        XCTAssertEqual(mince.first { $0.portionId == "p1" }?.id, p1[0].id, "an entry that stays keeps its id")
        let carrots = change.saved.filter { $0.foodId == "bls:G620100" }
        XCTAssertEqual(carrots.count, 2)
        XCTAssertEqual(carrots.first { $0.portionId == "p2" }?.grams ?? 0, 20, accuracy: 1e-9)
        XCTAssertEqual(carrots.first { $0.portionId == "p2" }?.loggedAt, p2[0].loggedAt)
        XCTAssertEqual(change.portions, 2)
    }

    // MARK: A portion counts as one dish (N4)

    func testAPortionIsOneDishInItsMeal() {
        let pot = bolognese()
        let portion = FoodPot.portion(of: pot, servings: 1, at: now, meal: .lunch, portionId: "p1", now: now)
        let apple = FoodLog.entry(for: FoodItem(id: "bls:F110100", source: .bls, name: "Apfel, roh",
                                                per100g: NutrientAmounts([.energyKcal: 54])),
                                  grams: 150, at: now, origin: .search, meal: .lunch, now: now)
        let meals = FoodLog.meals(portion + [apple])
        XCTAssertEqual(meals.count, 1)
        let dishes = FoodLog.dishes(meals[0].entries)
        XCTAssertEqual(dishes.count, 2, "the pot's three ingredients are one dish, the apple another")
        XCTAssertEqual(dishes.first { $0.portionId == "p1" }?.entries.count, 3)
        XCTAssertEqual(dishes.first { $0.portionId == "p1" }?.recipeId, "pot")
        XCTAssertEqual(FoodLog.dishes(portion + portion.map { var e = $0; e.portionId = "p2"; e.id += "b"; return e }).count, 2,
                       "two portions of one pot are two dishes")
    }

    func testTheCoachReadsAPortionAsOneDish() {
        let pot = bolognese()
        let portion = FoodPot.portion(of: pot, servings: 1, at: now, meal: .lunch, portionId: "p1", now: now)
        let day = portion[0].day
        let text = FoodCoachReport.text(all: portion, from: day, to: day, includeEntries: true, today: day,
                                        context: .init(male: true, pots: [pot]))
        let lines = text.split(separator: "\n").filter { $0.hasPrefix("- ") }
        XCTAssertEqual(lines.count, 1, text)
        XCTAssertTrue(lines[0].contains("Bolognese Vollkorn"), String(lines[0]))
        XCTAssertTrue(lines[0].contains("1 of 4.5 portions"), String(lines[0]))
        XCTAssertTrue(lines[0].contains("Rind Hackfleisch, roh 178 g"), String(lines[0]))
    }

    /// A copied portion is not taken from the pot (owner decision D3): deleting it gives nothing back, the pot does
    /// not count it among its logged portions, and changing the pot leaves it as it was. It still reads as one dish.
    func testACopiedPortionIsDetachedFromThePot() async throws {
        let store = try await WhoopStore.inMemory()
        var pot = bolognese(servings: 5)
        pot.servingsLeft = 5
        _ = try await store.saveFoodRecipe(pot)
        let loggedPortion = await FoodPot.log(store: store, recipe: pot, servings: 1, at: now, meal: .lunch, now: now)
        let portion = try XCTUnwrap(loggedPortion)
        let copies = FoodLog.copies(of: portion, toDays: ["2026-12-20"], now: now)
        let savedCopies = await FoodLog.save(store: store, copies)
        XCTAssertTrue(savedCopies)
        XCTAssertEqual(FoodLog.dishes(copies).count, 1, "a copied portion is still one dish")

        let counted = await FoodPot.loggedPortions(store: store, recipeId: "pot")
        XCTAssertEqual(counted, 1, "only the portion taken from the pot counts")

        var changed = try await store.foodRecipes().first!
        changed.items[0].grams = 1_000
        let change = await FoodPot.change(store: store, from: pot, to: changed, restatingLogged: true, now: now)
        XCTAssertEqual(change?.portions, 1)
        let copyAfter = try await store.foodLogEntries(ids: copies.map(\.id))
        XCTAssertEqual(Set(copyAfter.map(\.grams)), Set(copies.map(\.grams)), "the copy is not restated")

        let removed = await FoodPot.delete(store: store, ids: [copies[0].id], now: now)
        XCTAssertEqual(removed.count, 3, "the copy goes whole")
        let left = try await store.foodRecipes().first?.servingsLeft
        XCTAssertEqual(left, 4, "deleting a copy gives nothing back to the pot")
    }

    /// A copied portion (repeat on other days) is a portion of its own, so deleting it never takes the original.
    func testACopiedPortionGetsItsOwnPortionId() {
        let pot = bolognese()
        let portion = FoodPot.portion(of: pot, servings: 1, at: now, meal: .lunch, portionId: "p1", now: now)
        let copies = FoodLog.copies(of: portion, toDays: ["2026-12-20", "2026-12-21"], now: now)
        XCTAssertEqual(copies.count, 6)
        let ids = Set(copies.compactMap(\.portionId))
        XCTAssertEqual(ids.count, 2, "one new portion per day")
        XCTAssertFalse(ids.contains("p1"))
        XCTAssertTrue(copies.allSatisfy { $0.recipeId == "pot" })
    }
}
