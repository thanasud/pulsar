#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign

/// The short celebration of a newly earned badge.
struct FoodBadgeCelebration: View {
    let earned: FoodBadges.Earned
    let done: () -> Void
    @State private var shown = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    Text("New badge").font(ForgeFont.caption.weight(.semibold)).foregroundStyle(ForgeColor.secondary)
                        .accessibilityAddTraits(.isHeader)
                    BadgeArrivalView(
                        earnedName: FoodBadgeMedal.artName(earned.badge, earned: true),
                        aheadName: FoodBadgeMedal.artName(earned.badge, earned: false),
                        size: 170,
                        tint: FoodBadgeMedal.tint(for: earned.badge)
                    )
                    .padding(.vertical, 22)
                    Text(FoodText.badgeTitle(earned.badge)).font(ForgeFont.headerTitle).foregroundStyle(ForgeColor.text)
                        .multilineTextAlignment(.center)
                    Text(FoodText.badgeDetail(earned.badge)).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(action: done) {
                Text("Nice").font(.headline).foregroundStyle(ForgeColor.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(ForgeColor.accent, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.72), .large])
        .presentationDragIndicator(.visible)
        .solidSheet()
        .sensoryFeedback(.success, trigger: shown)
        .onAppear { shown = true }
    }
}
#endif
