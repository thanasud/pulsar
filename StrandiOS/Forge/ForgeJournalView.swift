import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// The journal as its own page on the iPhone (journal plan 2026-12-07, section G): the day in the same glass
/// cards over the same backdrop as Today, then what went together with the days and the reminder. The page used
/// to open on the What works screen with the journal on top; What works is now one tap away.
///
/// Analysis migration required: no.
struct ForgeJournalView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = JournalBookModel()
    @State private var offset = 0
    @State private var dayKey = JournalBookModel.today
    @AppStorage(CardAppearancePrefs.opacityKey) private var opacityPercent = ForgeCardModifier.defaultGlassPercent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Today's glass card and fill, so the journal's cards are Today's cards.
    static func style(opacity: Double) -> JournalStyle {
        JournalStyle(card: ForgeColor.card.opacity(opacity), fill: ForgeColor.fill, edge: ForgeColor.hairline,
                     cardRadius: 22, tileRadius: 16)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                JournalDayCard(model: model, dayOffset: $offset, dayAnchor: dayKey)
                Group {
                    NavigationLink { InsightsView(journal: model) } label: {
                        JournalCard { whatWentTogether }
                    }
                    .buttonStyle(.plain)
                    JournalCard { JournalReminderRow() }
                }
                // They follow the day, which decides where they stand.
                .opacity(model.page == nil ? 0 : 1)
                .allowsHitTesting(model.page != nil)
                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: model.page == nil)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 48)
        }
        .environment(\.journalStyle, Self.style(opacity: reduceTransparency ? 1 : Double(opacityPercent) / 100))
        .background { backdrop }
        .onAppear { refreshDay() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshDay() } }
    }

    private func refreshDay() {
        let key = JournalBookModel.today
        if key != dayKey { dayKey = key }
    }

    /// A deep tint behind the page, cool at the top and fading into the canvas, so the cards rest on a colour of
    /// the journal's own instead of flat black.
    private var backdrop: some View {
        ZStack {
            ForgeColor.canvas
            LinearGradient(colors: [StrandPalette.metricCyan.opacity(0.16), StrandPalette.restColor.opacity(0.10),
                                    ForgeColor.canvas.opacity(0)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.85))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The way to What works: a small drawn picture and one line on what the stored effects already say.
    private var whatWentTogether: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(StrandPalette.metricPurple.opacity(0.22)).frame(width: 26, height: 26).offset(x: -6)
                Circle().fill(StrandPalette.chargeColor.opacity(0.28)).frame(width: 26, height: 26).offset(x: 6)
                Image(systemName: "sparkles")
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ForgeColor.fill))
            VStack(alignment: .leading, spacing: 2) {
                Text("What went together")
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: effectsLine)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .contentShape(Rectangle())
    }

    private var effectsLine: String {
        guard model.historyLoaded else { return String(localized: "Looking at your answers…") }
        let shown = Set(model.effects.filter(\.shown).map(\.behaviourId)).count
        if shown > 0 { return String(localized: "\(shown) entries went together with your days.") }
        if let next = model.progress.first {
            let name = model.entries[next.behaviourId]?.name
                ?? JournalAnswers.label(forStored: next.behaviourId, languageTag: JournalLanguage.tag)
            return [name, String(localized: "\(next.daysNeeded) more days, then a first look.")].joined(separator: ": ")
        }
        return String(localized: "After a few days of answers, this fills in.")
    }
}
