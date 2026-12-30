import SwiftUI
import PhotosUI
import MarkdownUI
import StrandCore
import StrandDesign
import StrandTraining
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Coach, the one feature in NOOP that talks to the network.
///
/// Strictly opt-in, bring-your-own-key: the user pastes their own provider API key (stored in the
/// Keychain by `AICoachEngine`), and only a compact text summary of their metrics plus their question
/// ever leaves the device. Nothing is sent until a key is saved and a question asked.
///
/// This is the redesigned full-screen messenger chat: a slim header, a transcript that fills the
/// screen, and a docked composer. All the provider/consent/persona/memory settings live in
/// `CoachSettingsView` (behind the gear); past conversations live in `CoachHistoryView` (the history
/// button). See `docs/CONTRIBUTING.md` for the design-system rules this screen follows.
struct CoachView: View {
    @EnvironmentObject var coach: AICoachEngine
    /// Injected at the app root (`StrandApp`/`StrandiOSApp`) — resolves from the environment wherever
    /// this view is actually presented, since Coach is always reached from within that root's hierarchy.
    @EnvironmentObject var navRouter: NavRouter
    /// Set when the chat is presented over a page: the header then leads with a round close button
    /// instead of a navigation bar above it.
    var onClose: (() -> Void)? = nil

    /// The question being typed. Held here but observed by the composer alone (`ObservedReader`), so a letter
    /// redraws the field and not every message on screen.
    @State private var draft = CoachDraft()
    /// Whether the large portrait at the top of the chat is on screen; the header shows the small one
    /// only once it has scrolled away.
    @State private var heroVisible = true
    /// Whether the chat follows the answer being written: not after a drag, and only while its top is still visible.
    /// Plain object (not observed) so scrolling never redraws the transcript.
    @State private var scrollState = CoachScrollState()
    /// Observed by the jump-to-latest button alone.
    @State private var jumpButtonState = CoachJumpButtonState()
    @State private var searching = false
    @State private var searchText = ""
    @State private var searchIndex = 0
    /// The passage of a reply the next question is about.
    @State private var quotedPassage: String?
    @State private var passageSource: ChatMessage?
    /// A photo waiting to go with the next question.
    @State private var pendingPhoto: Data?
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoLibrary = false
    @State private var showCamera = false
    /// The draft as it stood when dictation started; what is heard is added after it.
    @State private var dictationBase = ""
    @ObservedObject private var speaker = CoachSpeaker.shared
    @FocusState private var composerFocused: Bool
    #if os(iOS)
    /// The on-device speech controller. iOS-only: `CoachVoiceInput` lives in the iOS target, and macOS
    /// has no equivalent single API, so the whole affordance compiles out rather than shipping a button
    /// that cannot work.
    @StateObject private var voiceInput = CoachVoiceInput()
    #endif
    /// Presented sheet: settings, history, the plan book, goal & journey, the first-use note, and goal
    /// onboarding — ONE enum-driven sheet. `firstUse` and `goalOnboarding` used to be their own stacked
    /// `.sheet(isPresented:)` modifiers alongside this one; three sheet hosts on one view is the classic
    /// SwiftUI glitch where dismissing one can intermittently re-present or bounce back to whatever's
    /// underneath — reported as "Something else" (a custom goal) looping back to the goal picker.
    private enum ActiveSheet: Int, Identifiable {
        case settings, history, plan, goal, goalSetup, hevyRoutine, hevyWorkout, firstUse, goalOnboarding
        var id: Int { rawValue }
    }
    @State private var activeSheet: ActiveSheet?
    /// Seconds left before Retry re-enables, from the provider's `Retry-After` on a 429. 0 = ready.
    @State private var retryCountdown = 0
    /// Honour the system's Reduce Motion setting. The chat animates on every reply — the transcript
    /// scrolls itself and the evidence chain expands — which is exactly the repeated, self-starting
    /// movement that setting exists to stop. Nothing here is load-bearing: without the animation the
    /// same state change simply happens at once.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    /// At the accessibility text sizes, five lines of composer is a couple of words — long enough to
    /// type into, far too short to read back what you wrote before sending it.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The coach's avatar diameter beside its bubbles and in the typing indicator (#R-bigger-avatar) — one
    /// named constant instead of a magic number repeated at every call site, since the gutter spacer
    /// (`assistantGutter`) and the evidence/actionRow indent below a reply both have to match it exactly.
    private static let assistantAvatarSize: CGFloat = 26
    /// The coach's avatar diameter in the chat header. Conversation-scale, beside the title: the previous
    /// 64pt centred portrait cost roughly 90pt of transcript before the first message could show.
    private static let headerAvatarSize: CGFloat = 34
    /// Drives the header avatar's breathing while a reply streams (see `header`).
    @State private var breathing = false
    /// Vertical gap before a NEW turn (a role switch, or the first message) — bigger, so a fresh reply or
    /// question reads as its own moment (#R-chat-tidy). Also used before the typing indicator/error banner,
    /// which are themselves always the start of a new turn.
    private static let groupGap: CGFloat = 26
    /// Vertical gap before a CONTINUATION bubble — the same sender following themselves, tight so a run of
    /// coach turns still reads as one thought rather than several unrelated ones.
    private static let continuationGap: CGFloat = 4
    /// The reading column a coach reply is laid out in.
    ///
    /// 720 rather than the old 560: that number was a BUBBLE width, chosen so a speech bubble did not
    /// span the screen. A reply is now text on a page, and the constraint that matters for reading is
    /// line length — roughly 70–90 characters at this size, which is where the eye reliably finds the
    /// start of the next line. Wider is not better; this is a maximum, and on a phone the screen is
    /// narrower than it anyway.
    private static let readingWidth: CGFloat = 720
    /// The transcript column: the reading width plus the avatar gutter and the row padding, so a reply
    /// gets its full measure rather than losing the gutter out of it.
    private static let transcriptWidth: CGFloat = 800
    /// The ONE extra indent step for content nested a level deeper than a reply's side content (evidence
    /// header, Regenerate, actionRow all sit flush with each other; the expanded evidence detail sits one
    /// `sideContentIndent` in from that) — previously three uneven levels (#R-chat-tidy).
    private static let sideContentIndent: CGFloat = 14
    /// Which messages' evidence chains (P6) are expanded — per-message, so opening one doesn't open
    /// every reply that has one.
    @State private var expandedEvidenceIds: Set<UUID> = []
    /// First-use trust/expectations note (#P6 6.3): shown once before the first conversation, via
    /// `activeSheet == .firstUse`.
    @AppStorage(CoachFirstUse.acknowledgedKey) private var coachFirstUseAcknowledged = false
    /// Drives the header's pending-proposal dot.
    @ObservedObject private var planStore = CoachPlanStore.shared
    /// Goal/routine drafts use the same visible pending affordance as plan proposals, while remaining a
    /// separate review flow because their safety, limits and multi-goal links need explicit editing.
    @ObservedObject private var goalSetupStore = CoachGoalSetupProposalStore.shared
    /// Drafted Hevy routines waiting to be reviewed and sent. Same visible-pending affordance as goal
    /// drafts, because it is the same promise: the coach prepared something, and only you can send it.
    @ObservedObject private var hevyRoutineStore = HevyRoutineProposalStore.shared
    @ObservedObject private var hevyWorkoutStore = HevyWorkoutProposalStore.shared
    /// The coach's identity (#R9) — avatar + name shown in the header, updated live from settings.
    @ObservedObject private var identityStore = CoachIdentityStore.shared
    @ObservedObject private var semanticMemory = CoachSemanticMemory.shared
    /// Drives the per-reply memory receipt: what a turn saved, and the controls to confirm, correct or
    /// undo it. Observed so confirming a fact here updates the row without leaving the chat.
    @ObservedObject private var memory = CoachMemory.shared
    /// The fact being corrected from a receipt, and its draft text (same alert shape as the settings
    /// list, so a correction reads the same wherever it's made).
    @State private var editingFactID: UUID?
    @State private var editingFactText: String = ""
    /// Live Sessions (silent guardian) beta gate — the SAME key `LiquidTodayView`/Settings read. Hides
    /// the action row's "Live Session" chip when the user has turned the feature off, so the chip never
    /// looks tappable for something it can't actually open (#P3).
    @AppStorage(LiveSessionPrefs.betaKey) private var liveSessionsBeta = true

    /// #1862: shared with the Today Coach launcher sheet — see `CoachPrompts`.
    ///
    /// Resolved once into `@State` rather than computed in the body, and read from `coach.repo` rather
    /// than through an `@EnvironmentObject`: observing the repository here would re-render the whole
    /// transcript on every dashboard publish, which is a steep price for four chips.
    private var suggestions: [String] { CoachPrompts.suggestions(for: promptContext) }
    @State private var promptContext = CoachPrompts.Context()

    /// Whether to offer follow-ups under the transcript: the conversation is idle and the last thing in
    /// it is a finished coach reply. Not after the user's own turn (the answer is still coming), and not
    /// while streaming (see the note at the call site).
    private var showsFollowUpChips: Bool {
        guard !coach.sending, coach.errorText == nil, let last = coach.messages.last else { return false }
        return last.role == .assistant && !last.text.isEmpty
    }

    /// Build the prompt context from what the app already has. Cheap by construction — in-memory reads
    /// of already-loaded state, no query and no derivation — because a suggestion that cost a request
    /// would be a worse deal than typing the question.
    private func refreshPromptContext() async {
        var context = CoachPrompts.Context()
        // Everything below is either already in memory or one indexed range read over a small table.
        // Deliberately NOT `repo.workoutRows()`: that walks every source and reconciles HR per row, and
        // it is the read that made the launch path slow (#freeze-investigation). `exerciseCount` on the
        // day already answers "did I train today", which is all a chip needs.
        let days = coach.repo.days
        let todayKey = Repository.localDayKey(Date())
        if let today = days.first(where: { $0.day == todayKey }) {
            context.chargeToday = today.recovery
            context.hasSleepLastNight = today.totalSleepMin != nil
            context.trainedToday = (today.exerciseCount ?? 0) > 0
        }
        // The user's own recent average, so "low" means low FOR THEM — the same principle every other
        // comparison in the app follows.
        // `repo.days` is oldest-first, so the recent month is the suffix; `prefix` compared today with the
        // oldest month on record.
        let recent = days.suffix(30).compactMap(\.recovery)
        if recent.count >= 5 {
            context.chargeBaseline = recent.reduce(0, +) / Double(recent.count)
        }
        context.hevyConnected = HevyCredentials.isConnected
        // Whether strength was trained today is a fact about the wearer, not about Hevy. The canonical
        // read model answers it for a native log, an import or both, and counts one session once — so a
        // wearer who logs in NOOP no longer reads as not having trained.
        let dayStart = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        let strengthToday = await coach.repo.resolvedStrengthHistory(days: 2).workouts
            .contains { $0.startTs >= dayStart && $0.startTs < dayStart + 86_400 }
        context.strengthToday = strengthToday
        if strengthToday { context.trainedToday = true }
        context.hasPendingDraft = !goalSetupStore.pending.isEmpty || !hevyRoutineStore.pending.isEmpty
            || !hevyWorkoutStore.pending.isEmpty
        if let repo = coach.repo as? Repository {
            context.noStrengthPlan = !(await repo.nativeTrainingPrograms())
                .contains { $0.isActive && $0.kind == .strength }
        }
        promptContext = context
    }

