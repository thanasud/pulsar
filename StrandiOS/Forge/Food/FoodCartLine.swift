#if os(iOS)
import Foundation
import StrandCore

/// One line of the add sheet's cart: a food and how much of it.
struct FoodCartLine: Identifiable, Equatable {
    let id = UUID()
    var item: FoodItem
    var grams: Double
    var portionLabel: String?
    /// The meal photo this line was found from, kept on the entry it becomes.
    var photoId: String?
    /// The amount the coach read off a meal photo; while the line still holds it, the entry is marked as estimated.
    var estimatedGrams: Double?

    var amountEstimated: Bool { estimatedGrams.map { abs($0 - grams) < 0.01 } ?? false }

    var totals: NutrientAmounts { item.per100g.scaled(toGrams: grams) }
}
#endif
