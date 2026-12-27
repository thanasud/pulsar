import SwiftUI
import StrandAnalytics
import StrandDesign
import StrandTraining
import StrandWatchLink

// MARK: - WatchTrainingView — page 3: training without the phone
//
// What is planned today, the wearer's routines (read only: they are edited on the phone), cardio sports
// and a free strength session, all of which run on the watch alone and reach the phone afterwards. While
// the phone runs its own strength logger, the page is that session's companion instead (heart rate from
// the wrist, "set done" and pause sent to the phone).
//
// A running session and its summary sit in a full-screen cover above the list, so the crown and the
// pages belong to the workout and the deck cannot be scrolled away by accident.
struct WatchTrainingView: View {
    @Environment(WatchLink.self) private var link
    @Environment(WatchWorkoutSession.self) private var workout

    /// Demo screenshots only: the page the list opens on ("cardio", "strength" or a sport id).
    var demoAnchor: String? = nil
    @State private var selection: String?
    @State private var compact = false
    @State private var addingWorkout = false

    private var strength: WatchStrengthSessionModel { .shared }
    private var launcher: WatchTrainingLauncher { .shared }

    var body: some View {
        // Read here, inside body, so Observation re-renders the page when a session starts or ends.
        let isLive = launcher.hasSessionOnScreen
        Group {
            if isPhoneRequested {
                WatchPhoneHeartRateView()
            } else if isCompanion {
                WatchWorkoutView()
            } else {
                list
            }
        }
        .navigationTitle(isCompanion ? Text("Training") : Text(verbatim: ""))
        .fullScreenCover(isPresented: liveCover(isLive)) {
            WatchLiveSessionHost(strength: strength)
        }
        .onAppear { launcher.wantsTrainingPage = false }
    }

    private var isCompanion: Bool {
        link.strengthWorkout?.isRunning == true || workout.descriptor?.purpose == .companion
    }

    /// The phone started a session for its own heart-rate readout (`WatchPhoneHeartRateView`).
    private var isPhoneRequested: Bool { workout.descriptor?.purpose == .phoneRequested && workout.isBusy }

    /// The session drives the cover. A running session cannot be swiped away; the system close button
    /// on a summary does what its Done button does, so the cover and the session never disagree (a
    /// `.constant` binding left the X doing nothing).
    private func liveCover(_ isLive: Bool) -> Binding<Bool> {
        Binding(get: { isLive }, set: { presented in
            guard !presented else { return }
            if strength.finished != nil {
                strength.closeSummary()
            } else if workout.result?.descriptor.purpose == .cardio {
                workout.reset()
            }
        })
    }