    var body: some View {
        VStack(spacing: 0) {
            // No divider under the header any more: it floats as a glass bar, and its own material is the
            // separation (plus the soft scroll edge on iOS 26).
            header
            if coach.isConfigured {
                NewModelNotice()
                chatBody
                    .task(id: coach.provider) { await coach.checkModelsIfDue() }
            } else {
                notConnected
            }
        }
        .background(chatBackground)
        .onAppear {
            draft.adopt(conversationID: coach.activeConversationID,
                        isPrivate: coach.activeConversation?.isPrivate == true)
            if !coach.sending { coach.retireStaleConversationIfNeeded() }
        }
        .onDisappear {
            // The camera covers the whole chat, which also "disappears" it: that is not leaving a private chat.
            if onClose != nil && !showCamera {
                endPrivateChatIfNeeded()
            } else {
                draft.save()
            }
        }
        .onChangeCompat(of: coach.activeConversationID) { _ in
            draft.adopt(conversationID: coach.activeConversationID,
                        isPrivate: coach.activeConversation?.isPrivate == true)
        }
        .sheet(item: $passageSource) { message in
            CoachPassagePicker(text: HelpCatalog.split(message.text).text) { passage in
                quotedPassage = passage
                composerFocused = true
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #endif
        }
        // Docked composer: pinned to the bottom, rising above the keyboard on iOS. Only once connected.
        .safeAreaInset(edge: .bottom) {
            if coach.isConfigured {
                VStack(spacing: 0) {
                    voiceStatusLine
                    composer
                }
                // The transcript fades out under the floating field instead of showing around it.
                .background {
                    LinearGradient(stops: [.init(color: StrandPalette.surfaceBase.opacity(0), location: 0),
                                           .init(color: StrandPalette.surfaceBase.opacity(0.92), location: 0.45),
                                           .init(color: StrandPalette.surfaceBase, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .padding(.top, -24)
                        .ignoresSafeArea(edges: .bottom)
                        .allowsHitTesting(false)
                }
            }
        }
        .sheet(item: $activeSheet) { which in
            switch which {
            case .settings:
                // Plain sheet, no zoom transition: CoachSettingsView owns its own NavigationStack and
                // pushes further into 5 subpages — the zoom-transition system doesn't compose safely
                // with content that starts an independent NavigationStack and pushes inside it (it
                // crashed reproducibly on Settings -> Goal & Journey). Matches .history/.plan below,
                // which never had a zoom transition either.
                CoachSettingsView()
                    .environmentObject(coach)
            case .history:  CoachHistoryView(onPick: { activeSheet = nil }).environmentObject(coach)
            case .plan:     CoachPlanView().environmentObject(coach)
            case .goal:
                // The chat's goal shortcut (#R6): the same Goal & Journey surface reachable from the
                // top-level menu, presented over the chat with its own Done control.
                NavigationStack {
                    CoachGoalJourneyScreen()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { activeSheet = nil } }
                        }
                }
                .environmentObject(coach)
            case .goalSetup:
                if let proposal = goalSetupStore.pending.first {
                    CoachGoalSetupReviewView(proposalId: proposal.id)
                } else {
                    NavigationStack {
                        VStack(spacing: 12) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 36)).foregroundStyle(StrandPalette.accent)
                            Text("No draft waiting").font(StrandFont.headline)
                            Text("This goal and routine draft has already been decided.")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        }
                        .padding()
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { activeSheet = nil }
                                }
                            }
                    }
                }
            case .hevyRoutine:
                if let proposal = hevyRoutineStore.pending.first {
                    HevyRoutineReviewView(proposalId: proposal.id) { activeSheet = nil }
                } else {
                    NavigationStack {
                        VStack(spacing: 12) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 36)).foregroundStyle(StrandPalette.accent)
                            Text("No draft waiting").font(StrandFont.headline)
                            Text("This routine draft has already been decided.")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        }
                        .padding()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { activeSheet = nil }
                            }
                        }
                    }
                }
            case .hevyWorkout:
                if let proposal = hevyWorkoutStore.pending.first {
                    HevyWorkoutReviewView(proposalId: proposal.id) { activeSheet = nil }
                } else {
                    Text("No workout draft waiting")
                }
            case .firstUse:
                CoachFirstUseSheet(onAcknowledge: {
                    coachFirstUseAcknowledged = true
                    activeSheet = nil
                })
                .environmentObject(coach)
            case .goalOnboarding:
                // First-run onboarding uses the GUIDED flow (#R12) — one question at a time — instead of
                // the one-page editor. Skipping or finishing both mark it asked, so it never nags twice.
                CoachGoalOnboardingFlow {
                    UserDefaults.standard.set(true, forKey: Self.goalOnboardingAskedKey)
                }
            }
        }
        // Refreshed when the thread empties AND when a reply finishes: a turn can create the very thing
        // the next suggestion should be about — the coach drafts a routine, and "talk me through the
        // draft" only becomes worth offering once it exists.
        .task(id: coach.messages.isEmpty) { await refreshPromptContext() }
        .task(id: coach.sending) { if !coach.sending { await refreshPromptContext() } }
        .task(id: coach.dataConsent) {
            await coach.prepareSemanticMemory()
            // On open: the morning brief (forward), then — in order, each with its own once-per-day or
            // once-per-week lock and a real-signal gate — a proactive nudge, a goal look-back and the
            // weekly review (#P10). The goal review comes before the weekly one because a finished goal
            // is the more specific thing to talk about on the day it comes up.
            //
            // AT MOST ONE speaks per open. All four could come due on the same morning, and four
            // unprompted full-context requests before the user has typed anything is neither what they
            // asked for nor what they want to pay for. Each `…IfNeeded` reports whether it actually
            // said something; the rest keep their locks and get their turn on the next open.
            if await coach.startBriefIfNeeded() { return }
            if await coach.runProactiveNudgeIfNeeded() { return }
            if await coach.runGoalReviewIfNeeded() { return }
            await coach.runWeeklyReviewIfNeeded()
        }
        // #1862: a question handed over by the Today launcher sheet. Cleared BEFORE sending so a view
        // rebuild mid-flight cannot send it twice, and gated on `isConfigured` so an unconfigured handoff
        // (which the launcher does not produce, but a future caller might) degrades to showing setup
        // rather than a failed request.
        //
        // Sent through `startSend`, the engine's own task, never awaited here: clearing `pendingPrompt` changes this
        // task's id, and SwiftUI cancels a `.task(id:)` whose id changes, so an awaited send was cancelled before
        // its request left. The question then sat in the chat with no answer (found 2026-11-22: every "ask the
        // coach" button on a page).
        .task(id: coach.pendingComposerText) {
            guard let text = coach.pendingComposerText else { return }
            coach.pendingComposerText = nil
            draft.adopt(conversationID: coach.activeConversationID, isPrivate: isPrivateChat)
            draft.text = text
        }
        .task(id: coach.pendingPrompt) {
            guard let prompt = coach.pendingPrompt, !prompt.isEmpty else { return }
            coach.pendingPrompt = nil
            guard coach.isConfigured else { return }
            coach.startSend(prompt)
        }
        // Tapping the daily check-in notification (routed here by RootTabView) runs a real check-in —
        // a look BACK at what happened, not a re-run of the morning brief. Its own once-a-day lock.
        // Same two-way shape as the card read below: the event reaches an already-mounted screen, the
        // `.task` a screen the tap just created; the pending request makes it run once either way.
        .onReceive(NotificationCenter.default.publisher(for: .noopOpenCoachCheckIn)) { _ in
            guard CoachCheckIn.consumePendingOpen() else { return }
            Task { await coach.checkInIfNeeded() }
        }
        .task {
            if CoachCheckIn.consumePendingOpen() { await coach.checkInIfNeeded() }
        }
        #if os(iOS)
        // Leaving the chat ends a recording; the microphone must not stay open behind another screen.
        .onDisappear {
            if voiceInput.isRecording {
                // A voice message half recorded is thrown away rather than sent from another screen.
                if voiceInput.mode == .voiceMessage { voiceInput.cancel() } else { voiceInput.stopTranscribing { _ in } }
            }
        }
        #endif
        // Opened from a metric card (#P11): read the pending card context and give a short, cheap read of
        // that one metric, then offer its follow-up questions. No-op if the coach was opened another way.
        // Fires two ways so both cases are covered, and is idempotent (it clears the pending context and
        // no-ops when nil): the notification catches an ALREADY-mounted CoachView (the iOS tab that's up),
        // and the .task catches a JUST-mounted one (a fresh Coach pane on macOS, opened by the same tap).
        .onReceive(NotificationCenter.default.publisher(for: .noopOpenCoachCard)) { _ in
            Task { await coach.runCardAnalysisIfNeeded() }
        }
        .task {
            if coach.pendingCardContext != nil { await coach.runCardAnalysisIfNeeded() }
        }
        // First-use note (#P6 6.3): once the coach is connected, show the trust/expectations dialog
        // before the first conversation. Keyed on `isConfigured` so it also arms right after the user
        // connects from the setup screen (not just on a fresh, already-connected open). Guarded on
        // `activeSheet == nil` so it never steals a sheet the user (or another trigger) already opened.
        .task(id: coach.isConfigured) {
            if coach.isConfigured && !coachFirstUseAcknowledged && activeSheet == nil {
                activeSheet = .firstUse
            }
        }
        // Goal onboarding: offered ONCE, only to a configured coach with no goal yet, and skippable.
        // Gated behind the first-use ack too, so the two one-time sheets never stack — goal onboarding
        // simply waits for the next open after the note is acknowledged. The flag is set whichever way
        // the sheet closes, so declining is respected permanently — you can always set a goal later.
        .task {
            guard coach.isConfigured,
                  coachFirstUseAcknowledged,
                  activeSheet == nil,
                  CoachGoalStore.shared.activeGoals.isEmpty,
                  // A setup already in progress (started from Goal & Journey) has no goal saved yet, so
                  // every other condition here is true while the user is mid-wizard — offering a second
                  // copy of the same flow on top is exactly how it looked like the wizard "restarted".
                  !GoalOnboardingDraft.shared.isActive,
                  !UserDefaults.standard.bool(forKey: Self.goalOnboardingAskedKey) else { return }
            activeSheet = .goalOnboarding
        }
        // Correcting a fact straight from its receipt. Same alert shape as the settings list, and an edit
        // made here counts as the user's own wording, so it confirms the fact as well.
        .alert("Edit fact", isPresented: editingFactBinding) {
            TextField("Fact", text: $editingFactText)
            Button("Cancel", role: .cancel) { editingFactID = nil }
            Button("Save") {
                if let id = editingFactID {
                    memory.update(id, text: editingFactText, confirmedByUser: true)
                }
                editingFactID = nil
            }
        }
    }

    /// Drives the edit-fact alert from `editingFactID` without a separate bool.
    private var editingFactBinding: Binding<Bool> {
        Binding(get: { editingFactID != nil }, set: { if !$0 { editingFactID = nil } })
    }

    /// Set once the goal onboarding has been offered — saved or skipped — so it never nags twice.
    static let goalOnboardingAskedKey = "coach.goalOnboardingAsked"

    /// The full-bleed day-of-sky backdrop the liquid tabs carry, so Coach sits in one atmosphere.
    private var chatBackground: some View {
        liquidScaffoldSky(height: 240)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
    }

    // MARK: - Header

    /// The chat's title: a named conversation wins, else the coach's own name.
    private var headerTitle: String {
        coach.activeConversation?.title.isEmpty == false
            ? Self.shownTitle(coach.activeConversation!)
            : identityStore.identity.name
    }

    /// A conversation's title as shown. The engine stores the English placeholder "New chat" for a chat nobody
    /// named yet; shown as stored it read English in every other language. A chat with only the coach's letters in it is
    /// not a new one.
    static func shownTitle(_ chat: CoachConversation) -> String {
        guard chat.title.isEmpty || chat.title == "New chat" else { return chat.title }
        return chat.messages.isEmpty ? String(localized: "New chat") : String(localized: "Daily letters")
    }

    private var isPrivateChat: Bool { coach.activeConversation?.isPrivate == true }

    /// Closing the sheet ends a private chat. Its draft is not stored, and the next open is a saved chat.
    private func endPrivateChatIfNeeded() {
        guard isPrivateChat else {
            draft.save()
            return
        }
        draft.discardPrivate()
        coach.newConversation()
    }

    /// The small portrait and title show once the large one has scrolled away (or there is no chat).
    private var headerShowsPortrait: Bool { !coach.isConfigured || !heroVisible }

    /// The status under the large portrait while the coach is at rest.
    private var heroStatus: String {
        if isPrivateChat { return String(localized: "Private chat: nothing is saved or remembered") }
        if let topic = coach.activeConversation?.topic {
            return String(localized: "Your coach · \(String(localized: String.LocalizationValue(topic.label)))")
        }
        return String(localized: "Your coach")
    }

    /// The menu's part about the open chat: its topic and reply length, sharing it, a private chat.
    @ViewBuilder private var chatMenuSection: some View {
        Section {
            Menu {
                Picker(selection: Binding(get: { coach.activeConversation?.topic },
                                          set: { coach.setTopic($0) })) {
                    Text("Any topic").tag(CoachChatTopic?.none)
                    ForEach(CoachChatTopic.allCases) { topic in
                        Label(LocalizedStringKey(topic.label), systemImage: topic.symbol).tag(CoachChatTopic?.some(topic))
                    }
                } label: { EmptyView() }
                .pickerStyle(.inline)
            } label: {
                Label("Topic of this chat", systemImage: "tag")
            }
            Menu {
                Picker(selection: Binding(get: { coach.activeConversation?.verbosity },
                                          set: { coach.setChatVerbosity($0) })) {
                    Text("As in settings").tag(CoachVerbosity?.none)
                    ForEach(CoachVerbosity.allCases) { value in
                        Text(LocalizedStringKey(value.label)).tag(CoachVerbosity?.some(value))
                    }
                } label: { EmptyView() }
                .pickerStyle(.inline)
            } label: {
                Label("Reply length in this chat", systemImage: "text.alignleft")
            }
            if let convo = coach.activeConversation, !convo.messages.isEmpty {
                ShareLink(item: convo.markdownExport(coachName: identityStore.identity.name)) {
                    Label("Share this chat", systemImage: "square.and.arrow.up")
                }
            }
            Button { coach.newPrivateConversation() } label: {
                Label("New private chat", systemImage: "eye.slash")
            }
            .disabled(coach.sending)
        }
    }

    /// The header as a modern chat shows it: no box around it. The small portrait and title sit on the
    /// backdrop, and two round glass buttons carry the live controls: a new chat and everything else. The
    /// plan book, search, history, goal and settings live in the menu; the menu wears the dot when the
    /// plan book or a goal draft waits for an answer. Presented over a page, a round close button leads.
    private var header: some View {
        HStack(spacing: 10) {
            if let onClose {
                headerCircle("xmark", label: Text("Close")) {
                    endPrivateChatIfNeeded()
                    onClose()
                }
            }
            Button { activeSheet = .settings } label: {
                HStack(spacing: 9) {
                    CoachAvatarView(size: Self.headerAvatarSize)
                        // Presence while a reply is being written: the avatar breathes. Reduce Motion
                        // holds it still, since this is self-starting, repeating movement.
                        .scaleEffect(breathing && !motion.poseStill(reduceMotion) ? 1.06 : 1)
                        .animation(motion.poseStill(reduceMotion) ? nil
                                   : .easeInOut(duration: 1.1).repeatForever(autoreverses: true),
                                   value: breathing)
                        .opacity(headerShowsPortrait ? 1 : 0)
                        .frame(width: headerShowsPortrait ? Self.headerAvatarSize : 0)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(headerTitle)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        // Under an untitled chat the title already is the coach's name; say what they
                        // are instead of repeating it. Live phase label swaps in, the height never changes.
                        liveStatus(resting: headerRestingStatus)
                            .font(StrandFont.caption)
                            .foregroundStyle(coach.sending || coach.transcribingVoice ? StrandPalette.accent : StrandPalette.textTertiary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                            .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: coach.phase)
                    }
                    .opacity(headerShowsPortrait ? 1 : 0)
                }
                .animation(.easeOut(duration: 0.2), value: headerShowsPortrait)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(coach.activeConversation?.title.isEmpty == false
                                 ? Self.shownTitle(coach.activeConversation!)
                                 : String(localized: "\(identityStore.identity.name), your coach"))
            .accessibilityHint(Text("Coach settings"))

            headerCircle("square.and.pencil", label: Text("New chat")) { coach.newConversation() }
                .disabled(coach.sending || coach.messages.isEmpty)
                .opacity(coach.sending || coach.messages.isEmpty ? 0.45 : 1)

            Menu {
                chatMenuSection
                Section {
                    // The plan book. The dot on the menu means something is waiting for YOUR answer: the
                    // coach can propose, but only you can turn a suggestion into a plan.
                    Button { activeSheet = .plan } label: {
                        if planStore.pending.isEmpty {
                            Label("Your plan", systemImage: "calendar")
                        } else {
                            Label("Your plan, \(planStore.pending.count) waiting", systemImage: "calendar.badge.exclamationmark")
                        }
                    }
                    if !goalSetupStore.pending.isEmpty {
                        Button { activeSheet = .goalSetup } label: {
                            Label("Review goal & routines", systemImage: "target")
                        }
                    }
                    if !coach.messages.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                searching.toggle()
                                if !searching { searchText = "" }
                            }
                        } label: {
                            Label("Search in this chat", systemImage: "magnifyingglass")
                        }
                    }
                }
                Button { activeSheet = .history } label: {
                    Label("Conversation history", systemImage: "clock.arrow.circlepath")
                }
                Button { activeSheet = .goal } label: {
                    Label(NoopVisualStyle.skin == .forge ? "Goals" : "My goals", systemImage: "target")
                }
                Button { activeSheet = .settings } label: {
                    Label("Coach settings", systemImage: "gearshape")
                }
            } label: {
                headerCircleLabel("ellipsis")
                    .overlay(alignment: .topTrailing) {
                        if !planStore.pending.isEmpty || !goalSetupStore.pending.isEmpty {
                            Circle().fill(StrandPalette.accent)
                                .frame(width: 8, height: 8)
                                .offset(x: -2, y: 2)
                        }
                    }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(planStore.pending.isEmpty && goalSetupStore.pending.isEmpty
                                ? "More" : "More, something is waiting for your decision")
        }
        .padding(.horizontal, 16)
        // Presented as a sheet, the grabber sits above the header; leave it room.
        .padding(.top, onClose == nil ? 6 : 16)
        .padding(.bottom, 4)
        // Drive the breathing avatar off the send state, once per state change (not per token).
        .onChangeCompat(of: coach.sending) { sending in breathing = sending }
        // Also here, not only in `coachCover`: the chat opened from Search is not in a cover.
        .onAppear { coach.visibleChatCount += 1; coach.markCoachMessagesSeen() }
        .onDisappear { coach.visibleChatCount = max(0, coach.visibleChatCount - 1) }
    }

    /// A round glass button in the header.
    private func headerCircle(_ symbol: String, label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) { headerCircleLabel(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func headerCircleLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(width: 40, height: 40)
            .liquidGlass(in: Circle(), interactive: true)
            .contentShape(Circle())
    }

    // MARK: - Chat body (connected)

    private var chatBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: anchored to its end, a lazy stack could go round in layout for ever after a send and
                // freeze the app. Settled replies are compared by their text, so a full chat stays cheap.
                VStack(alignment: .leading, spacing: 0) {
                    CoachChatHero(name: identityStore.identity.name, isPrivate: isPrivateChat,
                                  size: coach.messages.isEmpty ? 176 : 150) {
                        liveStatus(resting: heroStatus)
                    }
                        .padding(.bottom, coach.messages.isEmpty ? 16 : 18)
                        .onGeometryChange(for: Bool.self) { proxy in
                            proxy.frame(in: .named(Self.scrollSpace)).maxY > 24
                        } action: { visible in
                            heroVisible = visible
                        }
                    if coach.messages.isEmpty {
                        emptyState
                    }
                    ForEach(Array(coach.messages.enumerated()), id: \.element.id) { index, message in
                        if shouldShowTimestamp(at: index) {
                            timeSeparator(message.date)
                        }
                        bubble(message, groupStart: isAssistantGroupStart(at: index))
                            .id(message.id)
                            // After layout, so the page never moves by a height it does not know yet.
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                guard message.role == .assistant, message.id == coach.messages.last?.id else { return }
                                scrollState.lastReplyHeight = height
                                if coach.sending { followReply(proxy) }
                            }
                            .padding(.top, topGap(at: index))
                            // While searching, what does not match steps back instead of disappearing,
                            // so a hit is still read in its place in the conversation.
                            .opacity(searchMatches.isEmpty || searchMatches.contains(message.id) ? 1 : 0.3)
                            // New turns still arrive from below, but existing transcript rows stay
                            // fully opaque while scrolling. A row-level scrollTransition fades the
                            // ENTIRE row; for a reply taller than the viewport that made most of the
                            // visible answer dim merely because one edge crossed the screen boundary.
                            .transition(reduceMotion
                                        ? .opacity
                                        : .move(edge: .bottom).combined(with: .opacity))
                    }
                    if coach.sending || coach.transcribingVoice, !hasStreamingText {
                        typingIndicator.id("typing").padding(.top, Self.groupGap)
                            .transition(.opacity)
                    }
                    if !coach.queuedQuestions.isEmpty {
                        ForEach(Array(coach.queuedQuestions.enumerated()), id: \.element.id) { index, item in
                            queuedBubble(item, index: index)
                                .id("queued-\(item.id.uuidString)")
                                .padding(.top, Self.groupGap)
                                .transition(.opacity)
                        }
                    }
                    if !coach.sending, coach.errorText == nil,
                       let lastUser = coach.messages.last(where: { $0.role == .user }),
                       coach.stoppedAfterUserMessageID == lastUser.id,
                       coach.messages.last?.id == lastUser.id {
                        stoppedOrCutRow(title: coach.stoppedWasCutOff ? "Cut off" : "Stopped")
                            .id("stopped")
                            .padding(.top, 8)
                            .transition(.opacity)
                    }
                    if let error = coach.errorText, !error.isEmpty {
                        errorBanner(error).id("error").padding(.top, Self.groupGap)
                            .transition(.opacity)
                    }
                    // Persistent reminder that answers are generic right now — not just at the empty
                    // state, so it stays visible through an active conversation too (on-device feedback:
                    // consent being off with no in-chat hint reads as "the coach is bad", not "it can't
                    // see my data"). Bottom-anchored scroll keeps this near the latest content.
                    if !coach.dataConsent {
                        consentOffBanner.id("consentOff").padding(.top, Self.groupGap)
                    }
                    // Suggestion chips sit at the bottom of the transcript, just above the composer.
                    //
                    // Offered in three situations, in falling order of specificity: an empty thread (what
                    // could I ask?), right after a card read (#P11 — metric-specific follow-ups, which
                    // beat the general set because they are about the thing just shown), and after a
                    // finished reply. That last one is the addition: the moment a person most often wants
                    // a follow-up is the moment they have just read an answer, and until now the row
                    // vanished the instant the conversation started.
                    //
                    // Only after a FINISHED reply, never mid-stream: chips appearing under half an answer
                    // invite a tap that discards the rest of it.
                    // A page's own suggestions (the header button, `openedFromPage`) beat the general
                    // starter set even in an empty thread: they are about what the person was looking at.
                    if !CoachChatPrefs.showSuggestions {
                        EmptyView()
                    } else if !coach.cardSuggestions.isEmpty {
                        cardSuggestionChips.padding(.top, 4)
                    } else if coach.messages.isEmpty {
                        CoachStartCards(prompts: suggestions, disabled: coach.sending) { send($0) }
                            .padding(.top, 8)
                    } else if showsFollowUpChips {
                        suggestionChips.padding(.top, Self.groupGap)
                            .transition(.opacity)
                    }
                    // The end of the chat: while it is on screen there is no "jump to latest" button.
                    Color.clear.frame(height: 1).id("bottom")
                        .onGeometryChange(for: Bool.self) { marker in
                            guard scrollState.viewportHeight > 0 else { return true }
                            return marker.frame(in: .named(Self.scrollSpace)).maxY <= scrollState.viewportHeight + 24
                        } action: { isBottom in
                            if isBottom { scrollState.draggedAway = false }
                            jumpButtonState.setVisible(!isBottom)
                        }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 20)
                // The transcript is a CENTRED column on a wide window rather than text pinned to the
                // left edge. Without this the reading measure above would hold the lines to 720pt while
                // leaving the rest of a Mac window empty on one side, which looks like a layout bug
                // rather than a choice. On a phone the screen is narrower than the cap, so nothing moves.
                .frame(maxWidth: Self.transcriptWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                // The insert/remove transitions above only play if the COUNT change itself is animated —
                // the engine publishes `messages` outside any `withAnimation`, so the animation has to be
                // declared here rather than wrapped around the scroll call.
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84),
                           value: coach.messages.count)
                .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: coach.sending)
                // Another chat in the same place (the day's brief opens its own) crosses over instead of jumping.
                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: coach.activeConversationID)
                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: coach.errorText)
                .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion), value: coach.queuedQuestions.count)
            }
            .coordinateSpace(name: Self.scrollSpace)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                scrollState.viewportHeight = height
            }
            .overlay(alignment: .bottomTrailing) {
                CoachJumpToLatestButton(
                    state: jumpButtonState,
                    hasMessages: !coach.messages.isEmpty,
                    reduceMotion: reduceMotion
                ) {
                    scrollToEnd(proxy, force: true)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if searching { searchBar(proxy).transition(.move(edge: .top).combined(with: .opacity)) }
            }
            // A transcript opens at its bottom edge, and a downward drag puts the keyboard away.
            .modifier(CoachInitialBottomAnchor(hasMessages: !coach.messages.isEmpty) {
                proxy.scrollTo("bottom", anchor: .bottom)
            })
            .modifier(CoachDragWatch { scrollState.draggedAway = true })
            .liquidInteractiveKeyboardDismiss()
            .liquidCrispChatEdges()
            .onChangeCompat(of: coach.messages.count) { _ in
                if scrollState.pendingForcedScroll {
                    scrollState.pendingForcedScroll = false
                    scrollToEnd(proxy, force: true)
                } else if scrollState.shouldFollow {
                    scrollToEnd(proxy)
                }
            }
            .onChangeCompat(of: coach.sending) { sending in
                if sending {
                    // A new answer is followed again, whichever page or button asked for it.
                    scrollState.reachedTop = false
                    scrollState.draggedAway = false
                    scrollState.lastReplyHeight = 0
                }
                if scrollState.pendingForcedScroll {
                    scrollState.pendingForcedScroll = false
                    scrollToEnd(proxy, force: true)
                } else if sending || coach.errorText != nil {
                    scrollToEnd(proxy)
                } else {
                    // The finished reply and what stands under it are laid out first.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        followReply(proxy)
                    }
                }
                // Read the finished reply aloud when the wearer asked for that in settings.
                if !sending, coach.errorText == nil, CoachChatPrefs.autoReadAloud,
                   let last = coach.messages.last, last.role == .assistant, !last.text.isEmpty {
                    speaker.speak(last.id, text: HelpCatalog.split(last.text).text)
                }
                // Announce completion (not every token) so a VoiceOver user knows a reply landed —
                // only when a reply actually completed with text.
                if !sending, coach.errorText == nil, coach.lastTurnOutcome == .completed,
                   let last = coach.messages.last, last.role == .assistant, !last.text.isEmpty {
                    announceReplyComplete()
                    // The reply is the moment worth feeling: one tap when the coach finishes writing.
                    StrandHaptic.commit.play()
                }
            }
            // A failed send must scroll into view even if the transcript's message COUNT didn't change
            // or the error text matches the previous failure.
            .onChangeCompat(of: coach.errorSequence) { _ in
                guard let text = coach.errorText, !text.isEmpty else { return }
                Task { @MainActor in
                    await Task.yield()
                    scrollToEnd(proxy, force: true)
                }
                StrandHaptic.warning.play()
            }
            .onChangeCompat(of: coach.unsentQuestion?.id) { _ in
                guard let unsent = coach.unsentQuestion else { return }
                if Self.isBlank(draft.text) {
                    if let passage = Self.quotedPassage(in: unsent.text) {
                        quotedPassage = passage
                        draft.text = Self.shownQuestion(unsent.text)
                    } else {
                        draft.text = unsent.text
                    }
                    draft.save()
                }
                coach.unsentQuestion = nil
            }
        }
    }

    /// What an empty chat offers under the portrait: a question, what the coach can see, topics to start
    /// from and the way back to earlier chats.
    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 14) {
            Text(Self.greetingQuestion())
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
            Text(isPrivateChat
                 ? "This chat is not saved and the coach remembers nothing from it. It ends when you leave it."
                 : coach.dataConsent
                 ? "Ask about your sleep, training or recovery. Answers use your own numbers."
                 : "Data access is off, so answers stay generic. Turn it on in Settings → Privacy & data to get answers based on your real numbers.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
            topicChips
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        // The redesign shows the way back to earlier chats on the start screen, not only in the menu.
        if NoopVisualStyle.skin == .forge && !isPrivateChat {
            if let last = CoachDayChat.toContinue(coach.conversations) {
                Button { coach.switchTo(last.id) } label: {
                    VStack(spacing: 2) {
                        Label("Continue the last chat", systemImage: "arrow.uturn.backward")
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                        Text(verbatim: last.title)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { activeSheet = .history } label: {
                Label("Earlier conversations", systemImage: "clock.arrow.circlepath")
                    .font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
        }
    }

    /// Give a new chat a topic before the first question; tapping the chosen one again clears it.
    private var topicChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(CoachChatTopic.allCases) { topic in
                let chosen = coach.activeConversation?.topic == topic
                Button { coach.setTopic(chosen ? nil : topic) } label: {
                    Label(LocalizedStringKey(topic.label), systemImage: topic.symbol)
                        .font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(chosen ? StrandPalette.goldDeepText : StrandPalette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .padding(.vertical, 1)
                        .background(chosen ? AnyShapeStyle(StrandPalette.accent)
                                           : AnyShapeStyle(.clear),
                                    in: Capsule(style: .continuous))
                        .liquidGlass(in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The question under the portrait of an empty chat, by time of day.
    static func greetingQuestion(now: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        if hour < 5 { return String(localized: "What would you like to know?") }
        if hour < 11 { return String(localized: "Good morning. What would you like to know?") }
        if hour < 18 { return String(localized: "Good afternoon. What would you like to know?") }
        return String(localized: "Good evening. What would you like to know?")
    }

    // MARK: - Not connected (no key yet)

    private var notConnected: some View {
        VStack(spacing: 16) {
            Spacer()
            // The coach's own face rather than a sparkle: it is a person to talk to once connected.
            CoachAvatarView(size: 72)
            Text("Connect a provider to start")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            // Three plain promises before the key: whose key it is, what the coach may read, and that the
            // rest of the app does not depend on it.
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                notConnectedLine("key.fill",
                                 Text("The key is yours. Nothing leaves \(Platform.deviceNounPhrase) until you connect and ask."))
                notConnectedLine("eye",
                                 Text("It reads only what you allow, and says so when data is missing."))
                notConnectedLine("checkmark.circle",
                                 Text("Everything else in NOOP works the same without it."))
            }
            .frame(maxWidth: 420, alignment: .leading)
            .padding(.horizontal, NoopMetrics.space4)
            NoopButton("Connect a provider", systemImage: "link", kind: .primary) { activeSheet = .settings }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func notConnectedLine(_ symbol: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space3) {
            Image(systemName: symbol)
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .frame(width: 22)
                .accessibilityHidden(true)
            text
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Bubbles

    /// True when this assistant message opens a run of consecutive coach turns — messenger-style, the
    /// avatar shows once at the top of a group and continuation bubbles reserve the gutter to stay aligned.
    private func isAssistantGroupStart(at index: Int) -> Bool {
        let msgs = coach.messages
        guard index >= 0, index < msgs.count, msgs[index].role == .assistant else { return false }
        return index == 0 || msgs[index - 1].role != .assistant
    }

    /// The vertical gap ABOVE the message at `index` (#R-chat-tidy): a bigger `groupGap` for a new turn
    /// (the first message, a role switch, or two consecutive user sends — there's no "continuation" concept
    /// for the user side), a tight `continuationGap` only when both this message and the one before it are
    /// coach replies in the same run (mirrors `isAssistantGroupStart`'s own same-role check).
    private func topGap(at index: Int) -> CGFloat {
        guard index > 0, index < coach.messages.count else { return 0 }
        let cur = coach.messages[index].role
        let prev = coach.messages[index - 1].role
        return (cur == .assistant && prev == .assistant) ? Self.continuationGap : Self.groupGap
    }

    /// The small portrait and the coach's name over the first reply of a run, the way a modern assistant
    /// chat marks who speaks. The reply itself then takes the full width instead of losing a gutter to a
    /// portrait beside every line.
    @ViewBuilder
    private func assistantByline(groupStart: Bool) -> some View {
        if groupStart {
            HStack(spacing: 8) {
                CoachAvatarView(size: Self.assistantAvatarSize)
                Text(identityStore.identity.name)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .padding(.bottom, 6)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func bubble(_ message: ChatMessage, groupStart: Bool = false) -> some View {
        switch message.role {
        case .user:
            HStack {
                // 32 rather than 48: the question no longer has to leave room for a bubble opposite it,
                // and a long question crushed into half the width reads as an afterthought to the answer.
                Spacer(minLength: 32)
                VStack(alignment: .trailing, spacing: 6) {
                    if let photo = message.photoFile {
                        CoachPhotoThumb(file: photo)
                    }
                    Group {
                        if let voice = message.voiceFile {
                            CoachVoiceBubble(message: message, file: voice)
                        } else {
                            Text(Self.shownQuestion(message.text))
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                                .textSelection(.enabled)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    // A calm, even tint with no rim and no tail: the side it sits on already says who
                    // spoke, and the question is half of the turn, not the loudest thing on the screen.
                    .background(StrandPalette.accent.opacity(0.16),
                                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    if let quote = Self.quotedPassage(in: message.text) {
                        Label(quote, systemImage: "text.quote")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: 620, alignment: .trailing)
                .contextMenu {
                    copyButton(Self.shownQuestion(message.text))
                    shareButton(Self.shownQuestion(message.text))
                    // The last question is taken back in place; an older one opens a new chat from that
                    // point, so nothing said after it is lost.
                    Button {
                        if let question = coach.editQuestion(message.id) {
                            draft.adopt(conversationID: coach.activeConversationID, isPrivate: isPrivateChat)
                            draft.text = Self.shownQuestion(question)
                            quotedPassage = Self.quotedPassage(in: question)
                            composerFocused = true
                        }
                    } label: {
                        if isLastUserTurn(message) {
                            Label("Edit and ask again", systemImage: "pencil")
                        } else {
                            Label("Edit in a new chat from here", systemImage: "arrow.triangle.branch")
                        }
                    }
                    .disabled(coach.sending)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You said: \(message.text)")
        case .assistant:
            // A message the coach backed with a chart (plot_metric) renders as a native chart card; every
            // other assistant message renders its Markdown reply. An empty assistant message with no chart
            // is a stale chart host from before persistence — skip it rather than show a blank bubble.
            if let chart = coach.chartsByMessage[message.id] {
                VStack(alignment: .leading, spacing: 0) {
                    assistantByline(groupStart: groupStart)
                    CoachChartBubble(artifact: chart)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let card = coach.cardsByMessage[message.id] {
                // A card hosts on its own empty assistant message, exactly like a chart, so it sits
                // UNDER the reply it belongs to rather than interrupting it. Held to the reading width
                // so a card and the paragraph above it share one left edge.
                VStack(alignment: .leading, spacing: 0) {
                    assistantByline(groupStart: groupStart)
                    CoachCardBubble(artifact: card)
                        .frame(maxWidth: Self.readingWidth, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if !message.text.isEmpty {
                // The coach's "Show me" marker (`HelpCatalog`) never shows as text; it becomes a button below.
                let shown = HelpCatalog.split(message.text)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                        // The coach's portrait and name open a run of replies, the way a conversation
                        // with a person reads.
                        assistantByline(groupStart: groupStart)
                        Group {
                            // While the reply is still arriving it renders as plain `Text` so the
                            // word-by-word settle can run (a TextRenderer can't attach to MarkdownUI).
                            // The finished reply swaps to real Markdown — same font, same insets, so the
                            // swap isn't visible. See CoachStreamingText.swift.
                            if isStreaming(message) {
                                HStack(alignment: .bottom, spacing: 3) {
                                    CoachStreamingText(text: shown.text, animated: !reduceMotion)
                                    CoachStreamCaret(animated: !reduceMotion)
                                }
                                .transition(.identity)
                            } else {
                                // Takes the streamed text's place at once: both at half strength would read as a ghost.
                                CoachSettledMarkdown(text: shown.text).equatable()
                                    .transition(.identity)
                            }
                        }
                            // NO BUBBLE. The coach's reply is content on a page, not a spoken turn in a
                            // messenger. A frosted card around six paragraphs with headings and a table
                            // reads as a receipt for an answer rather than the answer, and the rounded
                            // tail — which exists to say "someone said this" — is exactly wrong for
                            // something meant to be read rather than heard.
                            //
                            // The speaker is still marked: the avatar gutter to the left says who is
                            // talking, and the user's own turn keeps its bubble, so the alternation is
                            // unambiguous without wrapping the long half in a container.
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                            .frame(maxWidth: Self.readingWidth, alignment: .leading)
                            .contextMenu {
                                copyButton(shown.text)
                                shareButton(shown.text)
                                Button { passageSource = message } label: {
                                    Label("Ask about a passage", systemImage: "text.quote")
                                }
                                if isLastAssistant(message) {
                                    Button { coach.regenerate() } label: {
                                        Label("Regenerate", systemImage: "arrow.clockwise")
                                    }
                                    .disabled(coach.sending)
                                    if coach.hasDeepAnalysisModel {
                                        Button { coach.regenerateDeeply() } label: {
                                            Label("Look at this more closely",
                                                  systemImage: "text.magnifyingglass")
                                        }
                                        .disabled(coach.sending)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Coach said: \(shown.text)")

                    #if os(iOS)
                    if let topic = shown.topic, let target = topic.target, !isStreaming(message) {
                        Button { navRouter.open(help: target) } label: {
                            Label("Show me", systemImage: "arrow.right.circle.fill")
                                .font(StrandFont.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(StrandPalette.accent)
                        .accessibilityHint(Text(topic.title))
                    }
                    #endif

                    // "The coach got in touch" — a brief, a nudge or the weekly review looks exactly like
                    // an answer otherwise, so an unprompted message reads as a reply to a question the
                    // user can't remember asking. Above the bubble, because it frames what follows.
                    if message.origin.isCoachInitiated {
                        coachInitiatedLabel(message.origin)
                    }

                    // The evidence chain and action controls sit UNDER the reply, on its left edge.
                    VStack(alignment: .leading, spacing: 4) {
                        evidenceChain(for: message)
                        memoryReceipt(for: message)
                        writeReceipts(for: message)

                        if !isStreaming(message), coach.cutOffMessageIDs.contains(message.id) {
                            stoppedOrCutRow(title: "Cut off")
                                .padding(.top, 4)
                                .transition(.opacity)
                        }
                        // The reply's icon row, under every finished reply: copy, read aloud, rate, ask
                        // about a passage, share, and on the last one the ways to try again.
                        if !isStreaming(message) {
                            CoachReplyActions(
                                message: message, text: shown.text, isLast: isLastAssistant(message),
                                sending: coach.sending, hasDeepModel: coach.hasDeepAnalysisModel,
                                onRate: { coach.rate(message.id, $0) },
                                onRegenerate: { coach.regenerate() },
                                onDeeper: { coach.regenerateDeeply() },
                                onVersion: { coach.showVersion($0, of: message.id) },
                                onQuote: { passageSource = message })
                                .transition(.opacity)
                        }
                        if isLastAssistant(message) {
                            actionRow
                        }
                    }
                }
            }
        }
    }

    // MARK: - Memory receipt: what this reply saved, and how to take it back

    /// What a reply wrote to memory, shown under it with the controls to act on it.
    ///
    /// Remembering used to happen in silence. The only trace was a "Memory" entry inside the collapsed
    /// evidence chain, which named the tool but never the fact — and the sole way to confirm, correct or
    /// undo it was a collapsed card three levels deep in settings. That mattered most for exactly the
    /// facts a coach must not get wrong: an injury, goal or physiology fact is saved unconfirmed, and an
    /// unconfirmed fact is barred from the block that frames every reply, so it sat there doing nothing
    /// while the user had no idea it existed.
    ///
    /// Facts are looked up by id, so a row disappears when the fact is forgotten and re-reads its text
    /// after an edit — the transcript never holds a stale copy. A row is shown for a message that saved
    /// something whether or not it was the last one, because scrolling back to check what the coach took
    /// away from a conversation is the whole point.
    @ViewBuilder
    private func memoryReceipt(for message: ChatMessage) -> some View {
        let saved = message.memoryWrites.compactMap { id in memory.facts.first(where: { $0.id == id }) }
        if !saved.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(saved) { fact in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "brain")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            // Says which of the two states it landed in, because they mean different
                            // things to the user: one is done, the other is waiting on them.
                            Text(fact.verification == .pendingConfirmation
                                 ? String(localized: "Saved, pending your confirmation: \(fact.text)")
                                 : String(localized: "Saved to memory: \(fact.text)"))
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 12) {
                                if fact.verification != .confirmed {
                                    Button {
                                        memory.confirm(fact.id)
                                    } label: {
                                        Label("That's right", systemImage: "checkmark.seal")
                                            .font(StrandFont.caption)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(StrandPalette.accent)
                                    .accessibilityLabel("Confirm: \(fact.text)")
                                }
                                Button {
                                    editingFactText = fact.text
                                    editingFactID = fact.id
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                        .font(StrandFont.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .accessibilityLabel("Edit: \(fact.text)")
                                Button {
                                    memory.remove(fact.id)
                                } label: {
                                    Label("Forget", systemImage: "xmark.circle")
                                        .font(StrandFont.caption)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .accessibilityLabel("Forget: \(fact.text)")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Write receipts: what this reply put into the wearer's data, and how to take it back

    /// What a reply wrote (a weigh-in, a journal answer, a coffee, a lab value) or held back because of the wearer's
    /// feedback, one line each with its one control (`CoachWriteReceipt`, forge rounds 2026-12-17). Undo removes
    /// exactly that entry; on a held back suggestion "Not true" lifts the rule. A taken back line stays, saying so.
    @ViewBuilder
    private func writeReceipts(for message: ChatMessage) -> some View {
        if !message.receipts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(message.receipts) { receipt in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: receipt.kind == .heldBack ? "pause.circle" : "checkmark.circle")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(receipt.isClosed ? CoachReceiptText.undoneLine(receipt) : CoachReceiptText.line(receipt))
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !receipt.isClosed {
                                Button {
                                    Task { await coach.actOnReceipt(receipt.id, in: message.id) }
                                } label: {
                                    Text(CoachReceiptText.actionTitle(receipt))
                                        .font(StrandFont.caption.weight(.semibold))
                                        .frame(minHeight: 32)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(StrandPalette.accent)
                                .accessibilityLabel(Text("\(CoachReceiptText.actionTitle(receipt)): \(CoachReceiptText.line(receipt))"))
                            }
                        }
                    }
                }
            }
        }
    }

    /// The "this arrived on its own" marker. Names WHICH kind, because a daily brief, a one-off nudge
    /// and the weekly review are different promises about how often this happens — and the second
    /// question after "why is the coach talking to me" is always "how often will it".
    @ViewBuilder
    private func coachInitiatedLabel(_ origin: ChatMessage.Origin) -> some View {
        let text = LocalizedStringKey(origin.gotInTouchLine ?? "")
        let symbol: String = {
            switch origin {
            case .brief:        return "sun.horizon"
            case .checkIn:      return "hand.wave"
            case .nudge:        return "bell"
            case .weeklyReview: return "calendar"
            case .afterWorkout: return "figure.run"
            case .evening:      return "moon"
            case .reply:        return ""
            }
        }()
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(StrandFont.caption)
                .accessibilityHidden(true)
            Text(text).font(StrandFont.caption)
        }
        .foregroundStyle(StrandPalette.textTertiary)
        .padding(.bottom, 2)
    }

    private func copyButton(_ text: String) -> some View {
        Button { CoachClipboard.copy(text) } label: { Label("Copy", systemImage: "doc.on.doc") }
    }

    /// Share a single turn out of the chat — the system share sheet, so it reaches Notes, Messages or a
    /// file without a copy-paste detour. The text is the user's own; nothing else travels with it.
    private func shareButton(_ text: String) -> some View {
        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
    }

    /// True while THIS message is the reply currently being written. Drives the plain-text + caret
    /// rendering; everything else in the transcript is finished text and renders as Markdown.
    ///
    /// Deliberately keyed on the LAST message in the transcript, not on the last ASSISTANT message: the
    /// engine appends the streaming placeholder only after its async setup, and providers without a
    /// streaming client append nothing until the whole reply lands (`AICoach.send`). Keying on the last
    /// assistant would therefore re-render the PREVIOUS, finished reply as plain text with a caret for the
    /// duration of the request — losing its Markdown formatting and claiming it was being rewritten.
    /// Once the user's question is appended, a finished older reply can never be the last message. A note the coach
    /// writes on its own appends no question and never streams, so it does not count.
    private func isStreaming(_ message: ChatMessage) -> Bool {
        coach.sending && coach.liveTurnAsked && message.role == .assistant && coach.messages.last?.id == message.id
    }

    // MARK: - Evidence chain (P6): what actually grounded this reply

    /// A short, human label per tool for the evidence list. Written as a switch of literal `Text(...)`
    /// calls (not a computed `String` on `CoachTool`) for the same scanner-visibility reason as the
    /// settings hub's row titles — piping this through a property would make it invisible to
    /// `Tools/i18n_audit.py`. Several cases intentionally share one literal ("Memory" for all three
    /// memory-editing tools) — one catalog entry, not three near-duplicates.
    @ViewBuilder
    private func evidenceLabel(_ tool: CoachTool) -> some View {
        Text(LocalizedStringKey(tool.evidenceTitle))
    }

    /// A one-line "what this source contributed" note per tool (#P12 12.2) — the data BEHIND the label, so
    /// the evidence chain reads as reasoning ("grounded in your recovery + HRV"), not a bare tool name or a
    /// raw-data dump. Same literal-`Text` switch as `evidenceLabel` for i18n-scanner visibility.
    @ViewBuilder
    private func evidenceDetail(_ tool: CoachTool) -> some View {
        switch tool {
        case .dataCatalog:             Text("Which locally stored metrics and sources are available")
        case .dataOverview:            Text("Which of your data the coach can see, and what it remembers")
        case .biometricSummary:        Text("Recovery, HRV, resting HR and sleep")
        case .recentWorkouts:          Text("Your last few sessions and their strain")
        case .strengthHistory:         Text("Your exercises, sets, weights, reps and strength trends")
        case .bodyMetrics:             Text("Your measurements, and the three daily-energy estimates with their sources")
        case .stressIndex:             Text("Body stress from today's heart-rate variability")
        case .personalPatterns:        Text("Your own strongest n-of-1 correlations")
        case .plotMetric:              Text("A metric plotted over time")
        case .rememberFact, .updateFact, .forgetFact: Text("Facts you've asked the coach to keep")
        case .searchPastConversations: Text("Earlier things you discussed")
        case .logCaffeine:             Text("Caffeine you logged")
        case .logJournal:              Text("A journal note you logged")
        case .logLabMarker:            Text("A lab marker you logged")
        case .logWeight:               Text("A weigh-in you logged")
        case .energyBalance:           Text("Today's energy burn and how much was measured")
        case .sleepDetail:             Text("Last night's stages, timing and debt")
        case .rangeReport:             Text("Trends across a range of weeks or months")
        case .trainingPreferences:     Text("Repeated accepts, declines and skips around suggested sessions")
        case .metricHistory:           Text("A compact local trend across months or years")
        case .readiness:               Text("Today's push / maintain / rest call")
        case .chargeDrivers:           Text("What moved your Charge up or down")
        case .proposePlan:             Text("A session proposed for you to accept or change")
        case .proposeGoalSetup:        Text("A goal and routines prepared for your review")
        case .proposeDietChange:       Text("A change to your diet plan, waiting on the plan page")
        case .proposeStrengthPlan:     Text("Your wishes for a strength plan, waiting in the planner")
        case .planContext:             Text("Your athlete profile, safety limits and Training Studio plans")
        case .findExercises:           Text("The exercises in your NOOP library")
        case .solvePlan:               Text("Three plan strategies from the planning engine")
        case .auditPlan:               Text("The app's check of a training plan")
        case .proposeTrainingPlan:     Text("A training plan drafted for your review in Training Studio")
        case .reviseTrainingPlan:      Text("Changes to a plan, saved as a draft for your review")
        case .importTrainingPlan:      Text("Your plan from elsewhere, saved as a draft for your review")
        case .foodLog:                 Text("What you logged eating, its notes and goals")
        case .tonightSleep:            Text("Tonight's sleep need and bedtime")
        case .showCard:                Text("One of your own figures, shown as a card")
        case .findHevyExercises:       Text("The exercises in your Hevy catalogue")
        case .hevyRoutines:            Text("The routines saved in your Hevy account")
        case .proposeHevyRoutine:      Text("A routine drafted for your review — not sent to Hevy")
        case .proposeHevyWorkout:      Text("A completed workout or correction drafted for your review")
        case .sessionOutlook:          Text("What a session would cost, from your history")
        case .simulateDay:             Text("Tomorrow's Charge under a plan")
        case .planAdherence:           Text("How closely you've kept to your plan")
        case .trainingPlan:            Text("Your programme and the planned days ahead")
        case .myLogs:                  Text("What you logged — caffeine, journal, lab, mood")
        case .sensitiveLogs:           Text("Only separately approved sensitive journal entries")
        case .zoneMinutes:             Text("Time spent in each heart-rate zone")
        case .trainingLoad:            Text("Your strength and cardio load against your usual")
        case .estimateSessionEffort:   Text("What a planned session is worth, from your zones")
        }
    }

    /// Human-readable receipt labels for the app's own local fallback routing. These are categories only;
    /// no values, filenames, device identifiers or unseen prompt text are rendered here.
    @ViewBuilder
    private func localContextLabel(_ category: ChatMessage.LocalContextCategory) -> some View {
        switch category {
        case .biometricSnapshot:   Text("Your metrics")
        case .readiness:           Text("Readiness")
        case .recentWorkouts:      Text("Recent workouts")
        case .bodyMetrics:         Text("Body & energy")
        case .planning:            Text("Your plan")
        case .trainingPreferences: Text("Training preferences")
        case .stress:              Text("Stress index")
        case .personalPatterns:    Text("Your patterns")
        case .conversationMemory:  Text("Past conversations")
        case .semanticMemory:      Text("Semantic memory (on device)")
        case .keywordMemory:       Text("Keyword memory fallback")
        case .longTermHistory:     Text("Long-term trend")
        case .dataOverview:        Text("What the coach knows")
        }
    }

    /// Expandable per-message evidence — which tools actually backed this specific reply, and hence
    /// which of the user's own data it's grounded in. The tool loop already knows this (`toolsUsed` on
    /// the message); this is purely a disclosure, not new computation. Empty for replies from a
    /// non-tool-calling provider, matching `toolsUsed`'s own emptiness there.
    @ViewBuilder
    private func evidenceChain(for message: ChatMessage) -> some View {
        let tools = ChatMessage.uniqueTools(from: message.toolsUsed)
        if !tools.isEmpty {
            let isExpanded = expandedEvidenceIds.contains(message.id)
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(reduceMotion ? nil : StrandMotion.fade) {
                        if isExpanded { expandedEvidenceIds.remove(message.id) }
                        else { expandedEvidenceIds.insert(message.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal")
                            .accessibilityHidden(true)
                        // Source count sits in the collapsed header (#P12 12.1) so the ground is VISIBLE
                        // without expanding — "grounded in 3 of your sources", not a mystery until tapped.
                        Text("Grounded in \(tools.count) of your data sources")
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .accessibilityHidden(true)
                    }
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Hide what grounded this answer" : "Show what grounded this answer")

                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(tools, id: \.self) { tool in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 3))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    // The source, then what it actually contributed (#P12 12.2): a label a
                                    // user can read, plus the data behind it — reasoning, not a raw dump.
                                    evidenceLabel(tool)
                                        .foregroundStyle(StrandPalette.textSecondary)
                                    evidenceDetail(tool)
                                        .foregroundStyle(StrandPalette.textTertiary)
                                }
                            }
                            .font(StrandFont.caption)
                        }
                    }
                    .padding(.leading, Self.sideContentIndent)
                }
            }
        } else if !message.localContextUsed.isEmpty {
            let categories = message.localContextUsed
            let isExpanded = expandedEvidenceIds.contains(message.id)
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(reduceMotion ? nil : StrandMotion.fade) {
                        if isExpanded { expandedEvidenceIds.remove(message.id) }
                        else { expandedEvidenceIds.insert(message.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.shield")
                            .accessibilityHidden(true)
                        Text("Data access")
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .accessibilityHidden(true)
                    }
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(categories, id: \.self) { category in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 3))
                                    .accessibilityHidden(true)
                                localContextLabel(category)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .font(StrandFont.caption)
                            }
                        }
                    }
                    .padding(.leading, Self.sideContentIndent)
                }
            }
        }
    }

    // MARK: - Action row (P6): advice → action without a navigation break

    /// Three one-tap hops to common next steps after coaching advice, under the LAST reply only (like
    /// Regenerate) so the transcript doesn't accumulate a row under every message. Not content-triggered
    /// (the reply text isn't scanned for "you should breathe" etc.) — guessing intent from prose is
    /// fragile; these are just the standing fast paths from advice to doing something about it.
    private var actionRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if !goalSetupStore.pending.isEmpty {
                    actionChip(icon: "target", action: { activeSheet = .goalSetup }) { Text("Review draft") }
                }
                if !hevyRoutineStore.pending.isEmpty {
                    actionChip(icon: "dumbbell.fill",
                               action: { activeSheet = .hevyRoutine }) { Text("Review routine") }
                }
                if !hevyWorkoutStore.pending.isEmpty {
                    actionChip(icon: "figure.strengthtraining.traditional",
                               action: { activeSheet = .hevyWorkout }) { Text("Review workout") }
                }
                // Breathe, a live session and scheduling moved into the composer's plus menu: three
                // chips under every last reply made the chat read like a toolbar.
            }
        }
        .scrollIndicators(.hidden)
        .padding(.top, 2)
    }

    private func actionChip<Content: View>(
        icon: String, action: @escaping () -> Void, @ViewBuilder label: () -> Content
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).accessibilityHidden(true)
                label()
            }
            .font(StrandFont.footnote.weight(.semibold))
            .foregroundStyle(StrandPalette.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(StrandPalette.accent.opacity(0.14), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// What the coach is doing while a reply is on its way, in words beside its portrait.
    private var typingIndicator: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoachThinkingLine(name: identityStore.identity.name, tool: coach.activeTool,
                              transcribing: coach.transcribingVoice,
                              phase: coach.phase,
                              asked: coach.liveTurnAsked,
                              since: coach.phaseSince,
                              avatarSize: Self.assistantAvatarSize)
            // Whether this answer draws on the memory: loading (it waits up to 15 seconds) or still being built.
            if let line = semanticMemory.chatStatusLine {
                Label(line, systemImage: "brain")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .padding(.leading, Self.assistantAvatarSize + 10)
            }
        }
    }

    private var hasStreamingText: Bool {
        coach.sending && coach.liveTurnAsked
            && (coach.messages.last.map { $0.role == .assistant && !$0.text.isEmpty } ?? false)
    }

    /// The words for what the coach is doing now, from the same phase as the line in the transcript.
    /// Only this text ticks, for the change to "still working".
    @ViewBuilder
    private func liveStatus(resting: String) -> some View {
        if coach.transcribingVoice {
            Text(CoachThinkingLine.localizedLabel(phase: .listening))
        } else if coach.sending {
            let phase: CoachPhase = coach.activeTool.map { .using(toolKey: $0.rawValue) }
                ?? (coach.phase == .idle ? .thinking : coach.phase)
            TimelineView(.periodic(from: coach.phaseSince, by: 1)) { context in
                Text(CoachThinkingLine.localizedLabel(phase: phase, tool: coach.activeTool, asked: coach.liveTurnAsked,
                                                      elapsed: max(0, context.date.timeIntervalSince(coach.phaseSince))))
            }
        } else {
            Text(resting)
        }
    }

    /// Under an untitled chat the title already is the coach's name; say what they are instead of repeating it.
    private var headerRestingStatus: String {
        isPrivateChat ? String(localized: "Private chat")
            : headerTitle == identityStore.identity.name ? String(localized: "Your coach")
            : identityStore.identity.name
    }

    private func queuedBubble(_ item: CoachQueuedItem, index: Int) -> some View {
        HStack {
            Spacer(minLength: 32)
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    if case .photo(let file) = item.payload {
                        CoachPhotoThumb(file: file, maxSide: 72)
                    }
                    Text(item.text)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(StrandPalette.accent.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                HStack(spacing: 8) {
                    Label("Waiting to be sent", systemImage: "clock")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                    // Only an error holds the queue once the coach is free; the wearer sends it on.
                    if index == 0, !coach.sending {
                        Button { coach.sendQueueNow() } label: {
                            Text("Send now")
                                .font(StrandFont.caption.weight(.semibold))
                                .foregroundStyle(StrandPalette.accent)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        coach.removeQueued(at: index)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove waiting question")
                }
            }
            .frame(maxWidth: 620, alignment: .trailing)
        }
    }

    private func stoppedOrCutRow(title: String) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(title))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
            Button {
                coach.regenerate()
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coach.sending)
            Spacer(minLength: 0)
        }
    }

    /// Retry, optionally gated behind the provider's own `Retry-After`. When a 429 says "wait 30
    /// seconds", an immediately-tappable Retry just earns a second 429 — so the button counts down and
    /// enables itself, instead of leaving the user to guess how long "a moment" is.
    @ViewBuilder
    private func retryButton(waitSeconds: Int?) -> some View {
        let ready = retryCountdown <= 0
        Button { coach.regenerate() } label: {
            Label(ready ? "Retry" : "Retry in \(retryCountdown)s", systemImage: "arrow.clockwise")
                .font(StrandFont.footnote.weight(.semibold))
                .foregroundStyle(StrandPalette.accent)
                .opacity(ready ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .disabled(coach.sending || !ready)
        .accessibilityLabel(ready ? "Retry sending your last message"
                                  : "Retry available in \(retryCountdown) seconds")
        .onAppear { retryCountdown = waitSeconds ?? 0 }
        .onChangeCompat(of: coach.lastError.map { "\($0)" } ?? "") { _ in
            retryCountdown = waitSeconds ?? 0   // a fresh failure restarts the wait
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if retryCountdown > 0 { retryCountdown -= 1 }
        }
    }

    /// A failure used to strand the user with the question still typed and no one-tap way back. `Retry`
    /// reuses `regenerate()`: after a failed send there's a user turn with no assistant reply after it
    /// (the empty placeholder was already removed on error), so dropping from that turn and resending
    /// is exactly a retry of the same question — no separate code path needed.
    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(StrandPalette.statusCritical)
                    .accessibilityHidden(true)
                // The red stays on the mark; a whole paragraph in red shouted about a state (offline) that
                // only asks for a retry (calm-chrome round, 2026-12-14).
                Text(message)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Error: \(message)")

            // The follow-up comes from the TYPED error (`AICoachError.recovery`), not from the message
            // text: a rejected key needs the key screen, not a Retry that will fail identically, and a
            // 4xx from the provider needs neither. Matching on the sentence would break in every
            // language but English.
            if coach.lastError == .noKey || coach.lastError == .noModel || coach.lastError == .chatGPTNoModels {
                Button { activeSheet = .settings } label: {
                    Label("Open coach settings", systemImage: "gearshape")
                        .font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(StrandPalette.accent)
                }
                .buttonStyle(.plain)
            } else {
                switch coach.lastError?.recovery ?? .none {
                case .reauthenticate:
                    Button { activeSheet = .settings } label: {
                        Label("Enter your key again", systemImage: "key")
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open settings to enter your API key again")

                case .retry(let after):
                    retryButton(waitSeconds: after)

                case .none:
                    EmptyView()
                }
            }
        }
        .padding(14)
        .background(StrandPalette.surfaceOverlay, in: RoundedRectangle(cornerRadius: CoachRadius.card, style: .continuous))
    }

    /// Same shape as `errorBanner`, informational tone (not `.statusCritical`) — nothing is wrong, the
    /// user just hasn't opted in yet. The one persistent, always-visible signal that answers are generic
    /// because data sharing is off, instead of the coach silently reading as "bad" (on-device feedback).
    private var consentOffBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill")
                .foregroundStyle(StrandPalette.accent)
                .accessibilityHidden(true)
            Text("Data access is off — Coach can't see your numbers.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { activeSheet = .settings } label: {
                Text("Turn on")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open settings to turn on data access")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Data access is off. Coach can't see your numbers.")
        .padding(14)
        .background(StrandPalette.surfaceOverlay, in: RoundedRectangle(cornerRadius: CoachRadius.card, style: .continuous))
    }

    /// The starter prompts. WRAPPED, not a horizontal scroller: on a first run the scroller hid half the
    /// suggestions off the right edge, which is exactly when the user most needs to see all of them.
    private var suggestionChips: some View {
        // Never offer what this chat already asked: the chip for the question just answered stood under its own
        // answer (photo round 2026-12-08).
        let asked = Set(coach.messages.filter { $0.role == .user }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) })
        return chipCloud(suggestions.filter { !asked.contains($0) })
    }

    /// One chip row-set shared by the starter prompts and the post-card follow-ups.
    private func chipCloud(_ prompts: [String]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(prompts, id: \.self) { prompt in
                Button { send(prompt) } label: {
                    Text(prompt)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .liquidGlass(in: Capsule(style: .continuous))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(coach.sending)
                .accessibilityLabel("Suggested prompt: \(prompt)")
            }
        }
        .padding(.vertical, 1)
    }

    /// Follow-up chips offered right after a card read (#P11 11.3), styled like `suggestionChips` but fed
    /// from the engine's `cardSuggestions` (metric-specific) rather than the fixed starter set.
    private var cardSuggestionChips: some View {
        chipCloud(coach.cardSuggestions)
    }

    // MARK: - Composer (docked)

    /// The plus in the composer: a photo from the library or the camera, offered only where the chosen
    /// provider reads pictures. Nowhere else, since a control that silently drops the photo is worse
    /// than none.
    /// It also holds the shortcuts that used to sit as chips under every last reply: breathe, a live
    /// session and scheduling a session.
    private var composerLeadingAccessory: some View {
        Menu {
            if coach.acceptsChatPhotos {
                Section(CoachSendingText.photo(coach.provider)) {
                    Button { showPhotoLibrary = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
                    #if os(iOS)
                    Button { showCamera = true } label: { Label("Take a photo", systemImage: "camera") }
                    #endif
                }
            } else if NoopVisualStyle.skin == .forge {
                Section { Text("This provider takes no photos") }
            }
            Section {
                // Each title is a literal `Text(...)` so the string scanner sees it.
                Button { navRouter.openBreathe() } label: { Label { Text("Breathe") } icon: { Image(systemName: "wind") } }
                // Hidden when Live Sessions are off: the entry would open a feature that is not there (#P3).
                if liveSessionsBeta {
                    Button { navRouter.openLiveSession() } label: {
                        Label { Text("Guided session") } icon: { Image(systemName: "waveform.path.ecg") }
                    }
                }
                Button { activeSheet = .plan } label: {
                    Label { Text("Schedule a session") } icon: { Image(systemName: "calendar.badge.plus") }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(StrandPalette.textSecondary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(coach.acceptsChatPhotos ? "Add a photo or open a shortcut" : "Shortcuts")
    }

    /// Why voice input could not start (permission, locale, microphone). The mic button cannot explain
    /// itself, so without this line a refused tap just did nothing.
    @ViewBuilder
    private var voiceStatusLine: some View {
        #if os(iOS)
        if let message = voiceInput.statusMessage {
            Text(message)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, NoopMetrics.screenPadding)
                .padding(.top, NoopMetrics.space1)
        }
        #endif
    }

    /// What leaves the device with the next message, said while it is about to leave: a photo or a voice message
    /// goes to the provider, dictation stays here (`CoachSendingText`). Visible, not only a VoiceOver hint.
    @ViewBuilder
    private var sendingNotice: some View {
        if let line = sendingNoticeText {
            Text(line)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
        }
    }

    private var sendingNoticeText: String? {
        #if os(iOS)
        if voiceInput.isRecording {
            return voiceInput.mode == .voiceMessage ? CoachSendingText.voiceMessage(coach.provider) : CoachSendingText.dictation
        }
        #endif
        return pendingPhoto != nil ? CoachSendingText.photo(coach.provider) : nil
    }

    #if os(iOS)
    /// Whether the microphone records a voice message for the provider rather than dictating.
    private var micSendsVoiceMessages: Bool {
        coach.voiceMessagesUseProvider && CoachVoiceInput.canRecord && pendingPhoto == nil
    }

    /// The microphone exists for a voice message (the provider transcribes, the wearer allows it) or for
    /// on-device dictation; for neither it is not drawn.
    private var showsMic: Bool {
        micSendsVoiceMessages ? draft.text.isEmpty : CoachVoiceInput.isSupported
    }

    /// A voice message starts recording; dictation adds what is heard after what is already typed. Neither
    /// ever sends by itself: a voice message is sent from the recording strip.
    private var micButton: some View {
        Button {
            if micSendsVoiceMessages {
                voiceInput.requestMicrophone { granted in
                    if granted {
                        if CoachVoiceInput.isSupported, voiceInput.authorization == .notDetermined {
                            // The device transcript is the fallback; ask once, record either way.
                            voiceInput.requestAuthorization { _ in voiceInput.startVoiceMessage() }
                        } else {
                            voiceInput.startVoiceMessage()
                        }
                    } else {
                        voiceInput.statusMessage = String(localized: "Voice input unavailable. Check microphone permission in Settings.")
                    }
                }
            } else if voiceInput.isRecording {
                voiceInput.stopTranscribing { _ in composerFocused = true }
            } else {
                dictationBase = draft.text
                let begin = { voiceInput.startTranscribing { heard in draft.text = CoachVoiceInput.joined(dictationBase, heard) } }
                if voiceInput.canUseVoice {
                    begin()
                } else {
                    voiceInput.requestAuthorization { state in if state == .authorized { begin() } }
                }
            }
        } label: {
            Image(systemName: voiceInput.isRecording ? "waveform.circle.fill" : "mic.fill")
                .font(.system(size: voiceInput.isRecording ? 26 : 19, weight: .semibold))
                .foregroundStyle(voiceInput.isRecording ? StrandPalette.chargeColor : StrandPalette.textSecondary)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(coach.transcribingVoice)
        .accessibilityLabel(voiceInput.isRecording ? Text("Stop recording")
                            : micSendsVoiceMessages ? Text("Record a voice message") : Text("Ask by voice"))
        .accessibilityHint(micSendsVoiceMessages
                           ? Text("The recording goes to your provider, which writes down what you said.")
                           : Text("Transcribes on device. Audio never leaves your iPhone."))
    }

    private func sendVoiceMessage() {
        voiceInput.stopVoiceMessage { heard, wav in
            guard let wav else { return }
            StrandHaptic.light.play()
            Task { await coach.sendVoiceMessage(wav: wav, deviceTranscript: heard) }
        }
    }
    #endif

    /// What sits above the field: the passage being asked about or a pending photo.
    /// Queued questions are shown as bubbles directly in the transcript.
    @ViewBuilder
    private var composerChips: some View {
        if let quote = quotedPassage {
            CoachComposerChip(text: quote, onClear: { quotedPassage = nil }) {
                Image(systemName: "text.quote").foregroundStyle(StrandPalette.accent)
                    .accessibilityHidden(true)
            }
        }
        if let photo = pendingPhoto {
            CoachComposerChip(text: String(localized: "Photo attached"), onClear: { pendingPhoto = nil }) {
                CoachComposerPhotoThumb(data: photo)
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            composerChips
            sendingNotice
            HStack(alignment: .bottom, spacing: 6) {
                #if os(iOS)
                if voiceInput.isRecording && voiceInput.mode == .voiceMessage {
                    CoachRecordingStrip(voice: voiceInput,
                                        onCancel: { voiceInput.cancel() },
                                        onSend: { sendVoiceMessage() })
                } else {
                    ObservedReader(draft) { composerField }
                }
                #else
                ObservedReader(draft) { composerField }
                #endif
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            // One floating pill: the field, the plus, the microphone and Send share it, instead of a field
            // with its own frame inside a second frame.
            // No rim: the glass is the edge, the way the system's own fields float now.
            .liquidGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .frame(maxWidth: Self.transcriptWidth)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 14)
        // Breathing room above the safe area. Nothing is added for the tab bar any more: the iOS shell
        // uses the PLATFORM bar, which is part of the safe area, so a bottom-docked composer is lifted
        // clear of it by the system.
        .padding(.bottom, 8)
        .photosPicker(isPresented: $showPhotoLibrary, selection: $photoItem, matching: .images)
        .onChangeCompat(of: photoItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    #if canImport(UIKit)
                    pendingPhoto = UIImage(data: data)?.coachJPEG() ?? data
                    #else
                    pendingPhoto = data
                    #endif
                }
                photoItem = nil
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showCamera) {
            CoachCameraPicker { image in
                showCamera = false
                if let image { pendingPhoto = image.coachJPEG() }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    @ViewBuilder
    private var composerField: some View {
        composerLeadingAccessory
        TextField(isPrivateChat ? "Ask privately…"
                  : coach.dataConsent ? "Ask Coach about your data…" : "Ask Coach…",
                  text: Binding(get: { draft.text }, set: { draft.text = $0 }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textPrimary)
            // Grows with the text size rather than staying at a flat five lines; eight lines before it
            // scrolls internally, fourteen at the largest text sizes.
            .lineLimit(1...(dynamicTypeSize >= .accessibility1 ? 14 : 8))
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(minHeight: 34)
            // Tap-to-focus covers the whole visible field, not just its glyph rect (#R1).
            .contentShape(Rectangle())
            .focused($composerFocused)
            .onSubmit { send(draft.text, fromComposer: true) }
            // Apple Intelligence rewriting of a question before it is sent (iOS 18+); inert elsewhere.
            .liquidWritingTools()
            .accessibilityLabel("Question")
        #if os(iOS)
        if showsMic { micButton }
        // With nothing typed, the microphone takes the send button's place, as in every messenger; a
        // disabled send button beside it said nothing.
        if !(showsMic && sendIsIdle) { sendOrStopButton }
        #else
        sendOrStopButton
        #endif
    }

    /// Nothing to send and nothing to stop.
    private var sendIsIdle: Bool {
        !coach.sending && Self.isBlank(draft.text) && pendingPhoto == nil
    }

    /// Send, Stop or Queue: with an empty field during a reply it stops the reply; with a question typed
    /// during a reply it queues that question for after; otherwise it sends.
    private var sendOrStopButton: some View {
        let stops = coach.sending && Self.isBlank(draft.text) && pendingPhoto == nil
        return Button {
            if stops { coach.stop() } else { send(draft.text, fromComposer: true) }
        } label: {
            sendGlyph(stops: stops)
                .font(StrandFont.headline)
                .frame(width: 36, height: 36)
                .foregroundStyle(StrandPalette.goldDeepText)
                .background(StrandPalette.accent, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!stops && Self.isBlank(draft.text) && pendingPhoto == nil)
        .opacity(!stops && Self.isBlank(draft.text) && pendingPhoto == nil ? 0.45 : 1)
        .accessibilityLabel(stops ? "Stop" : coach.sending ? "Send after this reply" : "Send")
    }

    /// Send ↔ Stop as a MORPH rather than a hard swap: the symbol-replace transition (iOS 17 / macOS 14)
    /// keeps the button feeling like one control that changed its mind, which is what it is.
    @ViewBuilder
    private func sendGlyph(stops: Bool) -> some View {
        let glyph = Image(systemName: stops ? "stop.fill" : "arrow.up")
        if #available(iOS 17.0, macOS 14.0, *), !reduceMotion {
            glyph.contentTransition(.symbolEffect(.replace))
        } else {
            glyph
        }
    }

    // MARK: - Search in the chat

    private var searchMatches: [UUID] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard searching, !needle.isEmpty else { return [] }
        return coach.messages.filter {
            $0.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }.map(\.id)
    }

    private func searchBar(_ proxy: ScrollViewProxy) -> some View {
        let matches = searchMatches
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHidden(true)
            TextField("Search in this chat", text: $searchText)
                .textFieldStyle(.plain)
                .font(StrandFont.subhead)
                .submitLabel(.search)
                .onSubmit { jumpToMatch(1, matches: matches, proxy: proxy) }
            if !searchText.isEmpty {
                Text(matches.isEmpty ? String(localized: "No match")
                     : String(localized: "\(min(searchIndex, matches.count - 1) + 1) of \(matches.count)"))
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .monospacedDigit()
                Button { jumpToMatch(-1, matches: matches, proxy: proxy) } label: { Image(systemName: "chevron.up") }
                    .disabled(matches.isEmpty)
                    .accessibilityLabel("Previous match")
                Button { jumpToMatch(1, matches: matches, proxy: proxy) } label: { Image(systemName: "chevron.down") }
                    .disabled(matches.isEmpty)
                    .accessibilityLabel("Next match")
            }
            Button("Done") {
                withAnimation(.easeOut(duration: 0.2)) { searching = false; searchText = "" }
            }
            .font(StrandFont.subhead.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(StrandPalette.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .onChangeCompat(of: searchText) { _ in
            searchIndex = 0
            if let first = searchMatches.first { withAnimation { proxy.scrollTo(first, anchor: .center) } }
        }
    }

    private func jumpToMatch(_ step: Int, matches: [UUID], proxy: ScrollViewProxy) {
        guard !matches.isEmpty else { return }
        searchIndex = (searchIndex + step + matches.count) % matches.count
        withAnimation { proxy.scrollTo(matches[searchIndex], anchor: .center) }
    }

    // MARK: - Helpers

    /// Show a time separator before the first message and whenever more than ~30 minutes passed since
    /// the previous turn, so long chats gain temporal structure without a stamp on every bubble.
    private func shouldShowTimestamp(at index: Int) -> Bool {
        guard index < coach.messages.count else { return false }
        guard index > 0 else { return true }
        let prev = coach.messages[index - 1].date
        let cur = coach.messages[index].date
        return cur.timeIntervalSince(prev) > 30 * 60
    }

    /// A quiet centred time, as modern messengers mark a break in the conversation.
    private func timeSeparator(_ date: Date) -> some View {
        Text(date.formatted(.relative(presentation: .named)))
            .font(StrandFont.caption.weight(.medium))
            .foregroundStyle(StrandPalette.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 8)
    }

    private func isLastAssistant(_ message: ChatMessage) -> Bool {
        coach.messages.last(where: { $0.role == .assistant })?.id == message.id
    }

    private func isLastUserTurn(_ message: ChatMessage) -> Bool {
        coach.messages.last(where: { $0.role == .user })?.id == message.id
    }

    private func send(_ text: String, fromComposer: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The engine refuses a send while the Coach is switched off; keep the draft rather than
        // clearing it for a question that will never be sent.
        guard CoachBriefScheduler.coachMasterEnabled, !trimmed.isEmpty || pendingPhoto != nil else { return }
        #if os(iOS)
        // A recording still running would keep writing into the field after it was cleared.
        if voiceInput.isRecording { voiceInput.stopTranscribing { _ in } }
        #endif
        let question = quotedPassage.map { CoachPassagePicker.quoted($0, question: trimmed) } ?? trimmed
        if let photo = pendingPhoto {
            pendingPhoto = nil
            if coach.sending {
                coach.enqueuePhoto(photo, question: question)
            } else {
                coach.startSendChatPhoto(photo, question: question)
            }
        } else if coach.sending {
            // Typed while the coach is still answering: it waits its turn instead of cutting the reply off.
            coach.enqueue(question)
        } else {
            coach.startSend(question, fromComposer: fromComposer)
        }
        draft.text = ""
        draft.save()
        quotedPassage = nil
        composerFocused = false
        scrollState.pendingForcedScroll = true
        scrollState.reachedTop = false
        scrollState.draggedAway = false
        jumpButtonState.setVisible(false)
        // The house haptic vocabulary, not SwiftUI's `.sensoryFeedback` — that one is macOS 14+ and this
        // screen ships to macOS 13, where `StrandHaptic` is simply a no-op.
        StrandHaptic.light.play()
    }

    nonisolated static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The coordinate space the transcript's scroll view names, for the portrait's visibility.
    static let scrollSpace = "coachScroll"

    /// A question as shown: a quoted passage in front of it (lines starting with "> ") is drawn as its
    /// own line under the bubble rather than as Markdown symbols in it.
    nonisolated static func shownQuestion(_ text: String) -> String {
        guard quotedPassage(in: text) != nil else { return text }
        return text.components(separatedBy: "\n")
            .drop { $0.hasPrefix("> ") || $0.isEmpty }
            .joined(separator: "\n")
    }

    /// The passage a question quotes, or nil.
    nonisolated static func quotedPassage(in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        let quoted = lines.prefix { $0.hasPrefix("> ") }.map { String($0.dropFirst(2)) }
        guard !quoted.isEmpty, lines.count > quoted.count else { return nil }
        return quoted.joined(separator: " ")
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, force: Bool = false) {
        if !force && !scrollState.shouldFollow { return }
        // Still scrolls with Reduce Motion on — it just jumps. Not scrolling at all would strand the
        // user above a reply that has already arrived.
        withAnimation(reduceMotion ? nil : StrandMotion.fade) {
            if coach.sending {
                // The status line is gone once the first words are there.
                proxy.scrollTo(hasStreamingText ? "bottom" : "typing", anchor: .bottom)
            } else if let error = coach.errorText, !error.isEmpty {
                proxy.scrollTo("error", anchor: .bottom)
            } else if !coach.messages.isEmpty {
                // The true end, below the follow-up chips, so nothing is left under the composer.
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    /// Follows a growing answer to its end while it fits the page. One that does not is shown from its first
    /// line, once, and then stays there.
    private func followReply(_ proxy: ScrollViewProxy) {
        guard scrollState.shouldFollow, let last = coach.messages.last, last.role == .assistant else { return }
        // Under a finished answer stand its buttons and the next questions.
        let below: CGFloat = coach.sending ? 40 : 170
        if scrollState.lastReplyHeight + below > scrollState.viewportHeight {
            scrollState.reachedTop = true
            withAnimation(reduceMotion ? nil : StrandMotion.fade) { proxy.scrollTo(last.id, anchor: .top) }
        } else {
            scrollToEnd(proxy)
        }
    }

    /// Post a VoiceOver announcement without narrating every streamed token — only the moment a reply
    /// finishes. Cross-platform: `UIAccessibility`/`NSAccessibility` are the only APIs for this, so there
    /// is no shared abstraction to reuse (unlike `onChangeCompat`, which papers over an API-shape
    /// difference rather than a platform-exclusive one).
    private func announceReplyComplete() {
        let message = String(localized: "Coach replied")
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: message)
        #elseif canImport(AppKit)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                            userInfo: [.announcement: message])
        #endif
    }
}

extension View {
    /// Present the Coach chat over a screen: fullScreenCover on iOS, a sheet on macOS (no
    /// fullScreenCover there). The engine is passed in (a `View` extension can't read the caller's
    /// @EnvironmentObject) and re-injected so the presented chat inherits it. Used by the Today entries.
    /// `halfSheet` (the redesign, owner 2026-11-21) opens it as a sheet that comes up halfway and pulls to full
    /// height, so the page the question is about stays in sight.
    @ViewBuilder func coachCover(isPresented: Binding<Bool>, coach: AICoachEngine, halfSheet: Bool = false) -> some View {
        let content = NavigationStack {
            CoachView(onClose: Self.coachCloseButtonInHeader ? { isPresented.wrappedValue = false } : nil)
                .environmentObject(coach)
                // Opening the chat IS having seen it — that's what clears the badge. Doing it here
                // rather than per-entry-point means every route (Today card, floating button, More tab,
                // notification deep link) clears it identically.
                .onAppear { coach.markCoachMessagesSeen() }
                #if os(iOS)
                // The chat's own header carries the close button; a bar above it stacked two rows.
                .toolbar(.hidden, for: .navigationBar)
                #else
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { isPresented.wrappedValue = false }
                    }
                }
                #endif
        }
        // A header's page frames only the questions asked while the chat it opened is up. What arrived while the
        // chat was open (a brief written as it opened) has been seen, so the unread dot does not outlive it.
        let closed = {
            coach.clearEntryPage()
            coach.markCoachMessagesSeen()
        }
        #if os(iOS)
        if halfSheet {
            self.sheet(isPresented: isPresented, onDismiss: closed) {
                CoachHalfSheet(coach: coach) { content }
            }
        } else {
            self.fullScreenCover(isPresented: isPresented, onDismiss: closed) { content }
        }
        #else
        self.sheet(isPresented: isPresented, onDismiss: closed) { content }
        #endif
    }
}

#if os(iOS)
/// The chat's half sheet. It opens at half height, except when a coach message opened it: then at full
/// height, since the message sits above the composer and half a sheet shows only the composer.
private struct CoachHalfSheet<Content: View>: View {
    @ObservedObject var coach: AICoachEngine
    @ViewBuilder var content: () -> Content
    @State private var detent: PresentationDetent

    init(coach: AICoachEngine, @ViewBuilder content: @escaping () -> Content) {
        self.coach = coach
        self.content = content
        _detent = State(initialValue: coach.openChatFullHeight ? .large : .medium)
    }

    var body: some View {
        content()
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
            .solidSheet()
            .onAppear {
                coach.openChatFullHeight = false
            }
    }
}
#endif

/// The question being typed. Each saved chat has its own draft. A private chat's draft stays in memory
/// and is thrown away when that chat ends. Writes wait until typing pauses, since every write to the
/// defaults wakes each listener of them.
@MainActor
final class CoachDraft: ObservableObject {
    /// The single draft from before each chat had its own. Moved onto the first saved chat, then removed.
    static let storageKey = "coach.chat.draft"

    @Published var text = "" {
        didSet {
            guard text != oldValue, !suppress else { return }
            pendingSave?.cancel()
            pendingSave = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
                self?.save()
            }
        }
    }
    private let defaults: UserDefaults
    private var pendingSave: Task<Void, Never>?
    private var conversationID: UUID?
    private var isPrivate = false
    /// Text of the private chat. Never written to the phone.
    private var privateText = ""
    private var suppress = false

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func storedKey(_ id: UUID) -> String { "coach.chat.draft.\(id.uuidString)" }

    /// Show this chat's draft. Opening a private chat does not carry the saved chat's text.
    func adopt(conversationID: UUID?, isPrivate: Bool) {
        if !isPrivate { migrateLegacy(into: conversationID) }
        guard conversationID != self.conversationID || isPrivate != self.isPrivate else { return }
        if self.isPrivate && conversationID != self.conversationID {
            pendingSave?.cancel()
            pendingSave = nil
            privateText = ""
        } else {
            stashCurrent()
        }
        self.conversationID = conversationID
        self.isPrivate = isPrivate
        let next: String
        if isPrivate {
            next = privateText
        } else if let conversationID {
            next = defaults.string(forKey: Self.storedKey(conversationID)) ?? ""
        } else {
            next = ""
        }
        setText(next)
    }

    /// Leaving a private chat throws its draft away. A saved chat keeps its own.
    func discardPrivate() {
        guard isPrivate else {
            save()
            return
        }
        pendingSave?.cancel()
        pendingSave = nil
        privateText = ""
        setText("")
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        if isPrivate {
            privateText = text
            return
        }
        writeStored()
    }

    private func stashCurrent() {
        pendingSave?.cancel()
        pendingSave = nil
        if isPrivate {
            privateText = text
            return
        }
        writeStored()
    }

    private func writeStored() {
        guard let conversationID, !isPrivate else { return }
        let key = Self.storedKey(conversationID)
        guard defaults.string(forKey: key) ?? "" != text else { return }
        if text.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(text, forKey: key)
        }
    }

    /// The old one-key draft belongs to whichever saved chat is open first.
    private func migrateLegacy(into id: UUID?) {
        guard let id, let legacy = defaults.string(forKey: Self.storageKey), !legacy.isEmpty else { return }
        let key = Self.storedKey(id)
        if (defaults.string(forKey: key) ?? "").isEmpty {
            defaults.set(legacy, forKey: key)
        }
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func setText(_ value: String) {
        suppress = true
        text = value
        suppress = false
    }
}

/// Plain scroll tracking state that no view observes, so scrolling never redraws the transcript.
private final class CoachScrollState {
    /// The person dragged the chat away from its end. Not read from the end marker: a new line pushes that out of
    /// view for a moment, which would stop the chat from following in the middle of an answer.
    var draggedAway = false
    /// The answer is taller than the page and stands at its first line.
    var reachedTop = false
    var lastReplyHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var pendingForcedScroll = false

    var shouldFollow: Bool { !draggedAway && !reachedTop }
}

/// Observed only by the jump-to-latest button so visibility flips do not redraw the transcript.
private final class CoachJumpButtonState: ObservableObject {
    @Published private(set) var showsButton = false

    func setVisible(_ visible: Bool) {
        guard showsButton != visible else { return }
        showsButton = visible
    }
}

private struct CoachJumpToLatestButton: View {
    @ObservedObject var state: CoachJumpButtonState
    let hasMessages: Bool
    let reduceMotion: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if state.showsButton && hasMessages {
                Button(action: action) {
                    Image(systemName: "arrow.down")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: 40, height: 40)
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 18)
                .padding(.bottom, 10)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Jump to the latest message")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.showsButton)
    }
}

/// Calls back when a finger moves the chat. Before iOS 18 there is no such signal and the chat simply follows.
private struct CoachDragWatch: ViewModifier {
    let onDrag: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting { onDrag() }
            }
        } else {
            content
        }
    }
}

private struct CoachInitialBottomAnchor: ViewModifier {
    let hasMessages: Bool
    let scrollOnAppear: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content.onAppear {
                if hasMessages { scrollOnAppear() }
            }
        }
    }
}

/// A finished reply's Markdown, compared by its text and scaled sizes: a streamed word or a keystroke does
/// not parse every finished reply on screen again. What else a row shows sits outside this view.
struct CoachSettledMarkdown: View, Equatable {
    let text: String
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var headingSize: CGFloat = 20

    static func == (lhs: Self, rhs: Self) -> Bool {
        // Only the text: SwiftUI redraws by itself when a scaled size changes. Reading one here, outside the body,
        // makes the system log a warning with every comparison, which kept the whole app busy while the coach worked.
        lhs.text == rhs.text
    }

    var body: some View {
        Markdown(CoachReplyText.finished(text))
            .markdownTheme(.strand(bodySize: bodySize, headingSize: headingSize))
            .markdownSoftBreakMode(.lineBreak)
            .textSelection(.enabled)
    }
}

/// Decodes a pending composer photo once per `Data` value instead of on every keystroke.
private struct CoachComposerPhotoThumb: View {
    let data: Data
    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                image.resizable().scaledToFill()
            } else {
                Color.clear
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: data) {
            let bytes = data
            image = await Task.detached(priority: .userInitiated) {
                #if canImport(UIKit)
                return UIImage(data: bytes).map { Image(uiImage: $0) }
                #elseif canImport(AppKit)
                return NSImage(data: bytes).map { Image(nsImage: $0) }
                #else
                return nil
                #endif
            }.value
        }
    }
}

extension View {
    /// On iOS the presented chat closes from a round button in its own header; macOS keeps its toolbar.
    static var coachCloseButtonInHeader: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
}

/// One source of truth for the Coach UI's corner radii, so the chat's bubbles / composer / cards don't
/// scatter magic numbers. Kept local to Coach rather than added to the shared design system.
enum CoachRadius {
    static let bubble: CGFloat = 18
    static let card: CGFloat = 18
    static let field: CGFloat = 20
    /// The ONE tight corner on the speaker's side. Small enough to read as a tail, large enough not to
    /// look like a clipping bug at the accessibility text sizes.
    static let tail: CGFloat = 5
}

/// A chat bubble with three round corners and one tight one on the speaker's side — the shape that makes a
/// rounded rectangle read as a spoken turn. `UnevenRoundedRectangle` is plain SwiftUI (iOS 16+), so this
/// needs no availability ladder and behaves identically on macOS.
struct CoachBubbleShape: Shape {
    enum Side { case user, coach }
    var side: Side

    func path(in rect: CGRect) -> Path {
        let r = CoachRadius.bubble
        let tail = CoachRadius.tail
        let radii = RectangleCornerRadii(
            topLeading: r,
            bottomLeading: side == .coach ? tail : r,
            bottomTrailing: side == .user ? tail : r,
            topTrailing: r
        )
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }
}

/// Cross-platform clipboard write for the Copy affordance (this screen compiles for iOS and macOS).
enum CoachClipboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
