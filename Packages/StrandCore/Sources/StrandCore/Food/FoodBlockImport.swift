import Foundation
import WhoopStore

// FoodBlockImport.swift — from pasted text to logged portions (plan "Topf aus Zutaten", Q2, Q9, Q10, Q11, Q12).
//
// One funnel for every way a block arrives: the paste on the Food page, the iOS shortcut "Log food from text", the
// Android share target and, later, the agent bridge (plan 2). Each calls `FoodBlockImport.preview(text:...)`, shows
// what it returns, and logs through `FoodBlockImport.log`. A block never writes by itself: only when the wearer
// switched on "log sure blocks without a preview" AND the text holds one block AND every line of it is sure does
// `skipsPreview` say yes; a yellow or red line always opens the preview.
//
// Analysis migration required: no. The entries are logged as any; nothing derived is stored here.

/// What a pasted text would log, for the preview to show and the wearer to settle.
public struct FoodBlockPreview: Equatable, Sendable, Codable {
    public struct Block: Equatable, Sendable, Codable {
        public var block: FoodBlock
        public var lines: [FoodBlockMatch.Result]
        /// When the block says it was eaten (unix seconds), nil for "now".
        public var eatenAt: Int?

        public init(block: FoodBlock, lines: [FoodBlockMatch.Result], eatenAt: Int?) {
            self.block = block; self.lines = lines; self.eatenAt = eatenAt
        }

        /// Every nutrient of the whole pot, from the lines that have a food and an amount.
        public var potTotals: NutrientAmounts {
            .sum(lines.compactMap { line in
                guard let item = line.item, let grams = line.grams else { return nil }
                return item.per100g.scaled(toGrams: grams)
            })
        }

        /// Every nutrient of one portion.
        public var portionTotals: NutrientAmounts { potTotals.scaled(toGrams: 100 / max(block.servings, 0.0001)) }

        /// Every line sure (green).
        public var allSure: Bool { !lines.isEmpty && lines.allSatisfy { $0.status == .sure } }
        /// Nothing red: every line has a food and an amount, so the block can be logged once the wearer agrees.
        public var loggable: Bool { !lines.isEmpty && lines.allSatisfy { $0.status != .unresolved && $0.item != nil && $0.grams != nil } }
        /// How many lines still ask for a look, and how many cannot be logged yet.
        public var toCheck: Int { lines.filter { $0.status == .check }.count }
        public var unresolved: Int { lines.filter { $0.status == .unresolved }.count }

        /// The block with one line settled by the wearer: a food they chose (an alternative, an own product, a
        /// barcode, the chat's values kept as an own food) and an amount in grams. A line the wearer settled is sure.
        public func resolving(_ index: Int, item: FoodItem, grams: Double) -> Block {
            guard lines.indices.contains(index), grams.isFinite, grams > 0 else { return self }
            var next = self
            var line = next.lines[index]
            line.line.amount = grams
            line.line.unit = item.liquid == true ? .ml : .g
            line.line.pieceWord = nil
            line.item = item
            line.status = .sure
            line.reasons = item.source == .own ? [.ownProduct] : [.nameMatched]
            next.lines[index] = line
            return next
        }

        /// The block with one line left out (an ingredient the wearer did not use).
        public func removing(_ index: Int) -> Block {
            guard lines.indices.contains(index) else { return self }
            var next = self
            next.lines.remove(at: index)
            next.block.lines.remove(at: index)
            return next
        }
    }

    public var blocks: [Block]
    /// The block the preview opens on: the last one, since a chat that corrects itself writes the correction last.
    public var chosen: Int
    public var issues: [FoodBlockFormat.Issue]

    public init(blocks: [Block], chosen: Int, issues: [FoodBlockFormat.Issue]) {
        self.blocks = blocks; self.chosen = chosen; self.issues = issues
    }

    /// Whether the text holds anything to log.
    public var isEmpty: Bool { blocks.isEmpty }

    /// Whether the block may be logged without showing the preview (Q11): the wearer's switch is on, the text holds
    /// exactly one block, and every line of it is sure.
    public func skipsPreview(switchOn: Bool) -> Bool {
        switchOn && blocks.count == 1 && blocks[0].allSure
    }
}

public enum FoodBlockImport {
    /// The wearer's switch "Log sure blocks without a preview", off by default; in the backup (`BackupSettings`).
    public static let skipPreviewKey = "food.blockSkipPreview"

