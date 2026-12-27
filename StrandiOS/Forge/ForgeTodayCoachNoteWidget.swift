#if os(iOS)
import SwiftUI
import StrandDesign

/// The coach's latest stored brief line, the same one the Home Screen widget quotes, on the surface and under the head
/// every card has. A tap opens the coach.
struct ForgeCoachNoteWidget: View {
    @Environment(\.forgeOpenCoach) private var openCoach

    /// The stored brief with the moment it was written, so one from an earlier day says which.
    private let brief = WidgetCoachBrief.load()

    private var note: String? {
        brief?.text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n").first.map(String.init)
    }

    var body: some View {
        if let openCoach {
            Button {
                openCoach(CoachEntryPage(kind: .today, day: Repository.logicalDayKey(Date()),
                                         suggestions: ForgeCoachButton.suggestions(for: .today)))
            } label: { card(opens: true) }
                .buttonStyle(LiquidPressStyle())
                .accessibilityHint(Text("Opens the coach for this page"))
        } else {
            // The coach is off: the last note stays readable, and nothing promises a page.
            card(opens: false)
        }
    }

    private func card(opens: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForgeTileHeader(symbol: "text.bubble.fill", title: String(localized: "Coach note"),
                            tint: StrandPalette.metricPurple, chevron: opens)
            if let note {
                Text(verbatim: note).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let age = brief?.age(at: Date()) {
                    Text(verbatim: age).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            } else {
                ForgeTileEmpty(symbol: nil, text: String(localized: "No note yet. The coach writes one with its morning brief."),
                               tint: StrandPalette.metricPurple)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .accessibilityElement(children: .combine)
    }
}
#endif
