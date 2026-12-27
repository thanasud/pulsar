import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// "How much should Forge say?" (plan "lebendig", step 3): the wearer's one dial over everything the app says on its
/// own, a week's pause, and every voice with when it last spoke and its own switch. Everything here reads and writes
/// the conversation ledger (`ConversationLedger.Book`, `ConversationVoices`), the same book every voice asks before
/// it speaks, so what this page shows is what the voices obey. Android twin: `ForgeConversationDial.kt`.
struct ConversationDialView: View {
    @EnvironmentObject private var repo: Repository
    @State private var page: ConversationVoices.Page?
    @State private var today = StoreReader.localDayKey(Date())

    init() {}

    var body: some View {
        ScreenScaffold(title: "How much should Forge say?") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                if let page {
                    // While paused the pause comes first: it is what holds now, and Resume is the one thing to do
                    // (forge rounds 2026-12-17, item 6).
                    if page.pausedUntil != nil { pauseGroup(page) }
                    levelGroup(page)
                    if page.pausedUntil == nil { pauseGroup(page) }
                    voicesGroup(page.rows.filter { $0.state != .alwaysOn })
                    alwaysOnGroup(page.rows.filter { $0.state == .alwaysOn })
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
        .pagePicture("bubble.left.and.bubble.right.fill", accent: "sparkle", tint: .indigo)
        .task { await load() }
    }

    // MARK: - The dial

    private func levelGroup(_ page: ConversationVoices.Page) -> some View {
        SettingsSubGroup(title: "On its own, Forge says",
                         footer: Text("Things that cannot wait, like a sign of getting ill or a strap about to lose your data, always come through.")) {
            ForEach(ConversationLedger.Level.allCases, id: \.self) { level in
                levelRow(level, selected: page.level == level)
            }
        }
    }

    private func levelRow(_ level: ConversationLedger.Level, selected: Bool) -> some View {
        Button {
            Task { await change { await $0.setLevel(level) } }
        } label: {
            HStack(alignment: .center, spacing: NoopMetrics.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.levelTitle(level))
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(Self.levelLine(level))
                        .settingsCaption()
                }
                Spacer(minLength: NoopMetrics.space2)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func levelTitle(_ level: ConversationLedger.Level) -> LocalizedStringKey {
        switch level {
        case .quiet: return "Quiet"
        case .important: return "Important"
        case .companion: return "Companion"
        }
    }

    static func levelLine(_ level: ConversationLedger.Level) -> LocalizedStringKey {
        switch level {
        case .quiet: return "Only what can't wait: your strap, your health, what you asked for"
        case .important: return "Plus what moves your goals and training"
        case .companion: return "Plus the morning talk, what it noticed and small wins"
        }
    }

    // MARK: - The pause

    @ViewBuilder
    private func pauseGroup(_ page: ConversationVoices.Page) -> some View {
        if let until = page.pausedUntil {
            SettingsSubGroup(title: "A break", footer: Text("Only things that cannot wait come through until then.")) {
                Text(ConversationVoicesText.pausedUntil(until))
                    .font(StrandFont.body.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, NoopMetrics.space2)
                SettingsSubAction(title: "Resume") {
                    Task { await change { await $0.pause(until: nil) } }
                }
            }
        } else {
            SettingsSubGroup(title: "A break",
                             footer: Text("For a week only things that cannot wait come through. Your choices above stay as they are.")) {
                SettingsSubAction(title: "Pause for 7 days") {
                    Task { await change { await $0.pauseForAWeek() } }
                }
            }
        }
    }

    // MARK: - The voices

    private func voicesGroup(_ rows: [ConversationVoices.Row]) -> some View {
        SettingsSubGroup(title: "Each voice",
                         footer: Text("Rarer means at most once a week. Off means this voice stays silent.")) {
            ForEach(rows, id: \.kind) { row in
                HStack(alignment: .center, spacing: NoopMetrics.space3) {
                    voiceText(row)
                    Spacer(minLength: NoopMetrics.space2)
                    voiceMenu(row)
                }
            }
        }
    }

    private func alwaysOnGroup(_ rows: [ConversationVoices.Row]) -> some View {
        SettingsSubGroup(title: "Always on", footer: Text("For things that matter. These cannot be switched off.")) {
            ForEach(rows, id: \.kind) { row in
                HStack(alignment: .center, spacing: NoopMetrics.space3) {
                    voiceText(row)
                    Spacer(minLength: NoopMetrics.space2)
                    Text(ConversationVoicesText.state(row.state))
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
    }

    private func voiceText(_ row: ConversationVoices.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ConversationVoicesText.name(row.kind))
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
            Text(ConversationVoicesText.line(row.kind))
                .settingsCaption()
            if let last = ConversationVoicesText.lastSaid(row, today: today) {
                Text(last)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func voiceMenu(_ row: ConversationVoices.Row) -> some View {
        Menu {
            Picker(selection: Binding(get: { row.state }, set: { state in
                Task { await change { await $0.setVoice(row.kind, state: state) } }
            })) {
                Text("On").tag(ConversationVoices.State.on)
                // "Rarer" only where the core can keep it (`NotificationVoice.offersRarer`).
                if row.offersRarer {
                    Text("Rarer (a week between)").tag(ConversationVoices.State.rarer)
                }
                Text("Off").tag(ConversationVoices.State.off)
            } label: {
                Text(ConversationVoicesText.name(row.kind))
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(ConversationVoicesText.state(row.state))
                    .font(StrandFont.body)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(.caption, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(StrandPalette.textSecondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(Text(ConversationVoicesText.name(row.kind)))
        .accessibilityValue(Text(ConversationVoicesText.state(row.state)))
    }

    // MARK: - Store

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let now = Date()
        today = StoreReader.localDayKey(now)
        page = await ConversationLedger.Book(store: store).voicesPage(today: today, now: Int(now.timeIntervalSince1970))
    }

    /// Writes one choice and reads the page again, so what it shows is what the ledger holds.
    private func change(_ write: (ConversationLedger.Book) async -> Void) async {
        guard let store = await repo.storeHandle() else { return }
        await write(ConversationLedger.Book(store: store))
        await load()
    }
}
