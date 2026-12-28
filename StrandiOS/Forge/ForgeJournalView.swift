import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// The journal as its own page on the iPhone (journal plan 2026-12-07, section G): the day in the same glass
/// cards over the same backdrop as Today, then the way to What works and the reminder. Since the navigation round of
/// 2026-12-17 it is the one journal page: the old journal page's experiments, effects, activity costs and caffeine
/// follow underneath (`InsightsView` hosted on this page's journal), and What works (`InsightsHubView`) is one tap.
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
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var repo: Repository
    /// What works per behaviour (`JournalWhatWorksText`, Forge rounds wave 2), read again when the journal changes.
    /// Seeded from the last read of this run (`ForgeLastValues`), so the page opened again draws the lines at once.
    @State private var whatWorks: [JournalWhatWorksText.Line] = ForgeLastValues.value(ForgeLastValues.dayKey("journal.whatWorks")) ?? []
    /// The lines have been read once. With the journal's own history (`model.week`) that is when the card may say that
    /// nothing has filled in yet.
    @State private var whatWorksRead = false
    /// A journal nobody writes in (nothing answered this week or today, no effect worked out) heads itself with a
    /// photograph. The same rule as Android's `ForgeJournalPage`, read from what the page already loaded.
    private var unwritten: Bool {
        model.week?.daysAnswered == 0 && model.page?.answered == 0 && model.effects.isEmpty
    }

    /// Today's glass card and fill, so the journal's cards are Today's cards.
    static func style(opacity: Double) -> JournalStyle {
        JournalStyle(card: ForgeColor.card.opacity(opacity), fill: ForgeColor.fill, edge: ForgeColor.hairline,
                     cardRadius: 22, tileRadius: 16)
    }

    /// Set by the + sheet's Medication entry: the page then opens at that section. Read once.
    static var opensAtMedication = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if unwritten {
                    // An unwritten journal's picture, decorative only, gone with the first answer.
                    GoalHeroImage(name: "emptyJournal")
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                }
                JournalDayCard(model: model, dayOffset: $offset, dayAnchor: dayKey)
                // A closure link: the page also opens in the Log sheet's own stack, which knows no route values.
                Group {
                    NavigationLink { InsightsHubView() } label: {
                        JournalCard {
                            whatWentTogether
                            whatWorksLines
                        }
                    }
                    .buttonStyle(.plain)
                    JournalCard { JournalReminderRow() }
                    InsightsView(hostJournal: model, hostRevision: model.revision)
                        .padding(.top, 8)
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
        .forgeUndoBar(model.undo)
        .background { backdrop }
        .onAppear {
            refreshDay()
            // The Today journal widget's day (#656), consumed once on arrival.
            if let day = router.pendingJournalDayOffset {
                offset = day
                router.pendingJournalDayOffset = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshDay() } }
        .task(id: model.revision) {
            await loadWhatWorks()
        }
        .task(id: model.page == nil) {
            guard Self.opensAtMedication, model.page != nil else { return }
            Self.opensAtMedication = false
            try? await Task.sleep(nanoseconds: 200_000_000)
            proxy.scrollTo(JournalBehaviourCategory.medication.rawValue, anchor: .top)
        }
        }
    }

    private func loadWhatWorks() async {
        guard let store = await repo.storeHandle() else { return }
        let lines = await JournalWhatWorksText.lines(store: store, languageTag: JournalLanguage.tag)
        guard !Task.isCancelled else { return }
        if lines != whatWorks { whatWorks = lines }
        whatWorksRead = true
        ForgeLastValues.keep(lines, ForgeLastValues.dayKey("journal.whatWorks"))
    }

    /// Per behaviour the wearer logs: what went together, on how many days, and whether it holds up; or what is still
    /// missing for a statement. The same lines as the learned page's "What works".
    @ViewBuilder private var whatWorksLines: some View {
        if !whatWorks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(whatWorks, id: \.id) { line in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: line.name)
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(verbatim: line.text)
                            .font(StrandFont.subhead)
                            .foregroundStyle(line.verdict == JournalWhatWorks.Verdict.tooFew.rawValue
                                             ? StrandPalette.textTertiary : StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let note = line.note {
                            Text(verbatim: note)
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                Text("What went together on your days, not what caused it.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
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
                Text(whatWorks.isEmpty ? String(localized: "What went together") : String(localized: "What works"))
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                if let effectsLine {
                    Text(verbatim: effectsLine)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LoadingBar(width: 180, height: 12)
                        .accessibilityElement()
                        .accessibilityLabel(Text("loading"))
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .contentShape(Rectangle())
    }

    /// nil while the journal's history is still being read.
    private var effectsLine: String? {
        // The lines below say each entry's state and count; the header then only says where the tap leads.
        if !whatWorks.isEmpty { return String(localized: "What went together with your scores") }
        let shown = Set(model.effects.filter(\.shown).map(\.behaviourId)).count
        if shown > 0 { return String(localized: "\(shown) entries went together with your days.") }
        if let next = model.progress.first {
            let name = model.entries[next.behaviourId]?.name
                ?? JournalAnswers.label(forStored: next.behaviourId, languageTag: JournalLanguage.tag)
            return [name, String(localized: "\(next.daysNeeded) more days, then a first look.")].joined(separator: ": ")
        }
        guard whatWorksRead, model.week != nil else { return nil }
        return String(localized: "After a few days of answers, this fills in.")
    }
}