    /// The workout list as Apple's Workout app shows it on watchOS 26: one workout per screen, its symbol
    /// large over a glow in its colour, Start at the bottom. The crown turns from one to the next; past
    /// the last it goes on to the app's other pages. Planned today comes first, then the wearer's sports
    /// (used last first), then strength.
    ///
    /// Two layers. Below, the rows (symbol and name): what the crown and a finger move, always the same
    /// height. Above, the page of the row in the middle, which steps aside while the list moves. The rows used
    /// to grow into the pages themselves, so the whole list changed its height at every start and stop: turned
    /// click by click, it lost its place and went back to today's plan before anything could be chosen.
    private var list: some View {
        let items = pickerItems
        let shown = items.first { $0.id == selection } ?? items.first
        return GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let full = CGSize(width: proxy.size.width + insets.leading + insets.trailing,
                              height: proxy.size.height + insets.top + insets.bottom)
            ZStack {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            WatchPickerRow(item: item)
                                .frame(width: full.width, height: WatchPickerRow.height)
                                .contentShape(Rectangle())
                                .onTapGesture { choose(item, shown: shown) }
                                .id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                // The first and the last row reach the middle of the screen too.
                .contentMargins(.vertical, max(0, (full.height - WatchPickerRow.height) / 2), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                .scrollPosition(id: $selection, anchor: .center)
                .scrollIndicators(.hidden)
                .modifier(WatchPickerCompactOnScroll(compact: $compact))
                .accessibilityHidden(true)
                if let shown {
                    WatchPickerPage(item: shown, topInset: insets.top, start: { start(shown) },
                                    move: { step in move(step, from: shown, in: items) }) {
                        leadingButton(shown)
                    } trailing: {
                        trailingButton(shown)
                    }
                    .frame(width: full.width, height: full.height)
                    .scaleEffect(compact ? 0.7 : 1)
                    .opacity(compact ? 0 : 1)
                    .allowsHitTesting(!compact)
                }
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
        }
        .onAppear {
            if selection == nil, let demoAnchor {
                selection = anchorId(demoAnchor == "moving" ? "hike" : demoAnchor, in: items)
                compact = demoAnchor == "moving"
            }
            // Held from the start: without a choice of its own the page followed whatever came first, so a plan
            // arriving from the phone changed the workout under the finger just before Start.
            if selection == nil { selection = items.first?.id }
        }
        .onChange(of: items.map(\.id)) { old, new in
            // The chosen workout is gone (done, or taken off on the phone): the one now in its place.
            guard let chosen = selection, !new.contains(chosen) else { return }
            let index = min(old.firstIndex(of: chosen) ?? 0, max(0, new.count - 1))
            selection = new.indices.contains(index) ? new[index] : nil
        }
        // A list replaced while it moves never reports that it stopped, and came back without its page.
        .onDisappear { compact = false }
        .navigationDestination(isPresented: $addingWorkout) { WatchAddWorkoutView() }
        .toolbar {
            // The views and the goal of the workout on screen; gone while the list moves.
            if !compact, let sport = sport(of: shown) {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { WatchSportViewsSheet(sport: sport) } label: {
                        Image(systemName: "rectangle.stack")
                    }
                    .accessibilityLabel(Text("Views"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { WatchSportGoalSheet(sport: sport) } label: {
                        Image(systemName: "target")
                    }
                    .accessibilityLabel(Text("Goal"))
                }
            }
        }
    }

    /// A tapped row opens: the one in the middle at once, another one after the list has brought it there. While
    /// a page covers the rows, a tap beside its buttons does nothing.
    private func choose(_ item: WatchPickerItem, shown: WatchPickerItem?) {
        guard compact else { return }
        withAnimation(.snappy(duration: 0.3)) {
            if item.id == shown?.id { compact = false } else { selection = item.id }
        }
    }

    /// The way through the list for VoiceOver, one workout per swipe, and for a finger that starts on the buttons.
    private func move(_ step: Int, from item: WatchPickerItem, in items: [WatchPickerItem]) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let target = min(max(index + step, 0), items.count - 1)
        guard target != index else { return }
        withAnimation(.snappy(duration: 0.3)) { selection = items[target].id }
    }

    private func sport(of item: WatchPickerItem?) -> WatchCardioSport? {
        if case .cardio(let sport)? = item?.kind { return sport }
        return nil
    }

    /// Bottom right: a sport's alerts.
    @ViewBuilder
    private func trailingButton(_ item: WatchPickerItem) -> some View {
        if let sport = sport(of: item) {
            NavigationLink { WatchSportAlertsSheet(sport: sport) } label: {
                WatchPickerSideButton(symbol: "bell.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Alerts"))
        } else {
            Color.clear.frame(width: WatchPickerSideButton.size, height: WatchPickerSideButton.size)
        }
    }

    private var pickerItems: [WatchPickerItem] {
        var items: [WatchPickerItem] = []
        for planned in WatchTrainingLauncher.planned(bundle: link.bundle, pack: link.trainingPack) {
            let time = planned.at.map { $0.formatted(date: .omitted, time: .shortened) }
            let subtitle = time.map { String(localized: "Planned · \($0)") } ?? String(localized: "Planned today")
            switch planned.target {
            case .routine(let routine):
                items.append(.init(id: "planned-" + planned.id, title: planned.title, subtitle: subtitle,
                                   symbol: planned.symbol, color: ForgeWatchPalette.training, kind: .routine(routine)))
            case .cardio(let sport):
                items.append(.init(id: "planned-" + planned.id, title: planned.title, subtitle: subtitle,
                                   symbol: sport.symbol, color: ForgeWatchPalette.training, kind: .cardio(sport)))
            case .unavailable:
                items.append(.init(id: "planned-" + planned.id, title: planned.title,
                                   subtitle: String(localized: "Start it on your iPhone"), symbol: planned.symbol,
                                   color: ForgeWatchPalette.secondaryText, kind: .unavailable))
            }
        }
        for session in WatchTrainingLauncher.guidedToday(pack: link.trainingPack) {
            items.append(.init(id: "guided-" + session.id, title: String(localized: "Guided: \(WatchGuidedText.title(session))"),
                               subtitle: String(localized: "\(session.minutes) min · \(WatchGuidedText.effortWord(session.effort))"),
                               symbol: WatchGuidedSessionModel.symbol(session.family),
                               color: ForgeWatchPalette.training, kind: .guided(session)))
        }
        for sport in WatchSportListStore.shared.sports(link) {
            items.append(.init(id: sport.id, title: sport.name,
                               subtitle: sport.isOutdoor ? String(localized: "Outdoor") : String(localized: "Indoor"),
                               symbol: sport.symbol, color: ForgeWatchPalette.training, kind: .cardio(sport)))
        }
        items.append(.init(id: "free", title: String(localized: "Free strength"),
                           subtitle: link.trainingPack == nil
                               ? String(localized: "Open NOOP on your iPhone once to bring your routines.")
                               : String(localized: "Add exercises as you go"),
                           symbol: "figure.strengthtraining.traditional", color: ForgeWatchPalette.training,
                           kind: .free))
        for routine in link.trainingPack?.routines ?? [] {
            items.append(.init(id: "routine-" + routine.id.uuidString, title: routine.title,
                               subtitle: exerciseCountText(routine), symbol: "dumbbell.fill",
                               color: ForgeWatchPalette.training, kind: .routine(routine)))
        }
        // Last, as in Apple's Workout app: put another sport on the list, or take one off.
        items.append(.init(id: "add", title: String(localized: "Add workout"), subtitle: nil, symbol: "plus",
                           color: ForgeWatchPalette.training, kind: .add))
        return items
    }

    private func start(_ item: WatchPickerItem) {
        switch item.kind {
        case .cardio(let sport): launcher.startCardio(sport, outdoor: sport.isOutdoor)
        case .routine(let routine): launcher.startRoutines([routine])
        case .guided(let session): launcher.startGuided(session)
        case .free: launcher.startFree()
        case .add: addingWorkout = true
        case .unavailable: break
        }
    }

    /// Bottom left: a sport's media page, a routine's exercises, or on the last page the list to edit. Indoor and outdoor are
    /// separate sports in the list (Treadmill run beside Running), so a sport page has nothing here.
    @ViewBuilder
    private func leadingButton(_ item: WatchPickerItem) -> some View {
        switch item.kind {
        case .cardio(let sport):
            WatchSportMediaButton(sport: sport)
        case .add:
            NavigationLink { WatchEditWorkoutsView() } label: {
                WatchPickerSideButton(symbol: "list.bullet")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Edit workouts"))
        case .routine(let routine):
            NavigationLink { WatchRoutineDetailView(routine: routine) } label: {
                WatchPickerSideButton(symbol: "list.bullet")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Exercises"))
        case .guided(let session):
            NavigationLink { WatchGuidedStepsView(session: session) } label: {
                WatchPickerSideButton(symbol: "list.bullet")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Steps"))
        case .free:
            NavigationLink { WatchStrengthProgressView() } label: {
                WatchPickerSideButton(symbol: "chart.line.uptrend.xyaxis")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Progress"))
        default:
            Color.clear.frame(width: WatchPickerSideButton.size, height: WatchPickerSideButton.size)
        }
    }

    /// The page a demo screenshot opens on.
    private func anchorId(_ anchor: String, in items: [WatchPickerItem]) -> String? {
        switch anchor {
        case "cardio": return items.first { if case .cardio = $0.kind { return !$0.id.hasPrefix("planned-") } else { return false } }?.id
        case "strength": return "free"
        default: return items.first { $0.id == anchor }?.id
        }
    }

    private func exerciseCountText(_ routine: TrainingRoutine) -> String {
        String(localized: "\(routine.exercises.count) exercises")
    }
}

struct WatchRoutineDetailView: View {
    @Environment(WatchLink.self) private var link
    let routine: TrainingRoutine

    var body: some View {
        List {
            Button {
                WatchTrainingLauncher.shared.startRoutines([routine])
            } label: {
                Label("Start", systemImage: "play.fill")
                    .font(ForgeWatchPalette.Font.label)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(ForgeWatchPalette.training.opacity(0.25))
            .foregroundStyle(ForgeWatchPalette.training)
            ForEach(routine.exercises) { planned in
                VStack(alignment: .leading, spacing: 0) {
                    Text(title(planned.exerciseId))
                        .font(ForgeWatchPalette.Font.label)
                        .foregroundStyle(ForgeWatchPalette.primaryText)
                    Text(verbatim: prescription(planned))
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.secondaryText)
                    if planned.supersetId != nil {
                        Text("Superset")
                            .font(ForgeWatchPalette.Font.caption)
                            .foregroundStyle(ForgeWatchPalette.effort)
                    }
                }
            }
            if let notes = routine.notes, !notes.isEmpty {
                Text(notes)
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.tertiaryText)
            }
        }
        .navigationTitle(routine.title)
        .watchCanvas()
    }

    private func title(_ id: String) -> String {
        link.trainingPack?.exercises.first { $0.id == id }.map { ExerciseTitles.title($0) } ?? id
    }

    /// "3 × 8–12 · 60 kg": working sets, the repetition range, the target load when the plan names one.
    private func prescription(_ planned: RoutineExercise) -> String {
        let work = planned.sets.filter { $0.phase == .work && $0.intensifier != .dropSet && $0.intensifier != .restPause }
        var text = "\(work.count)"
        if let low = work.compactMap(\.repsMin).min() {
            let high = work.compactMap(\.repsMax).max() ?? low
            text += high > low ? " × \(low)–\(high)" : " × \(low)"
        } else if let seconds = work.compactMap(\.targetDurationS).max() {
            text += " × \(WatchTrainFormat.clock(TimeInterval(seconds)))"
        }
        if let kg = work.compactMap(\.targetWeightKg).max() {
            let pounds = TrainingWeightDisplay.isPounds(link.trainingPack?.settings.weightUnit ?? "kg")
            text += " · \(WatchTrainFormat.weightValue(kg, pounds: pounds)) \(WatchTrainFormat.weightUnit(pounds: pounds))"
        }
        return text
    }
}

// MARK: - The running session's cover

struct WatchLiveSessionHost: View {
    let strength: WatchStrengthSessionModel
    @Environment(WatchWorkoutSession.self) private var workout

    var body: some View {
        // A new stack per state, so a page pushed during the session (End, Add exercise) is gone once
        // the summary shows.
        NavigationStack { content }
            .id(stateKey)
    }

    @ViewBuilder private var content: some View {
        if let finished = strength.finished {
            WatchStrengthSummaryView(model: strength, workout: finished)
        } else if strength.draft != nil {
            WatchStrengthSessionView(model: strength)
        } else if let result = workout.result, result.descriptor.purpose == .cardio {
            WatchCardioSummaryView(result: result)
        } else if WatchGuidedSessionModel.shared.isFollowing(workout) {
            WatchGuidedLiveView()
        } else {
            WatchCardioLiveView()
        }
    }

    private var stateKey: String {
        if strength.finished != nil { return "strength-summary" }
        if strength.draft != nil { return "strength" }
        if workout.result?.descriptor.purpose == .cardio { return "cardio-summary" }
        if WatchGuidedSessionModel.shared.isFollowing(workout) { return "guided" }
        return "cardio"
    }
}

// MARK: - Demo

#if DEBUG
/// DEBUG-only: a believable training pack when none has synced, and the screenshot screens
/// `training`, `cardio`, `strength`, `rest` and `summary`.
enum WatchTrainingDemo {
    /// Where WatchLink reads the training pack from.
    private static var packURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("training-pack.json")
    }

    static func seedIfNeeded() {
        // Simulator only, as the Today demo: on a real watch a Debug build wrote a demo pack before the
        // phone had sent the wearer's own routines.
        #if targetEnvironment(simulator)
        guard !FileManager.default.fileExists(atPath: packURL.path)
            || ProcessInfo.processInfo.environment["NOOP_DEMO_SCREEN"] != nil else { return }
        let content = Content.make()
        guard let data = try? WatchLinkCoder.encode(WatchEnvelope(kind: WatchTrainingPack.kind,
                                                                   payload: content.pack.stamped()))
        else { return }
        try? data.write(to: packURL, options: .atomic)
        #endif
    }

    static func view(for key: String) -> AnyView? {
        switch key {
        case "training":
            return AnyView(NavigationStack { WatchTrainingView() })
        case "sport-views", "sport-goal", "sport-alerts":
            guard let sport = WatchCardioSport.builtIn.first else { return nil }
            return AnyView(NavigationStack {
                switch key {
                case "sport-views": WatchSportViewsSheet(sport: sport)
                case "sport-goal": WatchSportGoalSheet(sport: sport)
                default: WatchSportAlertsSheet(sport: sport)
                }
            })
        case "picker-add":
            return AnyView(NavigationStack { WatchTrainingView(demoAnchor: "add") })
        case "picker-moving":
            return AnyView(NavigationStack { WatchTrainingView(demoAnchor: "moving") })
        case "picker-cardio":
            return AnyView(NavigationStack { WatchTrainingView(demoAnchor: "cardio") })
        case "add-workout":
            return AnyView(NavigationStack { WatchAddWorkoutView() })
        case "edit-workouts":
            return AnyView(NavigationStack { WatchEditWorkoutsView() })
        case let key where key.hasPrefix("picker-sport-"):
            return AnyView(NavigationStack { WatchTrainingView(demoAnchor: String(key.dropFirst(13))) })
        case "picker-strength":
            return AnyView(NavigationStack { WatchTrainingView(demoAnchor: "strength") })
        case "cardio":
            return AnyView(WatchCardioMetricsPage().environment(WatchWorkoutSession.demo()))
        case "zones":
            return AnyView(WatchZonesPage().environment(WatchWorkoutSession.demo()).environment(WatchLink.shared))
        case "pace":
            return AnyView(WatchPacePage().environment(WatchWorkoutSession.demo()))
        case "music":
            return AnyView(WatchNowPlayingPage())
        case "split":
            let session = WatchWorkoutSession.demo()
            return AnyView(WatchSplitCard(split: session.splits.last ?? WatchSplit(index: 1, duration: 300)))
        case "strength":
            let content = Content.make()
            return AnyView(NavigationStack { WatchStrengthLoggerPage(model: content.strengthModel(resting: false)) }
                .environment(WatchWorkoutSession.demo()))
        case "rest":
            let content = Content.make()
            return AnyView(NavigationStack { WatchStrengthLoggerPage(model: content.strengthModel(resting: true)) }
                .environment(WatchWorkoutSession.demo()))
        case "rest-over":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthLoggerPage(model: content.strengthModel(resting: true, exerciseDone: true))
            }.environment(WatchWorkoutSession.demo()))
        case "set-effort":
            let content = Content.make()
            let model = content.strengthModel(resting: true)
            model.demoAskEffort(.init(exercise: 0, set: 1))
            return AnyView(NavigationStack { WatchStrengthLoggerPage(model: model) }
                .environment(WatchWorkoutSession.demo()))
        case "keypad":
            return AnyView(NavigationStack {
                WatchNumberPad(title: "kg", initial: 77.5, allowsDecimal: true, onDone: { _ in })
            })
        case "progress":
            return AnyView(NavigationStack { WatchStrengthProgressView() }.environment(WatchLink.shared))
        case "exercise-progress":
            return AnyView(NavigationStack { WatchExerciseProgressView(exerciseId: "exdb:0025") }
                .environment(WatchLink.shared))
        case "strength-many":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthLoggerPage(model: content.strengthModel(resting: false, many: true))
            }.environment(WatchWorkoutSession.demo()))
        case "strength-heavy":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthLoggerPage(model: content.strengthModel(resting: false, heavy: true))
            }.environment(WatchWorkoutSession.demo()))
        case "instructions":
            let content = Content.make()
            guard let definition = content.exercises.first(where: { !ExerciseInstructions.steps($0).isEmpty }) else { return nil }
            return AnyView(NavigationStack { WatchExerciseInstructionsView(definition: definition) })
        case "routine":
            let content = Content.make()
            return AnyView(NavigationStack { WatchRoutineDetailView(routine: content.push) }
                .environment(WatchLink.shared))
        case "cardio-start":
            guard let sport = WatchCardioSport.builtIn.first else { return nil }
            return AnyView(NavigationStack { WatchCardioStartView(sport: sport) }
                .environment(WatchWorkoutSession.demo()))
        case "exercises":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthExerciseListPage(model: content.strengthModel(resting: false), onSelect: {})
            }.environment(WatchLink.shared))
        case "media":
            let content = Content.make()
            return AnyView(NavigationStack { WatchStrengthMediaPage(model: content.strengthModel(resting: false)) }
                .environment(WatchLink.shared))
        case "strength-controls":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthControlsPage(model: content.strengthModel(resting: false), onAction: {})
            }.environment(WatchWorkoutSession.demo()).environment(WatchLink.shared))
        case "finish":
            let content = Content.make()
            return AnyView(NavigationStack { WatchStrengthFinishView(model: content.strengthModel(resting: false)) }
                .environment(WatchWorkoutSession.demo()).environment(WatchLink.shared))
        case "summary":
            let content = Content.make()
            return AnyView(NavigationStack {
                WatchStrengthSummaryView(model: content.finishedModel(), workout: content.history[0])
            })
        case "cardio-summary":
            let session = WatchWorkoutSession.demo(result: true)
            return session.result.map { result in
                AnyView(NavigationStack { WatchCardioSummaryView(result: result) }.environment(session)
                    .environment(WatchLink.shared))
            }
        default:
            return nil
        }
    }

    /// The demo routines, exercises and history, built from the bundled catalogue's ids.
    struct Content {
        var pack: WatchTrainingPack
        var exercises: [TrainingExercise]
        var history: [NativeWorkout]
        var push: TrainingRoutine

        static func make() -> Content {
            let wanted: [(String, String, TrainingMeasurementMode)] = [
                ("exdb:0025", "Barbell Bench Press", .weightReps),
                ("exdb:0314", "Dumbbell Incline Bench Press", .weightReps),
                ("exdb:0334", "Dumbbell Lateral Raise", .weightReps),
                ("exdb:0201", "Cable Pushdown", .weightReps),
                ("exdb:0032", "Barbell Deadlift", .weightReps),
                ("exdb:0027", "Barbell Bent Over Row", .weightReps),
                ("exdb:0652", "Pull-Up", .bodyweightReps),
                ("exdb:0043", "Barbell Full Squat", .weightReps),
                ("exdb:0336", "Dumbbell Lunge", .weightReps),
            ]
            let catalog = Dictionary(BundledExerciseCatalog.exercises.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
            let exercises = wanted.map { id, title, mode in catalog[id] ?? TrainingExercise(id: id, title: title, mode: mode) }

            func work(_ count: Int, kg: Double?, reps: ClosedRange<Int>) -> [RoutineSetPlan] {
                (0..<count).map { _ in RoutineSetPlan(targetWeightKg: kg, repsMin: reps.lowerBound, repsMax: reps.upperBound) }
            }
            let superset = UUID()
            let push = TrainingRoutine(title: "Push A", exercises: [
                RoutineExercise(exerciseId: "exdb:0025",
                                sets: [RoutineSetPlan(phase: .warmup, targetWeightKg: 40, repsMin: 8, repsMax: 8)]
                                    + work(3, kg: nil, reps: 6...8), restSeconds: 150, warmupRestSeconds: 60),
                RoutineExercise(exerciseId: "exdb:0314", sets: work(3, kg: nil, reps: 8...10), restSeconds: 120),
                RoutineExercise(exerciseId: "exdb:0334", sets: work(3, kg: 8, reps: 12...15), restSeconds: 60,
                                supersetId: superset),
                RoutineExercise(exerciseId: "exdb:0201", sets: work(3, kg: 25, reps: 10...12), restSeconds: 60,
                                supersetId: superset),
            ])
            let pull = TrainingRoutine(title: "Pull A", exercises: [
                RoutineExercise(exerciseId: "exdb:0032", sets: work(3, kg: 120, reps: 5...5), restSeconds: 180),
                RoutineExercise(exerciseId: "exdb:0027", sets: work(3, kg: 70, reps: 8...10), restSeconds: 120),
                RoutineExercise(exerciseId: "exdb:0652", sets: work(3, kg: nil, reps: 6...10), restSeconds: 120),
            ])
            let legs = TrainingRoutine(title: "Legs", exercises: [
                RoutineExercise(exerciseId: "exdb:0043", sets: work(4, kg: 100, reps: 5...5), restSeconds: 180),
                RoutineExercise(exerciseId: "exdb:0336", sets: work(3, kg: 16, reps: 10...12), restSeconds: 90),
            ])

            let start = Int(Date().addingTimeInterval(-6 * 86_400).timeIntervalSince1970)
            func done(_ id: String, _ sets: [(Double?, Int)]) -> NativeWorkoutExercise {
                NativeWorkoutExercise(exerciseId: id, sets: sets.enumerated().map { index, value in
                    NativeWorkoutSet(index: index, weightKg: value.0, reps: value.1, isCompleted: true)
                })
            }
            let lastPush = NativeWorkout(
                id: UUID(), title: "Push A", startedAt: start, endedAt: start + 3_900,
                plannedDay: WatchWrite.dayKey(for: Date(timeIntervalSince1970: TimeInterval(start))),
                routineIds: [push.id], exercises: [
                    done("exdb:0025", [(40, 8), (77.5, 8), (77.5, 7), (77.5, 6)]),
                    done("exdb:0314", [(26, 10), (26, 9), (26, 8)]),
                    done("exdb:0334", [(8, 15), (8, 14), (8, 12)]),
                    done("exdb:0201", [(25, 12), (25, 11), (25, 10)]),
                ], tracker: nil, sessionRPE: 8)
            let lastPull = NativeWorkout(
                id: UUID(), title: "Pull A", startedAt: start + 2 * 86_400, endedAt: start + 2 * 86_400 + 3_600,
                plannedDay: WatchWrite.dayKey(for: Date(timeIntervalSince1970: TimeInterval(start + 2 * 86_400))),
                routineIds: [pull.id], exercises: [
                    done("exdb:0032", [(120, 5), (120, 5), (120, 5)]),
                    done("exdb:0027", [(70, 10), (70, 9), (70, 8)]),
                    done("exdb:0652", [(nil, 9), (nil, 8), (nil, 7)]),
                ], tracker: nil)

            // The phone sends every sport it knows; a few beyond the built-in list stand in for that here.
            let extra: [(String, String, String, UInt)] = [
                ("swim", "Pool swim", "figure.pool.swim", 46), ("yoga", "Yoga", "figure.yoga", 57),
                ("pilates", "Pilates", "figure.pilates", 66), ("dance", "Dancing", "figure.dance", 77),
                ("climb", "Climbing", "figure.climbing", 9), ("tennis", "Tennis", "figure.tennis", 48),
                ("soccer", "Soccer", "figure.indoor.soccer", 41), ("ski", "Skiing", "figure.skiing.downhill", 61),
                ("stairs", "Stair climber", "figure.stair.stepper", 44), ("box", "Boxing", "figure.boxing", 8),
            ]
            let sports = (WatchCardioSport.builtIn + extra.map {
                WatchCardioSport(id: $0.0, name: $0.1, symbol: $0.2, activityTypeRaw: $0.3, isOutdoor: false,
                                 tracksDistance: false)
            }).map {
                WatchTrainingPack.CardioSport(id: $0.id, name: $0.name, symbol: $0.symbol,
                                              activityTypeRaw: $0.activityTypeRaw, isOutdoor: $0.isOutdoor,
                                              tracksDistance: $0.tracksDistance)
            }
            // Eight earlier weeks of push and pull, slowly heavier, so records and progress have a line.
            let earlier: [NativeWorkout] = (1...8).map { week in
                let ts = start - week * 7 * 86_400
                let step = Double(8 - week)
                return NativeWorkout(
                    id: UUID(), title: "Push A", startedAt: ts, endedAt: ts + 3_600,
                    plannedDay: WatchWrite.dayKey(for: Date(timeIntervalSince1970: TimeInterval(ts))),
                    routineIds: [push.id], exercises: [
                        done("exdb:0025", [(40, 8), (65 + step * 1.5, 8), (65 + step * 1.5, 7)]),
                        done("exdb:0314", [(20 + step, 10), (20 + step, 9)]),
                        done("exdb:0032", [(100 + step * 2.5, 5), (100 + step * 2.5, 5)]),
                    ], tracker: nil)
            }
            let progress = WatchStrengthProgress.build(
                workouts: [lastPush, lastPull] + earlier, definitions: exercises,
                exerciseIds: Set(exercises.map(\.id)), now: Date(timeIntervalSince1970: TimeInterval(start + 3 * 86_400)),
                oneRepMax: LiftMetrics.estimatedOneRepMaxKg)
            let pack = WatchTrainingPack(
                revision: "", routines: [push, pull, legs], exercises: exercises, history: [lastPush, lastPull],
                plannedRoutineIds: [push.id],
                settings: .init(weightUnit: "kg", defaultRestSeconds: 120, autoStartRest: true),
                cardioSports: sports, progress: progress)
            return Content(pack: pack, exercises: exercises, history: [lastPush, lastPull], push: push)
        }

        /// Push A under way: the warm-up and the first bench set done, optionally resting.
        /// With `exerciseDone`, every bench set is done and the rest has just run out, so the next exercise
        /// is up.
        /// `heavy` puts 102.5 kg × 12 on the open set, the widest numbers the card has to fit.
        func strengthModel(resting: Bool, exerciseDone: Bool = false, heavy: Bool = false,
                           many: Bool = false) -> WatchStrengthSessionModel {
            let defs = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let now = Int(Date().timeIntervalSince1970)
            var draft = NativeWorkoutEngine.draft(title: push.title, day: WatchWrite.dayKey(for: Date()),
                                                  startTs: now - 900, routines: [push], exerciseDefinitions: defs)
            NativeWorkoutEngine.prefillLastPerformance(&draft, history: history)
            draft.exercises[0].sets[0].isCompleted = true
            draft.exercises[0].sets[1].isCompleted = true
            draft.exercises[0].sets[1].weightKg = 80
            draft.cursor = ActiveExerciseCursor(exerciseId: draft.exercises[0].id, setId: draft.exercises[0].sets[2].id)
            if many {
                // Nine sets, six done: the dot row has to slide.
                for _ in 0..<5 { try? NativeWorkoutEngine.appendSet(to: draft.exercises[0].id, in: &draft) }
                for i in 0..<6 { draft.exercises[0].sets[i].isCompleted = true }
                draft.cursor = ActiveExerciseCursor(exerciseId: draft.exercises[0].id, setId: draft.exercises[0].sets[6].id)
            }
            if heavy {
                draft.exercises[0].sets[2].weightKg = 102.5
                draft.exercises[0].sets[2].reps = 12
            }
            if exerciseDone {
                for i in draft.exercises[0].sets.indices { draft.exercises[0].sets[i].isCompleted = true }
            }
            if resting {
                draft.timer = WorkoutTimerState(kind: .rest, exerciseId: draft.exercises[0].id,
                                                setId: draft.exercises[0].sets[1].id,
                                                startedAtTs: exerciseDone ? now - 120 : now - 55,
                                                endsAtTs: exerciseDone ? now - 1 : now + 95)
            }
            return WatchStrengthSessionModel.demo(draft: draft, definitions: exercises, history: history)
        }

        func finishedModel() -> WatchStrengthSessionModel {
            WatchStrengthSessionModel.demoFinished(history[0], definitions: exercises)
        }
    }
}
#endif
