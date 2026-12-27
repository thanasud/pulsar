import Foundation
import StrandCore
import WhoopStore

/// Food blocks and pots on Android (plan "Topf aus Zutaten", 2026-12-16): every `food.block*` and `food.pot*`
/// operation over the shared `FoodBlockImport` and `FoodPot`, so the share target, the preview and the pot list in
/// Kotlin only lay out what arrives. Operations that add or remove entries return them, so the app writes or deletes
/// the matching Health Connect records (one meal per portion).
enum CoreFoodBlock {
    /// A preview block with the figures the screen shows beside it. Kotlin sends `block`, `lines` and `eatenAt` back
    /// unchanged (or as the resolve operations returned them) to log it.
    struct BlockWire: Encodable {
        var block: FoodBlock
        var lines: [FoodBlockMatch.Result]
        var eatenAt: Int?
        var portionTotals: NutrientAmounts
        var potTotals: NutrientAmounts
        var allSure: Bool
        var loggable: Bool
        var toCheck: Int
        var unresolved: Int

        init(_ b: FoodBlockPreview.Block) {
            block = b.block; lines = b.lines; eatenAt = b.eatenAt
            portionTotals = b.portionTotals; potTotals = b.potTotals
            allSure = b.allSure; loggable = b.loggable; toCheck = b.toCheck; unresolved = b.unresolved
        }
    }

    struct PreviewWire: Encodable {
        var blocks: [BlockWire]
        var chosen: Int
        /// `noHeader`, `unsupportedVersion`, `noIngredients`: what the screen says when nothing could be read.
        var issues: [String]
        var skipsPreview: Bool
    }

    struct PotItemWire: Codable { var foodId: String?; var name: String; var grams: Double; var per100g: FoodNutrientValues }
    struct PotWire: Codable {
        var id: String, name: String, servings: Double, left: Double, items: [PotItemWire]
        var createdAt: Int, updatedAt: Int
        /// Energy of one portion.
        var kcalPerPortion: Double

        init(_ r: FoodRecipe) {
            id = r.id; name = r.name; servings = r.servings; left = FoodPot.left(in: r)
            items = r.items.map { PotItemWire(foodId: $0.foodId, name: $0.name, grams: $0.grams, per100g: $0.per100g) }
            createdAt = r.createdAt; updatedAt = r.updatedAt
            let kcal = r.items.reduce(0) { $0 + ($1.per100g["energy_kcal"] ?? 0) * $1.grams / 100 }
            kcalPerPortion = r.servings > 0 ? kcal / r.servings : 0
        }

        var recipe: FoodRecipe {
            FoodRecipe(id: id, name: name, servings: servings,
                       items: items.map { FoodRecipe.Item(foodId: $0.foodId, name: $0.name, grams: $0.grams, per100g: $0.per100g) },
                       createdAt: createdAt, updatedAt: updatedAt, servingsLeft: left)
        }
    }

