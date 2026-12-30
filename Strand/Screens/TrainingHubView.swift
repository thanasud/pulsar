import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandTraining
import WhoopStore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// Native training home inspired by OpenGym's useful structure while keeping NOOP's own visual system,
/// source provenance, analytics and data model. No OpenGym source, strings or assets are included.
struct TrainingHubView: View {
    // Deliberately not `AppModel`: it republishes on every heart-rate tick, and this screen's body is the
    // most expensive in the app. The session controller changes only when a session starts or ends.
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var repo: Repository
    @StateObject private var model: TrainingHubModel
    @State private var showingStarterPlans = false
    /// The page's own title has scrolled up under the floating back button (new design, iOS).
    @State private var headerUnderBar = false
    @State private var showingStart = false
    @State private var showingSchedule = false
    @State private var showingLibrary = false
    @State private var showingPlanImporter = false
    @State private var showingHistoryImporter = false
    @State private var showingOpenGymImporter = false
    @State private var showingPastWorkout = false
    @State private var editingDay: TrainingDaySelection?
    @State private var editingRoutine: RoutineEditorRequest?
    @State private var editingProgram: TrainingProgram?
    /// The plan to open after the builder or a template saved one, by id: a plan is read from
    /// the model so the page always shows the stored plan rather than a copy taken at save time.
    @State private var openProgramId: OpenedProgram?
    @State private var previewRoutine: TrainingRoutine?
    @State private var showingAddRoutineSheet = false
    @State private var showingPlanBuilder = false
    @State private var showingTemplates = false
    @State private var routineActionsFor: TrainingRoutine?
    #if os(iOS)
    @UnobservedAppModel private var appModel: AppModel
    @State private var importingFiles = false
    @State private var fileImportSummary: ForgeWorkoutImport.Summary?
    /// The iPhone's training pages each draw one part (`ForgePlanContent`) inside a page of their own; the sheets,
    /// importers and alerts stay here. nil draws the whole screen, as on the Mac.
    private let part: ForgePlanPart?
    /// The days already trained this week, for the Plan tab's week.
    private let trainedDays: Set<String>
    #endif
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue

    #if os(iOS)
    init(part: ForgePlanPart? = nil, model: TrainingHubModel? = nil, trainedDays: Set<String> = []) {
        self.part = part
        self.trainedDays = trainedDays
        _model = StateObject(wrappedValue: model ?? TrainingHubModel())
    }
    #else
    init() { _model = StateObject(wrappedValue: TrainingHubModel()) }
    #endif

    var body: some View {
        // The plan and routine sheets hang off wrappers rather than one chain: with string extraction
        // on, the type checker gives up on a modifier chain this long, and these screens are a layer
        // of their own anyway.
        routineSheets
    }

    private var routineSheets: some View {
        planSheets
        .sheet(item: $routineActionsFor) { routine in
            NavigationStack {
                RoutineActionsSheet(
                    routine: routine,
                    onPreview: { previewRoutine = routine },
                    onEdit: { editingRoutine = .existing(routine) },
                    onDuplicate: { Task { await model.duplicateRoutine(routine, repo: repo) } })
            }
        }
        .sheet(item: $previewRoutine) { routine in
            NavigationStack {
                TrainingRoutinePreviewView(routine: routine, exercises: model.exerciseById,
                    weekdays: RoutineEditing.weekdays(of: routine.id, in: model.plan.schedule),
                    onEdit: { editingRoutine = .existing(routine) },
                    onDuplicate: { Task { await model.duplicateRoutine(routine, repo: repo) } }) {
                    previewRoutine = nil
                    start([routine])
                }
            }
        }
        .sheet(isPresented: $showingPastWorkout) {
            NavigationStack {
                PastWorkoutStartView(routines: model.plan.routines, trackers: model.trackers) {
                    routines, tracker, date, duration in
                    showingPastWorkout = false
                    Task {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        await session.startRetrospective(routines: routines, tracker: tracker,
                                                         date: date, durationS: duration)
                    }
                }
            }
        }
    }

