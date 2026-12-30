import SwiftUI
import StrandDesign
import StrandCore
import SemanticMemory

/// Everything that configures Coach, moved out of the chat so the conversation stays clean: provider /
/// key / model setup, the data-consent opt-ins, coaching persona, daily check-in, persistent memory,
/// and the editable system prompt. Presented as a sheet from the chat's gear button.
///
/// Bindings are the same `AICoachEngine` properties the old inline cards used — only relocated, not
/// rewired. Design-system tokens only, per `docs/CONTRIBUTING.md`.
struct CoachSettingsView: View {
    enum ModelRefreshStatus: Equatable {
        case idle, working
        case done(Int)
        case failed(String)
    }

    @EnvironmentObject var coach: AICoachEngine
    @Environment(\.dismiss) private var dismiss

    /// The chat presents settings as a standalone sheet, so this view normally owns its NavigationStack.
    /// More already supplies a bound stack; nesting another one there makes SwiftUI update two navigation
    /// authorities in the same frame and leaves the More path unable to accept later pushes.
    private let usesHostNavigation: Bool

    init(usesHostNavigation: Bool = false) {
        self.usesHostNavigation = usesHostNavigation
    }

    /// Apple-inspired leading-icon coloring (SettingsView's "Apple-inspired colors") — same switch that
    /// recolors the More tab and the rest of Coach's screens. See `CoachIconColors`.
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) var appleHealthColors = AppleInspiredColorsPrefs.defaultEnabled

    /// Pending key text (never persisted here, handed to `setKey`).
    @State var keyDraft: String = ""
    /// Whether `keyDraft` renders as plaintext (show/hide toggle, #P4 5.1) — while TYPING a new key
    /// only; the already-stored key is never loaded back into this field to be revealed.
    @State var keyDraftVisible: Bool = false
    /// Sign in with ChatGPT: the attempt in flight (kept alive for its length), and what to say when it failed.
    @State var chatGPTLogin: ChatGPTLoginController?
    @State var chatGPTSignInError: String?
    /// OpenAI's guidelines ask for a one-time note on the first sign-in that the plan is now in use.
    @AppStorage("ai.chatgpt.welcomed") var chatGPTWelcomed = false
    @AppStorage(StudioCoachReview.settingKey) private var studioWeeklyReview = true
    @State var showChatGPTWelcome = false
    /// Confirmation gate before `clearKey()` — a deliberately separate, harder-to-reach action from
    /// Disconnect (#P4 4.3), since it actually deletes the Keychain key.
    @State var showForgetKeyConfirm = false
    /// The same gate for the sweeping version, which removes every provider's key at once.
    @State var showForgetAllKeysConfirm = false
    /// Presents the "How Coach works" transparency page (#P6 6.2).
    @State var showCoachInfo = false
    /// What the last "Refresh models" came to.
    @State var modelRefresh = ModelRefreshStatus.idle
    @State var promptExpanded: Bool = false
    @State var promptDraft: String = ""
    @State var modelSearchTarget: CoachModelRole?
    @State var checkInOn: Bool = CoachCheckIn.isEnabled
    @State var checkInTime: Date = CoachCheckIn.timeAsDate
    @State var checkInMode: CoachCheckIn.Mode = CoachCheckIn.mode
    /// The learned habitual wake minute mirrored into view state, so the `.afterWake` readout updates
    /// after the async refresh writes it (reading UserDefaults directly wouldn't re-render).
    @State var checkInResolvedWake: Int? = CoachCheckIn.resolvedWakeMinutes
    @State var checkInDenied: Bool = false
    /// The scheduled morning brief (iOS only — it rides a `BGAppRefreshTask`, which macOS has no
    /// equivalent of; the macOS coach generates its brief when the screen opens, as it always has).
    @State var briefOn: Bool = CoachBriefScheduler.isEnabled
    @AppStorage(CoachDailyLetters.Kind.morning.enabledKey) var morningLetterOn = true
    @AppStorage(CoachDailyLetters.Kind.evening.enabledKey) var eveningLetterOn = true
    @AppStorage(CoachDailyLetters.lengthKey) var letterLength = CoachDailyLetters.Length.normal.rawValue
    @State var briefTime: Date = CoachBriefScheduler.timeAsDate
    @State var briefDenied: Bool = false
    @State var planReminderOn: Bool = PlanReminder.isEnabled
    @State var planReminderDenied: Bool = false
    /// Fine-grained purpose toggles are intentionally secondary to the three simple privacy modes.
    @AppStorage(CoachDataAccessMode.expertChosenKey) var dataAccessExpertMode = false
    /// The Coach is an explicit opt-in feature. It starts off on a new installation, including when no
    /// provider/key has been configured yet; the settings remain reachable so setup is never a dead end.
    @AppStorage(CoachFeaturePrefs.enabledKey) var coachFeatureEnabled = false

    // MARK: Hub attention badges

    /// A blank model is the one "configured yet still broken" state reachable from the hub: Custom can
    /// be `isConfigured` (a base URL was saved) with no model chosen, and `send()` would otherwise be the
    /// first place this surfaces (as an opaque 400 further down the line).
    private var connectionNeedsAttention: Bool {
        coach.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The daily check-in LOOKS on but silently never fires once notification authorization is revoked
    /// (in iOS Settings, outside the app) — `checkInDenied` alone only catches a denial from THIS
    /// session's toggle; `refreshCheckInAuthorization` below also catches a revocation from any time.
    private var coachingNeedsAttention: Bool { (checkInOn && checkInDenied) || (briefOn && briefDenied) }

    /// A fact the coach saved but can't rely on until the user says it's right. An injury, goal or
    /// physiology fact is stored unconfirmed and is barred from the block that frames every reply, so
    /// one sitting here unanswered is a memory doing nothing — and until this badge existed there was
    /// nothing anywhere to say so.
    private var memoryNeedsAttention: Bool {
        memory.facts.contains { $0.verification == .pendingConfirmation }
    }

    /// Re-check authorization whenever the Coaching subpage appears, so a permission revoked in iOS
    /// Settings since the toggle was last touched still surfaces as "needs attention" instead of staying
    /// silently broken.
    private func refreshCheckInAuthorization() async {
        guard checkInOn else { return }
        checkInDenied = await !CoachCheckIn.isCurrentlyAuthorized()
    }
    @ObservedObject var memory = CoachMemory.shared
    @ObservedObject private var semanticMemory = CoachSemanticMemory.shared
    /// The coach's identity (#R9) — name, avatar, tone. Observed so the `identityBar` row updates live.
    @ObservedObject private var identityStore = CoachIdentityStore.shared
    /// The structured goal (P3). The memory card's field still edits its title inline; the full editor
    /// with target/date/pace lives in the dedicated goal card.
    @ObservedObject private var goalStore = CoachGoalStore.shared
    @ObservedObject var usage = CoachUsageLog.shared
    @State var memoryExpanded: Bool = false
    /// Opt-in: opening Today on a new day generates a workout suggestion. Same key MorningSuggestionCard
    /// reads. Default OFF — a Today-triggered generation is the one thing that talks to the network on
    /// open, so it must be chosen.
    @AppStorage("coach.morningSuggestion") var morningSuggestionOn = false
    /// In-place fact editing: the fact being edited + its working text.
    @State var editingFactID: UUID?
    @State var editingFactText: String = ""
    /// Adding a fact by hand. The user knows their own constraints better than the coach infers them,
    /// and until now `add` was reachable only by the model.
    @State var addingFact = false
    @State var newFactText: String = ""
    @State var newFactCategory: CoachMemory.Category = .other
    @State private var showMemoryCapacityAlert = false
    /// Which facts have their provenance row open — per fact, so opening one doesn't open all of them.
    @State var expandedFactIDs: Set<UUID> = []
    /// Guards "Forget everything", which drops up to 120 facts irreversibly and used to fire on the tap.
    /// Two steps, not one: nothing here is recoverable, so the first asks and the second says what is
    /// actually being lost before it goes.
    @State var showForgetAllConfirm = false
    @State var showForgetAllFinalConfirm = false
    /// What the last "Summarise this chat now" tap actually did. Repeat taps on an already-processed
    /// chat are a no-op by design (they'd otherwise re-distil the same facts into duplicate memory
    /// entries), and a button that silently does nothing reads as a broken button — so it says so.
    @State var summarizeOutcome: AICoachEngine.SummarizeOutcome?

    @ViewBuilder
    var body: some View {
        if usesHostNavigation {
            settingsContent
        } else {
            NavigationStack { settingsContent }
        }
    }

    private var settingsContent: some View {
        LoadingFade(loaded: coach.isConfigured) {
            ScrollView {
                VStack(spacing: 16) {
                    if showsPageBanner { SettingsPageBanner(page: .coach) }
                    coachFeatureBar
                    setupCard
                    readPreviewCard
                    if previewAccessMode == .expert { singleAccessBars }
                    privacyFootnote
                }
                .padding(16)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
        } content: {
            hub
        }
        .onChangeCompat(of: coach.provider) { _ in keyDraft = ""; modelRefresh = .idle }
        .onChangeCompat(of: coachFeatureEnabled) { enabled in
            // Existing chats, memory and all health data stay on device. Only future Coach surfaces
            // and automation stop; turning it back on restores the person's saved preferences.
            if !enabled {
                checkInOn = false
                CoachCheckIn.setEnabled(false)
            }
            // The daily brief's scheduled request, delivered notifications and widget text are AI output
            // too; withdraw them rather than leave them on display after the switch went off. (#2269)
            CoachBriefScheduler.applyMasterSwitch(enabled)
            // The evening letter takes the wind-down reminder's place only while the coach is on.
            WindDownNudge.applyLetterSwitch()
        }
        .navigationTitle(showsPageBanner ? Text(SettingsPage.coach.title) : Text("Coach settings"))
        #if !os(macOS)
        // Opened as a Settings page in the new design it reads like the other pages: large title, then the
        // page's head. Opened on its own it keeps the compact title of a sheet.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .coachRootHead(showsPageBanner)
        .toolbar {
            if !usesHostNavigation {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert("Edit fact", isPresented: editingBinding) {
            TextField("Fact", text: $editingFactText)
            Button("Cancel", role: .cancel) { editingFactID = nil }
            Button("Save") {
                if let id = editingFactID {
                    memory.update(id, text: editingFactText, confirmedByUser: true)
                }
                editingFactID = nil
            }
        }
        .sheet(item: $modelSearchTarget, content: modelSearchSheet)
        .sheet(isPresented: $addingFact) { addFactSheet }
    }

    /// Adding a fact by hand. Saved as the user's own words, so it is confirmed on the spot and can
    /// frame every reply the moment it's pinned — unlike an inference, which has to be asked about.
    private var addFactSheet: some View {
        NavigationStack {
            subpageScaffold {
                NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("One short sentence the coach should know about you — a constraint, an injury, how you like to train.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        TextField("Fact", text: $newFactText, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(SettingsRowFont.title)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1...4)
                            .padding(8)
                            .background(StrandPalette.surfaceInset,
                                        in: RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous)
                                .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                            .accessibilityLabel("Fact")
                        Picker("Category", selection: $newFactCategory) {
                            ForEach(CoachMemory.Category.allCases, id: \.self) { category in
                                Text(LocalizedStringKey(category.label)).tag(category)
                            }
                        }
                        .pickerStyle(.menu)
                        .appleInspiredTint("coach")
                    }
                }
            }
            .navigationTitle("Add a fact")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { addingFact = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let saved = memory.add(newFactText,
                                               category: newFactCategory,
                                               source: .user,
                                               confirmedByUser: true)
                        if saved {
                            addingFact = false
                        } else {
                            showMemoryCapacityAlert = true
                        }
                    }
                    .disabled(newFactText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Memory", isPresented: $showMemoryCapacityAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Nothing was saved. Coach memory is full of pinned or more strongly verified facts. Remove one before trying again.")
            }
        }
    }

    /// Drives the edit-fact alert from `editingFactID` without a separate bool.
    private var editingBinding: Binding<Bool> {
        Binding(get: { editingFactID != nil }, set: { if !$0 { editingFactID = nil } })
    }

    /// True when this screen is a page of the new design's Settings, which opens every page on its head.
    private var showsPageBanner: Bool { usesHostNavigation && NoopVisualStyle.skin == .forge }

    // MARK: - Hub

    /// The configured-state landing page: the status pill, then five rows drilling into their own
    /// subpages. Used to be one scroll of 11 stacked cards; every card below is UNCHANGED — only which
    /// page it lives on moved. Titles/subtitles are written as literal `Text(...)` calls (not routed
    /// through a shared `title: String` helper parameter) on purpose: `Tools/i18n_audit.py` only
    /// recognises a translatable string when it's a literal argument directly at a `Text(`/
    /// `.navigationTitle(` call site — piping it through a variable first would make these 10 new
    /// strings invisible to the very gate that just closed 27 identical gaps fork-wide (M1).
    private var hub: some View {
        ScrollView {
            VStack(spacing: 16) {
                if showsPageBanner { SettingsPageBanner(page: .coach) }
                coachFeatureBar
                connectedHeader

                if NoopVisualStyle.skin == .forge {
                    hubRows
                    privacyFootnote
                } else {
                    hubCards
                }
            }
            .padding(16)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }

    /// The new design's index of the Coach pages: one card of rows, what each holds behind its info symbol.
    /// Every row is about the coach, whose purple the "Enable AI Coach" switch above holds; each row takes the
    /// hue of what it holds instead, so no colour repeats on the page.
    private var hubRows: some View {
        SettingsList {
            // Who the coach is and how it talks: the mind topic.
            hubRow(SettingsIcon("person.crop.circle.fill", topic: .mind), Text("Personality"),
                   Text("Who the coach is, how it talks, and your own instructions."),
                   attention: false) { personalitySubpage }
            // Coach topic, which the switch above holds; blue is free.
            hubRow(SettingsIcon("bubble.left.and.bubble.right.fill", hue: .blue), Text("Chat"),
                   Text("Reading aloud, suggestions and how long chats are kept."),
                   attention: false) { chatSubpage }
            // Alerts keep red, as in the Settings index.
            hubRow(SettingsIcon("bell.badge.fill", hue: .red), Text("When the coach gets in touch"),
                   Text("Morning brief, check-ins and reminders."),
                   attention: coachingNeedsAttention) { contactSubpage }
            hubRow(SettingsIcon("brain", topic: .journal), Text("Memory"), Text("What the coach remembers."),
                   attention: memoryNeedsAttention) { memorySubpage }
            hubRow(SettingsIcon("lock.shield.fill", topic: .water), Text("Data and privacy"),
                   Text("What the coach may read, voice messages and photos."),
                   attention: false) { privacySubpage }
            // A device setting, but Chat holds blue; orange is free.
            hubRow(SettingsIcon("key.fill", hue: .orange), Text("Provider and model"),
                   Text("API key, models, usage and a daily limit."),
                   attention: connectionNeedsAttention) { connectionSubpage }
        }
    }

    private func hubRow<Page: View>(_ icon: SettingsIcon, _ title: Text, _ info: Text,
                                    attention: Bool, @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink { CoachLiveSubpage(coach: coach, content: page) } label: {
            HStack(spacing: 8) {
                SettingsRowLabel(icon: icon, title: title, info: info)
                Spacer(minLength: 8)
                attentionBadge(attention)
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(attention ? "Needs attention" : "")
    }

    @ViewBuilder
    private var hubCards: some View {
        hubCard("person.crop.circle", Text("Personality"),
                Text("Who the coach is, how it talks, and your own instructions."),
                attention: false) { personalitySubpage }
        hubCard("bubble.left.and.bubble.right", Text("Chat"),
                Text("Reading aloud, suggestions and how long chats are kept."),
                attention: false) { chatSubpage }
        hubCard("bell.badge", Text("When the coach gets in touch"),
                Text("Morning brief, check-ins and reminders."),
                attention: coachingNeedsAttention) { contactSubpage }
        hubCard("brain", Text("Memory"), Text("What the coach remembers."),
                attention: memoryNeedsAttention) { memorySubpage }
        hubCard("lock.shield", Text("Data and privacy"),
                Text("What the coach may read, voice messages and photos."),
                attention: false) { privacySubpage }
        hubCard("key.fill", Text("Provider and model"),
                Text("API key, models, usage and a daily limit."),
                attention: connectionNeedsAttention) { connectionSubpage }
        privacyFootnote
    }

    private func hubCard<Page: View>(_ symbol: String, _ title: Text, _ info: Text, attention: Bool,
                                     @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink { CoachLiveSubpage(coach: coach, content: page) } label: {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .foregroundStyle(StrandPalette.accent)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        title.font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        info.font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    attentionBadge(attention)
                    Image(systemName: "chevron.right")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(attention ? "Needs attention" : "")
    }

    /// A small dot on a hub row when something on its subpage needs the user's attention — computed
    /// fresh each render from state already loaded for the row, no separate persistence. The row's own
    /// `.accessibilityValue` carries the same signal for VoiceOver, since a dot alone is purely visual.
    @ViewBuilder
    private func attentionBadge(_ needsAttention: Bool) -> some View {
        if needsAttention {
            Circle()
                .fill(StrandPalette.statusWarning)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        }
    }

    /// Shared scroll/padding/background scaffold for a subpage. Deliberately takes NO title parameter —
    /// each subpage applies its own literal `.navigationTitle("...")` outside this wrapper, for the same
    /// scanner-visibility reason as the hub rows above.
    private func subpageScaffold<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 16) { content() }
                .padding(16)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Provider, key, model, token usage, disconnect. Was reachable only by first tapping Disconnect —
    /// `providerConfigFields` now lives here too so switching provider or model doesn't require that.
    private var connectionSubpage: some View {
        subpageScaffold {
            providerConfigFields
            connectionTestRow
            CoachProviderCapabilitiesCard()
                .environmentObject(coach)
            backgroundModelsSection
            CoachDailyLimitCard()
            tokenUsageBar
            cumulativeUsageBar
            openRouterBalanceBar
            disconnectRow
        }
        .navigationTitle("Provider and model")
        .coachSubpageHead("Provider and model")
    }

    /// The cheaper models the coach uses for BACKGROUND work, gathered in one place next to the coaching
    /// model (#P5 5.2–5.4 / 6.1): a `.summary` model (distilling finished chats into memory) and a
    /// `.cardAnalysis` model (a short read of one health card). Both default to the provider's cheap
    /// model when left blank, so a user who ignores this pays nothing extra and nothing breaks — the
    /// placeholder shows exactly which model that fallback resolves to.
    @ViewBuilder
    private var backgroundModelsSection: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Background models")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Optional cheaper models for chat summaries or a manually requested card read. You do not need to choose one for normal coaching, tools or saved facts.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    // Both roles read the SAME per-provider list `modelSelector`'s own Refresh button
                    // already updates (#R5) — repeated here too since this card is a separate visual
                    // section a user might reach without scrolling back up to it.
                    Button {
                        Task { await refreshModels() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(StrandFont.footnote)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.accent)
                    .disabled((!coach.hasKey && coach.provider != .custom) || modelRefresh == .working)
                    .help("Fetch the available models from \(coach.provider.displayName) using your saved key")
                    .accessibilityLabel("Refresh models from provider")
                }
                modelRefreshRow
                roleModelField(
                    title: "Chat summaries",
                    caption: "Distils a finished chat so the coach can recall it later.",
                    model: coach.model(for: .summary),
                    searchTarget: .summary,
                    accessibility: "Chat-summary model"
                )
                roleModelField(
                    title: "Card analyses",
                    caption: "A short read when you ask the coach about one health card.",
                    model: coach.model(for: .cardAnalysis),
                    searchTarget: .cardAnalysis,
                    accessibility: "Card-analysis model"
                )
                roleModelField(
                    title: "Closer look",
                    caption: "An optional heavier model for \"Look at this more closely\" on a reply. Leave unset to hide that option.",
                    model: coach.deepModel,
                    searchTarget: .deepAnalysis,
                    accessibility: "Closer-look model",
                    emptyLabel: "Off — no closer-look option"
                )
                // Quiet, and only what was observed: which model, the provider's own words, and when.
                // These calls return nothing on failure, so without this line the work above simply
                // stopped happening and nothing said so.
                if let failure = coach.lastBackgroundFailure {
                    Text("Last background call failed: \(failure.model) — \(failure.reason)")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The spoken version of the proactive-level setting.
    ///
    /// Built from LOCALIZED pieces on purpose. `ProactiveLevel.label` / `.blurb` are English constants
    /// that the visible UI runs through `LocalizedStringKey`; interpolating them straight into an
    /// accessibility string — as this did — produced a label VoiceOver read in English no matter the
    /// device language. An accessibility affordance that only works for English readers is worse than
    /// none, because it looks handled.
    private static func proactiveLevelReadout(_ level: ProactiveLevel) -> String {
        let name = String(localized: String.LocalizationValue(level.label))
        let blurb = String(localized: String.LocalizationValue(level.blurb))
        return String(localized: "Currently: \(name). \(blurb)")
    }

    /// The spoken version of the verbosity setting — same localized-pieces reasoning as
    /// `proactiveLevelReadout` above.
    /// What to say after a "Summarise this chat now" tap. `alreadyUpToDate` is the important one: it is
    /// the correct, deliberate no-op that stops a repeat tap from re-distilling the same chat into
    /// duplicate memory facts, so it has to read as a result rather than as nothing happening.
    static func summarizeOutcomeLine(_ outcome: AICoachEngine.SummarizeOutcome) -> String {
        switch outcome {
        case .started:
            return String(localized: "Summarising in the background — new facts appear above.")
        case .alreadyUpToDate:
            return String(localized: "Already summarised — nothing new in this chat since last time.")
        case .nothingToSummarize:
            return String(localized: "Nothing to summarise in this chat yet.")
        case .noConsent:
            return String(localized: "Turn on data sharing under Privacy & data to use this.")
        }
    }

    private static func verbosityReadout(_ verbosity: CoachVerbosity) -> String {
        let name = String(localized: String.LocalizationValue(verbosity.label))
        let blurb = String(localized: String.LocalizationValue(verbosity.blurb))
        return String(localized: "Currently: \(name). \(blurb)")
    }

    private func roleModelField(title: LocalizedStringKey, caption: LocalizedStringKey,
                                model: String,
                                searchTarget: CoachModelRole, accessibility: String,
                                emptyLabel: LocalizedStringKey = "Choose a model") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).strandOverline()

            modelButton(searchTarget, value: model, emptyLabel: emptyLabel)
                .accessibilityLabel(accessibility)
            Text(caption)
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Who the coach is and how it talks: portrait and name, a style to start from with its parts under
    /// it, the coach's own language, and the wearer's own instructions.
    private var personalitySubpage: some View {
        subpageScaffold {
            identityBar
            presetBar
            personaBar
            verbosityBar
            emojiBar
            CoachLanguageCard()
            systemPromptBar
        }
        .navigationTitle("Personality")
        .coachSubpageHead("Personality")
    }

    /// The chat itself: reading aloud, suggestions, summaries, how long chats are kept, exporting them.
    private var chatSubpage: some View {
        subpageScaffold {
            CoachChatSettingsCards()
                .environmentObject(coach)
        }
        .navigationTitle("Chat")
        .coachSubpageHead("Chat")
    }

    /// Everything the coach starts on its own, in one place.
    private var contactSubpage: some View {
        subpageScaffold {
            proactiveBar
            dailyLettersBar
            #if os(macOS)
            // iPhone no longer offers this row. The Mac still does.
            morningSuggestionBar
            #endif
            #if os(iOS)
            // Hidden while the morning letter is expected: its switch is on and proactive messages are not off.
            // The same rule hides the old brief.
            if !CoachDailyLetters.isExpected(.morning) {
                morningBriefBar
                checkInBar
            }
            #else
            checkInBar
            #endif
            planReminderBar
        }
        .navigationTitle("When the coach gets in touch")
        .coachSubpageHead("When the coach gets in touch")
        .task { await refreshCheckInAuthorization() }
    }

    /// One-tap bundles over persona + voice + emoji + proactive level + reply length (`CoachPreset`) — a
    /// faster starting point than setting each of those five controls individually. Applying one only
    /// writes into the stores those controls already read from, so every row below still shows the result
    /// and stays individually editable afterward.
    private var presetBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.settings.presets") : StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Quick presets")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Sets persona, voice, emoji, proactive messages, and reply length together — tweak any of them below afterward.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(CoachPreset.allCases) { preset in
                    Button {
                        preset.apply(to: coach, identity: identityStore)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: preset.symbol)
                                .foregroundStyle(appleHealthColors
                                                ? CoachIconColors.color(for: "coach.preset.\(preset.rawValue)")
                                                : StrandPalette.accent)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(LocalizedStringKey(preset.title))
                                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                Text(LocalizedStringKey(preset.subtitle))
                                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            // Says that the row is a button (T1-88): without it the presets read as help text.
                            Text("Apply").font(StrandFont.subhead).foregroundStyle(StrandPalette.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Apply preset: \(preset.title)")
                    .accessibilityHint(preset.subtitle)
                }
            }
        }
    }

    /// Entry into the coach-identity editor (#R9): the coach's name + picture + tone (the "who"), distinct
    /// from the coaching STYLE (`personaBar`, the "how"). A compact row showing the current avatar + name,
    /// pushing the full editor.
    private var identityBar: some View {
        NavigationLink { CoachIdentityEditor() } label: {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                HStack(spacing: 10) {
                    CoachAvatarView(size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Coach identity")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(identityStore.identity.name)
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Coach identity: \(identityStore.identity.name)")
    }

    /// Emoji in coach replies (#P14 7.3) — off by default (matches the careful voice from P13); a plain
    /// opt-in toggle, same shape as the other binary settings on this page.
    private var emojiBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: coach.allowEmoji ? "face.smiling.fill" : "face.smiling")
                    .foregroundStyle(coach.allowEmoji ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Emoji in replies")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text(coach.allowEmoji
                         ? "On: the coach may use the odd, well-placed emoji."
                         : "Off: replies are plain text only.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $coach.allowEmoji)
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Emoji in replies")
            }
        }
    }

    /// Reply length — concise / normal / detailed. Same segmented-picker shape as `proactiveBar`; `normal`
    /// leaves today's replies unchanged, the other two steer via a prompt clause (`CoachVerbosity`).
    private var verbosityBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "text.alignleft")
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.settings.verbosity") : StrandPalette.accent)
                        .accessibilityHidden(true)
                    // The length's blurb is stated once, under the picker.
                    Text("Reply length")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                }
                Picker("Reply length", selection: $coach.verbosity) {
                    ForEach(CoachVerbosity.allCases) { level in Text(LocalizedStringKey(level.label)).tag(level) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("How long the coach's replies run")
                Text(LocalizedStringKey(coach.verbosity.blurb))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Self.verbosityReadout(coach.verbosity))
            }
        }
    }

    /// How chatty the coach is UNPROMPTED (#P10 10.4) — proactive messages cost tokens, so this is a
    /// user dial: off / only important / normal.
    private var proactiveBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "bell.badge")
                        .foregroundStyle(coach.proactiveLevel == .off ? StrandPalette.textTertiary
                            : (appleHealthColors ? CoachIconColors.color(for: "coach.settings.proactive")
                                                  : StrandPalette.accent))
                        .accessibilityHidden(true)
                    // The level's blurb is stated once, under the picker; repeating it here read twice.
                    Text("Proactive messages")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                }
                Picker("Proactive messages", selection: $coach.proactiveLevel) {
                    ForEach(ProactiveLevel.allCases) { level in Text(LocalizedStringKey(level.label)).tag(level) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("How often the coach messages you first")
                // A segmented picker marks its selection with a highlight and nothing else, so which
                // option is active is carried by colour alone. Restating it in words costs one line and
                // makes the current setting readable without seeing that highlight at all.
                Text(LocalizedStringKey(coach.proactiveLevel.blurb))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Self.proactiveLevelReadout(coach.proactiveLevel))
                Text("Morning and evening letters still come, on top of this.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if coach.proactiveLevel == .normal {
                    // The weekly look at a followed Training Studio plan (S52), recommended on.
                    Toggle(isOn: $studioWeeklyReview) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Weekly Training Studio review")
                                .font(SettingsRowFont.value).foregroundStyle(StrandPalette.textPrimary)
                            Text("Once a week the coach looks at your plan and may suggest one change as a draft. Recommended.")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    .appleInspiredTint("coach")
                }
            }
        }
    }

    /// What the memory can recall, per kind of entry, and when it last worked through the night (2026-12-12). The
    /// entries themselves are edited where they live: facts above, conversations in the coach, answers in the
    /// journal. Removing one there removes it here at the next reconcile.
    private var semanticContentsBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text("What the memory holds")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                let rows = SemanticSourceKind.allCases.compactMap { kind -> (String, Int, Int)? in
                    guard let count = semanticMemory.kindCounts[kind], count.indexed + count.pending > 0 else { return nil }
                    return (CoachSemanticMemory.kindLabel(kind), count.indexed, count.pending)
                }
                ForEach(rows, id: \.0) { row in
                    HStack {
                        Text(row.0).font(StrandFont.footnote).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                        Text(row.2 > 0 ? "\(row.1) of \(row.1 + row.2)" : "\(row.1)")
                            .font(StrandFont.footnote).monospacedDigit()
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let night = semanticMemory.lastNightRunAt {
                    Text("Last night run: \(night.formatted(date: .abbreviated, time: .shortened))")
                        .settingsCaption()
                } else {
                    Text("No night run yet. It runs while the phone charges overnight.")
                        .settingsCaption()
                }
                Text("To remove something, delete it where it lives: a fact above, a conversation in the coach, an answer in the journal.")
                    .settingsCaption()
            }
        }
    }

    private var memorySubpage: some View {
        subpageScaffold {
            memoryBar
            semanticMemoryBar
            if coach.dataConsent { memoryMaintenanceBar }
        }
        .navigationTitle("Memory")
        .coachSubpageHead("Memory")
    }

    private var semanticMemoryBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: semanticMemory.status.isModelLoaded
                          ? "brain.filled.head.profile" : "brain.head.profile")
                        .foregroundStyle(semanticMemory.isEnabled
                                         ? StrandPalette.accent : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Search past chats by meaning")
                            .font(SettingsRowFont.value)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("Finds related notes on this phone. Health numbers still use an exact search.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { semanticMemory.isEnabled },
                        set: { enabled in
                            semanticMemory.isEnabled = enabled
                            Task {
                                if enabled { await coach.prepareSemanticMemory() }
                                else { await semanticMemory.deleteIndex() }
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appleInspiredTint("coach")
                    .accessibilityLabel("Search past chats by meaning")
                }

                #if os(iOS)
                // The model is a download of its own (2026-12-12); without it the memory works with keywords.
                if semanticMemory.isEnabled { CoachMemoryModelRow() }
                #endif

                DisclosureGroup {

                // "Memory always ready" (2026-12-12): the model loads when the app opens and stays while it is open,
                // so the first question never waits. Off by default: it holds about 330 MB while the app runs.
                if semanticMemory.isEnabled {
                    Toggle(isOn: Binding(
                        get: { semanticMemory.keepReady },
                        set: { semanticMemory.keepReady = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Memory always ready")
                                .font(SettingsRowFont.value)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Keeps the memory loaded while NOOP is open, so the coach answers from it straight away. Uses about 330 MB of memory and a little more battery.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    .appleInspiredTint("coach")
                }

                // The engine's own numbers are for testing; they show while a Test Centre domain is on.
                if TestCentre.anyActive {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Model: Nomic Embed Text v2 (Q4_K_M, 256 dimensions)")
                    Text("Indexed: \(semanticMemory.status.indexedDocuments) · Pending: \(semanticMemory.status.pendingDocuments)")
                    Text("Index size: \(CoachMemoryFootprint.formatted(Int(semanticMemory.status.byteSize)))")
                    if let lastRun = semanticMemory.status.lastRunAt {
                        Text("Last local run: \(lastRun.formatted(date: .abbreviated, time: .shortened))")
                    }
                    Text(semanticMemory.status.isModelLoaded
                         ? "Model is currently loaded and will unload after inactivity."
                         : "Model is not using memory right now.")
                    switch semanticMemory.lastRetrievalMode {
                    case .semantic:
                        Text("Last retrieval: semantic memory")
                    case .keywordFallback:
                        Text("Last search: by words")
                    case .unavailable:
                        Text("Last retrieval: no matching memory used")
                    }
                    // How often the model actually beats the 2.5-second budget on THIS device, plus what the
                    // embedding and the cold load cost. Session-local, never stored, never sent — see
                    // CoachSemanticTelemetry. A losing race costs the whole semantic arm for that turn, so
                    // this rate is the number that says whether latency or ranking is the thing to fix.
                    if let telemetry = semanticMemory.telemetry.summary {
                        Text("This session: \(telemetry)")
                    }
                    if let error = semanticMemory.status.lastError, !error.isEmpty {
                        Text("Fallback active: \(error)")
                            .foregroundStyle(StrandPalette.statusCritical)
                    }
                }
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(semanticMemory.isIndexing ? "Building index…" : "Indexing progress")
                        Spacer()
                        Text("\(semanticMemory.status.completionPercentage)%")
                            .monospacedDigit()
                    }
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    ProgressView(value: semanticMemory.status.completionFraction)
                        .appleInspiredTint("coach")
                        .accessibilityLabel("Indexing progress")
                        .accessibilityValue("\(semanticMemory.status.completionPercentage) percent")
                    if let paused = semanticMemory.pausedReason {
                        Text(CoachSemanticMemory.pauseText(paused))
                            .settingsCaption()
                    } else if semanticMemory.status.pendingDocuments > 0, !semanticMemory.isIndexing {
                        Text("The rest is built at night while the phone charges, and a little at a time while NOOP is open.")
                            .settingsCaption()
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)],
                          alignment: .leading,
                          spacing: 8) {
                    if semanticMemory.isManualIndexing {
                        Button("Stop indexing") {
                            semanticMemory.cancelManualIndexing()
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Continue indexing") {
                            #if os(iOS)
                            // iOS 26: the build may continue behind the app with a progress display.
                            if SemanticMemoryBackgroundTask.startContinuedBuild(coach: coach) { return }
                            #endif
                            Task { await coach.startManualSemanticIndexing() }
                        }
                        .buttonStyle(.noopProminent)
                        .disabled(semanticMemory.status.pendingDocuments == 0)
                    }
                    Button("Rebuild index") {
                        Task { await semanticMemory.rebuild() }
                    }
                    .buttonStyle(.bordered)
                    Button("Delete index", role: .destructive) {
                        Task { await semanticMemory.deleteIndex() }
                    }
                    .buttonStyle(.bordered)
                    Button("Run model check") {
                        Task { await semanticMemory.runModelSelfTest() }
                    }
                    .buttonStyle(.bordered)
                }
                .disabled(!semanticMemory.isEnabled)
                if let summary = semanticMemory.selfTestSummary {
                    Text(summary)
                        .settingsCaption()
                }
                if semanticMemory.isEnabled, !semanticMemory.kindCounts.isEmpty { semanticContentsBar }
                HiddenPatternsCard()
                PatternSuggestionsCard()
                } label: {
                    Text("Advanced")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
            }
        }
    }

    private var privacySubpage: some View {
        subpageScaffold {
            howItWorksRow
            dataLevelBar
            if coach.dataConsent { dataAccessRow }
            CoachVoicePhotoPrivacyCard()
                .environmentObject(coach)
            dataTransparencyNote
        }
        .navigationTitle("Data and privacy")
        .coachSubpageHead("Data and privacy")
    }

    /// Entry into `dataAccessSubpage` — per-purpose tool consent (#coach-tool-consent), one level under
    /// the master `dataConsent` switch, so it only shows once there's something to narrow.
    private var dataAccessRow: some View {
        NavigationLink { dataAccessSubpage } label: {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                HStack(spacing: 10) {
                    Image(systemName: "switch.2")
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.settings.dataAccess") : StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Data access")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Choose what the coach can fetch, log and remember.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Most people choose one of three understandable modes. Expert settings exposes the underlying
    /// purpose gates without weakening them, including the separate sensitive-journal permission.
    private var dataAccessSubpage: some View {
        subpageScaffold {
            dataAccessExplanationBar
            dataAccessModeBar
            if shownAccessMode == .expert { singleAccessBars }
        }
        .navigationTitle("Data access")
        .coachSubpageHead("Data access")
    }

    /// The level the pickers show, on both sides of the key.
    var shownAccessMode: CoachDataAccessMode {
        CoachDataAccessMode.shown(for: coach.toolConsent.enabled, expertChosen: dataAccessExpertMode)
    }

    /// One switch per kind of data, shown when Expert is picked.
    @ViewBuilder
    private var singleAccessBars: some View {
        coreBiometricsAccessBar
        longHistoryAccessBar
        workoutsAccessBar
        planningAccessBar
        stressAccessBar
        logsAccessBar
        foodAccessBar
        sensitiveLogsAccessBar
        memoryToolsAccessBar
        onDeviceSignalsBar
    }

    /// Explains the boundary before showing switches. The provider receives only values returned through
    /// these locally checked paths; it cannot browse the database or raise its own permission level.
    private var dataAccessExplanationBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                Label("How this access is used", systemImage: "lock.shield")
                    .font(SettingsRowFont.value)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Before each answer, NOOP checks your question and the privacy level below on this device. It selects only the relevant local summary, permitted tool result or approved text-memory match — for example a recent recovery trend for a recovery question.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your provider cannot browse your database, request a new permission, or receive raw sensor streams. Nomic searches approved text locally; it never receives numerical health histories. Long-term questions use compact aggregates only when Deep insights is allowed. Sensitive journal answers always need their own separate switch.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var dataAccessModeBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Privacy level")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Picker("Privacy level", selection: dataAccessModeBinding) {
                    Text("Essentials").tag(CoachDataAccessMode.essentials)
                    Text("Personal").tag(CoachDataAccessMode.personal)
                    Text("Deep insights").tag(CoachDataAccessMode.deepInsights)
                    Text("Expert").tag(CoachDataAccessMode.expert)
                }
                // Four translated labels do not fit reliably in one segmented row on an iPhone.
                // The menu retains the simple choice without making the labels tiny or truncated.
                .pickerStyle(.menu)
                Text(dataAccessModeDetail)
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if shownAccessMode != .expert {
                    Button("Fine-tune access") { dataAccessExpertMode = true }
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.accent)
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

private extension View {
    /// The Coach index as a page of the new design's Settings, with the same head as the others.
    @ViewBuilder
    func coachRootHead(_ isSettingsPage: Bool) -> some View {
        if isSettingsPage {
            environment(\.settingsTint, .purple).settingsHeader("Coach settings")
        } else {
            self
        }
    }

    /// A Coach page opened from the new design's Settings carries its name beside the back button.
    @ViewBuilder
    func coachSubpageHead(_ title: LocalizedStringKey) -> some View {
        if NoopVisualStyle.skin == .forge {
            environment(\.settingsTint, .purple).settingsHeader(title)
        } else {
            self
        }
    }
}

/// "Continue with ChatGPT" in one of the two formats OpenAI approves for this button: black with the white mark,
/// or white with the black mark in dark mode (`StrandPalette.chatGPTButtonInk` / `Paper`, OpenAI's colours, so the
/// button stays recognisable as their sign-in); the mark is their own file (`chatgptMarkWhite` / `chatgptMarkBlack`,
/// from sign-in-with-chatgpt-devkit), unchanged and no larger than the label.
struct ChatGPTContinueButton: View {
    let signingIn: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Button(action: action) {
            HStack(spacing: NoopButtonMetrics.iconSpacing) {
                Image(dark ? "chatgptMarkBlack" : "chatgptMarkWhite")
                    .resizable()
                    .frame(width: 21, height: 21)
                    .accessibilityHidden(true)
                Text(signingIn ? "Signing in…" : "Continue with ChatGPT")
                    .font(StrandFont.headline.weight(.semibold))
            }
            .foregroundStyle(dark ? StrandPalette.chatGPTButtonInk : StrandPalette.chatGPTButtonPaper)
            .padding(.horizontal, NoopButtonMetrics.hPadding)
            .frame(height: NoopButtonMetrics.height)
            .background(Capsule().fill(dark ? StrandPalette.chatGPTButtonPaper : StrandPalette.chatGPTButtonInk))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(signingIn)
        .opacity(signingIn ? NoopButtonMetrics.disabledOpacity : 1)
    }
}

/// A coach settings subpage that follows the coach while it is open. The page itself is built by
/// `CoachSettingsView`, whose pushed copy did not redraw when the coach changed: switching the provider left the
/// old provider's fields on screen (photo round 2026-12-08). Observing the coach here rebuilds it on each change.
private struct CoachLiveSubpage<Content: View>: View {
    @ObservedObject var coach: AICoachEngine
    @ViewBuilder var content: () -> Content
    // The app's accent on pickers and buttons, which a pushed page does not inherit: the voice, model and expert
    // pickers were the system's blue (photo round 2026-12-08).
    var body: some View { content().tint(StrandPalette.accent) }
}
