import Foundation
import WhoopStore

// FoodPot.swift — a pot of meal prep (plan "Topf aus Zutaten", 2026-12-16, with N1 and N2).
//
// A pot is a saved recipe (`FoodRecipe`) with a number of portions (4.5 allowed) and a count of portions left. It is
// never logged as the dish: a portion is the share of every ingredient, each its own `FoodLogEntry`, all under the
// pot's `recipeId` and the portion's own `portionId`. So the day's nutrients and the nutrition score see the onions,
// the mince and the pasta as if each were logged by hand, and two portions of one pot on one day stay apart.
//
// Recipe and saved meal were checked for a merge (plan): a recipe already has its portions, so the pot is a recipe
// with a count left and no third kind of thing is added. Saved meals stay what they are, a meal logged whole. Old
// recipe entries (one entry with a `recipe:` id) stay as they were logged.
//
// A single plate from a food block is logged the same way, as one named dish, under a hidden recipe (v124, owner
// 2026-12-16): no list shows it and no counter counts it, until the wearer keeps it from the diary (`keepDish`).
//
// Analysis migration required: no. Wearer input; the score reads the entries as it reads any.

public enum FoodPot {
    // MARK: Portions

    /// How many portions of `recipe` are left; a recipe that never counted is full.
    public static func left(in recipe: FoodRecipe) -> Double {
        max(0, min(recipe.servings, recipe.servingsLeft ?? recipe.servings))
    }

    /// The portions left once `servings` more are eaten, never below none.
    public static func left(after servings: Double, in recipe: FoodRecipe) -> Double {
        let next = left(in: recipe) - servings
        return next < 1e-9 ? 0 : next
    }

    /// The entries of `servings` portions of `recipe` eaten at `at`: the share of every ingredient, all under one new
    /// portion id. What the wearer says they ate is logged whole, also from a pot that holds less; only the count of
    /// portions left stops at none (`left(after:in:)`). `foods` lends what an ingredient's own food knows beyond the
    /// recipe (brand, estimated values, drink).
    public static func portion(of recipe: FoodRecipe, servings: Double, at: Date, meal: FoodLog.MealKind?,
                               foods: [String: FoodItem] = [:], portionId: String = UUID().uuidString,
                               now: Date = Date()) -> [FoodLogEntry] {
        guard recipe.servings > 0, servings > 0, servings.isFinite else { return [] }
        let share = servings / recipe.servings
        return recipe.items.enumerated().map { index, ingredient in
            let id = ingredient.foodId ?? ""
            let known = ingredient.foodId.flatMap { foods[$0] }
            let item = known ?? FoodItem(id: id, source: source(of: id), name: ingredient.name,
                                         per100g: NutrientAmounts(stored: ingredient.per100g))
            var stored = item
            // The recipe's snapshot of the ingredient is what the pot was cooked with.
            stored.per100g = NutrientAmounts(stored: ingredient.per100g)
            stored.name = ingredient.name
            var entry = FoodLog.entry(for: stored, grams: ingredient.grams * share, at: at, origin: .recipe, meal: meal,
                                      id: "\(portionId)-\(index)", now: now)
            if ingredient.foodId == nil { entry.foodId = nil }
            entry.recipeId = recipe.id
            entry.portionId = portionId
            return entry
        }
    }

    /// Whether `entry` was taken from its pot: a portion logged from the pot, not a copy of one on another day.
    /// Only such entries give back to the pot when deleted, count among its logged portions and follow a change of
    /// it (owner decision D3). A copy keeps its pot and portion id so it still reads as one dish under the pot's name.
    public static func takenFromPot(_ entry: FoodLogEntry) -> Bool {
        entry.portionId != nil && entry.recipeId != nil && entry.origin != .copy
    }

    /// The source a stored food id names.
    static func source(of id: String) -> FoodItem.Source {
        id.hasPrefix("bls:") ? .bls : id.hasPrefix("off:") ? .off : id.hasPrefix("recipe:") ? .recipe : .own
    }

