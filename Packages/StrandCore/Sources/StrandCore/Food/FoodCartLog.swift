import Foundation
import WhoopStore

/// Logging a cart (the add sheet's, a favourite's, the coach's described meal): the one sequence both apps run,
/// so the same cart stores the same entries on either phone (code-health 2026-12-08, item 7). iOS calls it from
/// `ForgeFoodModel.log`, Android through `food.logCart` and, with the coach on, `coach.foodLogCart`. The platform
/// keeps only what is its own: writing the entries to Apple Health or Health Connect, and redrawing its page.
///
/// The order matters and is the reason this is one function:
/// 1. A result found online is kept as the wearer's own food, so it is there offline next time. A product kept
///    before is logged under that copy, so logging it again does not keep a second one.
/// 2. Missing vitamins and minerals, when the wearer chose that, before the save, since they change the totals.
/// 3. The origin, from the foods as logged: a cart with a recipe in it is a recipe, everything else a search.
/// 4. One save of every line, each with its own amount, portion name and meal photo.
/// 5. What each product is made of, after the save, so logging never waits for the model.
public enum FoodCartLog {
    /// One line of a cart: a food, how much of it, the portion's name and the meal photo it was found from.
    /// `amountEstimated` is set when the coach read the amount off a photo; the entry then keeps
    /// `FoodEstimate.amountMark`, so its row still says "estimated" after it is saved.
    public struct Line: Equatable, Sendable {
        public var item: FoodItem
        public var grams: Double
        public var portionLabel: String?
        public var photoId: String?
        public var amountEstimated: Bool

        public init(item: FoodItem, grams: Double, portionLabel: String? = nil, photoId: String? = nil,
                    amountEstimated: Bool = false) {
            self.item = item; self.grams = grams; self.portionLabel = portionLabel; self.photoId = photoId
            self.amountEstimated = amountEstimated
        }
    }

    /// The coach's two parts in a log, handed in by the platform since the coach is app code. `fillGaps` is nil
    /// unless the wearer asked for missing nutrients to be estimated; `classify` gets the products as stored and
    /// as found (whose ingredient lists the stored copies do not keep) and answers how many it classified.
    public struct Coach: Sendable {
        public var fillGaps: (@Sendable ([FoodItem]) async -> [FoodItem])?
        public var classify: @Sendable (_ kept: [FoodItem], _ originals: [FoodItem]) async -> Int

        public init(fillGaps: (@Sendable ([FoodItem]) async -> [FoodItem])?,
                    classify: @escaping @Sendable (_ kept: [FoodItem], _ originals: [FoodItem]) async -> Int) {
            self.fillGaps = fillGaps; self.classify = classify
        }
    }

    /// What a log stored: the entries (for the health write), the products as kept and as found, and the
    /// classification still running after the save (nil without a coach), so a page can redraw when it ends.
    public struct Logged: Sendable {
        public let entries: [FoodLogEntry]
        public let kept: [FoodItem]
        public let originals: [FoodItem]
        public let classifying: Task<Int, Never>?
    }

    /// The origin every entry of a cart is stored with.
    public static func origin(of items: [FoodItem]) -> FoodLogEntry.Origin {
        items.contains { $0.source == .recipe } ? .recipe : .search
    }

    /// Logs `lines` eaten at `at` in one save. Nil when the cart is empty or the store refused the save.
    public static func log(_ lines: [Line], at: Date, meal: FoodLog.MealKind?, store: WhoopStore,
                           coach: Coach? = nil, now: Date = Date()) async -> Logged? {
        guard !lines.isEmpty else { return nil }
        let originals = lines.map(\.item)
        var items = originals
        for index in items.indices where items[index].source == .online {
            if let kept = await FoodLibrary.keptVersion(store: store, of: items[index].id) {
                items[index] = kept
            } else if let saved = await FoodLibrary.saveOwn(store: store, items[index], origin: .online, now: now) {
                items[index] = saved
            }
        }
        if let fillGaps = coach?.fillGaps {
            let filled = await fillGaps(items)
            if filled.count == items.count { items = filled }
        }
        let origin = origin(of: items)
        let entries = zip(lines, items).map { line, item in
            var entry = FoodLog.entry(for: item, grams: line.grams, at: at, origin: origin, portionLabel: line.portionLabel,
                                      meal: meal, photoId: line.photoId, now: now)
            if line.amountEstimated { entry.estimatedKeys = FoodEstimate.markingAmount(entry.estimatedKeys, estimated: true) }
            return entry
        }
        guard await FoodLog.save(store: store, entries) else { return nil }
        let kept = items
        let classifying = coach.map { coach in Task { await coach.classify(kept, originals) } }
        return Logged(entries: entries, kept: kept, originals: originals, classifying: classifying)
    }
}