    private var planSheets: some View {
        importSheets
        .sheet(isPresented: $showingPlanBuilder) {
            NavigationStack {
                TrainingPlanBuilderView(model: model) { saved in openProgramId = .init(id: saved.id) }
                    .environmentObject(repo)
            }
        }
        .sheet(isPresented: $showingTemplates) {
            NavigationStack {
                TrainingTemplateListView(model: model) { saved in openProgramId = .init(id: saved.id) }
                    .environmentObject(repo)
            }
        }
        .sheet(item: $openProgramId) { opened in
            NavigationStack {
                if let program = model.program(opened.id) {
                    TrainingProgramDetailView(program: program, model: model,
                                              presentedAsSheet: true)
                        .environmentObject(repo)
                }
            }
        }
        .sheet(item: $editingProgram) { program in
            NavigationStack {
                TrainingProgramEditorView(program: program) { updated in
                    Task { await model.saveProgram(updated, repo: repo) }
                }
            }
        }
    }

    /// The week belongs to ONE plan. Editing the merged week of several active plans and writing the
    /// result back would move another plan's days into this one.
    private var scheduleEditor: some View {
        let program = model.activeStrengthProgram
        let routines = model.plan.routines.filter { $0.programId == program?.id }
        return NavigationStack {
            TrainingScheduleEditorView(program: program, routines: routines) { schedule in
                Task { await model.saveSchedule(schedule, programId: program?.id, repo: repo) }
            }
        }
    }

    /// The screen's own page, or the one part of it an iPhone page asked for.
    @ViewBuilder private var hubContent: some View {
        #if os(iOS)
        if let part {
            ForgePlanContent(part: part, hub: model, trainedDays: trainedDays, weekDates: weekDates,
                             programs: sortedPrograms, subtitle: planSubtitle, coachContext: coachContext,
                             importing: importingFiles, open: open)
        } else {
            wholePage
        }
        #else
        wholePage
        #endif
    }

    #if os(iOS)
    /// What a row of `ForgePlanContent` opens.
    private func open(_ door: ForgePlanDoor) {
        switch door {
        case .day(let date): editingDay = TrainingDaySelection(date: date)
        case .weeklySchedule: showingSchedule = true
        case .routine(let routine): previewRoutine = routine
        case .newRoutine: editingRoutine = .new(in: model.activeStrengthProgram?.id)
        case .routineTemplate: showingStarterPlans = true
        case .buildProgram: showingPlanBuilder = true
        case .programTemplates: showingTemplates = true
        case .emptyProgram: editingProgram = TrainingProgram(title: "")
        case .sharePlan: exportPlan()
        case .planPDF: exportPlanPDF()
        case .importPlan: showingPlanImporter = true
        case .importHistory: showingHistoryImporter = true
        case .importHevy: Task { await model.prepareHevyImport(repo: repo) }
        case .importOpenGym: showingOpenGymImporter = true
        case .importFiles: importWorkoutFiles()
        }
    }

    private func importWorkoutFiles() {
        guard !importingFiles else { return }
        importingFiles = true
        Task {
            fileImportSummary = await ForgeWorkoutImport.run(repo: repo, model: appModel)
            importingFiles = false
        }
    }
    #endif