    /// **The entry point for every block** (paste, shortcut, share target, agent bridge): reads `text`, matches every
    /// line without the coach and returns what the preview shows. Nothing is written.
    public static func preview(text: String, store: WhoopStore, catalog: FoodCatalog = .shared,
                               now: Date = Date(), calendar: Calendar = .current) async -> FoodBlockPreview {
        let parse = FoodBlockFormat.parse(text)
        var blocks: [FoodBlockPreview.Block] = []
        for block in parse.blocks {
            let lines = await FoodBlockMatch.match(block, store: store, catalog: catalog)
            let eaten = block.eaten?.resolved(now: now, calendar: calendar).map { Int($0.timeIntervalSince1970) }
            blocks.append(FoodBlockPreview.Block(block: block, lines: lines, eatenAt: eaten))
        }
        return FoodBlockPreview(blocks: blocks, chosen: max(0, blocks.count - 1), issues: parse.issues)
    }

    /// What logging a block stored: the pot it was saved as (nil for a single plate, whose recipe stays hidden), and
    /// the entries of what was eaten now.
    public struct Logged: Sendable {
        public let pot: FoodRecipe?
        public let entries: [FoodLogEntry]
    }

    /// Logs a settled block: keeps foods that are not stored yet (an online result, the chat's values) as the
    /// wearer's own, then logs it at the block's time (now when it names none) under its meal, always as one named
    /// dish. A block of one portion or less is a plate eaten whole: it is logged under a hidden recipe of its own
    /// (owner decision 2026-12-16), one dish in the diary and one meal in Health, but no pot or recipe in the lists
    /// until the wearer keeps it (`FoodPot.keepDish`); the same plate pasted again reuses that recipe. A block of more
    /// portions is a pot; one equal to a pot already kept (same name, portions and ingredients) is that pot cooked
    /// again, filled up instead of saved twice. `servings` portions of it are logged. Nil, and nothing written, while
    /// any line is red.
    public static func log(_ block: FoodBlockPreview.Block, servings: Double = 1, store: WhoopStore,
                           now: Date = Date()) async -> Logged? {
        guard block.loggable, servings > 0, servings.isFinite else { return nil }
        var items: [FoodRecipe.Item] = []
        for line in block.lines {
            guard var food = line.item, let grams = line.grams else { return nil }
            if food.source == .online || food.id == "own:new" {
                let origin: CustomFood.Origin = food.source == .online ? .online : .own
                guard let kept = await FoodLibrary.saveOwn(store: store, food, origin: origin, now: now) else { return nil }
                food = kept
            }
            items.append(FoodRecipe.Item(foodId: food.id, name: food.name, grams: grams, per100g: food.per100g.stored))
        }
        let at = block.eatenAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? now
        let typed = block.block.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty ? block.block.lines.first?.original ?? "?" : typed
        if block.block.servings <= 1 {
            let plate: FoodRecipe
            if let kept = await samePot(store: store, name: name, servings: 1, items: items, hidden: true) {
                plate = kept
            } else {
                let stamp = Int(now.timeIntervalSince1970)
                let made = FoodRecipe(id: UUID().uuidString, name: name, servings: 1,
                                      items: items.filter { $0.grams.isFinite && $0.grams > 0 },
                                      createdAt: stamp, updatedAt: stamp, hidden: true)
                guard (try? await store.saveFoodRecipe(made)) == true else { return nil }
                plate = made
            }
            guard let entries = await FoodPot.log(store: store, recipe: plate, servings: min(servings, 1), at: at,
                                                  meal: block.block.meal, now: now) else { return nil }
            return Logged(pot: nil, entries: entries)
        }
        let pot: FoodRecipe
        if let kept = await samePot(store: store, name: name, servings: block.block.servings, items: items, hidden: false) {
            await FoodPot.refill(store: store, recipeId: kept.id, now: now)
            pot = ((try? await store.foodRecipes()) ?? []).first { $0.id == kept.id } ?? kept
        } else {
            guard let saved = await FoodPot.save(store: store, name: name, servings: block.block.servings, items: items,
                                                 now: now) else { return nil }
            pot = saved
        }
        guard let entries = await FoodPot.log(store: store, recipe: pot, servings: servings, at: at,
                                              meal: block.block.meal, now: now) else { return nil }
        let stored = ((try? await store.foodRecipes()) ?? []).first { $0.id == pot.id } ?? pot
        return Logged(pot: stored, entries: entries)
    }

    /// A kept recipe equal to a block: the same name (case and spaces aside), the same portions and the same
    /// ingredients with the same amounts, to the gram; a hidden plate's recipe for a plate, a listed pot otherwise.
    static func samePot(store: WhoopStore, name: String, servings: Double, items: [FoodRecipe.Item],
                        hidden: Bool) async -> FoodRecipe? {
        func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return ((try? await store.foodRecipes(includingHidden: hidden)) ?? []).first { pot in
            pot.hidden == hidden && key(pot.name) == key(name) && abs(pot.servings - servings) < 1e-9
                && pot.items.count == items.count
                && zip(pot.items, items).allSatisfy { $0.foodId == $1.foodId && abs($0.grams - $1.grams) < 0.5 }
        }
    }
}
