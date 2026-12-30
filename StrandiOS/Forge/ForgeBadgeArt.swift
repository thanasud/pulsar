#if os(iOS)
import SwiftUI
import StrandAnalytics

extension GoalMotivation.BadgeFamily {
    /// Vertical centre of the number plaque inside the 240×240 badge frame.
    var plaqueY: CGFloat {
        switch self {
        case .trainingWeeks, .highRecovery: 189.0 / 240.0
        case .trainingHours: 187.0 / 240.0
        case .goodNights: 193.0 / 240.0
        default: 191.0 / 240.0
        }
    }
}

extension GoalMotivation.Badge {
    var earnedArtName: String { "badge-\(family.rawValue)-\(threshold)" }

    var aheadArtName: String {
        family == .specialDays ? "badge-specialDays-\(threshold)-ahead" : "badge-\(family.rawValue)-ahead"
    }

    var artName: String { isEarned ? earnedArtName : aheadArtName }
}

/// Renders one badge asset at a given square side, with an optional figure centred over the sill plaque.
struct ForgeBadgeArt: View {
    let name: String
    var size: CGFloat
    var label: String? = nil
    var earned: Bool = true
    var plaqueY: CGFloat = 191.0 / 240.0

    private static let aheadInk = Color(red: 0xA4 / 255.0, green: 0xAE / 255.0, blue: 0xC2 / 255.0)

    var body: some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .overlay {
                if let label, !label.isEmpty {
                    // Fixed point size: the numeral is part of the artwork and does not scale with Dynamic Type.
                    let fontRatio: CGFloat = label.count <= 2 ? 37.0 / 240.0 : label.count == 3 ? 34.0 / 240.0 : 29.0 / 240.0
                    Text(label)
                        .font(.system(size: size * fontRatio, weight: .heavy, design: .rounded))
                        .foregroundStyle(earned ? Color.white : Self.aheadInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .frame(maxWidth: size * 96.0 / 240.0)
                        .position(x: size / 2, y: size * plaqueY)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
#endif