    /// How many portions a logged portion was, from its entries against the pot: the middle of each ingredient's
    /// share, so one ingredient changed by hand in that portion does not move it.
    public static func servings(of entries: [FoodLogEntry], in recipe: FoodRecipe) -> Double {
        var shares: [Double] = []
        for (index, ingredient) in recipe.items.enumerated() where ingredient.grams > 0 {
            let entry = entries.first { $0.id.hasSuffix("-\(index)") && $0.foodId == ingredient.foodId }
                ?? entries.first { $0.foodId == ingredient.foodId && $0.foodId != nil }
            if let grams = entry?.grams { shares.append(grams / ingredient.grams * recipe.servings) }
        }
        guard !shares.isEmpty else { return 0 }
        let sorted = shares.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    // MARK: Store

    /// Logs `servings` portions of `recipe` and counts them off the pot. Returns the entries for the health
    /// write; nil when nothing was stored.
    @discardableResult
    public static func log(store: WhoopStore, recipe: FoodRecipe, servings: Double, at: Date, meal: FoodLog.MealKind?,
                           portionId: String = UUID().uuidString, now: Date = Date()) async -> [FoodLogEntry]? {
        var foods: [String: FoodItem] = [:]
        for id in Set(recipe.items.compactMap(\.foodId)) where id.hasPrefix("own:") {
            if let food = await FoodLibrary.item(store: store, id: id) { foods[id] = food }
        }
        let entries = portion(of: recipe, servings: servings, at: at, meal: meal, foods: foods, portionId: portionId,
                              now: now)
        guard !entries.isEmpty, await FoodLog.save(store: store, entries) else { return nil }
        // A single plate's hidden recipe counts nothing.
        if !recipe.hidden {
            try? await store.setFoodRecipeServingsLeft(id: recipe.id, left(after: servings, in: recipe),
                                                       at: Int(now.timeIntervalSince1970))
        }
        return entries
    }

    /// Removes one logged portion whole and gives its amount back to the pot. Returns the removed entries, so the
    /// host can remove the portion's health record.
    @discardableResult
    public static func deletePortion(store: WhoopStore, portionId: String, now: Date = Date()) async -> [FoodLogEntry] {
        let entries = (try? await store.foodLogEntries(portionId: portionId)) ?? []
        guard !entries.isEmpty else { return [] }
        let removed = await FoodLog.delete(store: store, ids: entries.map(\.id))
        // The lists leave a single plate's hidden recipe out, so nothing is given back to it.
        if let first = entries.first, takenFromPot(first), let recipeId = first.recipeId,
           let recipe = ((try? await store.foodRecipes()) ?? []).first(where: { $0.id == recipeId }) {
            let back = servings(of: entries, in: recipe)
            try? await store.setFoodRecipeServingsLeft(id: recipeId, left(in: recipe) + back,
                                                       at: Int(now.timeIntervalSince1970))
        }
        return removed
    }

    /// Deletes entries by id, as a meal card or an entry's own delete asks: an entry of a pot portion takes its whole
    /// portion with it, which goes back to the pot (`deletePortion`); every other entry goes alone. A portion is one
    /// dish, so it is never left with some of its ingredients (N1, N4). Returns everything removed, for Health.
    @discardableResult
    public static func delete(store: WhoopStore, ids: [String], now: Date = Date()) async -> [FoodLogEntry] {
        let entries = (try? await store.foodLogEntries(ids: ids)) ?? []
        var removed: [FoodLogEntry] = []
        for portion in Set(entries.compactMap(\.portionId)).sorted() {
            removed += await deletePortion(store: store, portionId: portion, now: now)
        }
        let plain = Set(ids).subtracting(entries.filter { $0.portionId != nil }.map(\.id))
        if !plain.isEmpty { removed += await FoodLog.delete(store: store, ids: ids.filter(plain.contains)) }
        return removed
    }

    /// The pot cooked again: every portion is there once more.
    public static func refill(store: WhoopStore, recipeId: String, now: Date = Date()) async {
        guard let recipe = ((try? await store.foodRecipes()) ?? []).first(where: { $0.id == recipeId }) else { return }
        try? await store.setFoodRecipeServingsLeft(id: recipeId, recipe.servings, at: Int(now.timeIntervalSince1970))
    }

    /// Saves a pot made from a block or the builder, full.
    @discardableResult
    public static func save(store: WhoopStore, name: String, servings: Double, items: [FoodRecipe.Item],
                            id: String = UUID().uuidString, now: Date = Date()) async -> FoodRecipe? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = items.filter { $0.grams.isFinite && $0.grams > 0 }
        guard !trimmed.isEmpty, !kept.isEmpty, servings > 0, servings.isFinite else { return nil }
        let stamp = Int(now.timeIntervalSince1970)
        let recipe = FoodRecipe(id: id, name: trimmed, servings: servings, items: kept, createdAt: stamp,
                                updatedAt: stamp, servingsLeft: servings)
        guard (try? await store.saveFoodRecipe(recipe)) == true else { return nil }
        return recipe
    }