    static func issue(_ i: FoodBlockFormat.Issue) -> String {
        switch i {
        case .noHeader: return "noHeader"
        case .unsupportedVersion: return "unsupportedVersion"
        case .noIngredients: return "noIngredients"
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func run(_ op: String, args: [String: Any], store: WhoopStore) async -> String? {
        guard op.hasPrefix("food.block") || op.hasPrefix("food.pot") || op.hasPrefix("food.portion") else { return nil }
        func string(_ k: String) -> String { args[k] as? String ?? "" }
        func double(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        func date(_ k: String) -> Date { Date(timeIntervalSince1970: double(k) ?? Date().timeIntervalSince1970) }
        func meal(_ k: String) -> FoodLog.MealKind? { (args[k] as? String).flatMap(FoodLog.MealKind.init(rawValue:)) }
        func entries(_ list: [FoodLogEntry]) -> [CoreFood.EntryWire] { list.map(CoreFood.EntryWire.init) }
        func pot(_ id: String) async -> FoodRecipe? { ((try? await store.foodRecipes()) ?? []).first { $0.id == id } }

        switch op {
        case "food.blockTemplate":
            // The text the wearer copies into a chat app, in the app's language (German or English).
            return CoreRead.json(["text": FoodBlockFormat.template(language: string("language"))])
        case "food.blockPreview":
            // The share target's and the paste's one entry point (`FoodBlockImport.preview`): nothing is written.
            let preview = await FoodBlockImport.preview(text: string("text"), store: store, now: date("now"))
            return CoreRead.json(PreviewWire(blocks: preview.blocks.map(BlockWire.init), chosen: preview.chosen,
                                             issues: preview.issues.map(issue),
                                             skipsPreview: preview.skipsPreview(switchOn: args["skipSwitch"] as? Bool ?? false)))
        case "food.blockResolve":
            // One line settled by the wearer: a food they chose and its grams.
            guard let block = decode(FoodBlockPreview.Block.self, args["block"]),
                  let food = decode(FoodItem.self, args["item"]), let grams = double("grams"),
                  let index = (args["index"] as? NSNumber)?.intValue else { return #"{"error":"invalid"}"# }
            return CoreRead.json(BlockWire(block.resolving(index, item: food, grams: grams)))
        case "food.blockRemove":
            guard let block = decode(FoodBlockPreview.Block.self, args["block"]),
                  let index = (args["index"] as? NSNumber)?.intValue else { return #"{"error":"invalid"}"# }
            return CoreRead.json(BlockWire(block.removing(index)))
        case "food.blockChatValues":
            // "Use the chat's values": the line's own figures as an own food marked as estimated.
            guard let block = decode(FoodBlockPreview.Block.self, args["block"]),
                  let index = (args["index"] as? NSNumber)?.intValue, block.lines.indices.contains(index),
                  let food = FoodBlockMatch.chatValuesFood(block.lines[index].line) else { return "null" }
            return CoreRead.json(food)
        case "food.blockLog":
            guard let block = decode(FoodBlockPreview.Block.self, args["block"]),
                  let logged = await FoodBlockImport.log(block, servings: double("servings") ?? 1, store: store)
            else { return #"{"error":"invalid"}"# }
            // A single plate is no pot (`pot` absent); a pot comes back with its portions left.
            struct Wire: Encodable { var pot: PotWire?; var entries: [CoreFood.EntryWire] }
            return CoreRead.json(Wire(pot: logged.pot.map(PotWire.init), entries: entries(logged.entries)))
        case "food.pots":
            // The listed pots, plus the name of every dish a logged portion can belong to (the hidden single plates'
            // included) and which of those are hidden plates the diary offers to keep.
            let pots = ((try? await store.foodRecipes()) ?? []).sorted { $0.updatedAt > $1.updatedAt }
            struct Wire: Encodable { var pots: [PotWire]; var names: [String: String]; var hidden: [String] }
            return CoreRead.json(Wire(pots: pots.map(PotWire.init), names: await FoodPot.dishNames(store: store),
                                      hidden: await FoodPot.hiddenDishIds(store: store).sorted()))
        case "food.potKeepDish":
            // A single plate kept from the diary (`FoodPot.keepDish`): its hidden recipe joins the lists.
            let chosen = (try? await store.foodLogEntries(ids: args["ids"] as? [String] ?? [])) ?? []
            guard let kept = await FoodPot.keepDish(store: store, entries: chosen, name: string("name"),
                                                    servings: double("servings") ?? 1)
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(["pot": PotWire(kept)])
        case "food.potLog":
            guard let recipe = await pot(string("id")),
                  let logged = await FoodPot.log(store: store, recipe: recipe, servings: double("servings") ?? 1,
                                                 at: date("at"), meal: meal("meal"))
            else { return #"{"error":"invalid"}"# }
            return CoreRead.json(["entries": entries(logged)])
        case "food.portionDelete":
            return CoreRead.json(["removed": entries(await FoodPot.deletePortion(store: store, portionId: string("portionId")))])
        case "food.portionEntries":
            // Every entry of the logged portions named, as stored now: Health Connect writes one meal per portion.
            var list: [FoodLogEntry] = []
            for id in Set(args["portionIds"] as? [String] ?? []).sorted() {
                list += (try? await store.foodLogEntries(portionId: id)) ?? []
            }
            return CoreRead.json(["entries": entries(list)])
        case "food.potRefill":
            await FoodPot.refill(store: store, recipeId: string("id"))
            return CoreRead.json(["pot": await pot(string("id")).map(PotWire.init)])
        case "food.potSplit":
            let chosen = (try? await store.foodLogEntries(ids: args["ids"] as? [String] ?? [])) ?? []
            guard let split = await FoodPot.split(store: store, name: string("name"), entries: chosen,
                                                  servings: double("servings") ?? 1)
            else { return #"{"error":"invalid"}"# }
            struct Wire: Encodable { var pot: PotWire; var removed: [CoreFood.EntryWire] }
            return CoreRead.json(Wire(pot: PotWire(split.pot), removed: entries(split.removed)))
        case "food.potLoggedPortions":
            return CoreRead.json(["portions": await FoodPot.loggedPortions(store: store, recipeId: string("id"))])
        case "food.potChange":
            // The pot edited; with `restate`, every portion already logged follows it (N2).
            guard let next = decode(PotWire.self, args["pot"])?.recipe, let old = await pot(next.id),
                  let change = await FoodPot.change(store: store, from: old, to: next,
                                                    restatingLogged: args["restate"] as? Bool ?? false)
            else { return #"{"error":"invalid"}"# }
            struct Wire: Encodable { var saved: [CoreFood.EntryWire]; var removed: [CoreFood.EntryWire]; var portions: Int }
            return CoreRead.json(Wire(saved: entries(change.saved), removed: entries(change.removed), portions: change.portions))
        case "food.potDelete":
            return CoreRead.json(["ok": (try? await store.deleteFoodRecipe(id: string("id"))) ?? false])
        default:
            return nil
        }
    }
}
