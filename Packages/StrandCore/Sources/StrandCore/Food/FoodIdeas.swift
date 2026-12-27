import Foundation
import WhoopStore

// FoodIdeas.swift — which of the wearer's own dishes fit what today still leaves (training plan S5.5, R10).
//
// The ideas come only from what the wearer saved: pots with portions left and kept meals. Nothing is invented, nothing
// is asked for online, and nothing says what someone should eat: a dish is listed because its energy fits into today's
// own goal, and the ones that bring the protein still open stand first.
//
// Analysis migration required: no. Wearer input, read only.

/// One of the wearer's own dishes that fits today.
public struct FoodIdea: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case pot, meal }
    public let kind: Kind
    /// The pot's or the kept meal's id.
    public let sourceId: String
    public let name: String
    /// Portions of a pot: one, or half a one when only that fits. Always one for a kept meal.
    public let servings: Double
    public let kcal: Double
    public let proteinG: Double
    /// The food group that brings the most energy, for the dish's picture.
    public let motif: FoodGroupMotif?
    public var id: String { "\(kind.rawValue):\(sourceId)" }

    public init(kind: Kind, sourceId: String, name: String, servings: Double, kcal: Double, proteinG: Double,
                motif: FoodGroupMotif? = nil) {
        self.kind = kind; self.sourceId = sourceId; self.name = name; self.servings = servings
        self.kcal = kcal; self.proteinG = proteinG; self.motif = motif
    }
}

public enum FoodIdeas {
    /// The fewest calories left worth an idea, and the smallest dish worth naming. NOOP assumption.
    public static let leastKcal = 100.0
    public static let shown = 3

    /// The dishes that fit, best first. `today` is what was logged today: a pot or a meal already eaten comes after the
    /// others, so it is not offered again while there is something else. Empty without a goal or without room.
    public static func fitting(pots: [FoodRecipe], meals: [FoodSavedMeal], leftKcal: Double?, leftProteinG: Double?,
                               today: [FoodLogEntry] = [], limit: Int = shown) -> [FoodIdea] {
        guard let leftKcal, leftKcal.isFinite, leftKcal >= leastKcal else { return [] }
        func fits(_ kcal: Double) -> Bool { kcal >= leastKcal && kcal <= leftKcal }
        var found: [(idea: FoodIdea, updated: Int)] = []
        for pot in pots where !pot.hidden && pot.servings > 0 {
            let kcal = total("energy_kcal", pot.items) / pot.servings
            let left = FoodPot.left(in: pot)
            guard let servings = [1, 0.5].first(where: { left >= $0 && fits(kcal * $0) }) else { continue }
            found.append((FoodIdea(kind: .pot, sourceId: pot.id, name: pot.name, servings: servings, kcal: kcal * servings,
                                   proteinG: total("protein_g", pot.items) / pot.servings * servings,
                                   motif: motif(pot.items)), pot.updatedAt))
        }
        for meal in meals {
            let kcal = total("energy_kcal", meal.items)
            guard fits(kcal) else { continue }
            found.append((FoodIdea(kind: .meal, sourceId: meal.id, name: meal.name, servings: 1, kcal: kcal,
                                   proteinG: total("protein_g", meal.items), motif: motif(meal.items)), meal.updatedAt))
        }
        // How well a dish brings the protein its share of the day still needs, in steps of a quarter so that a hair of
        // difference does not reorder the list; without open protein every dish is equal.
        func match(_ idea: FoodIdea) -> Int {
            guard let open = leftProteinG, open > 0 else { return 4 }
            return Int((min(1, idea.proteinG / (open * idea.kcal / leftKcal)) * 4).rounded(.down))
        }
        let recipes = Set(today.compactMap(\.recipeId)), foods = Set(today.compactMap(\.foodId))
        let eatenMeals = Set(meals.filter { m in
            !m.items.isEmpty && m.items.allSatisfy { $0.foodId.map(foods.contains) == true }
        }.map(\.id))
        func eaten(_ idea: FoodIdea) -> Bool {
            idea.kind == .pot ? recipes.contains(idea.sourceId) : eatenMeals.contains(idea.sourceId)
        }
        return found.sorted { a, b in
            let eatenA = eaten(a.idea), eatenB = eaten(b.idea)
            if eatenA != eatenB { return !eatenA }
            let matchA = match(a.idea), matchB = match(b.idea)
            if matchA != matchB { return matchA > matchB }
            return a.updated != b.updated ? a.updated > b.updated : a.idea.id < b.idea.id
        }.prefix(limit).map(\.idea)
    }

    private static func motif(_ items: [FoodRecipe.Item]) -> FoodGroupMotif? {
        var kcal: [FoodGroupMotif: Double] = [:]
        for item in items {
            guard let motif = FoodGroupMotif.forFoodId(item.foodId) else { continue }
            kcal[motif, default: 0] += (item.per100g["energy_kcal"] ?? 0) * item.grams / 100
        }
        return FoodGroupMotif.allCases.filter { kcal[$0] != nil }.max { (kcal[$0] ?? 0) < (kcal[$1] ?? 0) }
    }

    private static func total(_ nutrient: String, _ items: [FoodRecipe.Item]) -> Double {
        items.reduce(0) { $0 + ($1.per100g[nutrient] ?? 0) * $1.grams / 100 }
    }
}
