import SwiftUI
import StrandCore
import StrandDesign
import StrandAnalytics
import StrandTraining
import WhoopStore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

enum ActiveWorkoutLayout: String, CaseIterable, Identifiable {
    case focus
    case list
    case compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focus: String(localized: "One exercise")
        case .list: String(localized: "All exercises")
        case .compact: String(localized: "Compact")
        }
    }

    var symbol: String {
        switch self {
        case .focus: "viewfinder"
        case .list: "list.bullet"
        case .compact: "rectangle.compress.vertical"
        }
    }
}

/// The strength logger. It edits the controller's session model and never owns the session: closing it
/// minimizes, and only Finish or Discard end the workout.
struct NativeWorkoutLoggerView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: ActiveSessionController
    @ObservedObject private var model: NativeWorkoutSessionModel
    @ObservedObject private var media = ExerciseMediaStore.shared
    let exercises: [TrainingExercise]
    let performance: TrainingPerformanceHistory
    private enum ExercisePickerSheet: Identifiable {
        case add
        case replace(entryId: UUID, hasFinishedSets: Bool)

        var id: String {
            switch self {
            case .add: return "add"
            case .replace(let entryId, _): return "replace:\(entryId.uuidString)"
            }
        }
    }
    @State private var exercisePickerSheet: ExercisePickerSheet?
    @State private var plateRequest: TrainingPlateRequest?
    /// "This joint hurts" (Q24): the entry it was said for and the swaps the core suggests for it.
    @State private var painSwap: PainSwap?
    /// "Machine is taken": what to do meanwhile for one entry.
    @State private var takenSwap: TakenSwap?
    @State private var confirmingPartialFinish = false
    /// Finishing with no completed set: asked before the rating sheet, which could only end in a refusal.
    @State private var confirmingEmptyFinish = false
    /// The finish sheet, where the session is rated before it is saved. Android has asked since its
    /// logger was written; this screen saved with no rating at all, and the only screen that did ask
    /// (the dormant Lift Log's session view) was not reachable from anywhere (2026-11-20) and is removed.
    @State private var finishing = false
    @State private var sessionRpe: Double?
    @State private var confirmingDiscard = false
    @FocusState private var focusedSetField: TrainingSetField?
    /// Buffers typed numbers per field so typing does not redraw the logger or spam the Live Activity.
    @State private var fieldCoordinator = TrainingSetFieldCoordinator()
    @State private var historyRequest: TrainingHistoryRequest?
    @State private var effortRequest: EffortPickerRequest?
    @State private var restRequest: TrainingRestRequest?
    @State private var noteRequest: TrainingNoteRequest?
    /// The circuit, superset or hold being set, opened from an exercise's menu.
    @State private var strengthSheet: LoggerStrengthSheet?
    @State private var detailExercise: TrainingExercise?
    @State private var scrolledExerciseId: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    /// Exercises whose demonstration is open. Closed by default so the sets stay in view.
    @State private var expandedMedia: Set<UUID> = []
    /// New design: pictures of the exercise being logged are open until tapped closed.
    @State private var closedMedia: Set<UUID> = []
    /// New design: exercises other than the current one, opened by hand from their row.
    @State private var openExercises: Set<UUID> = []
    @State private var showingRoutinePicker = false
    /// Held, not observed: only the views that draw these redraw with them.
    @State private var liveEffort = StrengthLiveEffort()
    /// The gym coach's ready cue between sets (W2-1).
    @State private var restReadiness = GymRestReadiness()
    @EnvironmentObject private var app: AppModel
    @AppStorage("training.activeWorkout.layout") private var layoutRaw = ActiveWorkoutLayout.list.rawValue
    /// How much this page shows (`WorkoutDetail`); empty until the wearer chose, which shows everything.
    @AppStorage(WorkoutDetail.key) private var detailRaw = ""
    @AppStorage(WorkoutDetail.offeredKey) private var detailOffered = ""
    @AppStorage(WorkoutDetail.guidedSinceKey) private var guidedSince = 0
    /// The level offered at the start of this workout, until it is answered.
    @State private var detailOffer: WorkoutDetail?
    /// The set the guided page just completed, for taking a mistaken tap back.
    @State private var guidedUndo: UUID?
    @AppStorage("workoutKeepScreenOn") private var keepScreenOn = false
    @AppStorage(TrainingPreferences.effortKey) private var effortRaw = TrainingEffortPreference.rpe.rawValue
    @AppStorage(TrainingPreferences.mediaPresentationKey) private var mediaPresentationRaw = TrainingMediaPresentation.large.rawValue
    @AppStorage(TrainingPreferences.hapticsKey) private var hapticsEnabled = true
    @AppStorage(TrainingPreferences.strapDoubleTapKey) private var strapDoubleTapLogsSet = true
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }
    #if os(macOS)
    @State private var macActivity: NSObjectProtocol?
    #endif

    init(model: NativeWorkoutSessionModel, exercises: [TrainingExercise],
         performance: TrainingPerformanceHistory) {
        self.model = model
        self.exercises = exercises
        self.performance = performance
    }

    var body: some View {
        NavigationStack {
            Group {
                #if os(iOS)
                if forgeSkin {
                    oneExerciseContent
                } else {
                    classicLoggerContent
                }
                #else
                classicLoggerContent
                #endif
            }
            .sheet(item: $exercisePickerSheet) { sheet in exercisePicker(for: sheet) }
            .confirmationDialog(painSwap?.recurring == true
                                ? JointPainText.recurring
                                : JointPainText.offer,
                                isPresented: Binding(get: { painSwap != nil }, set: { if !$0 { painSwap = nil } }),
                                titleVisibility: .visible) {
                if let swap = painSwap {
                    ForEach(swap.suggestions, id: \.id) { other in
                        Button(ExerciseNameText.title(other)) { model.replaceExercise(swap.entryId, with: other, movesOn: guides); painSwap = nil }
                    }
                    Button(JointPainText.library) {
                        let finished = model.draft.exercises.first { $0.id == swap.entryId }?.sets.contains(where: \.isCompleted) ?? false
                        painSwap = nil
                        exercisePickerSheet = .replace(entryId: swap.entryId, hasFinishedSets: finished)
                    }
                    Button(JointPainText.keep, role: .cancel) { painSwap = nil }
                }
            }
            .confirmationDialog(LoggerHelpText.takenTitle,
                                isPresented: Binding(get: { takenSwap != nil }, set: { if !$0 { takenSwap = nil } }),
                                titleVisibility: .visible) {
                if let swap = takenSwap {
                    if swap.canPostpone {
                        Button(LoggerHelpText.doLater) { model.postponeExercise(swap.entryId); takenSwap = nil }
                    }
                    ForEach(swap.suggestions, id: \.id) { other in
                        Button(ExerciseNameText.title(other)) {
                            model.replaceExercise(swap.entryId, with: other, standIn: true, movesOn: guides); takenSwap = nil
                        }
                    }
                    Button(JointPainText.library) {
                        let finished = model.draft.exercises.first { $0.id == swap.entryId }?.sets.contains(where: \.isCompleted) ?? false
                        takenSwap = nil
                        exercisePickerSheet = .replace(entryId: swap.entryId, hasFinishedSets: finished)
                    }
                    Button(LoggerHelpText.wait, role: .cancel) { takenSwap = nil }
                }
            }
            .sheet(item: $plateRequest) { request in
                NavigationStack { TrainingPlateCalculatorView(targetKg: request.targetKg) }
            }
            .sheet(item: $noteRequest) { request in
                TrainingExerciseNoteSheet(request: request) { model.setExerciseNote(request.exerciseId, $0) }
                    .presentationDetents([.medium])
                    .solidSheet()
            }
            .sheet(item: $detailExercise) { exercise in
                TrainingExerciseDetailSheet(exercise: exercise, performance: performance, instructionsFirst: guides)
            }
            .sheet(item: $restRequest) { request in
                TrainingRestPickerSheet(request: request) { seconds in
                    if request.isWarmup {
                        model.setWarmupRestSeconds(request.exerciseId, seconds)
                    } else {
                        model.setRestSeconds(request.exerciseId, seconds)
                    }
                }
                .presentationDetents([.height(340)])
                .solidSheet()
            }
            .sheet(item: $strengthSheet) { strengthSheetContent($0) }
            .sheet(item: $effortRequest) { request in
                EffortPickerSheet(request: request) { value in
                    if let value {
                        model.setEffort(exerciseIndex: request.exerciseIndex, setIndex: request.setIndex,
                                        scale: request.scale, value: value)
                    } else {
                        model.clearEffort(exerciseIndex: request.exerciseIndex, setIndex: request.setIndex)
                    }
                }
                .presentationDetents([.medium, .large])
                .solidSheet()
            }
            .sheet(isPresented: $showingRoutinePicker) { routinePicker }
            .sheet(item: $historyRequest) { request in
                NavigationStack {
                    TrainingExerciseHistorySheet(
                        title: request.title, mode: request.mode, unilateral: request.unilateral,
                        entries: Array(performance.entries(for: request.id).reversed()))
                }
            }
            .alert("Workout", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
            .sheet(isPresented: $finishing) { finishSheet }
            // Alerts, not confirmation dialogs: on a phone with iOS 26 a dialog on this long view became a
            // popover pointing at whatever row sat near the top, nowhere near the button that asked.
            .alert("Incomplete sets", isPresented: $confirmingPartialFinish) {
                Button("Save completed sets") { finishing = true }
                Button("Keep logging", role: .cancel) {}
            } message: {
                Text("Some sets are incomplete. Only completed sets will be saved.")
            }
            .alert("No completed sets", isPresented: $confirmingEmptyFinish) {
                Button("Discard workout", role: .destructive) { discardNow() }
                Button("Keep logging", role: .cancel) {}
            } message: {
                Text("Complete at least one set before finishing.")
            }
            .alert("Discard this workout?", isPresented: $confirmingDiscard) {
                Button("Discard workout", role: .destructive) { discardNow() }
                Button("Keep logging", role: .cancel) {}
            } message: {
                Text("Every set logged in this session is deleted and nothing is added to your history. This cannot be undone.")
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active { fieldCoordinator.commitAll() }
                if phase == .active { model.appReturnedToForeground() }
                else if phase == .background { model.appMovedToBackground() }
            }
            // Live heart rate is only worth streaming while someone is looking at it; the session's
            // stored heart rate does not depend on it.
            // While the logger is visible, a rest-end notification shows no banner over it.
            .task {
                guard model.completedSetCount == 0, !model.isRetrospective else { return }
                let since = WorkoutDetail.guidedSince(stored: detailRaw, kept: guidedSince, start: model.draft.startedAt)
                if (since ?? 0) != guidedSince { guidedSince = since ?? 0 }
                let starts = await session.repository.nativeWorkouts().map(\.startedAt)
                detailOffer = WorkoutDetail.offer(stored: detailRaw, offered: detailOffered, starts: starts, guidedSince: since)
            }
            #if DEBUG
            .task {
                guard WorkoutLoggerDemo.isOn, model.completedSetCount == 0, model.draft.exercises.count > 1 else { return }
                for index in model.draft.exercises[0].sets.indices { model.toggleSet(exerciseIndex: 0, setIndex: index) }
                for index in 0..<min(3, model.draft.exercises[1].sets.count) { model.toggleSet(exerciseIndex: 1, setIndex: index) }
            }
            #endif
            .onAppear {
                TrainingRestNotification.loggerOnScreen = true
                TrainingRestNotification.requestPermissionIfUndetermined()
            }
            .onDisappear { TrainingRestNotification.loggerOnScreen = false }
            .onAppear {
                guard !model.isRetrospective else { return }
                session.startLiveHeartRate()
                liveEffort.start(repo: session.repository, draft: { [model] in model.draft },
                                 profile: session.profile)
                startGymCoach()
            }
            .onDisappear {
                guard !model.isRetrospective else { return }
                session.stopLiveHeartRate()
                liveEffort.stop()
                restReadiness.stop()
            }
            #if os(iOS)
            .onAppear { UIApplication.shared.isIdleTimerDisabled = keepScreenOn }
            .onChange(of: keepScreenOn) { UIApplication.shared.isIdleTimerDisabled = $0 }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            #elseif os(macOS)
            .onAppear {
                if keepScreenOn {
                    macActivity = ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiated, .idleSystemSleepDisabled],
                        reason: "Workout logging")
                }
            }
            .onDisappear {
                if let macActivity { ProcessInfo.processInfo.endActivity(macActivity) }
                macActivity = nil
            }
            #endif
        }
    }

    #if os(iOS)
    private var oneExerciseContent: some View {
        OneExerciseWorkoutView(
            model: model,
            exercises: exercises,
            performance: performance,
            provider: model.isRetrospective ? .none : loggerProvider,
            sourceText: physiologySource,
            watchFeed: session.watchHeartRate,
            effort: liveEffort,
            readiness: restReadiness,
            weightUnit: weightUnit,
            effortPreference: effortPreference,
            strapDoubleTapEnabled: strapDoubleTapLogsSet,
            fieldCoordinator: fieldCoordinator,
            hasRoutines: !session.context.plan.routines.isEmpty,
            onOpenEffort: { eIndex, sIndex, set in
                effortRequest = EffortPickerRequest(exerciseIndex: eIndex, setIndex: sIndex,
                                                    scale: effortPreference == .rir ? .rir : .rpe, current: set.effort)
            },
            onMinimize: {
                fieldCoordinator.commitAll()
                session.minimize()
            },
            onRequestFinish: { requestFinish() },
            onDiscard: { confirmingDiscard = true },
            onAddExercise: { exercisePickerSheet = .add },
            onAddRoutine: { showingRoutinePicker = true },
            onOpenDetail: { detailExercise = $0 },
            onOpenPlateCalculator: { plateRequest = TrainingPlateRequest(targetKg: $0) },
            onOpenRest: { def, exercise, isWarmup in
                let shownRest = isWarmup ? (exercise.warmupRestSeconds ?? exercise.restSeconds) : exercise.restSeconds
                restRequest = TrainingRestRequest(exerciseId: exercise.id,
                                                  title: ExerciseNameText.title(def),
                                                  seconds: shownRest,
                                                  isWarmup: isWarmup)
            },
            onOpenNote: { exercise, title in
                noteRequest = TrainingNoteRequest(exerciseId: exercise.id, title: title, note: exercise.note ?? "")
            },
            onOpenHistory: { exercise, def in
                historyRequest = TrainingHistoryRequest(
                    id: exercise.exerciseId,
                    title: def.map { ExerciseNameText.title($0) } ?? exercise.exerciseId,
                    mode: def?.mode ?? .weightReps,
                    unilateral: def?.isUnilateral == true)
            },
            onOpenSuperset: { strengthSheet = .superset($0) },
            onOpenCircuit: { strengthSheet = .circuit($0) },
            onOpenHold: { strengthSheet = .hold($0) },
            onChangeExercise: { exercise in
                let finished = exercise.sets.contains(where: \.isCompleted)
                exercisePickerSheet = .replace(entryId: exercise.id, hasFinishedSets: finished)
            },
            onMachineTaken: { id, def in machineTaken(entryId: id, definition: def) },
            onReportPain: { id, def in reportJointPain(entryId: id, definition: def) },
            onSetCompletedHaptic: { setCompletionHaptic() })
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.forgeTab, .training)
        .task(id: runningTimerEnd) {
            guard let end = runningTimerEnd else { return }
            let wait = Date(timeIntervalSince1970: TimeInterval(end)).timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            timerFinishedFeedback()
        }
    }
    #endif

    private var classicLoggerContent: some View {
        ScrollView {
            ScrollViewReader { proxy in
            // Not lazy: with finished sets, scrolling to the cards below sent the lazy stack into an endless layout
            // pass, which froze a running workout at full CPU.
            VStack(spacing: 14) {
                if let detailOffer { detailOfferCard(detailOffer) }
                if guides { guidedContent }
                if forgeSkin {
                    ForgeLoggerHeartCard(provider: model.isRetrospective ? .none : loggerProvider,
                                         sourceText: physiologySource, model: model,
                                         watchFeed: session.watchHeartRate, effort: liveEffort)
                } else {
                    WorkoutLoggerHeader(model: model) {
                        if !model.isRetrospective { physiologyCard }
                    }
                }
                if showsStrapTapHint, !guides { StrapTapHint() }
                if let notice = model.strapNotice {
                    StrapTapNotice(text: notice) { model.dismissStrapNotice() }
                }
                if let day = model.lighterDay {
                    GymLighterDayCard(day: day, onTake: { model.answerLighterDay(took: true, choice: $0) },
                                      onDismiss: { model.answerLighterDay(took: false) })
                }
                if let offer = model.loadOffer { loadOfferCard(offer) }
                // A running circuit stays on top: its rounds go on after the planned sets are used up.
                ForEach((model.draft.circuits ?? []).filter(\.isRunning), id: \.plan.groupId) { circuitCard($0) }
                if !guides {
                workoutContent
                Button { exercisePickerSheet = .add } label: {
                    Label("Add exercise", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                    }.buttonStyle(.bordered).tint(StrandPalette.accent)
                    noteCard
                }
                if forgeSkin, !guides {
                    if detail == .full { loggerOptionsCard }
                    NoopButton("Finish workout", systemImage: "checkmark", kind: .primary, fullWidth: true) {
                        requestFinish()
                    }
                }
            }.padding(NoopMetrics.screenPadding)
            // In the list, finishing an exercise brings the next one up. Supersets alternate between
            // their exercises every set and stay put, which would otherwise jump on every check.
            // The pad covers the lower half; the row being typed moves to the middle.
            .onChangeCompat(of: focusedSetField) { field in
                fieldCoordinator.commitAll()
                guard let field else { return }
                withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(field.setId, anchor: .center) }
            }
            .onAppear { scrolledExerciseId = nextExerciseId }
            .onChangeCompat(of: nextExerciseId) { id in
                guard layout == .list, let id, let previous = scrolledExerciseId else {
                    scrolledExerciseId = id
                    return
                }
                scrolledExerciseId = id
                let group = { (exerciseId: UUID) -> UUID? in
                    model.draft.exercises.first { $0.id == exerciseId }?.supersetId
                }
                if let shared = group(id), shared == group(previous) { return }
                withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: .top) }
            }
            }
        }
        #if os(iOS)
        // One selectAll owner for all number inputs in the classic logger (1.11).
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField,
                  field.keyboardType == .decimalPad || field.keyboardType == .numberPad else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        #endif
        .background { if !forgeSkin { StrandPalette.surfaceBase.ignoresSafeArea() } }
        // The rest countdown stays in view while scrolling through sets.
        .safeAreaInset(edge: .bottom) {
            // While a number is typed, the bar over the pad replaces the rest dock. A bottom inset rises
            // with the keyboard; SwiftUI's keyboard toolbar never appeared over this pad.
            if showsNumberPadBar {
                numberPadBar
            } else if let timer = model.activeTimer {
                WorkoutRestDock(timer: timer, model: model, effort: liveEffort,
                                provider: loggerProvider, watchFeed: session.watchHeartRate,
                                readiness: restReadiness)
            }
        }
        // Outside the dock's inset, so the backdrop also runs behind the dock.
        .forgeScreenBackground()
        #if os(iOS)
        .environment(\.forgeTab, .training)
        #endif
        // The end-of-rest haptic waits here, not in the dock: the pad's bar replaces the dock while a value
        // is typed, which is just when a rest tends to run out.
        .task(id: runningTimerEnd) {
            guard let end = runningTimerEnd else { return }
            let wait = Date(timeIntervalSince1970: TimeInterval(end)).timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            timerFinishedFeedback()
        }
        .navigationTitle(model.draft.title)
        .trainingInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                // Minimizes. The session keeps running and stays one tap away.
                Button { session.minimize() } label: { Label("Back", systemImage: "chevron.down") }
            }
            ToolbarItem(placement: .primaryAction) { sessionMenu }
            if forgeSkin {
                ToolbarItem(placement: .principal) { forgeNavigationTitle }
            } else {
                ToolbarItem(placement: .confirmationAction) {
                    // The one, clearly primary way to end the workout — colored so it doesn't read
                    // as an ordinary nav-bar action next to "Back" and the "..." menu.
                    Button("Finish") { requestFinish() }
                        .fontWeight(.semibold)
                        .tint(doneTint)
                }
            }
        }
    }

    /// The gym coach (W2-1): hands the model this session's history, asks the dial once, offers the lighter day at
    /// the start and runs the ready cue from the live heart rate the header shows.
    private func startGymCoach() {
        model.coachPerformance = performance
        let today = session.repository.days.first { $0.day == Repository.localDayKey(Date()) }
        Task { @MainActor in
            let allowed = await VoiceGate.book()?.gymCoachMayCoach() ?? false
            model.coachAllowed = allowed
            if allowed { await model.offerLighterDay(today: today) }
        }
        let watch = session.watchHeartRate
        restReadiness.start(
            bpm: { [model, app] in
                switch model.draft.physiologyProvider ?? .none {
                case .none: return nil
                case .appleWatch: return watch.bpm
                default: return app.bpm
                }
            },
            timer: { [model] in model.activeTimer },
            stored: { [liveEffort] in liveEffort.trace },
            allowed: { [model] in model.coachAllowed })
    }

    private var layout: ActiveWorkoutLayout {
        ActiveWorkoutLayout(rawValue: layoutRaw) ?? .list
    }

    private var forgeSkin: Bool { NoopVisualStyle.skin == .forge }

    private var detail: WorkoutDetail {
        #if os(iOS)
        // The iPhone has one page and no level picker, so a stored level must not hide anything.
        if forgeSkin { return .full }
        #endif
        return WorkoutDetail.resolve(detailRaw)
    }

    /// One set at a time. A circuit runs on its own card, and a workout entered afterwards is a table to fill in.
    private var guides: Bool {
        detail == .guided && !model.isRetrospective && GuidedLogStep.leads(model.draft)
    }

    private var loggerProvider: WorkoutPhysiologyProvider {
        #if DEBUG
        if WorkoutLoggerDemo.isOn { return .noopBand }
        #endif
        return model.draft.physiologyProvider ?? .none
    }

    /// The session's name with its clock: time without pauses, and when it started.
    private var forgeNavigationTitle: some View {
        VStack(spacing: 0) {
            Text(model.draft.title)
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let clock = ActiveSessionMiniBar.clock(model.activeSeconds(now: Int(context.date.timeIntervalSince1970)))
                let started = Date(timeIntervalSince1970: TimeInterval(model.draft.startedAt))
                    .formatted(date: .omitted, time: .shortened)
                Text(model.draft.state == .active ? "\(clock) · started \(started)" : "\(clock) · paused")
                    .font(StrandFont.caption.monospacedDigit())
                    .foregroundStyle(model.draft.state == .active ? StrandPalette.textSecondary : StrandPalette.statusWarningForeground)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// How the session is laid out and how large its pictures are, within reach while logging.
    private var loggerOptionsCard: some View {
        NoopCard {
            VStack(spacing: NoopMetrics.space2) {
                HStack {
                    Text("Layout").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Picker("Layout", selection: $layoutRaw) {
                        ForEach(ActiveWorkoutLayout.allCases) { layout in
                            Text(layout.title).tag(layout.rawValue)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(StrandPalette.accent)
                }
                if media.isAvailable {
                    Divider().overlay(StrandPalette.hairline)
                    HStack {
                        Text("Exercise media").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Spacer()
                        Picker("Exercise media", selection: $mediaPresentationRaw) {
                            Text("Large").tag(TrainingMediaPresentation.large.rawValue)
                            Text("Small").tag(TrainingMediaPresentation.small.rawValue)
                            Text("Hidden").tag(TrainingMediaPresentation.hidden.rawValue)
                        }
                        .labelsHidden().pickerStyle(.menu).tint(StrandPalette.accent)
                    }
                }
            }
        }
    }

    // MARK: New design: the list of exercises

    /// The exercise being logged stays open, with a superset partner beside it.
    /// Why today's target is what it is, and the plates for the next set, as plain lines under the title.
    @ViewBuilder private func forgeGuidance(_ exercise: NativeWorkoutExercise, definition: TrainingExercise?) -> some View {
        let reason = exercise.progressionReason.flatMap { reason in
            ProgressionReasonText.text(reason).map { (text: $0, symbol: ProgressionReasonText.symbol(reason)) }
        }
        let plates = plateLine(exercise, definition: definition)
        let firstTime = definition.flatMap { definition in
            FirstTimeGuide.hint(sets: exercise.sets, mode: definition.mode,
                                equipmentIds: exercise.equipmentSnapshot?.equipmentIds ?? definition.equipmentIds,
                                doneBefore: performance.wasDone(exercise.exerciseId))
        }
        if reason != nil || plates != nil || firstTime != nil {
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                if let firstTime {
                    Label {
                        Text(LoggerHelpText.firstTime(firstTime)).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "lightbulb").foregroundStyle(StrandPalette.forgeTrainingAccent)
                    }
                }
                if let reason {
                    Label {
                        Text(reason.text).foregroundStyle(StrandPalette.textPrimary)
                    } icon: {
                        Image(systemName: reason.symbol).foregroundStyle(StrandPalette.forgeTrainingAccent)
                    }
                }
                if let plates {
                    Label {
                        Text(plates).foregroundStyle(StrandPalette.textSecondary)
                    } icon: {
                        Image(systemName: "circle.circle").foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .font(StrandFont.caption.weight(.medium).monospacedDigit())
        }
    }

    /// "Per side: 20 + 20 + 2.5 kg" for the next open set of a barbell exercise; nil for any other.
    private func plateLine(_ exercise: NativeWorkoutExercise, definition: TrainingExercise?) -> String? {
        let equipment = (exercise.equipmentSnapshot?.equipmentIds ?? definition?.equipmentIds ?? [])
            .map(TrainingDisplayNames.canonicalEquipment)
        guard equipment.contains("barbell") || exercise.equipmentSnapshot?.barWeightKg != nil,
              let kg = exercise.sets.first(where: { !$0.isCompleted })?.weightKg,
              let plates = TrainingPreferences.platesPerSide(totalKg: kg, barKg: exercise.equipmentSnapshot?.barWeightKg)
        else { return nil }
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
        let list = plates.map { TrainingPreferences.displayWeight($0, unit: weightUnit).formatted(style) }
            .joined(separator: " + ")
        return String(localized: "Per side: \(list) \(weightUnit.symbol)")
    }

    /// A finished working set that beats every earlier set of the exercise on estimated 1RM, this
    /// session's earlier sets included, so only the set that raised the bar says so.
    private func isRecordSet(_ exerciseIndex: Int, _ setIndex: Int) -> Bool {
        guard model.draft.exercises.indices.contains(exerciseIndex) else { return false }
        let exercise = model.draft.exercises[exerciseIndex]
        guard exercise.sets.indices.contains(setIndex) else { return false }
        let set = exercise.sets[setIndex]
        guard set.isCompleted, set.phase == .work else { return false }
        func reps(_ s: NativeWorkoutSet) -> Int? {
            s.reps ?? s.leftReps.flatMap { left in s.rightReps.map { min(left, $0) } }
        }
        var earlier: [(weightKg: Double?, reps: Int?)] = performance.entries(for: exercise.exerciseId)
            .flatMap(\.workingSets).map { ($0.weightKg, $0.completedReps) }
        earlier += exercise.sets.prefix(setIndex).filter { $0.isCompleted && $0.phase == .work }
            .map { ($0.weightKg, reps($0)) }
        return LiftMetrics.isEstimatedRecord(weightKg: set.weightKg, reps: reps(set), earlier: earlier)
    }

    /// A finished set, a finished exercise and the progression hint: Training's orange in the new design,
    /// where green belongs to Charge; the shipped design keeps its green.
    private var doneTint: Color { forgeSkin ? StrandPalette.forgeTrainingAccent : StrandPalette.chargeColor }

    private func isCurrentExercise(_ exercise: NativeWorkoutExercise) -> Bool {
        guard let id = nextExerciseId else { return false }
        if exercise.id == id { return true }
        guard let group = exercise.supersetId else { return false }
        return model.draft.exercises.first { $0.id == id }?.supersetId == group
    }

    /// Runs of collapsed exercises between the open ones, each run sharing one card.
    private var forgeSegments: [ForgeExerciseSegment] {
        var segments: [ForgeExerciseSegment] = []
        var run: [Int] = []
        func flush() {
            if let first = run.first {
                segments.append(ForgeExerciseSegment(id: model.draft.exercises[first].id, open: false, indices: run))
            }
            run = []
        }
        for (index, exercise) in model.draft.exercises.enumerated() {
            if isCurrentExercise(exercise) || openExercises.contains(exercise.id) {
                flush()
                segments.append(ForgeExerciseSegment(id: exercise.id, open: true, indices: [index]))
            } else {
                run.append(index)
            }
        }
        flush()
        return segments
    }

    @ViewBuilder private var forgeListContent: some View {
        ForEach(forgeSegments) { segment in
            if segment.open, let index = segment.indices.first {
                exerciseCard(index, model.draft.exercises[index])
            } else {
                NoopCard {
                    VStack(spacing: NoopMetrics.space2) {
                        ForEach(Array(segment.indices.enumerated()), id: \.element) { position, index in
                            if position > 0 { Divider().overlay(StrandPalette.hairline) }
                            forgeExerciseRow(index) {
                                withAnimation(reduceMotion ? nil : .snappy) { _ = openExercises.insert(model.draft.exercises[index].id) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// One exercise as a line: its picture, name and sets, and whether it is done. A tap opens it.
    private func forgeExerciseRow(_ index: Int, prefix: LocalizedStringKey? = nil, action: @escaping () -> Void) -> some View {
        let exercise = model.draft.exercises[index]
        let definition = exercises.first { $0.id == exercise.exerciseId }
        let title = definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId
        let done = !exercise.sets.isEmpty && exercise.sets.allSatisfy(\.isCompleted)
        let started = exercise.sets.contains(where: \.isCompleted)
        return Button(action: action) {
            HStack(spacing: NoopMetrics.space3) {
                if let definition, media.isAvailable,
                   TrainingMediaPresentation(rawValue: mediaPresentationRaw) != .hidden,
                   let item = ExerciseMediaRegistry.shared.media(for: definition, variant: .still) {
                    ExerciseMediaView(media: item, minHeight: 44, maxHeight: 44)
                        .frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if let prefix { Text(prefix) + Text(verbatim: " ") + Text(title) } else { Text(title) }
                    }
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                    Text(forgeSetSummary(exercise))
                        .font(StrandFont.caption.monospacedDigit())
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: NoopMetrics.space2)
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3).foregroundStyle(doneTint)
                } else if started {
                    Text("\(exercise.sets.filter(\.isCompleted).count)/\(exercise.sets.count)")
                        .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Image(systemName: "circle")
                        .font(.title3).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(exercise.id)
        .accessibilityHint(Text("Opens the sets of this exercise"))
    }

    /// "3 × 6 · 127,5 kg": the working sets, their repetitions and the load they share. The done sets of a
    /// finished exercise, the planned ones otherwise. Without repetitions, how many of them are done.
    private func forgeSetSummary(_ exercise: NativeWorkoutExercise) -> String {
        let working = exercise.sets.filter { $0.phase != .warmup }
        let finished = !working.isEmpty && working.allSatisfy(\.isCompleted)
        let sets = finished || !working.contains(where: \.isCompleted) ? working : working.filter { !$0.isCompleted }
        let reps = sets.compactMap(\.reps)
        var parts: [String] = []
        if reps.count == sets.count, let first = reps.first {
            parts.append(reps.allSatisfy { $0 == first } ? "\(reps.count) × \(first)" : reps.map(String.init).joined(separator: ", "))
        } else {
            parts.append("\(working.filter(\.isCompleted).count)/\(working.count)")
        }
        let weights = sets.compactMap(\.weightKg)
        if weights.count == sets.count, let first = weights.first, weights.allSatisfy({ $0 == first }) {
            parts.append(TrainingPreferences.formattedWeight(first, unit: weightUnit))
        }
        return parts.joined(separator: " · ")
    }

    private var forgeExerciseDots: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.draft.exercises.enumerated()), id: \.element.id) { index, _ in
                Capsule()
                    .fill(index == model.activeExerciseIndex ? StrandPalette.accent : StrandPalette.hairlineStrong)
                    .frame(width: index == model.activeExerciseIndex ? 22 : 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    /// The strap double-tap is explained only where it works: a live session recording from the strap,
    /// with the Training setting on.
    private var showsStrapTapHint: Bool {
        !model.isRetrospective && strapDoubleTapLogsSet && model.draft.physiologyProvider == .noopBand
    }

    private var effortPreference: TrainingEffortPreference {
        guard detail == .full else { return .off }
        return TrainingEffortPreference(rawValue: effortRaw) ?? .rpe
    }

    @ViewBuilder private var workoutContent: some View {
        switch layout {
        case .focus:
            if model.draft.exercises.indices.contains(model.activeExerciseIndex) {
                // One child of the outer LazyVStack, named by the exercise it shows. As three loose children the
                // lazy stack kept their old places when the exercise changed: "Next" opened nothing, and each tap
                // left another stale "Next" card where the exercise should be (tester report, 2026-11-30).
                VStack(spacing: 14) {
                    exerciseNavigator
                    exerciseCard(model.activeExerciseIndex, model.draft.exercises[model.activeExerciseIndex])
                    if forgeSkin, model.draft.exercises.indices.contains(model.activeExerciseIndex + 1) {
                        NoopCard {
                            forgeExerciseRow(model.activeExerciseIndex + 1, prefix: "Next:") {
                                model.selectExercise(at: model.activeExerciseIndex + 1)
                            }
                        }
                    }
                }
                .id(model.draft.exercises[model.activeExerciseIndex].id)
            }
        case .list:
            if forgeSkin {
                forgeListContent
            } else {
                ForEach(Array(model.draft.exercises.enumerated()), id: \.element.id) { index, exercise in
                    exerciseCard(index, exercise)
                }
            }
        case .compact:
            ForEach(Array(model.draft.exercises.enumerated()), id: \.element.id) { index, exercise in
                compactExerciseCard(index, exercise)
            }
        }
    }

    private var exerciseNavigator: some View {
        HStack(spacing: NoopMetrics.space2) {
            Button {
                model.selectExercise(at: model.activeExerciseIndex - 1)
            } label: { Label("Back", systemImage: "chevron.left") }
            .disabled(model.activeExerciseIndex == 0)
            Spacer()
            if forgeSkin {
                forgeExerciseDots
            } else {
                Text("\(model.activeExerciseIndex + 1) / \(model.draft.exercises.count)")
                    .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer()
            Button {
                model.selectExercise(at: model.activeExerciseIndex + 1)
            } label: { Label("Next", systemImage: "chevron.right") }
            .disabled(model.activeExerciseIndex + 1 >= model.draft.exercises.count)
        }
        .font(StrandFont.caption.weight(.semibold))
    }

    private var physiologyCard: some View {
        StrengthLiveHeartRatePanel(provider: model.draft.physiologyProvider ?? .none,
                                   sourceText: physiologySource,
                                   watchFeed: session.watchHeartRate, effort: liveEffort)
    }

    /// Session-wide actions, kept out of the logging surface.
    private var sessionMenu: some View {
        Menu {
            if forgeSkin {
                Button { requestFinish() } label: { Label("Finish workout", systemImage: "checkmark") }
                Divider()
            }
            Button { exercisePickerSheet = .add } label: { Label("Add exercise", systemImage: "plus") }
            if !session.context.plan.routines.isEmpty {
                Button { showingRoutinePicker = true } label: {
                    Label("Add routine", systemImage: "list.bullet.rectangle")
                }
            }
            Picker(selection: Binding(get: { detail.rawValue }, set: { detailRaw = $0; detailOffer = nil })) {
                ForEach(WorkoutDetail.allCases, id: \.self) { level in
                    Text(WorkoutDetailText.title(level)).tag(level.rawValue)
                }
            } label: {
                Label(WorkoutDetailText.menu, systemImage: "slider.horizontal.3")
            }
            .pickerStyle(.menu)
            if !guides {
                Picker(selection: $layoutRaw) {
                    ForEach(ActiveWorkoutLayout.allCases) { layout in
                        Label(layout.title, systemImage: layout.symbol).tag(layout.rawValue)
                    }
                } label: {
                    Label("Layout", systemImage: ActiveWorkoutLayout(rawValue: layoutRaw)?.symbol ?? "viewfinder")
                }
                .pickerStyle(.menu)
            }
            Divider()
            Button(role: .destructive) { confirmingDiscard = true } label: {
                Label("Discard workout", systemImage: "trash")
            }
        } label: {
            Image(systemName: forgeSkin ? "ellipsis" : "ellipsis.circle").accessibilityLabel(Text("Workout options"))
        }
    }

    private var routinePicker: some View {
        NavigationStack {
            List(session.context.plan.routines, id: \.id) { routine in
                Button {
                    model.addRoutine(routine, context: session.context)
                    showingRoutinePicker = false
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routine.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text("\(routine.exercises.count) exercises")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .navigationTitle(Text("Add routine"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingRoutinePicker = false } }
            }
        }
    }

    private var physiologySource: String {
        switch loggerProvider {
        case .noopBand: String(localized: "NOOP band")
        case .appleWatch: String(localized: "Apple Watch")
        case .externalTracker: model.draft.tracker?.model ?? String(localized: "Tracker")
        case .none: String(localized: "Workout continues without heart rate")
        }
    }

    /// The exercise, with the circuit it opens above it until that runs.
    @ViewBuilder private func exerciseCard(_ exerciseIndex: Int, _ exercise: NativeWorkoutExercise) -> some View {
        if let run = model.circuit(of: exercise.supersetId), !run.isRunning,
           layout == .focus || model.draft.exercises.first(where: { $0.supersetId == exercise.supersetId })?.id == exercise.id {
            VStack(spacing: 14) {
                circuitCard(run)
                exerciseSetsCard(exerciseIndex, exercise)
            }
        } else {
            exerciseSetsCard(exerciseIndex, exercise)
        }
    }

    private func circuitCard(_ run: CircuitRun) -> some View {
        let members = model.draft.exercises.filter { $0.supersetId == run.plan.groupId }
        return WorkoutCircuitCard(run: run, stations: members.map { (title: exerciseTitle($0), detail: stationDetail($0)) },
                                  model: model) { strengthSheet = .circuit(run.plan.groupId) }
    }

    private func exerciseTitle(_ exercise: NativeWorkoutExercise) -> String {
        exercises.first { $0.id == exercise.exerciseId }.map { ExerciseNameText.title($0) } ?? exercise.exerciseId
    }

    /// What one round asks of a station: its next open set, else its last.
    private func stationDetail(_ exercise: NativeWorkoutExercise) -> String {
        let work = exercise.sets.filter { $0.phase == .work }
        guard let set = work.first(where: { !$0.isCompleted }) ?? work.last else { return "" }
        let definition = exercises.first { $0.id == exercise.exerciseId }
        return TrainingSetText.summary(.init(set), mode: definition?.mode ?? .weightReps,
                                       unilateral: definition?.isUnilateral == true, unit: weightUnit)
    }

    @ViewBuilder private func strengthSheetContent(_ sheet: LoggerStrengthSheet) -> some View {
        switch sheet {
        case .circuit(let group):
            CircuitSetupSheet(group: group, plan: model.circuit(of: group)?.plan, onSave: { model.setCircuit($0) },
                              onRemove: { model.removeCircuit(of: group) })
        case .superset(let id):
            SupersetPickerSheet(entries: model.draft.exercises.map { .init(id: $0.id, title: exerciseTitle($0)) }, first: id) {
                model.formSuperset($0)
            }
        case .hold(let id):
            if let exercise = model.draft.exercises.first(where: { $0.id == id }) {
                HoldPickerSheet(title: exerciseTitle(exercise),
                                seconds: exercise.sets.first { !$0.isCompleted && $0.phase == .work }?.holdPerRepS ?? 0) {
                    model.setHold(id, seconds: $0)
                }
            }
        }
    }

    private func exerciseSetsCard(_ exerciseIndex: Int, _ exercise: NativeWorkoutExercise) -> some View {
        let definition = exercises.first { $0.id == exercise.exerciseId }
        let mediaOpen = isMediaOpen(exercise)
        return NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: NoopMetrics.space3) {
                    if let definition, !(forgeSkin && mediaOpen) { mediaThumbnail(definition, exerciseId: exercise.id) }
                    // The name opens the exercise's page: how to do it, records and recent sessions.
                    Button { detailExercise = definition } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId).font(forgeSkin ? StrandFont.title2 : StrandFont.headline)
                                .foregroundStyle(definition == nil || forgeSkin ? StrandPalette.textPrimary : StrandPalette.accent)
                                .multilineTextAlignment(.leading)
                            Text(definition?.primaryMuscleId.map(TrainingDisplayNames.muscle) ?? "")
                                .font(StrandFont.caption).foregroundStyle(forgeSkin ? StrandPalette.textSecondary : StrandPalette.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(definition == nil)
                    Spacer()
                    if forgeSkin, layout == .list, !isCurrentExercise(exercise) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { _ = openExercises.remove(exercise.id) }
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(StrandFont.subhead.weight(.semibold))
                                .foregroundStyle(StrandPalette.textSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Close this exercise"))
                    }
                    Menu {
                        // First in the menu: the one entry the wearer needs in a hurry.
                        if let definition, exercise.sets.contains(where: { !$0.isCompleted }) {
                            Button(LoggerHelpText.taken) { machineTaken(entryId: exercise.id, definition: definition) }
                        }
                        if definition?.mode == .weightReps {
                            Button("Plate calculator") {
                                plateRequest = TrainingPlateRequest(
                                    targetKg: exercise.sets.first(where: { $0.phase == .work })?.weightKg ?? 60)
                            }
                        }
                        if detail == .full, model.draft.exercises.indices.contains(exerciseIndex + 1) {
                            Button("Superset with next exercise") { model.supersetWithNext(exerciseIndex: exerciseIndex) }
                        }
                        if detail == .full, model.draft.exercises.count > 2 {
                            Button("Superset with others") { strengthSheet = .superset(exercise.id) }
                        }
                        if detail == .full, let group = exercise.supersetId, model.circuit(of: group)?.startedAtTs == nil {
                            Button("As a circuit on the clock") { strengthSheet = .circuit(group) }
                        }
                        if detail == .full, definition?.mode.recordsRepetitions == true, definition?.isUnilateral != true {
                            Button("Hold each repetition") { strengthSheet = .hold(exercise.id) }
                        }
                        Button("Add warm-up set") {
                            model.addWarmup(to: exercise.id, mode: definition?.mode ?? .weightReps,
                                            incrementKg: weightStep(exerciseIndex))
                        }
                        if exercise.supersetId != nil {
                            Button("Remove superset") {
                                if let group = exercise.supersetId {
                                    model.dissolveSuperset(group)
                                }
                            }
                        }
                        Button { fieldCoordinator.commitAll(); model.moveExercise(exercise.id, by: -1) } label: {
                            Label("Move up", systemImage: "arrow.up")
                        }
                            .disabled(exerciseIndex == 0)
                        Button { fieldCoordinator.commitAll(); model.moveExercise(exercise.id, by: 1) } label: {
                            Label("Move down", systemImage: "arrow.down")
                        }
                            .disabled(exerciseIndex + 1 >= model.draft.exercises.count)
                        Button("Exercise history") {
                            historyRequest = TrainingHistoryRequest(
                                id: exercise.exerciseId,
                                title: definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId,
                                mode: definition?.mode ?? .weightReps,
                                unilateral: definition?.isUnilateral == true)
                        }
                        if exercise.sets.contains(where: { !$0.isCompleted }) {
                            Button("Skip remaining sets") { model.skipExercise(exercise.id) }
                        }
                        // A movement the catalogue calls bodyweight can still carry a plate; the weight
                        // field follows this, through the shared column rule (issue #43).
                        if definition?.mode == .bodyweightReps || definition?.mode == .repetitions {
                            let on = model.recordsAddedWeight(exerciseIndex: exerciseIndex)
                            Button(on ? "Stop recording added weight" : "Record added weight") {
                                model.setRecordsAddedWeight(exerciseIndex: exerciseIndex, !on)
                            }
                        }
                        Button("Change") {
                            let finished = exercise.sets.contains(where: \.isCompleted)
                            exercisePickerSheet = .replace(entryId: exercise.id, hasFinishedSets: finished)
                        }
                        if let definition {
                            Button(JointPainText.action) { reportJointPain(entryId: exercise.id, definition: definition) }
                        }
                        Button("Remove", role: .destructive) { fieldCoordinator.commitAll(); model.removeExercise(exercise.id) }
                    }
                         label: {
                             Image(systemName: "ellipsis").accessibilityLabel(Text("Exercise options"))
                                 .foregroundStyle(forgeSkin ? StrandPalette.textSecondary : StrandPalette.accent)
                                 .frame(minWidth: 44, minHeight: 44)
                         }
                }
                if exercise.supersetId != nil {
                    Label("Superset", systemImage: "link")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.metricCyan)
                }
                if let definition, mediaOpen {
                    if forgeSkin {
                        Button { toggleMedia(exercise) } label: { workoutMedia(definition, animated: true) }
                            .buttonStyle(.plain)
                    } else {
                        workoutMedia(definition, animated: true)
                    }
                }
                if let note = exercise.note {
                    Text(note).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary).lineLimit(2)
                }
                if forgeSkin { forgeGuidance(exercise, definition: definition) }
                exerciseChips(exercise, title: definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId)
                setTable(exerciseIndex, exercise,
                         mode: TrainingSetColumns.effectiveMode(definition?.mode ?? .weightReps,
                                                                semantics: exercise.equipmentSnapshot?.loadSemantics),
                         unilateral: definition?.isUnilateral == true)
                setCountButtons(exercise)
            }
        }
        .id(exercise.id)
    }

    /// In the new design the exercise being logged shows its picture until it is closed; any other exercise,
    /// like every exercise in the shipped design, shows it only once opened.
    private func isMediaOpen(_ exercise: NativeWorkoutExercise) -> Bool {
        if forgeSkin, layout == .focus || isCurrentExercise(exercise) { return !closedMedia.contains(exercise.id) }
        return expandedMedia.contains(exercise.id)
    }

    private func toggleMedia(_ exercise: NativeWorkoutExercise) {
        withAnimation(.snappy) {
            if forgeSkin, layout == .focus || isCurrentExercise(exercise) {
                if closedMedia.contains(exercise.id) { closedMedia.remove(exercise.id) } else { closedMedia.insert(exercise.id) }
            } else if expandedMedia.contains(exercise.id) {
                expandedMedia.remove(exercise.id)
            } else {
                expandedMedia.insert(exercise.id)
            }
        }
    }

    private func compactExerciseCard(_ exerciseIndex: Int, _ exercise: NativeWorkoutExercise) -> some View {
        let definition = exercises.first { $0.id == exercise.exerciseId }
        let pending = exercise.sets.enumerated().filter { !$0.element.isCompleted }
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                HStack {
                    Text(definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId).font(StrandFont.headline)
                    Spacer()
                    Text("\(exercise.sets.filter(\.isCompleted).count)/\(exercise.sets.count)")
                        .font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                }
                if let first = pending.first {
                    let mode = TrainingSetColumns.effectiveMode(definition?.mode ?? .weightReps,
                                                                semantics: exercise.equipmentSnapshot?.loadSemantics)
                    let unilateral = definition?.isUnilateral == true
                    if stacksReps(mode, unilateral: unilateral) {
                        ViewThatFits(in: .horizontal) {
                            setRow(exerciseIndex, first.offset, first.element, mode: mode,
                                   unilateral: unilateral, stacked: false)
                            setRow(exerciseIndex, first.offset, first.element, mode: mode,
                                   unilateral: unilateral, stacked: true)
                        }
                    } else {
                        setRow(exerciseIndex, first.offset, first.element, mode: mode, unilateral: unilateral)
                    }
                } else {
                    Label("Complete", systemImage: "checkmark.circle.fill")
                        .font(StrandFont.caption).foregroundStyle(doneTint)
                }
                setCountButtons(exercise)
            }
        }
    }

    /// One more set, wide enough to hit mid-workout. It works on a finished exercise too, so an extra set
    /// after moving on needs no new exercise. A set goes by swiping its row to the left.
    private func setCountButtons(_ exercise: NativeWorkoutExercise) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            Button { model.addSet(to: exercise.id) } label: {
                Label("Add set", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius,
                                                                                 style: .continuous))
            }
            .foregroundStyle(StrandPalette.textPrimary)
        }
        .font(StrandFont.subhead.weight(.semibold))
        .buttonStyle(.plain)
    }

    private func previousPerformance(for exercise: NativeWorkoutExercise,
                                     mode: TrainingMeasurementMode,
                                     unilateral: Bool) -> String? {
        // The latest session that actually had working sets: a warm-up-only entry says nothing about
        // what to lift now and used to hide the useful one behind it.
        guard let entry = performance.entries(for: exercise.exerciseId).last(where: { !$0.workingSets.isEmpty })
        else { return nil }
        let sets = Array(entry.workingSets.prefix(4))
        let day = Date(timeIntervalSince1970: TimeInterval(entry.startTs))
        // The year only when it is not this one: "8. Okt." reads faster than "8. Okt. 2026" mid-set.
        let date = Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year)
            ? day.formatted(.dateTime.day().month(.abbreviated))
            : day.formatted(date: .abbreviated, time: .omitted)
        let list = TrainingSetText.compactList(sets, mode: mode, unilateral: unilateral, unit: weightUnit)
        return "\(date) · \(list)"
    }

    private func previousSetSummary(_ set: TrainingPerformanceHistory.PerformedSet,
                                    mode: TrainingMeasurementMode,
                                    unilateral: Bool) -> String {
        TrainingSetText.summary(set, mode: mode, unilateral: unilateral, unit: weightUnit)
    }

    private func previousWorkingSet(exerciseIndex: Int, setIndex: Int) -> TrainingPerformanceHistory.PerformedSet? {
        guard model.draft.exercises.indices.contains(exerciseIndex) else { return nil }
        let exercise = model.draft.exercises[exerciseIndex]
        guard let number = NativeWorkoutEngine.workingSetNumber(of: setIndex, in: exercise.sets),
              let entry = performance.entries(for: exercise.exerciseId).last(where: { !$0.workingSets.isEmpty })
        else { return nil }
        return entry.workingSet(number: number)
    }

    /// Column widths shared by the set header and every set row, in both layouts, so each label sits
    /// over the control it names and the stacked second line lands under the first.
    ///
    /// Sized so weight plus reps fits one line on a 375 pt phone (311 pt inside the card): 32 for the
    /// set, 84 per stepper, 44 for effort and 44 for the check, with 4 between columns, is 304 pt.
    /// At 36/88/50/44 with 6 between it was 330 pt, one point over the 329 pt a 393 pt iPhone 16
    /// leaves, and every weighted exercise fell back to the stacked layout there.
    private enum SetColumns {
        static let spacing: CGFloat = 4
        static let set: CGFloat = 32
        static let previous: CGFloat = 52
        static let weight: CGFloat = 64
        static let reps: CGFloat = 52
        static let sideReps: CGFloat = 48
        static let effort: CGFloat = 44
        static let check: CGFloat = 44
        static let stepButton: CGFloat = 24
    }

    /// Typed fields leave room for the last session's set beside each row, as long as the row stays on
    /// one line and its metric is load or repetitions: weight plus reps with the previous column is
    /// 32 + 52 + 64 + 52 + 44 + 44 and five gaps, 308 pt, inside the 311 pt a 375 pt phone leaves.
    private func showsPreviousColumn(_ mode: TrainingMeasurementMode, stacked: Bool) -> Bool {
        guard !stacked else { return false }
        switch mode {
        case .weightReps, .weightedBodyweight, .assistedBodyweight, .bodyweightReps, .repetitions: return true
        case .duration, .distanceDuration, .weightDuration, .distanceWeight: return false
        }
    }

    /// Whether a set row can move its repetitions onto a second line when one line does not fit.
    ///
    /// One line costs 32 pt for the set, about 84 pt per stepper, 44 pt for effort and 44 pt for the
    /// check (`SetColumns`). A unilateral weighted exercise carries three steppers — about 392 pt
    /// against the 329 pt a 393 pt iPhone leaves inside the card — and an overflowing row widened the
    /// whole card past the screen, clipping the exercise title, the column labels and the set numbers
    /// at both edges. Weight plus reps (about 304 pt) fits one line from a 375 pt phone up.
    private func stacksReps(_ mode: TrainingMeasurementMode, unilateral: Bool) -> Bool {
        switch mode {
        case .weightReps, .weightedBodyweight, .assistedBodyweight: true
        case .bodyweightReps, .repetitions: unilateral
        case .duration, .distanceDuration, .weightDuration, .distanceWeight: false
        }
    }

    /// The header and every set of one exercise, laid out together so the header always describes
    /// the layout its rows actually use. One line where it fits; otherwise the load, effort and check
    /// stay on the first line and the repetitions move to a second.
    @ViewBuilder private func setTable(_ exerciseIndex: Int, _ exercise: NativeWorkoutExercise,
                                       mode: TrainingMeasurementMode, unilateral: Bool) -> some View {
        if stacksReps(mode, unilateral: unilateral) {
            ViewThatFits(in: .horizontal) {
                setRows(exerciseIndex, exercise, mode: mode, unilateral: unilateral, stacked: false)
                setRows(exerciseIndex, exercise, mode: mode, unilateral: unilateral, stacked: true)
            }
        } else {
            setRows(exerciseIndex, exercise, mode: mode, unilateral: unilateral, stacked: false)
        }
    }

    private func setRows(_ exerciseIndex: Int, _ exercise: NativeWorkoutExercise,
                         mode: TrainingMeasurementMode, unilateral: Bool, stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: forgeSkin ? 2 : 10) {
            // Where the rows have no column for it, the last session stays readable as one line.
            if !showsPreviousColumn(mode, stacked: stacked),
               let previous = previousPerformance(for: exercise, mode: mode, unilateral: unilateral) {
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                    Label("Last time", systemImage: "clock.arrow.circlepath")
                        .font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.metricCyan)
                    Text(previous)
                        .font(StrandFont.caption.monospacedDigit())
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                }
            }
            setHeader(mode, unilateral: unilateral, stacked: stacked)
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, set in
                setRow(exerciseIndex, setIndex, set, mode: mode, unilateral: unilateral, stacked: stacked)
            }
        }
    }

    @ViewBuilder private func setHeader(_ mode: TrainingMeasurementMode, unilateral: Bool,
                                        stacked: Bool) -> some View {
        if stacked {
            stackedSetHeader(mode, unilateral: unilateral)
        } else {
            setHeader(mode, unilateral: unilateral)
        }
    }

    /// Its own key: the catalogue's plain "Set" is the verb, which German words as "Festlegen".
    private var setColumnTitle: Text {
        forgeSkin ? Text(String(localized: "logger.column.set", defaultValue: "Set")) : Text("SET")
    }

    /// A column heading: capitals in the shipped design, plain words in the new one.
    private func columnTitle(_ standard: LocalizedStringKey, forge: LocalizedStringKey) -> Text {
        Text(forgeSkin ? forge : standard)
    }

    private func stackedSetHeader(_ mode: TrainingMeasurementMode, unilateral: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: SetColumns.spacing) {
                setColumnTitle.frame(width: SetColumns.set)
                switch mode {
                case .weightReps, .weightedBodyweight: columnTitle("WEIGHT", forge: "Weight").frame(maxWidth: .infinity)
                case .assistedBodyweight: columnTitle("ASSIST", forge: "Assist").frame(maxWidth: .infinity)
                default: Spacer(minLength: 0)
                }
                if effortPreference != .off { effortHeader }
                Color.clear.frame(width: SetColumns.check, height: 1)
            }
            HStack(spacing: SetColumns.spacing) {
                Color.clear.frame(width: SetColumns.set, height: 1)
                repsHeader(unilateral: unilateral)
                trailingColumnsPlaceholder
            }
        }
        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    private func setHeader(_ mode: TrainingMeasurementMode, unilateral: Bool) -> some View {
        HStack(spacing: SetColumns.spacing) {
            setColumnTitle.frame(width: SetColumns.set)
            if showsPreviousColumn(mode, stacked: false) {
                columnTitle("PREVIOUS", forge: "Last time").frame(minWidth: SetColumns.previous, maxWidth: .infinity)
            }
            switch mode {
            case .weightReps, .weightedBodyweight:
                columnTitle("WEIGHT", forge: "Weight").frame(width: SetColumns.weight)
                repsHeader(unilateral: unilateral, compact: true)
            case .assistedBodyweight:
                columnTitle("ASSIST", forge: "Assist").frame(width: SetColumns.weight)
                repsHeader(unilateral: unilateral, compact: true)
            case .bodyweightReps, .repetitions:
                repsHeader(unilateral: unilateral, compact: true)
            case .duration:
                columnTitle("TIME", forge: "Time").frame(maxWidth: .infinity)
            case .distanceDuration:
                columnTitle("DISTANCE", forge: "Distance").frame(maxWidth: .infinity); columnTitle("TIME", forge: "Time").frame(maxWidth: .infinity)
            case .weightDuration:
                columnTitle("WEIGHT", forge: "Weight").frame(width: SetColumns.weight); columnTitle("TIME", forge: "Time").frame(maxWidth: .infinity)
            case .distanceWeight:
                columnTitle("WEIGHT", forge: "Weight").frame(width: SetColumns.weight); columnTitle("DISTANCE", forge: "Distance").frame(maxWidth: .infinity)
            }
            if effortPreference != .off { effortHeader }
            Color.clear.frame(width: SetColumns.check, height: 1)
        }
        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        // Column labels stay on one line in longer languages instead of breaking mid-word.
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    /// The scale's own short name, the same in every language, so the header names what the badges hold.
    private var effortHeader: some View {
        Text(verbatim: effortPreference == .rir ? "RIR" : "RPE").frame(width: SetColumns.effort)
    }

    @ViewBuilder private func repsHeader(unilateral: Bool, compact: Bool = false) -> some View {
        if unilateral {
            columnTitle("LEFT", forge: "Left").frame(maxWidth: compact ? SetColumns.sideReps : .infinity)
            columnTitle("RIGHT", forge: "Right").frame(maxWidth: compact ? SetColumns.sideReps : .infinity)
        } else {
            columnTitle("REPS", forge: "Reps").frame(maxWidth: compact ? SetColumns.reps : .infinity)
        }
    }

    private func setRow(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet,
                        mode: TrainingMeasurementMode, unilateral: Bool,
                        stacked: Bool = false) -> some View {
        let isNextSet = model.nextSetReadout?.setId == set.id
        return VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Group {
                if stacked {
                    VStack(spacing: 0) {
                        HStack(spacing: SetColumns.spacing) {
                            setKindMenu(exerciseIndex, setIndex, set)
                            switch mode {
                            case .weightReps, .weightedBodyweight, .assistedBodyweight:
                                loadControl(exerciseIndex, setIndex, set, mode: mode)
                            default:
                                Spacer(minLength: 0)
                            }
                            trailingSetControls(exerciseIndex, setIndex, set, isNextSet: isNextSet)
                        }
                        // The repetitions sit under the load, not across the effort and check columns, so the
                        // second line reads as part of the same column rather than a stray full-width row.
                        HStack(spacing: SetColumns.spacing) {
                            Color.clear.frame(width: SetColumns.set, height: 1)
                            repsControls(exerciseIndex, setIndex, set, unilateral: unilateral)
                            trailingColumnsPlaceholder
                        }
                    }
                } else {
                    HStack(spacing: SetColumns.spacing) {
                        setKindMenu(exerciseIndex, setIndex, set)
                        if showsPreviousColumn(mode, stacked: false) {
                            previousCell(exerciseIndex, setIndex, set, mode: mode, unilateral: unilateral)
                        }
                        metricControls(exerciseIndex, setIndex, set, mode: mode, unilateral: unilateral)
                        trailingSetControls(exerciseIndex, setIndex, set, isNextSet: isNextSet)
                    }
                }
            }
            if forgeSkin, isRecordSet(exerciseIndex, setIndex) {
                Label("Record", systemImage: "trophy.fill")
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.forgeTrainingAccent)
                    .padding(.leading, SetColumns.set + SetColumns.spacing)
            }
        }
        .padding(.vertical, NoopMetrics.space1)
        .background {
            RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                .fill(!isNextSet ? Color.clear : forgeSkin ? StrandPalette.surfaceInset : StrandPalette.chargeColor.opacity(0.10))
        }
        .overlay {
            if isNextSet, !forgeSkin {
                RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                    .strokeBorder(StrandPalette.chargeColor.opacity(0.45), lineWidth: 1)
            }
        }
        .opacity(set.isCompleted ? 0.72 : 1)
        .modifier(SetSwipeToDelete(enabled: model.canRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex)) {
            withAnimation(reduceMotion ? nil : .snappy) {
                fieldCoordinator.commitAll()
                model.removeSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            }
        })
        .id(set.id)
        // A container keeps every control reachable; combining the row would hide them behind one label.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(setAccessibilityLabel(set, mode: mode, unilateral: unilateral))
    }

    /// Empty space as wide as the effort and check columns, for the stacked second line.
    @ViewBuilder private var trailingColumnsPlaceholder: some View {
        if effortPreference != .off { Color.clear.frame(width: SetColumns.effort, height: 1) }
        Color.clear.frame(width: SetColumns.check, height: 1)
    }

    /// Effort rating and the completion check — the right-hand end of a set row in either layout.
    @ViewBuilder private func trailingSetControls(_ exerciseIndex: Int, _ setIndex: Int,
                                                  _ set: NativeWorkoutSet, isNextSet: Bool) -> some View {
        if effortPreference != .off {
            Button {
                effortRequest = EffortPickerRequest(
                    exerciseIndex: exerciseIndex, setIndex: setIndex,
                    scale: effortPreference == .rir ? .rir : .rpe, current: set.effort)
            } label: {
                let prefix = set.effort?.scale == .rir ? "R" : ""
                EffortBadge(text: prefix + (set.effort?.value.formatted(.number.precision(.fractionLength(0...1))) ?? "—"),
                            color: set.effort.map { EffortChoice.color(for: $0) },
                            onInset: isNextSet && forgeSkin)
                    .frame(width: SetColumns.effort, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(effortPreference == .rir ? "Repetitions in reserve" : "RPE"))
            .accessibilityValue(Text(set.effort.map { $0.value.formatted(.number.precision(.fractionLength(0...1))) }
                                     ?? String(localized: "Not rated")))
        }
        Button {
            fieldCoordinator.commitAll()
            // The rest timer that starts now sits where the keyboard is.
            focusedSetField = nil
            model.toggleSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            setCompletionHaptic()
        } label: {
            if forgeSkin {
                ForgeSetCheck(completed: set.isCompleted, isNext: isNextSet)
            } else {
                Image(systemName: set.isCompleted ? "checkmark.circle.fill"
                      : isNextSet ? "checkmark.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(set.isCompleted || isNextSet
                                     ? StrandPalette.chargeColor : StrandPalette.textTertiary)
            }
        }.buttonStyle(.plain).frame(width: SetColumns.check, height: 44)
        .accessibilityLabel(Text(set.isCompleted ? "Mark set incomplete" : "Mark set complete"))
    }

    /// The exercise's animation above its sets. Only the exercise being logged animates; the others
    /// show a still, so a list of exercises never decodes several animations at once.
    /// A still beside the title; tapping it opens or closes the full demonstration under the title.
    @ViewBuilder private func mediaThumbnail(_ exercise: TrainingExercise, exerciseId: UUID) -> some View {
        let presentation = TrainingMediaPresentation(rawValue: mediaPresentationRaw) ?? .large
        if presentation != .hidden, media.isAvailable,
           let item = ExerciseMediaRegistry.shared.media(for: exercise, variant: .still) {
            Button {
                if let exercise = model.draft.exercises.first(where: { $0.id == exerciseId }) { toggleMedia(exercise) }
            } label: {
                ExerciseMediaView(media: item, minHeight: 48, maxHeight: 48)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Exercise demonstration for \(ExerciseNameText.title(exercise))"))
        }
    }

    @ViewBuilder private func workoutMedia(_ exercise: TrainingExercise, animated: Bool) -> some View {
        let presentation = TrainingMediaPresentation(rawValue: mediaPresentationRaw) ?? .large
        if presentation != .hidden, media.isAvailable,
           let item = ExerciseMediaRegistry.shared.media(for: exercise, variant: animated ? .animation : .still) {
            VStack(alignment: .trailing, spacing: 2) {
                ExerciseMediaView(media: item,
                                  minHeight: presentation == .large ? 180 : 80,
                                  maxHeight: presentation == .large ? 260 : 110)
                    // The animations are drawn on white; a full-width plate keeps them from reading as a square.
                    .background(forgeSkin ? Color.white : Color.clear,
                                in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
                    .accessibilityLabel(String(localized: "Exercise demonstration for \(ExerciseNameText.title(exercise))"))
                Text(ExerciseMediaStore.Provider.displayCredit)
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func setCompletionHaptic() {
        guard hapticsEnabled else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    private func timerFinishedFeedback() {
        guard hapticsEnabled, TrainingPreferences.timerFeedbackEnabled else { return }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    private func setAccessibilityLabel(_ set: NativeWorkoutSet,
                                       mode: TrainingMeasurementMode,
                                       unilateral: Bool) -> String {
        let phase = set.phase == .warmup ? String(localized: "Warm-up") : String(localized: "Working set")
        let result = previousSetSummary(.init(set), mode: mode, unilateral: unilateral)
        let effort = set.effort.map { "\($0.scale == .rir ? "RIR" : "RPE") \($0.value.formatted())" }
        return [phase, result, effort, set.isCompleted ? String(localized: "Complete") : String(localized: "Incomplete")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private func metricControls(_ exerciseIndex: Int, _ setIndex: Int,
                                             _ set: NativeWorkoutSet,
                                             mode: TrainingMeasurementMode,
                                             unilateral: Bool) -> some View {
        switch mode {
        case .weightReps, .weightedBodyweight, .assistedBodyweight:
            loadControl(exerciseIndex, setIndex, set, mode: mode, width: SetColumns.weight)
            repsControls(exerciseIndex, setIndex, set, unilateral: unilateral, compact: true)
        case .bodyweightReps, .repetitions:
            repsControls(exerciseIndex, setIndex, set, unilateral: unilateral, compact: true)
        case .duration:
            durationControls(exerciseIndex, setIndex, set, timer: true)
        case .distanceDuration:
            distanceControl(exerciseIndex, setIndex, set)
            durationControls(exerciseIndex, setIndex, set, timer: false)
        case .weightDuration:
            loadControl(exerciseIndex, setIndex, set, mode: mode, width: SetColumns.weight)
            durationControls(exerciseIndex, setIndex, set, timer: true)
        case .distanceWeight:
            loadControl(exerciseIndex, setIndex, set, mode: mode, width: SetColumns.weight)
            distanceControl(exerciseIndex, setIndex, set)
        }
    }

    @ViewBuilder private func durationControls(_ exerciseIndex: Int, _ setIndex: Int,
                                               _ set: NativeWorkoutSet, timer: Bool) -> some View {
        stepControl(String(localized: "Duration"), value: durationText(set.durationS), field: nil,
                    minus: { model.adjustDuration(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -5) },
                    plus: { model.adjustDuration(exerciseIndex: exerciseIndex, setIndex: setIndex, by: 5) }) {
            Text(durationText(set.durationS)).font(fieldFont)
        }
        if timer, guides {
            if model.activeTimer?.kind != .timedSet {
                NoopButton("Start timed set", systemImage: "timer", kind: .secondary, fullWidth: true) {
                    model.startTimedSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
                }
            }
        } else if timer {
            Button { model.startTimedSet(exerciseIndex: exerciseIndex, setIndex: setIndex) } label: { Image(systemName: "timer") }
                .buttonStyle(.plain).accessibilityLabel(Text("Start timed set"))
        }
    }

    private func distanceControl(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet) -> some View {
        let field = TrainingSetField(setId: set.id, metric: .distance)
        return stepControl(String(localized: "Distance in meters"),
                    value: set.distanceM.map { "\(Int($0.rounded())) m" } ?? "—", field: field,
                    minus: { model.adjustDistance(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -10) },
                    plus: { model.adjustDistance(exerciseIndex: exerciseIndex, setIndex: setIndex, by: 10) }) {
            decimalField(set.distanceM, field: field) { model.setDistance(exerciseIndex: exerciseIndex, setIndex: setIndex, meters: $0) }
        }
    }

    /// The weight (or assistance) stepper of a loaded set.
    private func loadControl(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet,
                             mode: TrainingMeasurementMode, width: CGFloat? = nil) -> some View {
        let step = weightStep(exerciseIndex)
        let field = TrainingSetField(setId: set.id, metric: .weight)
        let title = mode == .assistedBodyweight
            ? String(localized: "Assistance in \(weightUnit.symbol)")
            : String(localized: "Weight in \(weightUnit.symbol)")
        return fieldControl(title,
                           value: set.weightKg.map { TrainingPreferences.formattedWeight($0, unit: weightUnit) } ?? "—",
                           field: field, width: width,
                           minus: { model.adjustWeight(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -step) },
                           plus: { model.adjustWeight(exerciseIndex: exerciseIndex, setIndex: setIndex, by: step) }) {
            let shown = set.weightKg.map { TrainingPreferences.displayWeight($0, unit: weightUnit) }
            decimalField(shown, field: field, suggested: isSuggested(set, field)) {
                // Typing a value, the suggested one included, makes it the lifter's own.
                model.confirmField(set.id, "weight")
                guard $0 != shown else { return }
                model.setWeight(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                kg: $0.map { TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit) })
            }
        }
    }

    private func repsControl(_ exerciseIndex: Int, _ setIndex: Int,
                             _ set: NativeWorkoutSet, width: CGFloat? = nil) -> some View {
        let field = TrainingSetField(setId: set.id, metric: .reps)
        return fieldControl(String(localized: "Repetitions"), value: set.reps.map(String.init) ?? "—",
                           field: field, width: width,
                           minus: { model.adjustReps(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -1) },
                           plus: { model.adjustReps(exerciseIndex: exerciseIndex, setIndex: setIndex, by: 1) }) {
            integerField(set.reps, field: field, suggested: isSuggested(set, field)) {
                model.confirmField(set.id, "reps")
                guard $0 != set.reps else { return }
                model.setReps(exerciseIndex: exerciseIndex, setIndex: setIndex, reps: $0)
            }
        }
    }

    @ViewBuilder private func repsControls(_ exerciseIndex: Int, _ setIndex: Int,
                                           _ set: NativeWorkoutSet, unilateral: Bool,
                                           compact: Bool = false) -> some View {
        if unilateral {
            sideRepsControl(exerciseIndex, setIndex, set, left: true, width: compact ? SetColumns.sideReps : nil)
            sideRepsControl(exerciseIndex, setIndex, set, left: false, width: compact ? SetColumns.sideReps : nil)
        } else {
            repsControl(exerciseIndex, setIndex, set, width: compact ? SetColumns.reps : nil)
        }
    }

    private func sideRepsControl(_ exerciseIndex: Int, _ setIndex: Int,
                                 _ set: NativeWorkoutSet, left: Bool, width: CGFloat? = nil) -> some View {
        let value = left ? set.leftReps : set.rightReps
        let field = TrainingSetField(setId: set.id, metric: left ? .leftReps : .rightReps)
        return fieldControl(left ? String(localized: "Left repetitions") : String(localized: "Right repetitions"),
                           value: value.map(String.init) ?? "—", field: field, width: width,
                           minus: { model.adjustSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                                         left: left, by: -1) },
                           plus: { model.adjustSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                                        left: left, by: 1) }) {
            integerField(value, field: field, suggested: isSuggested(set, field)) {
                model.confirmField(set.id, left ? "leftReps" : "rightReps")
                guard $0 != value else { return }
                model.setSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex, left: left, reps: $0)
            }
        }
    }

    private func weightStep(_ exerciseIndex: Int) -> Double {
        guard model.draft.exercises.indices.contains(exerciseIndex) else {
            return TrainingPreferences.weightStep(for: [])
        }
        let entry = model.draft.exercises[exerciseIndex]
        return TrainingPreferences.weightStep(for: GymCoachReads.equipmentIds(
            entry, definition: exercises.first { $0.id == entry.exerciseId }))
    }

    /// Buffers text inside a child view while focused and commits via `fieldCoordinator` on blur,
    /// Done, set check, plate calculator, Finish, backgrounding, or after 0.6 s of idle typing.
    private func decimalField(_ value: Double?, field: TrainingSetField, suggested: Bool = false,
                              onCommit: @escaping (Double?) -> Void) -> some View {
        let stored = value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) } ?? ""
        return TrainingSetNumberField(
            stored: stored,
            field: field,
            decimal: true,
            suggested: suggested,
            differentiateWithoutColor: differentiateWithoutColor,
            font: fieldFont,
            focusedSetField: $focusedSetField,
            coordinator: fieldCoordinator,
            onCommitText: { typed in
                let trimmed = typed.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    onCommit(nil)
                } else if let number = LiftFormat.number(trimmed) {
                    onCommit(number)
                }
            }
        )
    }

    private func integerField(_ value: Int?, field: TrainingSetField, suggested: Bool = false,
                              onCommit: @escaping (Int?) -> Void) -> some View {
        let stored = value.map(String.init) ?? ""
        return TrainingSetNumberField(
            stored: stored,
            field: field,
            decimal: false,
            suggested: suggested,
            differentiateWithoutColor: differentiateWithoutColor,
            font: fieldFont,
            focusedSetField: $focusedSetField,
            coordinator: fieldCoordinator,
            onCommitText: { typed in
                let trimmed = typed.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    onCommit(nil)
                } else if let number = Int(trimmed) {
                    onCommit(number)
                }
            }
        )
    }

    /// A prefilled value nobody has typed, copied or completed yet: grey, like a suggestion.
    private func isSuggested(_ set: NativeWorkoutSet, _ field: TrainingSetField) -> Bool {
        guard !set.isCompleted else { return false }
        let key: String = switch field.metric {
        case .weight: "weight"
        case .reps: "reps"
        case .leftReps: "leftReps"
        case .rightReps: "rightReps"
        case .distance: "distance"
        case .duration: "duration"
        }
        return !model.isFieldConfirmed(set.id, key)
    }

    private func setKindMenu(_ exerciseIndex: Int, _ setIndex: Int,
                             _ set: NativeWorkoutSet) -> some View {
        Menu {
            Button("Working set") { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                                   phase: .work, intensifier: .none) }
            Button("Warm-up") { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                              phase: .warmup, intensifier: .none) }
            if detail == .full {
                Divider()
                if set.phase == .work && set.parentSetId == nil {
                    Button("Drop set") { model.addTechniqueSegment(exerciseIndex: exerciseIndex,
                        setIndex: setIndex, intensifier: .dropSet) }
                    Button("Rest-pause") { model.addTechniqueSegment(exerciseIndex: exerciseIndex,
                        setIndex: setIndex, intensifier: .restPause) }
                }
                Button("AMRAP") { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                                phase: .work, intensifier: .amrap) }
                Button("To failure") { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex,
                                                     phase: .work, intensifier: .failure) }
            }
            Divider()
            Button("Copy to the sets below") {
                model.copySetDown(exerciseIndex: exerciseIndex, setIndex: setIndex)
            }
            .disabled(!model.canCopySetDown(exerciseIndex: exerciseIndex, setIndex: setIndex))
            Button("Duplicate set") {
                fieldCoordinator.commitAll()
                model.duplicateSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            }
            Button("Remove this set", role: .destructive) {
                fieldCoordinator.commitAll()
                model.removeSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            }
            .disabled(!model.canRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex))
        } label: {
            let number = NativeWorkoutEngine.workingSetNumber(of: setIndex,
                                                              in: model.draft.exercises[exerciseIndex].sets)
            Text(setLabel(set, number: number)).font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(set.phase == .warmup ? StrandPalette.metricAmber
                                 : set.intensifier == .none ? StrandPalette.textPrimary : StrandPalette.accent)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: SetColumns.set, height: SetColumns.set)
                .background(forgeSkin ? Color.clear : StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .accessibilityLabel(Text("Set \(setIndex + 1) options"))
    }

    /// "W" for every warm-up and the working sets counted from one, as on a gym sheet.
    /// A segment reads as its technique whatever its kind was changed to, since it still has no number.
    private func setLabel(_ set: NativeWorkoutSet, number: Int?) -> String {
        if set.phase == .warmup { return "W" }
        if set.parentSetId != nil { return set.intensifier == .restPause ? "RP" : "D" }
        switch set.intensifier {
        case .none: return number.map(String.init) ?? "—"
        case .dropSet: return "D"
        case .restPause: return "RP"
        case .amrap: return "A"
        case .failure: return "F"
        }
    }

    private func durationText(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    /// A typed value in a quiet field: tapping it opens the number pad. The steps the old buttons ran stay
    /// available to VoiceOver as the adjustable action.
    @ViewBuilder private func fieldControl<Editor: View>(_ title: String, value: String, field: TrainingSetField,
                                            width: CGFloat?, minus: @escaping () -> Void,
                                            plus: @escaping () -> Void,
                                            @ViewBuilder editor: () -> Editor) -> some View {
        let focused = focusedSetField == field
        if guides {
            GuidedValueRow(title: title, value: value, focused: focused,
                           minus: { fieldCoordinator.commitAll(); minus() },
                           plus: { fieldCoordinator.commitAll(); plus() },
                           edit: { focusedSetField = field }, editor: editor)
        } else {
            editor()
                .frame(minWidth: width, maxWidth: width ?? .infinity, minHeight: 40)
                .background {
                    // The new design's rows read as a table; a focused field keeps its edge.
                    RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                        .fill(forgeSkin ? Color.clear : StrandPalette.surfaceInset)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                        .strokeBorder(focused ? StrandPalette.accent : .clear, lineWidth: 1.5)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                // A tap on the padding around the number focuses it too. Not a Button: one wrapped around the
                // text field would take the field's own taps, and the element is already adjustable for VoiceOver.
                .onTapGesture { focusedSetField = field }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(value))
                .accessibilityAdjustableAction { direction in
                    fieldCoordinator.commitAll()
                    switch direction {
                    case .increment: plus()
                    case .decrement: minus()
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text("Enter value")) { focusedSetField = field }
        }
    }

    /// The matching set of the last session. Tapping it copies its numbers into this set.
    private func previousCell(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet,
                              mode: TrainingMeasurementMode, unilateral: Bool) -> some View {
        let previous = previousWorkingSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
        return Button {
            guard let previous else { return }
            fieldCoordinator.commitAll()
            switch mode {
            case .weightReps, .weightedBodyweight, .assistedBodyweight:
                if let kg = previous.weightKg {
                    model.confirmField(set.id, "weight")
                    model.setWeight(exerciseIndex: exerciseIndex, setIndex: setIndex, kg: kg)
                }
            default: break
            }
            if unilateral {
                // A side the last session has no number for keeps its value; one logged as plain
                // repetitions lends that number to both sides.
                if let left = previous.leftReps ?? previous.reps {
                    model.confirmField(set.id, "leftReps")
                    model.setSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex, left: true, reps: left)
                }
                if let right = previous.rightReps ?? previous.reps {
                    model.confirmField(set.id, "rightReps")
                    model.setSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex, left: false, reps: right)
                }
            } else if let reps = previous.reps {
                model.confirmField(set.id, "reps")
                model.setReps(exerciseIndex: exerciseIndex, setIndex: setIndex, reps: reps)
            }
        } label: {
            VStack(spacing: 0) {
                Text(previous.map { TrainingSetText.cell($0, mode: mode, unilateral: unilateral, unit: weightUnit) } ?? "—")
                // Last time's effort under its numbers, on the scale of the effort badge beside it.
                if let effort = previousEffort(previous) {
                    Text(verbatim: TrainingSetText.effort(effort))
                }
            }
            .font(StrandFont.caption.monospacedDigit())
            .foregroundStyle(StrandPalette.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: SetColumns.previous, maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(previous == nil || set.isCompleted)
        .accessibilityLabel(Text("Last time"))
        .accessibilityValue(Text(verbatim: [previous.map { previousSetSummary($0, mode: mode, unilateral: unilateral) } ?? "—",
                                            previousEffort(previous).map(TrainingSetText.effort)]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    /// Last time's effort on the scale the wearer reads now (RIR is 10 − RPE), nil when the effort column is off.
    private func previousEffort(_ previous: TrainingPerformanceHistory.PerformedSet?) -> TrainingEffortRating? {
        guard effortPreference != .off, let effort = previous?.effort else { return nil }
        return effort.converted(to: effortPreference == .rir ? .rir : .rpe)
    }

    /// Rest, note and progression as one row of small buttons above the sets.
    private func exerciseChips(_ exercise: NativeWorkoutExercise, title: String) -> some View {
        let nextIsWarmup = exercise.sets.first(where: { !$0.isCompleted })?.phase == .warmup
        let shownRest = nextIsWarmup ? (exercise.warmupRestSeconds ?? exercise.restSeconds) : exercise.restSeconds
        return ScrollView(.horizontal) {
            HStack(spacing: NoopMetrics.space2) {
                holdChip(exercise)
                Button {
                    restRequest = TrainingRestRequest(exerciseId: exercise.id, title: title,
                                                      seconds: shownRest, isWarmup: nextIsWarmup)
                } label: {
                    let restText = nextIsWarmup
                        ? String(localized: "Warm-up rest: \(TrainingRestText.text(shownRest))")
                        : String(localized: "Rest: \(TrainingRestText.text(shownRest))")
                    chipLabel(restText, symbol: "timer")
                }
                .buttonStyle(.plain)
                Button {
                    noteRequest = TrainingNoteRequest(exerciseId: exercise.id, title: title, note: exercise.note ?? "")
                } label: {
                    chipLabel(String(localized: "Note"), symbol: "square.and.pencil")
                }
                .buttonStyle(.plain)
                // The new design says the reason in a line of its own above the chips.
                if !forgeSkin, let reason = exercise.progressionReason, let short = ProgressionReasonText.short(reason),
                   let text = ProgressionReasonText.text(reason) {
                    // The short word fits the row; the sentence behind it opens on a tap.
                    Menu { Text(text) } label: {
                        chipLabel(short, symbol: ProgressionReasonText.symbol(reason), tint: doneTint)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(text))
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// Counts the held repetitions of the next open set. Only there on an exercise that has a hold.
    @ViewBuilder private func holdChip(_ exercise: NativeWorkoutExercise) -> some View {
        if !model.isRetrospective, let e = model.draft.exercises.firstIndex(where: { $0.id == exercise.id }),
           let s = exercise.sets.firstIndex(where: { !$0.isCompleted && $0.phase == .work }),
           let hold = exercise.sets[s].holdPerRepS {
            Button { model.startTimedSet(exerciseIndex: e, setIndex: s) } label: {
                chipLabel(String(localized: "Hold \(hold) s"), symbol: "play.fill", tint: StrandPalette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Starts the set and counts each repetition"))
        }
    }

    private func chipLabel(_ title: String, symbol: String, tint: Color = StrandPalette.textSecondary) -> some View {
        Label(title, systemImage: symbol)
            .font(StrandFont.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, NoopMetrics.space3)
            .padding(.vertical, NoopMetrics.space2)
            .background(StrandPalette.surfaceInset, in: Capsule())
    }

    /// The exercise holding the next open set, which the list scrolls to when it changes.
    private var nextExerciseId: UUID? {
        guard let setId = model.nextSetReadout?.setId else { return nil }
        return model.draft.exercises.first { $0.sets.contains { $0.id == setId } }?.id
    }

    /// The end of a rest or timed set that is counting down; nil while none runs or it is paused.
    private var runningTimerEnd: Int? {
        guard let timer = model.activeTimer, timer.pausedRemainingSeconds == nil else { return nil }
        return timer.endsAtTs
    }

    /// The Mac types with its own keyboard and has no pad to sit above.
    private var showsNumberPadBar: Bool {
        #if os(iOS)
        focusedSetField != nil
        #else
        false
        #endif
    }

    /// Above the number pad: the plate calculator for a weight, and Done.
    private var numberPadBar: some View {
        HStack {
            if focusedSetField?.metric == .weight {
                Button(action: openPlateCalculatorForFocusedField) {
                    Label("Plate calculator", systemImage: "plus.forwardslash.minus")
                }
            }
            Spacer()
            Button("Done") {
                fieldCoordinator.commitAll()
                focusedSetField = nil
            }.fontWeight(.semibold)
        }
        .font(StrandFont.subhead)
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.vertical, NoopMetrics.space3)
        .background(.bar)
    }

    /// Committing the typed weight first, so the calculator starts from the number on the pad.
    private func openPlateCalculatorForFocusedField() {
        guard let field = focusedSetField else { return }
        fieldCoordinator.commitAll()
        focusedSetField = nil
        Task { @MainActor in
            await Task.yield()
            let kg = model.draft.exercises.lazy.flatMap(\.sets).first { $0.id == field.setId }?.weightKg
            plateRequest = TrainingPlateRequest(targetKg: kg ?? 60)
        }
    }

    /// One adjustable element for VoiceOver: swiping up or down runs the same step as the buttons, and a
    /// named action focuses typed entry. Sighted users tap the value to type it directly.
    @ViewBuilder private func stepControl<Editor: View>(_ title: String, value: String, field: TrainingSetField?,
                                           minus: @escaping () -> Void, plus: @escaping () -> Void,
                                           @ViewBuilder editor: () -> Editor) -> some View {
        if guides {
            GuidedValueRow(title: title, value: value, focused: field != nil && focusedSetField == field,
                           minus: { fieldCoordinator.commitAll(); minus() },
                           plus: { fieldCoordinator.commitAll(); plus() },
                           edit: field.map { f in { focusedSetField = f } }, editor: editor)
        } else {
        HStack(spacing: 2) {
            Button { fieldCoordinator.commitAll(); minus() } label: {
                Image(systemName: "minus").frame(minWidth: SetColumns.stepButton, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            editor().frame(minWidth: 32, maxWidth: .infinity)
            Button { fieldCoordinator.commitAll(); plus() } label: {
                Image(systemName: "plus").frame(minWidth: SetColumns.stepButton, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                    .fill(StrandPalette.surfaceInset)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(value))
            .accessibilityAdjustableAction { direction in
                fieldCoordinator.commitAll()
                switch direction {
                case .increment: plus()
                case .decrement: minus()
                @unknown default: break
                }
            }
            .accessibilityAction(named: Text("Enter value")) {
                if let field { focusedSetField = field }
            }
        }
    }

    private var fieldFont: Font {
        guides ? StrandFont.rounded(34, weight: .bold).monospacedDigit() : StrandFont.subhead.monospacedDigit()
    }

    // MARK: Guided: one set, one button

    /// The next open set and nothing else; once none is left, the way out.
    @ViewBuilder private var guidedContent: some View {
        if let step = GuidedLogStep(model.draft) {
            let exercise = model.draft.exercises[step.exerciseIndex]
            let definition = exercises.first { $0.id == exercise.exerciseId }
            VStack(spacing: 14) {
                GuidedProgress(text: WorkoutDetailText.progress(step), done: step.done, total: step.total,
                               undo: guidedUndo == nil ? nil : { undoGuidedSet() })
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                        if let definition { workoutMedia(definition, animated: true) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseTitle(exercise)).font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            Text(WorkoutDetailText.set(step, in: model.draft))
                                .font(StrandFont.headline).foregroundStyle(StrandPalette.textSecondary)
                        }
                        if let note = exercise.note {
                            Text(note).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        forgeGuidance(exercise, definition: definition)
                        VStack(spacing: NoopMetrics.space2) {
                            metricControls(step.exerciseIndex, step.setIndex, exercise.sets[step.setIndex],
                                           mode: TrainingSetColumns.effectiveMode(definition?.mode ?? .weightReps,
                                                                                  semantics: exercise.equipmentSnapshot?.loadSemantics),
                                           unilateral: definition?.isUnilateral == true)
                        }
                        .id(exercise.sets[step.setIndex].id)
                        GuidedButton(title: WorkoutDetailText.done) {
                            focusedSetField = nil
                            guidedUndo = exercise.sets[step.setIndex].id
                            model.toggleSet(exerciseIndex: step.exerciseIndex, setIndex: step.setIndex)
                            // Nothing is left to rest for after the last set.
                            if NativeWorkoutEngine.nextOpenSet(in: model.draft) == nil { model.skipRest() }
                            setCompletionHaptic()
                        }
                    }
                }
                if let definition {
                    NoopCard {
                        VStack(spacing: 0) {
                            guidedRow(LoggerHelpText.taken, symbol: "person.2") {
                                machineTaken(entryId: exercise.id, definition: definition)
                            }
                            Divider().overlay(StrandPalette.hairline)
                            guidedRow(WorkoutDetailText.howTo, symbol: "questionmark.circle") { detailExercise = definition }
                            Divider().overlay(StrandPalette.hairline)
                            guidedRow(JointPainText.action, symbol: "bandage") {
                                reportJointPain(entryId: exercise.id, definition: definition)
                            }
                        }
                    }
                }
                if let next = step.next {
                    Text(WorkoutDetailText.next(exerciseTitle(model.draft.exercises[next])))
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            VStack(spacing: 14) {
                if guidedUndo != nil {
                    GuidedProgress(text: "", done: 1, total: 1, undo: { undoGuidedSet() })
                }
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                        Text(WorkoutDetailText.allDone).font(StrandFont.title1).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        GuidedButton(title: WorkoutDetailText.finish) { requestFinish() }
                        NoopButton("Add exercise", systemImage: "plus", kind: .tertiary, fullWidth: true) { exercisePickerSheet = .add }
                    }
                }
            }
        }
    }

    /// Takes the last "Set done" back, for a tap that came too early.
    private func undoGuidedSet() {
        guard let id = guidedUndo else { return }
        guidedUndo = nil
        for (e, exercise) in model.draft.exercises.enumerated() {
            guard let s = exercise.sets.firstIndex(where: { $0.id == id && $0.isCompleted }) else { continue }
            model.selectExercise(at: e)
            model.toggleSet(exerciseIndex: e, setIndex: s)
            return
        }
    }

    private func guidedRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: NoopMetrics.space3) {
                Image(systemName: symbol).foregroundStyle(StrandPalette.textSecondary).frame(width: 24)
                Text(title).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 0)
            }
            .font(StrandFont.body)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detailOfferCard(_ level: WorkoutDetail) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text(WorkoutDetailText.offerTitle(level)).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text(WorkoutDetailText.offerBody(level)).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                NoopButton(LocalizedStringKey(WorkoutDetailText.offerTake(level)), kind: .primary, fullWidth: true) {
                    answerDetailOffer(level, take: true)
                }
                NoopButton(LocalizedStringKey(WorkoutDetailText.offerLeave(level)), kind: .tertiary, fullWidth: true) {
                    answerDetailOffer(level, take: false)
                }
            }
        }
    }

    private func answerDetailOffer(_ level: WorkoutDetail, take: Bool) {
        withAnimation(reduceMotion ? nil : .snappy) {
            if take { detailRaw = level.rawValue }
            detailOffered = WorkoutDetail.adding(level, to: detailOffered)
            detailOffer = nil
        }
    }

    // How demanding the WHOLE session felt only means something once it's over — that question is
    // asked post-workout by `SessionRPECard`, already wired into `StrengthWorkoutSummaryView` below,
    // with its own reminder if it's skipped there. Asking it again mid-session would be a second,
    // unsynced answer to the same question, so this card is notes only while the workout is running.
    /// The one offer for the next set (`GymCoach.nextSet`, worded by `GymCoachText` as on Android): the load, why,
    /// what the history's offer rests on, and one tap to take it.
    private func loadOfferCard(_ offer: NativeWorkoutSessionModel.LoadOffer) -> some View {
        NoopCard(tint: StrandPalette.accent) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: offer.next.move == .keep ? "equal.circle.fill"
                                  : offer.next.move == .up ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(StrandPalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(GymCoachText.nextSetTitle(offer.next, unit: weightUnit))
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text(GymCoachText.nextSetReason(offer.next, unit: weightUnit))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let basis = GymCoachText.nextSetBasis(offer.next) {
                        // The gym coach's rule of thumb: what it rests on.
                        Text(basis)
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Button("Use it") { model.acceptLoadOffer() }
                    .buttonStyle(.borderedProminent).tint(StrandPalette.accent)
                Button { model.dismissLoadOffer() } label: {
                    Image(systemName: "xmark").foregroundStyle(StrandPalette.textSecondary)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(Text("Dismiss"))
            }
        }
    }

    private var noteCard: some View {
        NoopCard {
            TextField("Workout notes", text: Binding(
                get: { model.draft.note ?? "" },
                set: { model.setWorkoutNote($0) }), axis: .vertical)
        }
    }

    private func requestFinish() {
        fieldCoordinator.commitAll()
        let validation = NativeWorkoutEngine.completionValidation(for: model.draft)
        if validation.state == .partial {
            confirmingPartialFinish = true
        } else if !validation.canComplete {
            // The rating sheet first and the refusal after it was the order a wearer met (photo round 2026-12-08).
            confirmingEmptyFinish = true
        } else {
            finishing = true
        }
    }

    /// Rating the session before it is saved, as Android's own finish sheet asks: the question, the
    /// rating as badges to tap, what session RPE is for, and what saving adds to the week's goals.
    ///
    /// One way out. A separate "Skip" would save in exactly the same way and read as a second choice,
    /// which is why the older lift sheet dropped its own; no rating chosen is simply no rating.
    private var finishSheet: some View {
        ScreenScaffold(title: "Finish session",
                       subtitle: "One number for the whole session, so a leg day can be compared with a run.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                        Text("How hard was the whole session? (1–10)").strandOverline()
                        SessionEffortPicker(value: $sessionRpe)
                        if detail != .guided {
                            Text("This is session RPE. Multiplied by the session's length it gives session load — the one figure that compares across completely different training.")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                GoalSessionPreviewNote(
                    row: WorkoutRow(startTs: model.draft.startedAt,
                                    endTs: Int(Date().timeIntervalSince1970),
                                    sport: "Strength Training", source: "native-training",
                                    durationS: Date().timeIntervalSince1970 - Double(model.draft.startedAt),
                                    energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                                    zonesJSON: nil, notes: nil, steps: nil),
                    workingSets: NativeWorkoutEngine.completedWorkSetCount(for: model.draft))
                Button("Save session") {
                    model.sessionRPE = sessionRpe
                    finishing = false
                    finishNow()
                }
                .buttonStyle(.noopPrimary)
            }
        }
    }

    private func finishNow() {
        fieldCoordinator.commitAll()
        Task {
            if let workout = await model.finish() {
                session.strengthFinished(workout)
            }
        }
    }

    /// Closes the logger only once the draft is actually gone; a failed delete leaves the session open
    /// with its own error rather than dropping the wearer back into a hub that still has the workout.
    private func discardNow() {
        Task {
            if await model.discard() {
                session.strengthDiscarded()
            }
        }
    }

    struct PainSwap { let entryId: UUID; let suggestions: [TrainingExercise]; let recurring: Bool }

    /// Records "this joint hurts" for the exercise (`ExerciseSwap`, Q24, Q73) and offers swaps that leave it out.
    private func reportJointPain(entryId: UUID, definition: TrainingExercise) {
        let today = Repository.localDayKey(Date())
        let defaults = UserDefaults.standard
        let reports = ExerciseSwap.report(definition.id, on: today,
                                          to: ExerciseSwap.decode(defaults.string(forKey: ExerciseSwap.settingsKey)))
        defaults.set(ExerciseSwap.encode(reports), forKey: ExerciseSwap.settingsKey)
        let library = session.context.exercises.isEmpty ? exercises : session.context.exercises
        painSwap = PainSwap(entryId: entryId,
                            suggestions: ExerciseSwap.suggestions(for: definition, library: library,
                                                                  equipment: TrainingPreferences.availableEquipment,
                                                                  held: ExerciseSwap.held(reports, today: today)),
                            recurring: ExerciseSwap.recurring(definition.id, in: reports, today: today))
    }

    struct TakenSwap { let entryId: UUID; let suggestions: [TrainingExercise]; let canPostpone: Bool }

    /// Offers what to do while the station is taken (`LoggerHelpText.whileTaken`). Nothing is recorded.
    private func machineTaken(entryId: UUID, definition: TrainingExercise) {
        takenSwap = TakenSwap(entryId: entryId,
                              suggestions: LoggerHelpText.whileTaken(
                                definition, library: session.context.exercises.isEmpty ? exercises : session.context.exercises,
                                equipment: TrainingPreferences.availableEquipment,
                                inWorkout: model.draft.exercises.map(\.exerciseId), performance: performance,
                                today: Repository.localDayKey(Date())),
                              canPostpone: NativeWorkoutEngine.canPostpone(entryId, in: model.draft))
    }

    /// The one exercise library, in the mode this sheet was opened for: adding to the session or swapping
    /// an exercise that is already in it.
    private func exercisePicker(for sheet: ExercisePickerSheet) -> some View {
        let mode: ExerciseLibraryMode
        let note: String?
        switch sheet {
        case .add:
            mode = .addToWorkout
            note = nil
        case .replace(_, let hasFinishedSets):
            mode = .replace
            note = hasFinishedSets
                ? String(localized: "Finished sets stay. The new exercise goes right after them.")
                : nil
        }
        return NavigationStack {
            TrainingExerciseLibraryView(
                exercises: session.context.exercises.isEmpty ? exercises : session.context.exercises,
                performance: performance,
                mode: mode,
                note: note,
                onPick: { exercise in
                    switch sheet {
                    case .add:
                        model.addExercise(exercise)
                    case .replace(let entryId, _):
                        model.replaceExercise(entryId, with: exercise, movesOn: guides)
                    }
                    exercisePickerSheet = nil
                },
                onSave: { exercise in Task { await session.saveExercise(exercise) } })
        }
    }
}

private extension View {
    @ViewBuilder
    func trainingInlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// One line of measured work, in the units the movement is logged in. The summary, the workout
/// detail, the logger's "last time" line and the in-workout history read the same function, so the
/// same set can never be written three different ways.
enum TrainingSetText {
    static func summary(_ set: TrainingPerformanceHistory.PerformedSet,
                        mode: TrainingMeasurementMode, unilateral: Bool,
                        unit: TrainingWeightUnit = TrainingPreferences.weightUnit) -> String {
        let reps = repetitions(set, unilateral: unilateral)
        switch mode {
        case .weightReps, .weightedBodyweight, .assistedBodyweight:
            return "\(load(set, mode: mode, unit: unit) ?? "—") × \(reps)"
        case .bodyweightReps, .repetitions: return String(localized: "\(reps) reps")
        case .duration: return duration(set.durationS)
        case .weightDuration: return "\(weight(set.weightKg, unit: unit)) · \(duration(set.durationS))"
        case .distanceWeight:
            let meters = set.distanceM?.formatted(.number.precision(.fractionLength(0...2))) ?? "—"
            return "\(weight(set.weightKg, unit: unit)) · \(meters) m"
        case .distanceDuration:
            let meters = set.distanceM?.formatted(.number.precision(.fractionLength(0...2))) ?? "—"
            return "\(meters) m · \(duration(set.durationS))"
        }
    }

    /// Several sets on one line. Sets that share one load name it once ("142,5 kg × 4, 4, 6") instead of
    /// repeating it per set, which wrapped the line on a phone.
    static func compactList(_ sets: [TrainingPerformanceHistory.PerformedSet],
                            mode: TrainingMeasurementMode, unilateral: Bool,
                            unit: TrainingWeightUnit = TrainingPreferences.weightUnit) -> String {
        if mode.recordsRepetitions, !unilateral, sets.count > 1, let first = sets.first, first.weightKg != nil,
           sets.allSatisfy({ $0.weightKg == first.weightKg }), let shared = load(first, mode: mode, unit: unit) {
            let reps = sets.map { repetitions($0, unilateral: false) }.joined(separator: ", ")
            return "\(shared) × \(reps)"
        }
        return sets.map { summary($0, mode: mode, unilateral: unilateral, unit: unit) }.joined(separator: ", ")
    }

    /// The previous-column text: the load without its unit, which the column header carries.
    static func cell(_ set: TrainingPerformanceHistory.PerformedSet, mode: TrainingMeasurementMode,
                     unilateral: Bool, unit: TrainingWeightUnit = TrainingPreferences.weightUnit) -> String {
        let reps = repetitions(set, unilateral: unilateral)
        let number = set.weightKg.map {
            TrainingPreferences.displayWeight($0, unit: unit).formatted(.number.precision(.fractionLength(0...2)))
        } ?? "—"
        switch mode {
        case .weightReps: return "\(number) × \(reps)"
        case .weightedBodyweight: return "+\(number) × \(reps)"
        case .assistedBodyweight: return "−\(number) × \(reps)"
        case .bodyweightReps, .repetitions: return reps
        case .duration, .distanceDuration, .weightDuration, .distanceWeight: return summary(set, mode: mode, unilateral: unilateral, unit: unit)
        }
    }

    /// The signed load of a weighted set, nil for a mode that carries no load.
    static func load(_ set: TrainingPerformanceHistory.PerformedSet, mode: TrainingMeasurementMode,
                     unit: TrainingWeightUnit = TrainingPreferences.weightUnit) -> String? {
        switch mode {
        case .weightReps, .weightDuration, .distanceWeight: weight(set.weightKg, unit: unit)
        case .weightedBodyweight: "+\(weight(set.weightKg, unit: unit))"
        case .assistedBodyweight: "−\(weight(set.weightKg, unit: unit))"
        case .bodyweightReps, .repetitions, .duration, .distanceDuration: nil
        }
    }

    static func repetitions(_ set: TrainingPerformanceHistory.PerformedSet, unilateral: Bool) -> String {
        guard unilateral else { return set.reps.map { $0.formatted() } ?? "—" }
        let left = set.leftReps.map { $0.formatted() } ?? "—"
        let right = set.rightReps.map { $0.formatted() } ?? "—"
        return "L \(left) · R \(right)"
    }

    static func effort(_ rating: TrainingEffortRating) -> String {
        let value = rating.value.formatted(.number.precision(.fractionLength(0...1)))
        return rating.scale == .rir ? "RIR \(value)" : "RPE \(value)"
    }

    static func weight(_ value: Double?, unit: TrainingWeightUnit = TrainingPreferences.weightUnit) -> String {
        value.map { TrainingPreferences.formattedWeight($0, unit: unit) } ?? "—"
    }

    static func duration(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

private struct TrainingHistoryRequest: Identifiable {
    let id: String
    let title: String
    let mode: TrainingMeasurementMode
    let unilateral: Bool
}

/// Earlier sessions of one exercise, readable without leaving the running workout.
/// A run of the new design's exercise list: one open exercise, or several collapsed in one card.
private struct ForgeExerciseSegment: Identifiable {
    let id: UUID
    let open: Bool
    let indices: [Int]
}

/// The new design's completion box: filled once done, edged for the next set, a quiet well otherwise.
private struct ForgeSetCheck: View {
    let completed: Bool
    let isNext: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            shape.fill(completed ? StrandPalette.forgeTrainingAccent : isNext ? Color.clear : StrandPalette.surfaceInset)
            if isNext, !completed { shape.strokeBorder(StrandPalette.forgeTrainingAccent, lineWidth: 2) }
            if completed {
                Image(systemName: "checkmark")
                    .font(StrandFont.subhead.weight(.bold))
                    .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
            }
        }
        .frame(width: 28, height: 28)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

private struct TrainingExerciseHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let mode: TrainingMeasurementMode
    let unilateral: Bool
    let entries: [TrainingPerformanceHistory.Entry]
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    var body: some View {
        List {
            if entries.isEmpty {
                Text("No earlier sessions of this exercise yet.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                Section {
                    ForEach(Array(entry.workingSets.enumerated()), id: \.offset) { index, set in
                        HStack(spacing: 8) {
                            Text((index + 1).formatted())
                                .font(StrandFont.caption.weight(.bold)).frame(width: 22)
                                .foregroundStyle(StrandPalette.textTertiary)
                            Text(TrainingSetText.summary(set, mode: mode, unilateral: unilateral,
                                                        unit: weightUnit))
                                .font(StrandFont.subhead.monospacedDigit())
                            Spacer()
                            if let effort = set.effort {
                                Text(TrainingSetText.effort(effort))
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    HStack {
                        Text(Date(timeIntervalSince1970: TimeInterval(entry.startTs)), style: .date)
                        if !entry.isNative { Text("Imported") }
                    }
                }
            }
        }
        .forgeListBackground()
        .navigationTitle(Text(title))
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// Swipe a set row left to reveal a delete button, as in the common gym loggers. The rows sit in a scroll view,
/// not a List, so `swipeActions` is not available; a horizontal drag runs beside the vertical scroll.
struct SetSwipeToDelete: ViewModifier {
    let enabled: Bool
    let onDelete: () -> Void
    @State private var offset: CGFloat = 0
    private let revealed: CGFloat = 76

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < 0 {
                    Button(role: .destructive) {
                        offset = 0
                        onDelete()
                    } label: {
                        Label("Remove this set", systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: revealed - NoopMetrics.space2)
                            .frame(maxHeight: .infinity)
                            .background(StrandPalette.statusCritical,
                                        in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        guard enabled, abs(value.translation.width) > abs(value.translation.height) else { return }
                        let start = offset <= -revealed ? -revealed : 0
                        offset = min(0, max(-revealed * 1.4, start + value.translation.width))
                    }
                    .onEnded { _ in
                        withAnimation(.snappy) { offset = offset < -revealed / 2 ? -revealed : 0 }
                    },
                isEnabled: enabled)
            .onChangeCompat(of: enabled) { if !$0 { offset = 0 } }
            .accessibilityAction(named: Text("Remove this set")) { if enabled { onDelete() } }
    }
}

private struct TrainingNoteRequest: Identifiable {
    let exerciseId: UUID
    let title: String
    let note: String
    var id: UUID { exerciseId }
}

/// The exercise note, written in its own sheet so the set table keeps its room.
private struct TrainingExerciseNoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: TrainingNoteRequest
    let onSave: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(request: TrainingNoteRequest, onSave: @escaping (String) -> Void) {
        self.request = request
        self.onSave = onSave
        _text = State(initialValue: request.note)
    }

    var body: some View {
        NavigationStack {
            TextField("Exercise notes", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .focused($focused)
                .padding(NoopMetrics.screenPadding)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle(Text(request.title))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            onSave(text)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
                .onAppear { focused = true }
        }
    }
}

private enum LoggerStrengthSheet: Identifiable {
    case circuit(UUID), superset(UUID), hold(UUID)
    var id: String {
        switch self {
        case .circuit(let id): return "circuit-\(id)"
        case .superset(let id): return "superset-\(id)"
        case .hold(let id): return "hold-\(id)"
        }
    }
}

private struct TrainingRestRequest: Identifiable {
    let exerciseId: UUID
    let title: String
    let seconds: Int
    var isWarmup = false
    var id: UUID { exerciseId }
}

private enum TrainingRestText {
    /// "2 Min., 30 Sek." in the reader's language; "Off" for no rest.
    static func text(_ seconds: Int) -> String {
        guard seconds > 0 else { return String(localized: "Off") }
        return Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
    }

    /// Quarter-minute steps up to five minutes, then half minutes up to ten.
    static let choices: [Int] = [0] + Array(stride(from: 15, through: 300, by: 15))
        + Array(stride(from: 330, through: 600, by: 30))
}

/// Picks the rest after each set of one exercise on a wheel, like a timer.
private struct TrainingRestPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: TrainingRestRequest
    let onPick: (Int) -> Void
    @State private var seconds: Int

    init(request: TrainingRestRequest, onPick: @escaping (Int) -> Void) {
        self.request = request
        self.onPick = onPick
        let nearest = TrainingRestText.choices.min { abs($0 - request.seconds) < abs($1 - request.seconds) }
        _seconds = State(initialValue: nearest ?? request.seconds)
    }

    var body: some View {
        NavigationStack {
            Picker(selection: $seconds) {
                ForEach(TrainingRestText.choices, id: \.self) { value in
                    Text(TrainingRestText.text(value)).monospacedDigit().tag(value)
                }
            } label: {
                Text("Rest timer")
            }
            #if os(iOS)
            .pickerStyle(.wheel)
            #endif
            .labelsHidden()
            .padding(.horizontal, NoopMetrics.screenPadding)
            .navigationTitle(Text("Rest timer"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Rest timer").font(StrandFont.headline)
                        Text(request.title).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onPick(seconds)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct TrainingSetField: Hashable {
    enum Metric: Hashable { case weight, reps, leftReps, rightReps, distance, duration }
    let setId: UUID
    let metric: Metric
}

typealias TrainingSetFieldCoordinator = TypedFieldCoordinator<TrainingSetField>

/// Child editor for decimal and integer set fields that owns its text while focused so typing does
/// not invalidate the parent logger view.
struct TrainingSetNumberField: View {
    let stored: String
    let field: TrainingSetField
    let decimal: Bool
    let suggested: Bool
    let differentiateWithoutColor: Bool
    var font: Font = StrandFont.subhead.monospacedDigit()
    var focusedSetField: FocusState<TrainingSetField?>.Binding
    let coordinator: TrainingSetFieldCoordinator
    let onCommitText: (String) -> Void

    @State private var text: String = ""

    var body: some View {
        TextField("—", text: Binding(
            get: { focusedSetField.wrappedValue == field ? text : stored },
            set: { typed in
                text = typed
                coordinator.textChanged(field, text: typed, commit: onCommitText)
            }
        ))
        .trainingNumberKeyboard(decimal: decimal)
        .focused(focusedSetField, equals: field)
        .multilineTextAlignment(.center)
        .font(font)
        .foregroundStyle(suggested ? StrandPalette.textTertiary : StrandPalette.textPrimary)
        // Grey alone tells a suggestion from a typed value; without colour cues it also slants.
        .italic(suggested && differentiateWithoutColor)
        .onChangeCompat(of: focusedSetField.wrappedValue == field) { isFocused in
            if isFocused {
                text = stored
            } else {
                coordinator.commit(field)
            }
        }
        // Changed from elsewhere while the field is open, as by its plus and minus. "12." stays as typed.
        .onChangeCompat(of: stored) { value in
            guard focusedSetField.wrappedValue == field, LiftFormat.number(text) != LiftFormat.number(value) else { return }
            text = value
        }
        .onDisappear {
            coordinator.commit(field)
        }
    }
}

private extension View {
    @ViewBuilder
    func trainingNumberKeyboard(decimal: Bool) -> some View {
        #if os(iOS)
        // Select-all on focus is handled once at the logger root instead of per TextField (1.11).
        keyboardType(decimal ? .decimalPad : .numberPad)
        #else
        self
        #endif
    }
}

private struct TrainingPlateRequest: Identifiable {
    let id = UUID()
    let targetKg: Double
}

private struct TrainingEquipmentProfile: Codable, Identifiable {
    var id: UUID
    var name: String
    var barKg: Double
    var platesKg: [Double]
}

private struct TrainingPlateCalculatorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var targetKg: Double
    @AppStorage("training.plateCalculator.barKg") private var barKg = 20.0
    @AppStorage("training.plateCalculator.available") private var availableRaw = "25,20,15,10,5,2.5,1.25"
    @AppStorage("training.plateCalculator.profiles") private var profilesRaw = "[]"
    @AppStorage("training.plateCalculator.selectedProfile") private var selectedProfileId = ""
    var weightUnitSetting = TrainingWeightUnitSetting()
    @AppStorage("training.plateCalculator.barLbKg") private var imperialBarKg = 45 / UnitFormatter.poundsPerKilogram
    @AppStorage(TrainingPreferences.imperialPlatePairsKey) private var imperialAvailableRaw = TrainingPreferences.defaultImperialPlatePairsKg
    @AppStorage("training.plateCalculator.profilesLb") private var imperialProfilesRaw = "[]"
    @AppStorage("training.plateCalculator.selectedProfileLb") private var imperialSelectedProfileId = ""
    @State private var profileName = ""

    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }
    private var activeBarKg: Double { weightUnit == .pounds ? imperialBarKg : barKg }
    private var activeAvailableRaw: String {
        weightUnit == .pounds ? imperialAvailableRaw : availableRaw
    }
    private var activeProfilesRaw: String {
        weightUnit == .pounds ? imperialProfilesRaw : profilesRaw
    }
    private var activeSelectedProfileId: String {
        weightUnit == .pounds ? imperialSelectedProfileId : selectedProfileId
    }

    init(targetKg: Double) { _targetKg = State(initialValue: max(0, targetKg)) }

    var body: some View {
        Form {
            if NoopVisualStyle.skin == .forge {
                // New design: the answer first, the setup under it.
                Section {
                    VStack(spacing: NoopMetrics.space1) {
                        Text(TrainingPreferences.formattedWeight(targetKg, unit: weightUnit))
                            .font(StrandFont.rounded(44, weight: .bold).monospacedDigit())
                            .foregroundStyle(StrandPalette.textPrimary)
                        if let loading {
                            Text("Achievable \(TrainingPreferences.formattedWeight(loading.achievableTotalKg, unit: weightUnit))")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
                loadSection
            }
            Section("Equipment profiles") {
                ForEach(profiles) { profile in
                    Button {
                        load(profile)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                Text("\(profile.platesKg.count) plate sizes · \(TrainingPreferences.formattedWeight(profile.barKg, unit: weightUnit)) bar")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                            Spacer()
                            if activeSelectedProfileId == profile.id.uuidString {
                                Image(systemName: "checkmark").foregroundStyle(StrandPalette.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: deleteProfiles)
                TextField("Profile name", text: $profileName)
                Button("Save current setup") { saveCurrentProfile() }
                    .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("Target") {
                HStack {
                    Text("Total weight")
                    Spacer()
                    TextField(weightUnit.symbol, value: displayBinding($targetKg), format: .number.precision(.fractionLength(0...2)))
                        .multilineTextAlignment(.trailing).frame(width: 90)
                    Text(weightUnit.symbol).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Bar")
                    Spacer()
                    TextField(weightUnit.symbol, value: barDisplayBinding, format: .number.precision(.fractionLength(0...2)))
                        .multilineTextAlignment(.trailing).frame(width: 90)
                    Text(weightUnit.symbol).foregroundStyle(.secondary)
                }
            }
            Section("Available plates") {
                ForEach(standardPlates, id: \.self) { plate in
                    Toggle(TrainingPreferences.formattedWeight(plate, unit: weightUnit),
                           isOn: Binding(get: { available.contains(plate) },
                                         set: { setPlate(plate, enabled: $0) }))
                }
            }
            if NoopVisualStyle.skin != .forge { loadSection }
        }
        .forgeListBackground()
        .navigationTitle(Text("Plate calculator"))
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private var loadSection: some View {
            Section("Load each side") {
                if let loading {
                    if loading.platesPerSideKg.isEmpty {
                        Text("Bar only").foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(Array(loading.platesPerSideKg.enumerated()), id: \.offset) { _, plate in
                                    Text(TrainingPreferences.displayWeight(plate, unit: weightUnit)
                                        .formatted(.number.precision(.fractionLength(0...2))))
                                        .font(StrandFont.subhead.weight(.bold)).foregroundStyle(.white)
                                        .frame(width: plate >= 20 ? 58 : plate >= 10 ? 50 : 42,
                                               height: plate >= 20 ? 72 : plate >= 10 ? 62 : 52)
                                        .background(StrandPalette.accent, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }.padding(.vertical, 4)
                        }
                        .scrollIndicators(.hidden)
                    }
                    LabeledContent("Achievable", value: TrainingPreferences.formattedWeight(loading.achievableTotalKg, unit: weightUnit))
                    if loading.remainderKg > 0.001 {
                        Label("\(TrainingPreferences.formattedWeight(loading.remainderKg, unit: weightUnit)) cannot be loaded with this equipment.",
                              systemImage: "info.circle")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                } else {
                    Text("The target must be at least the bar weight.").foregroundStyle(.secondary)
                }
            }
    }

    private var standardPlates: [Double] {
        if weightUnit == .pounds {
            return [55.0, 45, 35, 25, 10, 5, 2.5].map {
                $0 / UnitFormatter.poundsPerKilogram
            }
        }
        return [25.0, 20, 15, 10, 5, 2.5, 1.25, 1, 0.5]
    }
    private var available: [Double] {
        activeAvailableRaw.split(separator: ",").compactMap { Double($0) }.filter { $0 > 0 }.sorted(by: >)
    }
    private var loading: PlateLoading? {
        PlateCalculator.loading(totalKg: targetKg, barKg: activeBarKg, availablePairsKg: available)
    }
    private func setPlate(_ plate: Double, enabled: Bool) {
        var values = Set(available)
        if enabled { values.insert(plate) } else { values.remove(plate) }
        setActiveAvailable(values.sorted(by: >).map { String($0) }.joined(separator: ","))
    }

    private var profiles: [TrainingEquipmentProfile] {
        guard let data = activeProfilesRaw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([TrainingEquipmentProfile].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func load(_ profile: TrainingEquipmentProfile) {
        setActiveBarKg(profile.barKg)
        setActiveAvailable(profile.platesKg.sorted(by: >).map { String($0) }.joined(separator: ","))
        setActiveSelectedProfileId(profile.id.uuidString)
        profileName = profile.name
    }

    private func saveCurrentProfile() {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var values = profiles
        if let index = values.firstIndex(where: {
            $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            values[index].name = name
            values[index].barKg = activeBarKg
            values[index].platesKg = available
            setActiveSelectedProfileId(values[index].id.uuidString)
        } else {
            let profile = TrainingEquipmentProfile(id: UUID(), name: name, barKg: activeBarKg,
                                                   platesKg: available)
            values.append(profile)
            setActiveSelectedProfileId(profile.id.uuidString)
        }
        if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) {
            setActiveProfilesRaw(text)
        }
    }

    private func deleteProfiles(at offsets: IndexSet) {
        var values = profiles
        let removed = offsets.compactMap { values.indices.contains($0) ? values[$0].id.uuidString : nil }
        values.remove(atOffsets: offsets)
        if removed.contains(activeSelectedProfileId) { setActiveSelectedProfileId("") }
        if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) {
            setActiveProfilesRaw(text)
        }
    }

    private var barDisplayBinding: Binding<Double> {
        Binding(get: { TrainingPreferences.displayWeight(activeBarKg, unit: weightUnit) },
                set: { setActiveBarKg(TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit)) })
    }

    private func displayBinding(_ kilograms: Binding<Double>) -> Binding<Double> {
        Binding(get: { TrainingPreferences.displayWeight(kilograms.wrappedValue, unit: weightUnit) },
                set: { kilograms.wrappedValue = TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit) })
    }

    private func setActiveBarKg(_ value: Double) {
        if weightUnit == .pounds { imperialBarKg = value } else { barKg = value }
    }
    private func setActiveAvailable(_ value: String) {
        if weightUnit == .pounds { imperialAvailableRaw = value } else { availableRaw = value }
    }
    private func setActiveProfilesRaw(_ value: String) {
        if weightUnit == .pounds { imperialProfilesRaw = value } else { profilesRaw = value }
    }
    private func setActiveSelectedProfileId(_ value: String) {
        if weightUnit == .pounds { imperialSelectedProfileId = value } else { selectedProfileId = value }
    }
}
