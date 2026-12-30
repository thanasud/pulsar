#if os(iOS)
import SwiftUI

/// The coach in a main page's header (owner, 2026-11-21), left of the search. It replaces the coach tab: an
/// iPhone's tab bar holds five, and Nutrition took the fifth place. Shown only while the coach is on (the tab
/// shell sets `forgeOpenCoach` then). A tap tells the coach the page and its day and opens the same chat, with
/// the page's suggestions as chips; a dot marks a message the coach wrote on its own.
struct ForgeCoachButton: View {
    let page: CoachEntryPage.Kind
    /// The day the page shows, `yyyy-MM-dd`.
    var day: String?
    @Environment(\.forgeOpenCoach) private var openCoach

    var body: some View {
        if let openCoach {
            Button(action: {
                HelpTour.mark(.coach)
                openCoach(CoachEntryPage(kind: page, day: day, suggestions: Self.suggestions(for: page)))
            }) {
                // The coach's own face, where a sparkle stood (calm-chrome round, 2026-12-14): the one header
                // control that is a person, so it leads by being a face rather than by an accent fill.
                ForgeHeaderSlot(label: "Coach") {
                    CoachAvatarView(size: 36)
                        .overlay(alignment: .topTrailing) { ForgeCoachUnseenDot() }
                }
                .accessibilityShowsLargeContentViewer { Label("Coach", systemImage: "bubble.left.and.text.bubble.right") }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Coach"))
            .modifier(ForgeCoachStatusValue())
            .accessibilityHint(Text("Opens the coach for this page"))
        }
    }

    /// Two questions per page, about what it shows.
    static func suggestions(for page: CoachEntryPage.Kind) -> [String] {
        switch page {
        case .today:
            return [String(localized: "How is my day looking?"), String(localized: "Should I train hard today?")]
        case .training:
            return [String(localized: "How was my training load this week?"), String(localized: "What should I train next?")]
        case .nutrition:
            return [String(localized: "What am I still missing today?"), String(localized: "How was my nutrition this week?")]
        case .sleep:
            return [String(localized: "Why was my night like this?"), String(localized: "When should I go to bed tonight?")]
        case .health:
            return [String(localized: "Is anything unusual?"), String(localized: "How are my values developing?")]
        }
    }
}
#endif
