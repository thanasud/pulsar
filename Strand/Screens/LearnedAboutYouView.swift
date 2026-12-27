import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// "What Forge learned about you" (plan "lebendig", step 3; owner decision 2026-12-17): what the wearer's answers taught
/// the app, one line each, worded by the shared `LearnedAboutYouText` (Android shows the same lines,
/// `ForgeLearnedPage.kt`). Each line has "Not true" and "Forget", which act at once with five seconds to undo instead
/// of asking first. Only what was answered and stored is listed; it describes, it never names a cause.
///
/// Analysis migration required: no. Presentation and wearer marks.
struct LearnedAboutYouView: View {
    @EnvironmentObject private var repo: Repository
    @State private var words: LearnedAboutYouText.Words?
    /// Lines the wearer just marked, hidden at once while the mark is written.
    @State private var hidden: Set<String> = []
    @State private var pending: Pending?
    @State private var undoTimer: Task<Void, Never>?
    /// The last store write; each write waits for the one before, so a quick "Undo" never lands before its mark.
    @State private var lastWrite: Task<Void, Never>?

    /// How long "Undo" stays.
    static let undoSeconds: UInt64 = 5

    struct Pending: Equatable {
        let id: String
        let mark: LearnedAboutYou.Mark
        /// Taking back the wearer's own verdict ("Less of this", a letter that did not fit) rather than correcting
        /// something learned.
        var takenBack = false
    }

    private var sections: [LearnedAboutYouText.Section] {
        (words?.sections ?? []).compactMap { section in
            let lines = section.lines.filter { !hidden.contains($0.id) }
            return lines.isEmpty ? nil : LearnedAboutYouText.Section(source: section.source, title: section.title, lines: lines)
        }
    }

    var body: some View {
        // Forge pages carry no header subtitle (`classicOnlySubtitle`); the line stands at the top of the content.
        ScreenScaffold(title: "What Forge learned",
                       subtitle: classicOnlySubtitle("What your answers taught the app. Anything wrong? Correct it here.")) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                if NoopVisualStyle.skin == .forge {
                    Text("What your answers taught the app. Anything wrong? Correct it here.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if words == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, NoopMetrics.space6)
                } else if sections.isEmpty {
                    emptyState
                } else {
                    ForEach(sections, id: \.source) { section in
                        sectionView(section)
                    }
                    Text("Only what you answered is listed. A line says what went together, never what caused it.")
                        .settingsCaption()
                        .padding(.horizontal, 6)
                }
                // The page's footer: what Forge's figures rest on (wave 2, "How accurate is Forge?").
                if words != nil {
                    NavigationLink { AccuracyView() } label: {
                        Text("How accurate is Forge?")
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let pending {
                undoBar(pending)
                    .padding(.horizontal, NoopMetrics.space4)
                    .padding(.bottom, NoopMetrics.space2)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: pending)
        .pagePicture("lightbulb.fill", accent: "sparkle", tint: .yellow)
        .task { await load() }
        .onDisappear {
            // Leaving the page ends the undo window: what a mark asks of the coach's memory runs now.
            undoTimer?.cancel()
            if pending != nil { pending = nil; commit() }
        }
    }

    // MARK: - Parts

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            #if os(iOS)
            // A photograph while nothing is learned yet, decorative only; the picture lives in the iOS catalogue.
            GoalHeroImage(name: "emptyLearned")
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                .padding(.bottom, NoopMetrics.space2)
            #endif
            Text("Nothing learned yet")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            Text("When you answer the app's questions, how you slept, how a workout felt, whether a detected activity was training, what it learned shows up here.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopMetrics.space4)
        .background(StrandPalette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: NoopVisualStyle.compactRadius, style: .continuous))
    }

    private func sectionView(_ section: LearnedAboutYouText.Section) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(section.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 6)
            SettingsList {
                ForEach(section.lines, id: \.id) { line in
                    lineRow(line)
                }
            }
        }
    }