    private var wholePage: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: a few tall cards of changing height made the lazy stack's size estimate loop for good.
                VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                    header
                        #if os(iOS)
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < 100 } action: { headerUnderBar = $0 }
                        #endif
                    if !model.loaded {
                        GoalsContextCard(context: .training)
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        // Starting first, then planning, then looking back: the order the tab is used in.
                        startCard
                        GoalsContextCard(context: .training)
                        weekCard
                        plansCard
                        routinesCard
                        #if os(iOS)
                        if forgeHubSkin { forgeDoorsCard }
                        #endif
                        recentCard
                        TrainingActivityHeatmap(days: model.activityDays)
                        // Under the new design the muscle map lives on its own page (Strength › Muscles), reached
                        // from the rows below; a second full map here repeated it (design review 2026-11-28).
                        if !forgeHubSkin { TrainingMuscleMapCard(history: model.resolvedHistory) }
                        analysisCard
                    }
                    DemoScrollBottomAnchor()
                }
                .padding(NoopMetrics.screenPadding)
            }
            #if os(iOS)
            // On the scroll view, not on its content: on the content the fade scrolled away with it and the page ran
            // under the clock and the back button. Under the new design it reaches below the floating back button,
            // which has no bar of its own, once the title has scrolled up there; at rest the title keeps its place
            // (design review 2026-11-28).
            .modifier(StatusBarContentFade(extraTop: NoopVisualStyle.skin == .forge && headerUnderBar ? 52 : 0))
            #endif
            .forgeScreenBackground()
            #if DEBUG
            // Analysis migration required: no. This only lets screenshot QA reach the existing end
            // of the Training view; it does not change stored data, scoring, or invalidation.
            .task { await scrollToDemoBottom(proxy) }
            #endif
        }
        // The new design's head names the page itself, so the bar stays empty.
        .navigationTitle(NoopVisualStyle.skin == .forge ? Text(verbatim: "") : Text("Training"))
    }

    private var hubBody: some View {
        hubContent
        .task(id: "\(repo.refreshSeq)|\(weekStartRaw)") {
            await model.load(repo: repo, session: session, weekStartsOn: weekStart)
        }
        // A finished session changes history; reload once it is over rather than on every refresh during it.
        .onChange(of: session.hasLiveSession) { live in
            guard !live else { return }
            Task { await model.load(repo: repo, session: session, weekStartsOn: weekStart, force: true) }
        }
        // The summary can save a workout's numbers into its routines after the session has ended.
        .onChange(of: session.routinesRevision) { _ in
            Task { await model.load(repo: repo, session: session, weekStartsOn: weekStart, force: true) }
        }
        .sheet(item: $model.historyImportPreview) { preview in
            TrainingHistoryImportPreviewView(preview: preview,
                onCancel: { model.historyImportPreview = nil },
                onImport: { Task { await model.confirmHistoryImport(repo: repo) } })
        }
        .sheet(item: $model.routineImportPreview) { preview in
            TrainingRoutineImportPreviewView(preview: preview, exercises: model.exerciseById,
                onCancel: { model.routineImportPreview = nil },
                onImport: { selected, schedule in
                    Task { await model.confirmRoutineImport(selected, includingSchedule: schedule, repo: repo) }
                })
        }
        .overlay {
            if model.loadingHevyRoutines {
                ProgressView("Loading Hevy routines")
                    .padding(NoopMetrics.screenPadding)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius,
                                                                      style: .continuous))
            }
        }
        .sheet(isPresented: $showingStarterPlans) {
            NavigationStack { starterPlans }
        }
        .workoutSelectionCover(isPresented: $showingStart) {
            StartWorkoutSheet(session: session)
        }
        .sheet(isPresented: $showingSchedule) { scheduleEditor }
    }

    /// The second half of the page's sheets. One chain holding all of them is more than the
    /// type checker will take, especially with string extraction switched on.
    private var importSheets: some View {
        hubBody
        .sheet(isPresented: $showingLibrary) {
            NavigationStack {
                TrainingExerciseLibraryView(
                    exercises: model.exercises,
                    performance: model.performanceHistory,
                    onAddToWorkout: session.strength.map { strength in
                        { exercise in strength.addExercise(exercise) }
                    },
                    onSave: { exercise in
                        Task { await model.saveExercise(exercise, repo: repo) }
                    })
            }
        }
        .sheet(item: $editingDay) { selection in
            NavigationStack {
                TrainingDayEditorView(date: selection.date, plan: model.plan,
                    onSave: { override in Task { await model.saveOverride(override, repo: repo) } },
                    onReset: { day in Task { await model.clearOverride(day: day, repo: repo) } })
            }
        }
        .sheet(item: $editingRoutine) { request in
            NavigationStack {
                RoutineEditorView(routine: request.routine, isNew: request.isNew,
                    weekdays: request.isNew ? [] : model.weekdays(of: request.routine),
                    exercises: model.exercises,
                    programTitle: model.program(request.routine.programId)?.title,
                    onSave: { updated, weekdays in
                        Task { await model.saveRoutine(updated, weekdays: weekdays, repo: repo) }
                    },
                    onDelete: { id in Task { await model.deleteRoutine(id, repo: repo) } })
            }
        }
        .sheet(isPresented: $showingAddRoutineSheet) {
            NavigationStack {
                AddRoutineActionsSheet(
                    onLibrary: { showingLibrary = true },
                    onNewRoutine: { editingRoutine = .new(in: model.activeStrengthProgram?.id) },
                    onBuildPlan: { showingPlanBuilder = true },
                    onTemplates: { showingTemplates = true },
                    onAddRoutine: { showingStarterPlans = true },
                    onShare: { exportPlan() },
                    onExportPDF: { exportPlanPDF() },
                    onImportPlan: { showingPlanImporter = true },
                    onImportHistory: { showingHistoryImporter = true },
                    onImportHevyRoutines: { Task { await model.prepareHevyImport(repo: repo) } },
                    onImportOpenGymPlan: { showingOpenGymImporter = true },
                    onLogPastWorkout: { showingPastWorkout = true })
            }
        }
        .fileImporter(isPresented: $showingPlanImporter, allowedContentTypes: [.json]) { result in
            consume(result) { data in await model.importPlan(data, repo: repo) }
        }
        .fileImporter(isPresented: $showingOpenGymImporter, allowedContentTypes: [.json]) { result in
            consume(result) { data in model.prepareOpenGymImport(data) }
        }
        .fileImporter(isPresented: $showingHistoryImporter,
                      allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            consume(result) { data in model.prepareHistoryImport(data) }
        }
        .alert("Training", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
        #if os(iOS)
        .alert(item: $fileImportSummary) { summary in
            Alert(title: Text(summary.title), message: Text(summary.message), dismissButton: .default(Text("OK")))
        }
        #endif
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if NoopVisualStyle.skin == .forge {
                Text("Plans and exercises")
                    .font(StrandFont.title1)
                    .foregroundStyle(StrandPalette.textPrimary)
            } else {
                SectionHeader("Training", overline: "Plan and log")
            }
            Spacer()
            if let coachContext {
                CoachCardButton(context: coachContext)
            }
        }
    }

    @ViewBuilder
    private var startCard: some View {
        if session.hasLiveSession {
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                        Text("Workout in progress")
                            .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text(session.runningTitle)
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Button { session.present() } label: {
                        Label("Resume workout", systemImage: "play.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, NoopMetrics.space3)
                    }
                    .buttonStyle(.noopProminent).tint(StrandPalette.accent)
                }
            }
        } else {
            TrainingQuickStartCard(strength: strengthEntry, onStartStrength: start, onShowAll: openStart)
        }
    }

    /// Today's plan while part of it is still open, otherwise a freestyle session.
    private var strengthEntry: TrainingQuickStartCard.StrengthEntry {
        let today = model.openRoutines(on: Date())
        return today.isEmpty ? .freestyle : .today(today)
    }

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack {
                SectionHeader("This week", overline: "Schedule")
                Spacer()
                Button("Edit") { showingSchedule = true }
                    .font(StrandFont.subhead.weight(.semibold))
            }
            NoopCard {
                HStack(spacing: 7) {
                    ForEach(Array(weekDates.enumerated()), id: \.offset) { offset, date in
                        let routines = model.routines(on: date)
                        Button { editingDay = TrainingDaySelection(date: date) } label: {
                            VStack(spacing: 6) {
                                Text(date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)))
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                Text(date.formatted(.dateTime.day()))
                                    .font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                                Circle().fill(routines.isEmpty ? StrandPalette.hairline : StrandPalette.accent)
                                    .frame(width: 6, height: 6)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(Calendar.current.isDateInToday(date)
                                ? StrandPalette.accent.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(routines.count) routines")
                    }
                }
            }
        }
    }

    /// The plans the wearer holds. The one being followed is named first and marked, because which
    /// plan is active is the fact that decides what every other training surface shows.
    private var plansCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack {
                SectionHeader("Plans", overline: "Your training")
                Spacer()
                Menu {
                    Button("Build a plan") { showingPlanBuilder = true }
                    Button("Ready-made plans") { showingTemplates = true }
                    Button("Empty plan") { editingProgram = TrainingProgram(title: "") }
                } label: {
                    Label("New plan", systemImage: "plus")
                        .font(StrandFont.subhead.weight(.semibold))
                }
            }
            NoopCard {
                VStack(spacing: NoopMetrics.space2) {
                    ForEach(Array(sortedPrograms.enumerated()), id: \.element.id) { index, program in
                        if index > 0 { Divider().overlay(StrandPalette.hairline) }
                        NavigationLink {
                            TrainingProgramDetailView(program: program, model: model)
                                .environmentObject(repo)
                        } label: {
                            planRow(program)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Followed plans first, then the resting ones by name, so the page opens on what is running.
    private var sortedPrograms: [TrainingProgram] {
        model.programs.sorted {
            $0.isActive == $1.isActive
                ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                : $0.isActive
        }
    }

    private func planRow(_ program: TrainingProgram) -> some View {
        HStack(spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(program.displayName)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                let subtitle = planSubtitle(program)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Spacer(minLength: 8)
            if program.isActive {
                Text("Following").font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.accent)
            }
            Image(systemName: "chevron.right").font(.footnote.bold())
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .contentShape(Rectangle())
    }

    private func planSubtitle(_ program: TrainingProgram) -> String {
        var parts: [String] = []
        let days = program.schedule.values.filter { !$0.isEmpty }.count
        if days > 0 { parts.append(String(localized: "\(days) days a week")) }
        let today = Repository.localDayKey(Date())
        if let state = TrainingBlockState.shown(program: program, today: today) {
            parts.append(state.isFinished
                         ? String(localized: "Block finished")
                         : String(localized: "Week \(state.week) of \(state.weeks)"))
        } else if let block = program.block {
            parts.append(String(localized: "\(block.weeks) week block"))
        }
        if TrainingBlockState.lighterWeekFactor(program: program, today: today) != nil {
            parts.append(String(localized: "lighter week"))
        }
        // A plan that IS being followed never reads "Resting": the badge beside it says the opposite,
        // and one of the two would be wrong.
        if parts.isEmpty { return program.isActive ? "" : String(localized: "Resting") }
        return parts.joined(separator: " · ")
    }

    private var routinesCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            HStack {
                SectionHeader("Routines", overline: "In the plan you follow")
                Spacer()
                Button { showingAddRoutineSheet = true } label: {
                    Label("Add", systemImage: "plus")
                        .font(StrandFont.subhead.weight(.semibold))
                }
            }
            if model.plan.routines.isEmpty {
                NoopCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Build a repeatable plan").font(StrandFont.headline)
                        Text("Start from scratch or from a template, then change exercises, sets, rest and progression to fit you.")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        HStack(spacing: NoopMetrics.space2) {
                            Button("Build a plan") { showingPlanBuilder = true }
                                .buttonStyle(.borderedProminent).tint(StrandPalette.accent)
                            Button("New routine") {
                                editingRoutine = .new(in: model.activeStrengthProgram?.id)
                            }
                            .buttonStyle(.bordered).tint(StrandPalette.accent)
                        }
                    }
                }
            } else if forgeHubSkin {
                NoopCard {
                    VStack(spacing: NoopMetrics.space2) {
                        ForEach(Array(model.plan.routines.enumerated()), id: \.element.id) { index, routine in
                            if index > 0 { Divider().overlay(StrandPalette.hairline) }
                            forgeRoutineRow(routine)
                        }
                    }
                }
            } else {
                ForEach(model.plan.routines) { routine in
                    NoopCard {
                        HStack(spacing: 12) {
                            let muscles = TrainingMuscleProjection.routine(
                                routine, exercises: model.exerciseById)
                            if muscles.isEmpty {
                                Image(systemName: "list.bullet.rectangle.fill")
                                    .foregroundStyle(StrandPalette.accent).font(.title3)
                                    .frame(width: 72)
                            } else {
                                TrainingMiniMusclePreview(values: muscles)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(routine.title).font(StrandFont.headline)
                                Text("\(routine.exercises.count) exercises")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                            Spacer()
                            Button { start([routine]) } label: {
                                Image(systemName: "play.fill")
                            }.buttonStyle(.noopProminent).tint(StrandPalette.accent)
                            .accessibilityLabel(Text("Start \(routine.title)"))
                            Button { routineActionsFor = routine } label: {
                                Image(systemName: "ellipsis.circle")
                                    .accessibilityLabel(Text("Routine options"))
                            }
                            .buttonStyle(.plain).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private var forgeHubSkin: Bool { NoopVisualStyle.skin == .forge }

    /// New design: a routine as a line. The name opens its options, the play button starts it.
    private func forgeRoutineRow(_ routine: TrainingRoutine) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            Button { routineActionsFor = routine } label: {
                HStack(spacing: NoopMetrics.space3) {
                    // The routine's own picture rather than one dumbbell for all of them: three routines
                    // called Push, Pull and Legs looked identical in this list.
                    TrainingMusclePicture(
                        values: TrainingMuscleProjection.routine(routine, exercises: model.exerciseById),
                        showsBack: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routine.title).font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("\(routine.exercises.count) exercises")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Routine options"))
            Button { start([routine]) } label: {
                // The Training tab's own colour, as its other start buttons (one colour per place).
                Image(systemName: "play.fill")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                    .frame(width: 44, height: 44)
                    .background(StrandPalette.forgeTrainingAccent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Start \(routine.title)"))
        }
    }

    #if os(iOS)
    /// 4.3: Single consolidated door under "Plans and exercises" on iPhone Forge skin (T1-46, 59, 79, 80, 83, 85).
    private var forgeDoorsCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("More", overline: "Library, imports and goals")
            NoopCard {
                VStack(spacing: 0) {
                    Button { showingLibrary = true } label: {
                        analysisRow("Exercises", "Browse, search and create exercises", "list.bullet.rectangle")
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(StrandPalette.hairline)
                    Button(action: importWorkoutFiles) {
                        analysisRow(importingFiles ? "Importing…" : "Import workout files",
                                    "GPX, TCX and FIT files from watches and apps",
                                    "square.and.arrow.down")
                    }
                    .buttonStyle(.plain)
                    .disabled(importingFiles)
                    Divider().overlay(StrandPalette.hairline)
                    NavigationLink(value: ForgeRoute.trainingStudio) {
                        analysisRow("Training Studio", "All your training in one plan", "wand.and.stars")
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(StrandPalette.hairline)
                    NavigationLink(value: ForgeRoute.race) {
                        analysisRow("Race", "Target time, course and fuelling", "flag.checkered")
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(StrandPalette.hairline)
                    NavigationLink(value: TabRoute.goals) {
                        analysisRow("Goals", "Week, month and long term", "flag")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    #endif

    private var analysisCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Understand your training", overline: "NOOP analysis")
            NoopCard {
                VStack(spacing: 0) {
                    NavigationLink { TrainingLoadView() } label: { analysisRow("Training Load", "Strength and cardio against your own baseline", "gauge.with.dots.needle.67percent") }
                    Divider().overlay(StrandPalette.hairline)
                    NavigationLink { StrengthView() } label: { analysisRow("Strength", "Records, progression, muscles and balance", "dumbbell.fill") }
                    Divider().overlay(StrandPalette.hairline)
                    NavigationLink { CardioView() } label: { analysisRow("Cardio", "Pace, distance, zones and cardio load", "figure.run") }
                }
            }
        }
    }

    private func analysisRow(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey,
                             _ icon: String) -> some View {
        HStack(spacing: 12) {
            if forgeHubSkin {
                Image(systemName: icon)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.forgeOnAccent)
                    .frame(width: 40, height: 40)
                    .background(StrandPalette.effortColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
                Image(systemName: icon).frame(width: 28).foregroundStyle(StrandPalette.metricCyan)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                Text(subtitle).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(.vertical, 12).contentShape(Rectangle())
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Recent", overline: "Logged in NOOP")
            NoopCard {
                if model.resolvedHistory.sessions.isEmpty {
                    Text("Your completed workouts will appear here.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(model.resolvedHistory.sessions.prefix(5)) { session in
                            NavigationLink {
                                StrengthSessionDetailView(
                                    breakdown: StrengthDetail.breakdown(
                                        session.workout,
                                        templates: model.resolvedHistory.templates),
                                    matchedRow: session.canonicalRow,
                                    source: session.workout.source)
                            } label: {
                              HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.workout.title).font(StrandFont.subhead.weight(.semibold))
                                    Text("\(session.workout.exercises.count) exercises · \(session.workingSetCount) work sets")
                                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                }
                                Spacer()
                                Text(Date(timeIntervalSince1970: TimeInterval(session.startTs)), style: .date)
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                Image(systemName: "chevron.right").font(.caption2)
                                    .foregroundStyle(StrandPalette.textTertiary)
                              }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var starterPlans: some View {
        List {
            Section {
                ForEach(TrainingStarterCatalog.starterRoutines()) { routine in
                    Button {
                        Task {
                            await model.addStarter(routine, repo: repo)
                            showingStarterPlans = false
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(routine.title).font(.headline)
                            Text(routine.exercises.compactMap { model.exerciseById[$0.exerciseId].map { ExerciseNameText.title($0) } }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }.padding(.vertical, 4)
                    }
                }
            } footer: {
                Text("Templates are editable and stay on your device.")
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Starter plans"))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingStarterPlans = false } } }
    }

    private var weekStart: TrainingWeekStart {
        TrainingWeekStart(rawValue: weekStartRaw) ?? .monday
    }

    private var coachContext: CoachCardContext? {
        guard !model.plan.routines.isEmpty else { return nil }
        let scheduled = TrainingWeekday.allCases.compactMap { weekday -> String? in
            // A session that takes turns (A/B, L7) names every routine of its turn, not just the first.
            let names = (model.plan.schedule[weekday] ?? []).compactMap { id -> String? in
                if let rotation = model.plan.rotations?.first(where: { $0.routineIds.contains(id) }) {
                    let titles = rotation.routineIds.compactMap { r in model.plan.routines.first { $0.id == r }?.title }
                    return titles.isEmpty ? nil : titles.joined(separator: " / ")
                }
                return model.plan.routines.first { $0.id == id }?.title
            }
            guard !names.isEmpty else { return nil }
            return "\(weekday.title): \(names.joined(separator: " + "))"
        }
        let methods = Set(model.plan.routines.map { progressionName($0.defaultProgression.policy) })
            .sorted().joined(separator: ", ")
        let recent = model.resolvedHistory.sessions.filter {
            $0.startTs >= Int(Date().timeIntervalSince1970) - 28 * 86_400
        }.count
        let summary = String(localized: "Routines: \(model.plan.routines.count). Schedule: \(scheduled.joined(separator: "; ")). Progression: \(methods). Completed in the past 28 days: \(recent).")
        return CoachCardContext(
            title: String(localized: "Training plan"), summary: summary,
            suggestions: [
                String(localized: "Review the balance of my training plan."),
                String(localized: "How should I adjust this plan to my recent recovery?"),
                String(localized: "Which muscle groups may be missing from this plan?")
            ],
            requiredPurposes: [.planning, .workouts])
    }

    private func progressionName(_ policy: ProgressionPolicy) -> String {
        switch policy {
        case .off: return String(localized: "Manual")
        case .linear: return String(localized: "Linear")
        case .doubleProgression: return String(localized: "Double progression")
        case .tripleProgression: return String(localized: "Triple progression")
        case .trainingMax: return String(localized: "Training max")
        case .greyskullLP: return "Greyskull LP"
        case .time: return String(localized: "Time progression")
        }
    }

    private var weekDates: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let daysFromStart: Int
        switch model.plan.weekStartsOn {
        case .monday: daysFromStart = (weekday + 5) % 7
        case .sunday: daysFromStart = weekday - 1
        }
        let start = calendar.date(byAdding: .day, value: -daysFromStart, to: today) ?? today
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// Every start goes through the one session controller, so the Training tab and Today build the
    /// same session and a running one is never replaced without asking.
    private func start(_ routines: [TrainingRoutine]) {
        session.requestStrength(routines: routines)
    }

    /// Hands the plan as this tab shows it to the start screen, so a routine added or rescheduled a
    /// moment ago is offered there too.
    private func openStart() {
        if model.loaded { session.update(context: model.startContext) }
        showingStart = true
    }

    private func exportPlan() {
        guard let data = try? model.planArchiveData(), let text = String(data: data, encoding: .utf8) else {
            model.errorMessage = String(localized: "The training plan could not be shared.")
            return
        }
        FileExport.exportText(text, suggestedName: FileExport.timestampedName("noop-training-plan", ext: "json"))
    }

    @MainActor
    private func exportPlanPDF() {
        let page = TrainingPlanPDFPage(plan: model.plan, exercises: model.exercises,
                                       generatedOn: Date().formatted(date: .long, time: .omitted))
        TrendsReportRenderer.exportPDF(
            page: page,
            suggestedName: FileExport.timestampedName("noop-training-plan", ext: "pdf"))
    }

    private func consume(_ result: Result<URL, Error>, action: @escaping (Data) async -> Void) {
        guard case .success(let url) = result else {
            model.errorMessage = String(localized: "The selected file could not be opened.")
            return
        }
        Task {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                model.errorMessage = String(localized: "The selected file could not be opened.")
                return
            }
            await action(data)
        }
    }
}

struct TrainingDaySelection: Identifiable {
    let date: Date
    var id: TimeInterval { date.timeIntervalSinceReferenceDate }
}

/// Routines from Hevy or OpenGym before they are stored: each can be left out, the source's week is
/// offered separately, and what could not be matched is said rather than dropped silently.
private struct TrainingRoutineImportPreviewView: View {
    let preview: TrainingHubModel.RoutineImportPreview
    let exercises: [String: TrainingExercise]
    let onCancel: () -> Void
    let onImport: (Set<UUID>, Bool) -> Void
    @State private var selected: Set<UUID>
    @State private var includeSchedule = false

    init(preview: TrainingHubModel.RoutineImportPreview, exercises: [String: TrainingExercise],
         onCancel: @escaping () -> Void, onImport: @escaping (Set<UUID>, Bool) -> Void) {
        self.preview = preview
        self.exercises = exercises
        self.onCancel = onCancel
        self.onImport = onImport
        _selected = State(initialValue: Set(preview.result.routines.map(\.id)))
    }

    private var sourceName: String {
        switch preview.source {
        case .hevy: "Hevy"
        case .openGym: "OpenGym"
        }
    }

    private var scheduledDays: [TrainingWeekday] {
        TrainingWeekday.allCases.filter { day in
            (preview.result.schedule[day] ?? []).contains(where: selected.contains)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(preview.result.routines) { routine in
                        Toggle(isOn: Binding(
                            get: { selected.contains(routine.id) },
                            set: { on in
                                if on { selected.insert(routine.id) } else { selected.remove(routine.id) }
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: routine.title).font(StrandFont.headline)
                                Text(routineSummary(routine))
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                                if preview.alreadyImported.contains(routine.id) {
                                    Text("Imported before. Importing again updates it.")
                                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                }
                            }
                        }
                        .tint(StrandPalette.accent)
                    }
                } header: {
                    Text("Routines from \(sourceName)")
                }
                if !preview.result.schedule.isEmpty {
                    Section {
                        Toggle("Add to my weekly schedule", isOn: $includeSchedule)
                            .tint(StrandPalette.accent)
                            .disabled(scheduledDays.isEmpty)
                        if !scheduledDays.isEmpty {
                            Text(scheduledDays.map(Self.dayName).formatted(.list(type: .and)))
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        }
                    } footer: {
                        Text("Your planned days stay. The routines are added beside them.")
                    }
                }
                if !preview.result.newExercises.isEmpty || preview.result.skippedExercises > 0 {
                    Section("Exercises") {
                        if !preview.result.newExercises.isEmpty {
                            Label("New exercises to add: \(preview.result.newExercises.count)",
                                  systemImage: "plus.circle")
                            Text(preview.result.newExercises.map { ExerciseNameText.title($0) }.formatted(.list(type: .and)))
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        }
                        if preview.result.skippedExercises > 0 {
                            Label("Not found in NOOP, left out: \(preview.result.skippedExercises)",
                                  systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(StrandPalette.statusWarningForeground)
                        }
                    }
                }
                Section {
                    Text("Only routines are imported, no workouts or body data. None of your own routines is changed.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .forgeListBackground()
            .navigationTitle(Text("Import routines"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") { onImport(selected, includeSchedule) }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func routineSummary(_ routine: TrainingRoutine) -> String {
        let names = routine.exercises.prefix(3).compactMap { slot in
            (exercises[slot.exerciseId] ?? preview.result.newExercises.first { $0.id == slot.exerciseId })
                .map { ExerciseNameText.title($0) }
        }
        let more = routine.exercises.count > 3 ? ", …" : ""
        return String(localized: "\(routine.exercises.count) exercises") + " · " + names.joined(separator: ", ") + more
    }

    private static func dayName(_ day: TrainingWeekday) -> String {
        // TrainingWeekday counts Monday as 1; the calendar's symbols start on Sunday.
        Calendar.current.weekdaySymbols[day.rawValue % 7]
    }
}

private struct TrainingHistoryImportPreviewView: View {
    let preview: TrainingHubModel.HistoryImportPreview
    let onCancel: () -> Void
    let onImport: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Ready to import") {
                    LabeledContent("Workouts", value: preview.workoutCount.formatted())
                    LabeledContent("Exercises", value: preview.exerciseCount.formatted())
                    LabeledContent("Sets", value: preview.setCount.formatted())
                }
                Section("Muscle mapping") {
                    LabeledContent("Mapped automatically",
                                   value: "\(preview.mappedExerciseCount) of \(preview.exerciseCount)")
                    Text("Mapped exercises flow directly into Strength, Training Load and the shared muscle map. Unknown exercises keep their original sets and can be assigned later.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                if preview.result.skippedRows > 0 {
                    Section("Review") {
                        Label("\(preview.result.skippedRows) incomplete rows will be skipped",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                    }
                }
                Section {
                    Text("Only the normalized exercises and completed sets are stored. The selected import file is not copied into NOOP.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .forgeListBackground()
            .navigationTitle(Text("Import preview"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Import", action: onImport) }
            }
        }
    }
}