    /// The second way to a pot: ingredients logged as they went into it become the pot instead of what was eaten
    /// (built on `FoodLog.recipe`). The entries leave the log; they come back to the host for the health write.
    public static func split(store: WhoopStore, name: String, entries: [FoodLogEntry], servings: Double,
                             now: Date = Date()) async -> (pot: FoodRecipe, removed: [FoodLogEntry])? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var pot = FoodLog.recipe(name: trimmed, from: entries, servings: servings, now: now)
        else { return nil }
        pot.servingsLeft = servings
        guard (try? await store.saveFoodRecipe(pot)) == true else { return nil }
        let used = entries.filter { $0.grams != nil && $0.per100g != nil }.map(\.id)
        let removed = await FoodLog.delete(store: store, ids: used)
        return (pot, removed)
    }

    // MARK: Changing a pot (N2)

    /// What changing a pot does to the portions already logged from it.
    public struct Restatement: Sendable {
        /// Entries to store: those that stay (same id, new amount) and those of added ingredients.
        public var saved: [FoodLogEntry]
        /// Entries of ingredients the pot no longer has.
        public var removed: [FoodLogEntry]
        /// How many logged portions it touches, for the question "Also adjust the N portions already logged?".
        public var portions: Int
    }

    /// Every logged portion of the pot made over to its new ingredients, each keeping its share of the pot, its time,
    /// meal and portion id. Ingredients are paired by position and food, so an entry that stays keeps its id (and
    /// its health record follows it).
    public static func restate(_ entries: [FoodLogEntry], from old: FoodRecipe, to new: FoodRecipe,
                               now: Date = Date()) -> Restatement {
        let portions = Dictionary(grouping: entries.filter { $0.portionId != nil }, by: { $0.portionId! })
        var saved: [FoodLogEntry] = [], removed: [FoodLogEntry] = []
        let stamp = Int(now.timeIntervalSince1970)
        for (portionId, list) in portions.sorted(by: { $0.key < $1.key }) {
            let share = servings(of: list, in: old) / new.servings
            var unused = list
            guard let first = list.first else { continue }
            for (index, ingredient) in new.items.enumerated() {
                let grams = ingredient.grams * share
                if let at = unused.firstIndex(where: { $0.foodId == ingredient.foodId && $0.foodId != nil })
                    ?? unused.firstIndex(where: { $0.foodId == nil && $0.name == ingredient.name }) {
                    var entry = unused.remove(at: at)
                    entry.grams = grams
                    entry.per100g = ingredient.per100g
                    entry.totals = NutrientAmounts(stored: ingredient.per100g).scaled(toGrams: grams).stored
                    entry.name = ingredient.name
                    entry.updatedAt = stamp
                    saved.append(entry)
                } else {
                    let id = ingredient.foodId ?? ""
                    let item = FoodItem(id: id, source: source(of: id), name: ingredient.name,
                                        per100g: NutrientAmounts(stored: ingredient.per100g))
                    var entry = FoodLog.entry(for: item, grams: grams, at: Date(timeIntervalSince1970: TimeInterval(first.loggedAt)),
                                              origin: .recipe, meal: first.meal.flatMap(FoodLog.MealKind.init(rawValue:)),
                                              id: "\(portionId)-\(UUID().uuidString.prefix(8))-\(index)", now: now)
                    if ingredient.foodId == nil { entry.foodId = nil }
                    entry.day = first.day
                    entry.recipeId = new.id
                    entry.portionId = portionId
                    entry.healthId = first.healthId
                    saved.append(entry)
                }
            }
            removed += unused
        }
        return Restatement(saved: saved, removed: removed, portions: portions.count)
    }

    /// Changes a pot and, when the wearer said yes, every portion already logged from it. Returns what changed in
    /// the log, so the host can rewrite each portion's health record; nil when the pot was not stored.
    public static func change(store: WhoopStore, from old: FoodRecipe, to new: FoodRecipe, restatingLogged: Bool,
                              now: Date = Date()) async -> Restatement? {
        var next = new
        next.updatedAt = Int(now.timeIntervalSince1970)
        guard (try? await store.saveFoodRecipe(next)) == true else { return nil }
        guard restatingLogged else { return Restatement(saved: [], removed: [], portions: 0) }
        let logged = ((try? await store.foodLogEntries(recipeId: old.id)) ?? []).filter(takenFromPot)
        let change = restate(logged, from: old, to: next, now: now)
        if !change.removed.isEmpty { _ = await FoodLog.delete(store: store, ids: change.removed.map(\.id)) }
        if !change.saved.isEmpty { _ = await FoodLog.save(store: store, change.saved) }
        return change
    }

    /// How many portions have been logged from a pot, for the change question.
    public static func loggedPortions(store: WhoopStore, recipeId: String) async -> Int {
        let all = (try? await store.foodRecipes(includingHidden: true)) ?? []
        if all.first(where: { $0.id == recipeId })?.hidden == true { return 0 }
        return Set(((try? await store.foodLogEntries(recipeId: recipeId)) ?? []).filter(takenFromPot).compactMap(\.portionId)).count
    }

    // MARK: Single plates (owner decision 2026-12-16)

    /// The name of every recipe a logged dish can belong to, the hidden plates' included: what the diary and Health
    /// call a dish.
    public static func dishNames(store: WhoopStore) async -> [String: String] {
        Dictionary(((try? await store.foodRecipes(includingHidden: true)) ?? []).map { ($0.id, $0.name) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// The ids of the hidden plates' recipes, the dishes the diary offers to keep.
    public static func hiddenDishIds(store: WhoopStore) async -> Set<String> {
        Set(((try? await store.foodRecipes(includingHidden: true)) ?? []).filter(\.hidden).map(\.id))
    }

    /// A single plate kept from the diary ("Save as dish"): its hidden recipe joins the lists under `name`, as
    /// `servings` plates like the one logged (its ingredients scaled to them), what was eaten of the plate (a whole
    /// one or a part) being taken from them, so the rest is left in the pot. The entries already logged stay one portion of it. Nil, and nothing written,
    /// when `entries` are not a hidden plate's.
    public static func keepDish(store: WhoopStore, entries: [FoodLogEntry], name: String, servings: Double,
                                now: Date = Date()) async -> FoodRecipe? {
        // One logged dish only: a meal that holds the plate and other foods is not the plate.
        guard servings.isFinite, servings > 0, Set(entries.map(\.portionId)).count == 1,
              let recipeId = entries.compactMap(\.recipeId).first,
              var recipe = ((try? await store.foodRecipes(includingHidden: true)) ?? []).first(where: { $0.id == recipeId }),
              recipe.hidden, recipe.servings > 0
        else { return nil }
        // What was eaten of the plate (half a plate is half a portion), read before the recipe is scaled.
        let eatenPlates = min(max(Self.servings(of: entries, in: recipe), 0), recipe.servings) / recipe.servings
        let scale = servings / recipe.servings
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { recipe.name = trimmed }
        recipe.items = recipe.items.map { var item = $0; item.grams *= scale; return item }
        recipe.servings = servings
        recipe.servingsLeft = max(0, servings - eatenPlates)
        recipe.hidden = false
        recipe.updatedAt = Int(now.timeIntervalSince1970)
        guard (try? await store.saveFoodRecipe(recipe)) == true else { return nil }
        return recipe
    }
}
