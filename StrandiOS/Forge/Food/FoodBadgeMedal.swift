#if os(iOS)
import SwiftUI
import StrandCore

/// One food badge drawn from the badge asset catalog.
struct FoodBadgeMedal: View {
    let badge: FoodBadges.Badge
    let earned: Bool
    var size: CGFloat = 88

    var body: some View {
        ForgeBadgeArt(name: Self.artName(badge, earned: earned), size: size)
    }

    static func artName(_ badge: FoodBadges.Badge, earned: Bool) -> String {
        let key = FoodText.badgeKey(badge).replacingOccurrences(of: ".", with: "-")
        return earned ? "badge-food-\(key)" : "badge-food-\(key)-ahead"
    }

    static func tint(for badge: FoodBadges.Badge) -> Color {
        switch badge {
        case .firstFullWeek, .days30, .days100: ForgeColor.effort
        case .goodWeek, .goodMonth: ForgeColor.fat
        case .habit: ForgeColor.nutrientLeaf
        }
    }
}
#endif