    private func lineRow(_ line: LearnedAboutYouText.Line) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                Text(line.text)
                    .font(SettingsRowFont.value)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = line.note {
                    Text(note).settingsCaption()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if actions(line) == [.undo] {
                // The wearer's own verdict: one plain "Undo", in sight, rather than a correction menu.
                Button { act(line.id, .forgotten, takenBack: true) } label: {
                    Text("Undo").font(StrandFont.footnote.weight(.semibold))
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityLabel(Text("Undo: \(line.text)"))
            } else if !actions(line).isEmpty {
                Menu {
                    menuItems(line)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(.body))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                #if os(macOS)
                .menuStyle(.borderlessButton)
                .fixedSize()
                #endif
                .accessibilityLabel(Text("Correct this"))
            }
        }
        .padding(.vertical, NoopMetrics.space3)
        .contextMenu { menuItems(line) }
    }

    @ViewBuilder
    private func menuItems(_ line: LearnedAboutYouText.Line) -> some View {
        ForEach(actions(line), id: \.self) { action in
            switch action {
            case .notTrue:
                Button { act(line.id, .notTrue) } label: { Label("Not true", systemImage: "xmark.circle") }
            case .forget:
                Button(role: .destructive) { act(line.id, .forgotten) } label: { Label("Forget", systemImage: "trash") }
            case .undo:
                Button { act(line.id, .forgotten, takenBack: true) } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
            }
        }
    }

    private func actions(_ line: LearnedAboutYouText.Line) -> [LearnedAboutYou.Action] {
        line.actions.compactMap(LearnedAboutYou.Action.init(rawValue:))
    }

    private func undoBar(_ p: Pending) -> some View {
        let message = p.takenBack ? String(localized: "Taken back.")
            : p.mark == .notTrue ? String(localized: "Marked as not true.") : String(localized: "Forgotten.")
        return HStack(spacing: NoopMetrics.space3) {
            Text(message)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: NoopMetrics.space2)
            Button { undo(p) } label: {
                Text("Undo").font(StrandFont.footnote.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.accent)
        }
        .padding(NoopMetrics.space3)
        .background(StrandPalette.surfaceOverlay,
                    in: RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
            .strokeBorder(StrandPalette.hairline, lineWidth: 1))
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Actions

    private func load() async {
        guard let store = await repo.storeHandle() else {
            words = LearnedAboutYouText.Words(sections: [])
            return
        }
        let reader = repo.storeReader(store)
        let settings = Dictionary(((try? await store.journalBehaviourSettings()) ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { _, b in b })
        let tag = Repository.journalLanguageTag
        words = await LearnedAboutYouText.words(reader: reader, name: {
            JournalAnswers.displayName($0, languageTag: tag, settings: settings)
        })
        hidden = []
    }

    /// Acts at once: the line goes and the mark is stored; five seconds to undo. A second mark ends the first
    /// one's window.
    private func act(_ id: String, _ mark: LearnedAboutYou.Mark, takenBack: Bool = false) {
        if pending != nil { finishWindow() }
        hidden.insert(id)
        let next = Pending(id: id, mark: mark, takenBack: takenBack)
        pending = next
        write { store in await LearnedAboutYouText.mark(id: id, mark: mark, store: store) }
        undoTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.undoSeconds * 1_000_000_000)
            guard !Task.isCancelled, pending == next else { return }
            finishWindow()
        }
    }

    private func undo(_ p: Pending) {
        undoTimer?.cancel()
        pending = nil
        hidden.remove(p.id)
        write { store in await LearnedAboutYouText.mark(id: p.id, mark: nil, store: store) }
    }

    /// The undo window is over: what the mark asks of a source with no lossless undo runs now.
    private func finishWindow() {
        undoTimer?.cancel()
        pending = nil
        commit()
    }

    private func commit() {
        write { store in await LearnedAboutYouText.commit(store: store) }
    }

    /// Runs `body` on the store after every write started before it.
    private func write(_ body: @escaping @MainActor (WhoopStore) async -> Void) {
        let previous = lastWrite
        lastWrite = Task { @MainActor in
            await previous?.value
            guard let store = await repo.storeHandle() else { return }
            await body(store)
        }
    }
}
