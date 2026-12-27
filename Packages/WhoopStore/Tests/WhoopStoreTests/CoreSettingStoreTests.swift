import XCTest
@testable import WhoopStore

/// A wearer setting both platforms read and write through the core (v123), so it lives once, in the database the
/// backup carries, instead of once in UserDefaults and once in SharedPreferences.
final class CoreSettingStoreTests: XCTestCase {
    func testASettingIsAbsentUntilWrittenThenReadsBackAndIsReplaced() async throws {
        let store = try await WhoopStore.inMemory()
        let before = try await store.coreSetting("food.goal.kcal")
        XCTAssertNil(before)
        try await store.setCoreSetting("food.goal.kcal", 2_200)
        let first = try await store.coreSetting("food.goal.kcal")
        XCTAssertEqual(first, 2_200)
        try await store.setCoreSetting("food.goal.kcal", 0)
        let second = try await store.coreSetting("food.goal.kcal")
        XCTAssertEqual(second, 0, "a zero is a value, not an absence")
    }
}

/// A single plate from a food block is kept as a hidden recipe (v124): one named dish in the diary, never in the
/// pot or recipe lists until the wearer keeps it.
final class HiddenFoodRecipeStoreTests: XCTestCase {
    func testAHiddenRecipeIsLeftOutUnlessAskedFor() async throws {
        let store = try await WhoopStore.inMemory()
        let item = FoodRecipe.Item(foodId: "bls:X", name: "x", grams: 100, per100g: ["energy_kcal": 100])
        _ = try await store.saveFoodRecipe(FoodRecipe(id: "plate", name: "Teller", servings: 1, items: [item],
                                                      createdAt: 1, updatedAt: 1, hidden: true))
        _ = try await store.saveFoodRecipe(FoodRecipe(id: "pot", name: "Topf", servings: 4, items: [item],
                                                      createdAt: 1, updatedAt: 1))
        let shown = try await store.foodRecipes()
        XCTAssertEqual(shown.map(\.id), ["pot"])
        let all = try await store.foodRecipes(includingHidden: true)
        XCTAssertEqual(Set(all.map(\.id)), ["plate", "pot"])
        XCTAssertEqual(all.first { $0.id == "plate" }?.hidden, true)
        XCTAssertEqual(all.first { $0.id == "pot" }?.hidden, false)
    }
}
