import XCTest
import WhoopStore
@testable import StrandCore

/// Which of the wearer's own dishes fit what today still leaves (S5.5).
final class FoodIdeasTests: XCTestCase {
    private func item(kcal: Double, protein: Double, grams: Double = 100) -> FoodRecipe.Item {
        FoodRecipe.Item(foodId: nil, name: "x", grams: grams, per100g: ["energy_kcal": kcal, "protein_g": protein])
    }
    private func pot(_ id: String, kcal: Double, protein: Double = 20, servings: Double = 4, left: Double? = nil,
                     updated: Int = 0, hidden: Bool = false) -> FoodRecipe {
        FoodRecipe(id: id, name: id, servings: servings, items: [item(kcal: kcal * servings, protein: protein * servings)],
                   createdAt: 0, updatedAt: updated, servingsLeft: left, hidden: hidden)
    }
    private func meal(_ id: String, kcal: Double, protein: Double = 20, updated: Int = 0) -> FoodSavedMeal {
        FoodSavedMeal(id: id, name: id, items: [item(kcal: kcal, protein: protein)], createdAt: 0, updatedAt: updated)
    }

    func testOnlyDishesThatFitAreNamed() {
        let ideas = FoodIdeas.fitting(pots: [pot("chili", kcal: 500), pot("lasagne", kcal: 900), pot("feast", kcal: 2_000)],
                                      meals: [meal("oats", kcal: 400), meal("menu", kcal: 1_200), meal("tea", kcal: 5)],
                                      leftKcal: 600, leftProteinG: nil)
        XCTAssertEqual(Set(ideas.map(\.sourceId)), ["chili", "lasagne", "oats"])
        XCTAssertEqual(ideas.first { $0.sourceId == "lasagne" }?.servings, 0.5, "half a portion fits")
        XCTAssertEqual(ideas.first { $0.sourceId == "lasagne" }?.kcal ?? 0, 450, accuracy: 0.01)
        XCTAssertTrue(ideas.allSatisfy { $0.kcal <= 600 })
    }

    func testAnEmptyPotAndASinglePlateAreNoIdea() {
        XCTAssertEqual(FoodIdeas.fitting(pots: [pot("gone", kcal: 500, left: 0), pot("plate", kcal: 500, hidden: true)], meals: [],
                                         leftKcal: 800, leftProteinG: 40), [])
        XCTAssertEqual(FoodIdeas.fitting(pots: [pot("rest", kcal: 500, left: 0.5)], meals: [], leftKcal: 800,
                                         leftProteinG: 40).first?.servings, 0.5)
    }

    func testTheDishThatBringsTheOpenProteinStandsFirst() {
        let ideas = FoodIdeas.fitting(pots: [pot("pasta", kcal: 500, protein: 10, updated: 9)],
                                      meals: [meal("quark", kcal: 500, protein: 45)], leftKcal: 700, leftProteinG: 60)
        XCTAssertEqual(ideas.map(\.sourceId), ["quark", "pasta"])
        // Nothing open: the newest dish first.
        XCTAssertEqual(FoodIdeas.fitting(pots: [pot("pasta", kcal: 500, protein: 10, updated: 9)],
                                         meals: [meal("quark", kcal: 500, protein: 45)], leftKcal: 700, leftProteinG: 0)
            .map(\.sourceId), ["pasta", "quark"])
    }

    func testADishEatenTodayComesLastAndTheListStaysShort() {
        let pots = (0..<6).map { pot("p\($0)", kcal: 300, updated: $0) }
        let ideas = FoodIdeas.fitting(pots: pots, meals: [], leftKcal: 700, leftProteinG: nil, today: [eaten(recipe: "p5")])
        XCTAssertEqual(ideas.map(\.sourceId), ["p4", "p3", "p2"])
        XCTAssertEqual(FoodIdeas.fitting(pots: [pots[5], pots[0]], meals: [], leftKcal: 700, leftProteinG: nil,
                                         today: [eaten(recipe: "p5")]).map(\.sourceId), ["p0", "p5"])
    }

    func testAKeptMealWhoseFoodsWereAllEatenTodayComesLast() {
        func kept(_ id: String, foods: [String], updated: Int) -> FoodSavedMeal {
            FoodSavedMeal(id: id, name: id, items: foods.map {
                FoodRecipe.Item(foodId: $0, name: $0, grams: 100, per100g: ["energy_kcal": 200])
            }, createdAt: 0, updatedAt: updated)
        }
        let meals = [kept("breakfast", foods: ["own:oats", "own:milk"], updated: 9), kept("snack", foods: ["own:milk"], updated: 1),
                     kept("dinner", foods: ["own:rice", "own:milk"], updated: 0)]
        XCTAssertEqual(FoodIdeas.fitting(pots: [], meals: meals, leftKcal: 700, leftProteinG: nil,
                                         today: [eaten(food: "own:oats"), eaten(food: "own:milk")]).map(\.sourceId),
                       ["dinner", "breakfast", "snack"])
    }

    private func eaten(recipe: String? = nil, food: String? = nil) -> FoodLogEntry {
        let item = FoodItem(id: food ?? "own:x", source: .own, name: "x", per100g: NutrientAmounts(stored: ["energy_kcal": 100]))
        var entry = FoodLog.entry(for: item, grams: 100, at: Date(timeIntervalSince1970: 0), origin: .recipe, meal: nil, id: "e",
                                  now: Date(timeIntervalSince1970: 0))
        entry.recipeId = recipe
        return entry
    }

    func testNoGoalOrNoRoomNamesNothing() {
        let pots = [pot("chili", kcal: 200)]
        XCTAssertEqual(FoodIdeas.fitting(pots: pots, meals: [], leftKcal: nil, leftProteinG: 50), [])
        XCTAssertEqual(FoodIdeas.fitting(pots: pots, meals: [], leftKcal: 60, leftProteinG: 50), [])
        XCTAssertEqual(FoodIdeas.fitting(pots: pots, meals: [], leftKcal: -300, leftProteinG: 50), [])
    }
}
