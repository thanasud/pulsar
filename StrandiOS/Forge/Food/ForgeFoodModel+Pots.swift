#if os(iOS)
import Foundation
import StrandCore
import WhoopStore

/// Pots of meal prep and food blocks from a cooking chat (plan "Topf aus Zutaten", 2026-12-16). Every rule is the
/// core's (`FoodPot`, `FoodBlockImport`); the model only calls it, writes Apple Health (one meal per portion,
/// `FoodHealthSync`) and reloads the page.
extension ForgeFoodModel {
    /// Dish names by recipe id, for the meal cards' portion rows (a single plate's hidden recipe included).
    var potNames: [String: String] { dishNames }

    func loadPots(store: WhoopStore) async {
        dishNames = await FoodPot.dishNames(store: store)
        hiddenDishIds = await FoodPot.hiddenDishIds(store: store)
        let all = (try? await store.foodRecipes()) ?? []
        pots = all.sorted { a, b in
            let leftA = FoodPot.left(in: a) > 0, leftB = FoodPot.left(in: b) > 0
            return leftA != leftB ? leftA : a.updatedAt > b.updatedAt
        }
    }

    /// Logs `servings` portions of a pot at the add sheet's time and meal.
    @discardableResult
    func logPortion(of pot: FoodRecipe, servings: Double, at: Date, meal: FoodLog.MealKind?, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle(),
              let entries = await FoodPot.log(store: store, recipe: pot, servings: servings, at: at, meal: meal)
        else { return false }
        await FoodHealthSync.wrote(entries, store: store)
        await loadPots(store: store)
        await reload(store: store)
        savedRevision += 1
        return true
    }

    /// The pot cooked again.
    func refill(_ pot: FoodRecipe, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        await FoodPot.refill(store: store, recipeId: pot.id)
        await loadPots(store: store)
    }

    func deletePot(_ pot: FoodRecipe, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        _ = try? await store.deleteFoodRecipe(id: pot.id)
        await loadPots(store: store)
    }

    /// Ingredients logged as they went into the pot become the pot (the second way): they leave the day.
    @discardableResult
    func split(_ entries: [FoodLogEntry], name: String, servings: Double, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle(),
              let split = await FoodPot.split(store: store, name: name, entries: entries, servings: servings)
        else { return false }
        await FoodHealthSync.removed(split.removed)
        await loadPots(store: store)
        await reload(store: store)
        return true
    }

    /// Keeps a single plate's dish from the diary (`FoodPot.keepDish`); false when the entries are not one.
    func keepDish(_ entries: [FoodLogEntry], name: String, servings: Double, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle(),
              await FoodPot.keepDish(store: store, entries: entries, name: name, servings: servings) != nil
        else { return false }
        await loadPots(store: store)
        return true
    }

    /// How many portions were logged from a pot, for the question before a change.
    func loggedPortions(of pot: FoodRecipe, repo: Repository) async -> Int {
        guard let store = await repo.storeHandle() else { return 0 }
        return await FoodPot.loggedPortions(store: store, recipeId: pot.id)
    }

    /// Changes a pot; with `restating`, every portion already logged follows it and its Health meal is rewritten.
    @discardableResult
    func change(_ old: FoodRecipe, to new: FoodRecipe, restating: Bool, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle(),
              let change = await FoodPot.change(store: store, from: old, to: new, restatingLogged: restating)
        else { return false }
        let touched = Set((change.saved + change.removed).compactMap(\.portionId))
        if !touched.isEmpty {
            await FoodHealthSync.rewrote(portions: touched, removedEntries: change.removed, store: store)
        }
        await loadPots(store: store)
        await reload(store: store)
        return true
    }

    // MARK: Food blocks

    /// What a pasted text would log (`FoodBlockImport.preview`, the core's one entry point).
    func preview(text: String, repo: Repository) async -> FoodBlockPreview? {
        guard let store = await repo.storeHandle() else { return nil }
        return await FoodBlockImport.preview(text: text, store: store)
    }

    /// Logs a settled block at its own time (now when it names none): a single plate as its foods, a pot by saving it
    /// (or filling the same pot kept already) and logging `servings` portions of it.
    @discardableResult
    func log(_ block: FoodBlockPreview.Block, servings: Double, repo: Repository) async -> Bool {
        guard let store = await repo.storeHandle(),
              let logged = await FoodBlockImport.log(block, servings: servings, store: store) else { return false }
        await FoodHealthSync.wrote(logged.entries, store: store)
        await loadPots(store: store)
        await reload(store: store)
        savedRevision += 1
        return true
    }
}
#endif
