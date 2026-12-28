#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The redesign's Training tab (2026-11): this week at a glance, starting a session, routines, recent
/// activities and the analysis screens. The full planner (schedule, library, imports, past sessions) is
/// still the shipped Training hub, one tap away under "Plan and library", so no feature is lost.
struct ForgeTrainingView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onProfile: () -> Void
    let onStartWorkout: () -> Void
    @State private var addingWorkout = false
    @State private var showLiveSession = false
    @AppStorage(LiveSessionPrefs.betaKey) private var liveSessionsBeta = true
    /// Only for the sheet/editor context; keeping unobserved avoids redrawing on every heart rate.
    @UnobservedAppModel private var model: AppModel
    /// A recent workout opened for editing from its long press.
    @State private var editing: ForgeWorkoutEditor.Target?
    var onAsk: (String) -> Void = { _ in }
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @StateObject private var hub = TrainingHubModel()
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    /// The Training tab's three pages (owner 2026-12-05): training itself (start, plans, body, week), then
    /// understanding it, then the sessions that happened. It always opens on "Workouts". The former "More" page
    /// is gone: the plan library and the body rows moved to Workouts, the interval timer into the start menu,
    /// Breathe to the "You" page and the plus menu.
    private enum Page: String, CaseIterable, Identifiable {
        case workouts, analysis, history
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .workouts: return "Workouts"
            case .analysis: return "Analysis"
            case .history: return "History"
            }
        }
    }
    @ObservedObject private var layoutStore = ForgePageLayoutStore.training
    @State private var page = Page.workouts
    /// Each page keeps its place while another one is open. Only the open page exists: the others are neither built
    /// nor read before they are shown.
    @State private var pageScroll = ForgePagerScroll()
    /// The small push with which a swiped page arrives; 0 at rest.
    @State private var pageShift: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Strength history for the body card's muscle map; nil until read. The last read in this run seeds it
    /// (`ForgeLastValues`), so the tab built again draws the map at once.
    @State private var muscleHistory: ResolvedStrengthHistory? = ForgeLastValues.value(ForgeLastValues.dayKey("training.muscles"))

    /// The last 30 days' sessions, from the last read in this run while the next read runs.
    @State private var recent: [WorkoutRow] = ForgeLastValues.value(ForgeLastValues.dayKey("training.recent")) ?? [] {
        didSet { weeksMemo.key = nil }
    }
    /// `historyWeeks` kept until `recent` or the first weekday changes: the page re-renders on every published
    /// change of the models it observes, and grouping a month of sessions by week each time was wasted.
    @State private var weeksMemo = WeeksMemo()
    private final class WeeksMemo {
        var key: Int?
        var weeks: [(start: Date, rows: [WorkoutRow])] = []
    }
    /// Skips re-reading 30-day workouts and 120-day strength history when data and day did not change (SP-2).
    @State private var loadMemo = LoadMemo()
    private final class LoadMemo {
        var key: String?
    }
    /// On iPhone, "plans" and "library" are no longer arrangeable sections (4.4).
    fileprivate static let allowedSections: [String] = ["advice", "muscles", "body", "week"]
    fileprivate static let excludedAnalysisIds: Set<AppPages.ID> = [.trainingLoad, .fitness, .strength, .endurance]
    /// Yesterday's workout and how the night after it went, from this morning on (`SessionEcho`).
    @State private var morning: SessionEchoMorning?
    /// False until the first read: "nothing recorded" and "0 workouts" only once that is known, not while loading.
    @State private var recentLoaded = (ForgeLastValues.value(ForgeLastValues.dayKey("training.recent")) as [WorkoutRow]?) != nil

    private var weekStart: TrainingWeekStart { TrainingWeekStart(rawValue: weekStartRaw) ?? .monday }

    /// The days of the current training week, first day first.
    private var weekDays: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = weekStart == .monday ? 2 : 1
        let today = cal.startOfDay(for: Date())
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private var weekWorkouts: [WorkoutRow] {
        guard let first = weekDays.first else { return [] }
        return recent.filter { Date(timeIntervalSince1970: TimeInterval($0.startTs)) >= first }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // The same header as every tab (decision 11); the training settings moved from a sliders button
                    // here into "All in Training" at the foot of the page.
                    ForgeLargeHeader(title: "Training", onProfile: onProfile) {
                        ForgeTabActions(tab: .training, page: .training, day: Repository.logicalDayKey(Date()))
                    }.id("forge-training-top")
                    // The tab is for acting (design round 2026-12-02): start, today's advice, every plan, the week,
                    // routines and recent sessions. Understanding lives one tap away, on Training Load and on
                    // Fitness & progress.
                    Picker("Page", selection: Binding(get: { page }, set: { turn(to: $0) })) {
                        ForEach(Page.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    // Room under the page switch, so the big start button does not sit on it (owner 2026-12-09).
                    .padding(.bottom, 14)
                    // The three pages take turns in one place, so a switch fades in instead of cutting.
                    ZStack(alignment: .top) {
                        switch page {
                        case .workouts:
                            VStack(alignment: .leading, spacing: 14) {
                                // Design A: today's plan with Start on top, This week row, quick actions, then
                                // arrangeable sections (advice, muscles, body, week).
                                todayPlanCard
                                thisWeekCompactCard
                                quickActionsCard
                                if let morning { morningRow(morning) }
                                // The wearer's order and choice of sections (#96), arranged by holding one (package 9).
                                if layoutStore.arranging {
                                    TrainingArrangeBoard(store: layoutStore, allowed: Self.allowedSections,
                                                         tint: ForgeColor.trainingAccent)
                                } else {
                                    ForgeArrangeHint()
                                    if let guidance = repo.trainingGuidance {
                                        // Safety notes always stay visible even though plans moved to the top card.
                                        TrainingSafetyNotes(constraints: guidance.safety)
                                    }
                                    ForEach(visibleSections, id: \.self) { section in
                                        workoutsSection(section).forgeArrangeHold(layoutStore)
                                    }
                                    ForgeArrangeFoot(store: layoutStore)
                                }
                            }
                            .transition(.fadeIn)
                        case .analysis:
                            VStack(alignment: .leading, spacing: 14) {
                                analysis
                                ForgeAllInFooter(tab: .training, groups: filteredAllInGroups)
                            }
                            .transition(.fadeIn)
                        case .history:
                            history.transition(.fadeIn)
                        }
                    }
                    .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: page)
                    .padding(.horizontal, 16)
                    .offset(x: pageShift)
                }
                .padding(.top, 6)
                .padding(.bottom, 32)
                .modifier(ForgePagerScrollReader(scroll: pageScroll))
                .id("forge-training-content")
            }
            .scrollIndicators(.hidden)
            .forgeDemoScrollAnchor()
            // Swiping turns one page (#128); the picker above stays the way without a gesture, for VoiceOver too.
            // Not while arranging, where a card is dragged.
            .simultaneousGesture(pageSwipe, including: page == .workouts && layoutStore.arranging ? .subviews : .all)
            .sensoryFeedback(.selection, trigger: page)
            .onChange(of: page) { _, new in
                ForgePagerScroll.trainingPage = Self.index(of: new)
                let share = pageScroll.share(of: Self.index(of: new))
                // After the new page is laid out: its own length decides where the share lies.
                Task { @MainActor in
                    proxy.scrollTo("forge-training-content", anchor: UnitPoint(x: 0.5, y: share))
                }
            }
            .onAppear { ForgePagerScroll.trainingPage = Self.index(of: page) }
            .onChange(of: scrollToTopSignal) { _, _ in
                withAnimation(.smooth) { proxy.scrollTo("forge-training-top", anchor: .top) }
            }
        }
        .background(ForgeBackground(tab: .training))
        .overlay { ForgeStatusBarScrim(tab: .training) }
        .refreshable { await ForgeConnectedRefresh.shared.pull(); await repo.refresh() }
        .overlay(alignment: .top) { ForgeRefreshStrips() }
        .forgeShownTask(id: "\(repo.reloadKey(.strength, .workouts, .soreness, .profile, .daily))|\(weekStartRaw)|\(Repository.localDayKey(Date()))") { await load() }
        .sheet(isPresented: $addingWorkout) { ForgeWorkoutEditor() }
        .liveSessionCover(isPresented: $showLiveSession)
        .sheet(item: $editing) { ForgeWorkoutEditor(target: $0) }
        .onChange(of: session.hasLiveSession) { _, live in
            if !live { Task { await load(force: true) } }
        }
    }

    // MARK: Pages

    private static func index(of page: Page) -> Int { Page.allCases.firstIndex(of: page) ?? 0 }

    /// Notes where the open page stands before the next one takes its place.
    private func turn(to next: Page) {
        guard next != page else { return }
        pageScroll.leave(Self.index(of: page))
        page = next
    }

    /// One page per swipe, by the rule both phones share (`PageSwipe`). Vertical scrolling is untouched: a drag that is
    /// not clearly sideways is none of this gesture's business, nor is one that starts on a row that scrolls sideways
    /// itself (`forgeKeepsSideSwipe`).
    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onEnded { value in
                guard !ForgeSideSwipeKeepers.keep(value.startLocation), let next = PageSwipe.target(page: Self.index(of: page), count: Page.allCases.count,
                                                  dx: value.translation.width, dy: value.translation.height) else { return }
                ForgePagerScroll.turned()
                turn(to: Page.allCases[next])
                guard !reduceMotion else { return }
                pageShift = value.translation.width < 0 ? 48 : -48
                // In its own update: both values in one would leave nothing to animate.
                Task { @MainActor in withAnimation(.snappy) { pageShift = 0 } }
            }
    }

    // MARK: Week

    private var weekHero: some View {
        let workouts = weekWorkouts
        let minutes = workouts.reduce(0.0) { $0 + ($1.durationS ?? Double(max($1.endTs - $1.startTs, 0))) / 60 }
        let cal = Calendar.current
        return VStack(alignment: .leading, spacing: 4) {
            // No "This week" line: the section heading above already says it (design check 2026-12-02).
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !recentLoaded {
                    // Still reading: the count's place, never "No workouts yet" before the week is known (W2-7).
                    LoadingBar(width: 150, height: 24)
                        .accessibilityElement()
                        .accessibilityLabel(Text("loading"))
                } else {
                    Text(workouts.isEmpty ? String(localized: "No workouts yet")
                                          : String(localized: "\(workouts.count) workouts"))
                        .font(.system(.title2, weight: .bold)).foregroundStyle(ForgeColor.text)
                }
                if !workouts.isEmpty {
                    Text(Self.duration(minutes)).font(.system(.body, weight: .medium))
                        .foregroundStyle(ForgeColor.secondary)
                }
            }
            // How much of the plan's week is still open, counted on the days the plan names (openGym review
            // 2026-12-05): "2 workouts" says what happened, not whether the week is on track.
            let planned = weekDays.filter(isPlanned)
            if !planned.isEmpty {
                let open = planned.filter { day in
                    !workouts.contains { cal.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), inSameDayAs: day) }
                }.count
                Text(open == 0 ? String(localized: "Every planned session done")
                               : String(localized: "\(open) of \(planned.count) planned sessions left"))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
        }
    }

    /// Whether the strength plan names a session on this day.
    private func isPlanned(_ day: Date) -> Bool {
        hub.loaded && !hub.routines(on: day).isEmpty
    }

    static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total < 60 { return String(localized: "\(total) min") }
        return String(localized: "\(total / 60) h \(String(format: "%02d", total % 60)) min")
    }

    // MARK: Design A top cards (4.1, 4.2)

    private var todayOpenRoutines: [TrainingRoutine] {
        hub.loaded ? hub.openRoutines(on: Date()) : []
    }

    private var nextPlannedRoutine: (day: Date, routine: TrainingRoutine)? {
        guard hub.loaded, todayOpenRoutines.isEmpty else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        for offset in 1..<8 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today),
                  let routine = hub.openRoutines(on: day).first else { continue }
            return (day, routine)
        }
        return nil
    }

    private var visibleSections: [String] {
        let filtered = layoutStore.layout.visible.filter { Self.allowedSections.contains($0) }
        return filtered.isEmpty ? Self.allowedSections : filtered
    }

    private var filteredAllInGroups: [ForgeAllInGroup] {
        ForgeAllIn.groups(.training).compactMap { group in
            let entries = group.entries.filter { entry in
                let excludedTitles = Set(Self.excludedAnalysisIds.map(AppPages.title))
                return !excludedTitles.contains(entry.title)
            }
            return entries.isEmpty ? nil : ForgeAllInGroup(title: group.title, entries: entries)
        }
    }

    /// 4.1: Today's plan with its exercises and one orange Start button; holds its place while loading (T1-73).
    @ViewBuilder private var todayPlanCard: some View {
        if !hub.loaded {
            VStack(alignment: .leading, spacing: 14) {
                LoadingBar(width: 140, height: 14)
                LoadingBar(width: 110, height: 30)
                VStack(spacing: 10) {
                    LoadingBar(width: 220, height: 14)
                    LoadingBar(width: 190, height: 14)
                    LoadingBar(width: 200, height: 14)
                }
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(ForgeColor.fill)
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            .accessibilityElement()
            .accessibilityLabel(Text("loading"))
        } else if let first = todayOpenRoutines.first {
            VStack(alignment: .leading, spacing: 12) {
                routinePlanCard(first, overline: todayEstimateText(for: first), showStart: true)
                if todayOpenRoutines.count > 1 {
                    ForgeGroup {
                        ForEach(Array(todayOpenRoutines.dropFirst().enumerated()), id: \.element.id) { index, other in
                            if index > 0 { ForgeRowDivider() }
                            Button { session.requestStrength(routines: [other]) } label: {
                                ForgeRow(systemImage: "play.fill", tint: ForgeColor.trainingAccent,
                                         title: other.title,
                                         subtitle: String(localized: "\(other.exercises.count) exercises"),
                                         plainMark: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } else if let next = nextPlannedRoutine {
            routinePlanCard(next.routine, overline: nextDayEstimateText(day: next.day, routine: next.routine), showStart: true)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("No workout planned today")
                    .font(.system(.title3, weight: .bold))
                    .foregroundStyle(ForgeColor.text)
                Text("Start an empty workout, pick a routine, or log a run or ride.")
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondary)
                Button(action: onStartWorkout) {
                    Text("Start a workout")
                        .font(.system(.headline, weight: .semibold))
                        .foregroundStyle(ForgeColor.onTrainingAccent)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(ForgeColor.trainingAccent))
                        .contentShape(Capsule())
                }
                .buttonStyle(LiquidPressStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    private func routinePlanCard(_ routine: TrainingRoutine, overline: String, showStart: Bool) -> some View {
        let muscles = TrainingMuscleProjection.routine(routine, exercises: hub.exerciseById)
        let preview = Array(routine.exercises.prefix(3))
        let extra = max(0, routine.exercises.count - preview.count)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(overline)
                        .font(ForgeFont.caption)
                        .foregroundStyle(ForgeColor.secondary)
                    Text(routine.title)
                        .font(.system(.largeTitle, weight: .bold))
                        .foregroundStyle(ForgeColor.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                if !muscles.isEmpty {
                    TrainingMusclePicture(values: muscles, showsBack: true, height: 56)
                }
            }
            if !preview.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(preview.enumerated()), id: \.element.id) { index, slot in
                        if index > 0 {
                            Rectangle().fill(ForgeColor.separator).frame(height: 0.5).accessibilityHidden(true)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(exerciseTitle(for: slot.exerciseId))
                                .font(.system(.subheadline, weight: .medium))
                                .foregroundStyle(ForgeColor.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            Spacer(minLength: 8)
                            Text(exerciseSummary(slot))
                                .font(ForgeFont.caption)
                                .monospacedDigit()
                                .foregroundStyle(ForgeColor.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        }
                        .padding(.vertical, 9)
                    }
                    if extra > 0 {
                        Rectangle().fill(ForgeColor.separator).frame(height: 0.5).accessibilityHidden(true)
                        Text(extra == 1 ? String(localized: "1 more exercise")
                                        : String(localized: "\(extra) more exercises"))
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                            .padding(.top, 9)
                    }
                }
            }
            if showStart {
                Button { session.requestStrength(routines: [routine]) } label: {
                    Text("Start")
                        .font(.system(.headline, weight: .semibold))
                        .foregroundStyle(ForgeColor.onTrainingAccent)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(ForgeColor.trainingAccent))
                        .contentShape(Capsule())
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel(Text("Start \(routine.title)"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func todayEstimateText(for routine: TrainingRoutine) -> String {
        let mins = Int((Double(SessionEstimate.seconds(routine)) / 60).rounded())
        guard mins > 0 else { return String(localized: "Today") }
        return String(localized: "Today, about \(mins) min")
    }

    private func nextDayEstimateText(day: Date, routine: TrainingRoutine) -> String {
        let dayLabel: String
        if Calendar.current.isDateInTomorrow(day) {
            dayLabel = String(localized: "Tomorrow")
        } else {
            dayLabel = day.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
        }
        let mins = Int((Double(SessionEstimate.seconds(routine)) / 60).rounded())
        guard mins > 0 else { return dayLabel }
        return String(localized: "\(dayLabel), about \(mins) min")
    }

    private func exerciseTitle(for id: String) -> String {
        hub.exerciseById[id].map { ExerciseNameText.title($0) } ?? id
    }

    private func exerciseSummary(_ slot: RoutineExercise) -> String {
        let workSets = slot.sets.filter { $0.phase != .warmup }
        let sets = workSets.isEmpty ? slot.sets : workSets
        guard let first = sets.first else { return "" }
        let count = sets.count
        var core = ""
        if let repsMin = first.repsMin, let repsMax = first.repsMax {
            core = repsMin == repsMax ? "\(count) × \(repsMin)" : "\(count) × \(repsMin)–\(repsMax)"
        } else if let repsMin = first.repsMin {
            core = "\(count) × \(repsMin)"
        } else if let dur = first.targetDurationS, dur > 0 {
            core = "\(count) × \(dur) s"
        } else {
            core = "\(count)"
        }
        if let weight = first.targetWeightKg, weight > 0 {
            let unit = UnitSystem(rawValue: unitSystemRaw) ?? .metric
            let formatted = UnitFormatter.massFromKilograms(weight, system: unit)
            return "\(core), \(formatted)"
        }
        return core
    }

    /// 4.2: Compact one-row week card that opens the week plan.
    private var thisWeekCompactCard: some View {
        let workouts = weekWorkouts
        let cal = Calendar.current
        let planned = weekDays.filter(isPlanned)
        let donePlanned = planned.filter { day in
            workouts.contains { cal.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), inSameDayAs: day) }
        }.count
        let trailing: String = {
            if !recentLoaded { return "" }
            if !planned.isEmpty { return String(localized: "\(donePlanned) of \(planned.count) done") }
            return workouts.count == 1 ? String(localized: "1 workout") : String(localized: "\(workouts.count) workouts")
        }()
        return NavigationLink(value: ForgeRoute.weekPlan) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("This week")
                        .font(.system(.headline, weight: .bold))
                        .foregroundStyle(ForgeColor.text)
                    Spacer(minLength: 8)
                    if !trailing.isEmpty {
                        Text(trailing)
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 0) {
                    ForEach(weekDays, id: \.self) { day in
                        let first = workouts.first { cal.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), inSameDayAs: day) }
                        let done = first != nil
                        let isToday = cal.isDateInToday(day)
                        let plannedOpen = !done && isPlanned(day)
                        VStack(spacing: 5) {
                            Circle()
                                .fill(done ? ForgeColor.trainingAccent.opacity(ForgeOpacity.band) : ForgeColor.fill)
                                .overlay(Circle().strokeBorder(isToday ? ForgeColor.trainingAccent : (plannedOpen ? .clear : ForgeColor.hairline),
                                                               lineWidth: isToday ? 1.5 : 1))
                                .overlay {
                                    if plannedOpen, !isToday {
                                        Circle().strokeBorder(ForgeColor.trainingAccent.opacity(0.6),
                                                              style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                                    }
                                }
                                .frame(width: 36, height: 36)
                                .overlay {
                                    if let first {
                                        WorkoutTypeIcon(workoutType: first.sport, size: 14, weight: .semibold, color: ForgeColor.trainingAccent)
                                    } else if plannedOpen {
                                        Image(systemName: "dumbbell.fill")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(ForgeColor.trainingAccent)
                                            .accessibilityHidden(true)
                                    } else {
                                        Text(verbatim: "–")
                                            .font(.system(.caption, weight: .semibold))
                                            .foregroundStyle(ForgeColor.tertiary)
                                    }
                                }
                            Text(day, format: .dateTime.weekday(.narrow).locale(AppLanguage.activeLocale))
                                .font(.system(.caption, weight: isToday ? .bold : .regular))
                                .foregroundStyle(isToday ? ForgeColor.text : ForgeColor.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(day.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))))
                        .accessibilityValue(Text(done ? String(localized: "Trained")
                                                 : plannedOpen ? String(localized: "Planned")
                                                 : recentLoaded ? String(localized: "No workout") : String(localized: "loading")))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
    }

    /// 4.2: Another workout, Log a past workout, Plans and exercises.
    private var quickActionsCard: some View {
        ForgeGroup {
            Button(action: onStartWorkout) {
                ForgeRow(systemImage: "dumbbell.fill", tint: ForgeColor.trainingAccent,
                         title: String(localized: "Another workout"),
                         subtitle: String(localized: "Empty, a routine, run or ride"),
                         compact: true, plainMark: true)
            }
            .buttonStyle(.plain)
            ForgeRowDivider(inset: ForgeRowDivider.menuInset)
            // The same page as the Coach menu's entry (CO-5), shown while "Guided training" is on.
            if liveSessionsBeta {
                Button { showLiveSession = true } label: {
                    ForgeRow(systemImage: "waveform.path.ecg", tint: ForgeColor.secondary,
                             title: String(localized: "Guided session"),
                             subtitle: String(localized: "The strap buzzes when you leave your range"),
                             compact: true, plainMark: true)
                }
                .buttonStyle(.plain)
                ForgeRowDivider(inset: ForgeRowDivider.menuInset)
            }
            Button { addingWorkout = true } label: {
                ForgeRow(systemImage: "clock", tint: ForgeColor.secondary,
                         title: String(localized: "Log a past workout"),
                         compact: true, plainMark: true)
            }
            .buttonStyle(.plain)
            ForgeRowDivider(inset: ForgeRowDivider.menuInset)
            NavigationLink(value: MoreDestination.training) {
                ForgeRow(systemImage: "list.bullet", tint: ForgeColor.secondary,
                         title: String(localized: "Plans and exercises"),
                         subtitle: String(localized: "Plans, routines, library, import"),
                         compact: true, plainMark: true)
            }
            .buttonStyle(.plain)
        }
    }

    /// One row the morning after a workout; the workout's own page has the whole card.
    private func morningRow(_ morning: SessionEchoMorning) -> some View {
        NavigationLink(value: ForgeRoute.workout(startTs: morning.startTs, sport: morning.sport)) {
            HStack(spacing: 12) {
                Image(systemName: "moon.stars").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ForgeColor.trainingData).frame(width: 28, height: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: morning.title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text(verbatim: morning.line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// The prototype's quick-start chip: a light glass capsule with a dark icon and title.
    private func chipLabel(_ title: LocalizedStringKey, _ image: String) -> some View {
        Label(title, systemImage: image)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(ForgeColor.text)
            // Two lines rather than an ellipsis where a translation is long.
            .lineLimit(2).minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Capsule().fill(ForgeColor.card.opacity(0.75)))
    }

    // MARK: The week

    /// "Your week" is one subject read together, so it is one card: the days, then the two measures of "enough",
    /// divided by a hairline and not by a second card (design round 2026-12-05). The week's single goals live on
    /// the Goals page, one tap away from the heading.
    private var yourWeek: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Your week", link: "Goals", route: TabRoute.goals)
            VStack(alignment: .leading, spacing: 16) {
                weekHero
                if let guidance = repo.trainingGuidance, guidance.thisWeek != nil {
                    Rectangle().fill(ForgeColor.separator).frame(height: 0.5).accessibilityHidden(true)
                    ForgeEnoughWeekCard(guidance: guidance, embedded: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    private func sectionHeader<R: Hashable>(_ title: LocalizedStringKey, link: LocalizedStringKey, route: R) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
            Spacer()
            NavigationLink(value: route) {
                Text(link).font(.system(.subheadline)).foregroundStyle(ForgeColor.trainingAccent)
            }
        }
        .padding(.horizontal, 4).padding(.top, 12)
    }

    // MARK: Sections

    @ViewBuilder private func workoutsSection(_ section: String) -> some View {
        switch section {
        case "advice":
            if let guidance = repo.trainingGuidance {
                TrainingAdviceCard(guidance: guidance, showPlanned: false, showAdvice: false, showYesterday: false)
            } else if !recentLoaded {
                ForgeLinesLoading(lines: 2).forgeCard(radius: ForgeRadius.card, padding: 16)
            }
        case "muscles": bodyCard
        case "body": ForgeTrainingBodySection(guidance: repo.trainingGuidance)
        case "week": yourWeek
        default: EmptyView()
        }
    }

    // MARK: Body

    /// The muscles' state as one card. It opens on the load each muscle took (owner 2026-12-09); the remaining
    /// stimulus is one tap away in the same switch. Hidden until the strength history is read and while there is none.
    @ViewBuilder private var bodyCard: some View {
        if let history = muscleHistory {
            VStack(alignment: .leading, spacing: 8) {
                Text("Muscles").font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4).padding(.top, 12)
                MuscleAnalyticsSurface(history: history, compact: true, mode: .balance)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
            }
        }
    }

    // MARK: Routines

    /// The library of routines, one quiet row under the plans: the strip of cards repeated what the plan card already
    /// shows for today (design round 2026-12-05).
    @ViewBuilder private var routines: some View {
        if hub.loaded, !hub.plan.routines.isEmpty {
            ForgeGroup {
                NavigationLink(value: MoreDestination.training) {
                    ForgeRow(systemImage: "list.bullet", tint: ForgeColor.trainingData, title: String(localized: "Plan and library"),
                             plainMark: true)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: History

    /// Every session of the last 30 days, a week at a time with the week's count and time at its head, newest
    /// first. The full list stays one tap away under "All".
    @ViewBuilder private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 30 days").font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
                Spacer()
                NavigationLink(value: ForgeRoute.workouts) {
                    Text("All").font(.system(.subheadline)).foregroundStyle(ForgeColor.trainingAccent)
                }
            }
            .padding(.horizontal, 4).padding(.top, 12)
            if recent.isEmpty, !recentLoaded { ForgePageLoading(cards: 2) }
            if recent.isEmpty, recentLoaded {
                Text("Workouts you record or import appear here.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
            }
            ForEach(historyWeeks, id: \.start) { week in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(weekTitle(week.start))
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(ForgeColor.secondary)
                        Spacer(minLength: 8)
                        Text(weekSummary(week.rows))
                            .font(StrandFont.caption).monospacedDigit()
                            .foregroundStyle(ForgeColor.tertiary)
                    }
                    .padding(.horizontal, 6).padding(.top, 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForgeGroup {
                        ForEach(Array(week.rows.enumerated()), id: \.offset) { index, row in
                            if index > 0 { ForgeRowDivider() }
                            HStack(spacing: 0) {
                                NavigationLink(value: ForgeRoute.workout(startTs: row.startTs, sport: row.sport)) {
                                    workoutRow(row)
                                }
                                .buttonStyle(.plain)
                                // Visible, as in the shipped list: the redesign had no way to delete from here. Holding a
                                // row opens nothing: holding is for arranging pages (package 9), the button is the menu.
                                ForgeWorkoutActionsButton(row: row).padding(.trailing, 4)
                            }
                        }
                    }
                }
            }
        }
    }

    /// `recent` cut into the training weeks it falls in, newest week first.
    private var historyWeeks: [(start: Date, rows: [WorkoutRow])] {
        let key = weekStart == .sunday ? 1 : 2
        if weeksMemo.key == key { return weeksMemo.weeks }
        let weeks = groupedWeeks()
        weeksMemo.key = key
        weeksMemo.weeks = weeks
        return weeks
    }

    private func groupedWeeks() -> [(start: Date, rows: [WorkoutRow])] {
        var cal = Calendar.current
        cal.firstWeekday = weekStart == .sunday ? 1 : 2
        let grouped = Dictionary(grouping: recent) { row -> Date in
            let day = Date(timeIntervalSince1970: TimeInterval(row.startTs))
            return cal.dateInterval(of: .weekOfYear, for: day)?.start ?? cal.startOfDay(for: day)
        }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!.sorted { $0.startTs > $1.startTs }) }
    }

    private func weekTitle(_ start: Date) -> String {
        var cal = Calendar.current
        cal.firstWeekday = weekStart == .sunday ? 1 : 2
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: Date())?.start
        if start == thisWeek { return String(localized: "This week") }
        if let thisWeek, let last = cal.date(byAdding: .weekOfYear, value: -1, to: thisWeek), start == last {
            return String(localized: "Last week")
        }
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }

    private func weekSummary(_ rows: [WorkoutRow]) -> String {
        let minutes = rows.reduce(0.0) { $0 + ($1.durationS ?? Double(max($1.endTs - $1.startTs, 0))) } / 60
        let count = rows.count == 1 ? String(localized: "1 workout") : String(localized: "\(rows.count) workouts")
        return count + " · " + String(localized: "\(Int(minutes.rounded())) min")
    }

    /// One session: its sport icon in a tinted circle, name, when and how long, and its Effort.
    private func workoutRow(_ row: WorkoutRow) -> some View {
        // One colour for every sport on this tab (design round 2026-12-05); the sport's own colour stays on its detail page.
        let tint = ForgeColor.trainingData
        return HStack(spacing: 12) {
            // The list rows' one mark: the sport's symbol alone in its colour (design review 2026-11-28).
            WorkoutTypeIcon(workoutType: row.sport, size: 20, weight: .semibold, color: tint)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                // Two lines each, so a long name or a distance is not cut ("Funktionelles Krafttraini…",
                // "10,1…"), design critique 2026-11-28.
                Text(Repository.sessionName(row, titles: repo.sessionTitles))
                    .font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text).lineLimit(2)
                Text(detail(row)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if let strain = row.strain {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(ForgeToday.effortText(strain, scale: effortScale))
                        .font(ForgeFont.figure(19)).foregroundStyle(ForgeColor.text)
                    Text(DomainTheme.effort.productName).font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .padding(.leading, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ row: WorkoutRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        var parts = [WorkoutDayText.text(start) + " " + start.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))]
        let secs = row.durationS ?? Double(max(row.endTs - row.startTs, 0))
        parts.append(String(localized: "\(WorkoutDuration.displayedMinutes(seconds: secs)) min"))
        if let dm = row.distanceM, dm > 0 { parts.append(UnitFormatter.distanceFromMeters(dm, system: distanceSystem)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Analysis

    /// The pages for understanding as four tiles, each in its lane's colour with one line of what it answers
    /// (owner 2026-12-05: its own page, and nicer than a list). Training Load reads the week's load; Fitness &
    /// progress what it builds; Strength and Cardio the two lanes in depth.
    private var analysis: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            analysisTile(TabRoute.trainingLoad, symbol: "chart.bar.fill", tint: ForgeColor.food,
                         title: String(localized: "Training Load"), caption: String(localized: "How much you train"))
            analysisTile(ForgeRoute.fitnessProgress, symbol: "chart.line.uptrend.xyaxis", tint: ForgeColor.charge,
                         title: TrainingFlagshipText.fitnessProgress, caption: String(localized: "What your training builds"))
            analysisTile(ForgeRoute.strength, symbol: "dumbbell.fill", tint: TrainingLane.strength.color,
                         title: String(localized: "Strength"), caption: String(localized: "Sets, volume and records"))
            analysisTile(TabRoute.cardio, symbol: "figure.run", tint: TrainingLane.cardio.color,
                         title: String(localized: "Cardio"), caption: String(localized: "Pace, distance and endurance"))
        }
        .padding(.top, 12)
    }

    private func analysisTile<R: Hashable>(_ route: R, symbol: String, tint: Color, title: String, caption: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .frame(height: 44, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: 12)
                Text(title)
                    .font(.system(.headline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    .lineLimit(2).minimumScaleFactor(0.85)
                Text(caption)
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .leading)
            .background {
                ForgeCardSurface(radius: 24)
                    .overlay(shape.fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.03)],
                                                       startPoint: .top, endPoint: .bottom)))
            }
            .contentShape(shape)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Load

    /// The three reads run side by side; skipped when nothing changed since the last read (SP-2).
    private func load(force: Bool = false) async {
        let memoKey = "\(repo.reloadKey(.strength, .workouts, .soreness, .profile, .daily))|\(weekStartRaw)|\(Repository.localDayKey(Date()))"
        let repo = repo, hub = hub, session = session, weekStart = weekStart
        async let hubRead: Void = hub.load(repo: repo, session: session, weekStartsOn: weekStart, force: force)
        if !force, recentLoaded, loadMemo.key == memoKey {
            await hubRead
            return
        }
        async let strengthRead = repo.resolvedStrengthHistory(days: 120)
        async let rowsRead = repo.workoutRows(days: 30, reconcileHrCap: 0)
        let rows = (await rowsRead).sorted { $0.startTs > $1.startTs }
        if !Task.isCancelled {
            recent = rows
            recentLoaded = true
            ForgeLastValues.keep(rows, ForgeLastValues.dayKey("training.recent"))
            let days = repo.days
            morning = await Task.detached(priority: .utility) { SessionEchoMorning(workouts: rows, days: days) }.value
        }
        let strength = await strengthRead
        if !Task.isCancelled {
            muscleHistory = strength
            ForgeLastValues.keep(strength, ForgeLastValues.dayKey("training.muscles"))
            loadMemo.key = memoKey
        }
        await hubRead
    }
}

/// Local arrange board for Training's 4 allowed iPhone sections (4.4), avoiding edits to shared
/// `ForgePageArrange` and `PageSectionLayout`.
private struct TrainingArrangeBoard: View {
    @ObservedObject var store: ForgePageLayoutStore
    let allowed: [String]
    var tint: Color = ForgeColor.trainingAccent

    private var visible: [String] {
        store.layout.visible.filter { allowed.contains($0) }
    }

    private var hidden: [String] {
        store.layout.hiddenInOrder.filter { allowed.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.rowSpacing) {
            HStack {
                Text("Arrange page").font(.headline).foregroundStyle(ForgeColor.text)
                Spacer()
                Button(String(localized: "Reset")) {
                    store.update { layout in
                        let defaults = PageSectionLayout.standard(store.page)
                        for id in allowed {
                            layout.setHidden(id, false)
                        }
                        let targetOrder = defaults.order.filter { allowed.contains($0) }
                        for (idx, target) in targetOrder.enumerated() {
                            let current = layout.order.filter { allowed.contains($0) }
                            if idx < current.count, current[idx] != target {
                                layout.move(target, onto: current[idx])
                            }
                        }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(ForgeColor.secondary)
                .padding(.trailing, NoopMetrics.space2)
                Button(String(localized: "Done")) { store.finish() }
                    .buttonStyle(.plain).font(.system(.body, weight: .semibold)).foregroundStyle(tint)
            }
            ForEach(Array(visible.enumerated()), id: \.element) { index, id in
                row(id, isHidden: false, canMoveUp: index > 0, canMoveDown: index < visible.count - 1,
                    canHide: visible.count > 1)
            }
            if !hidden.isEmpty {
                Text("Hidden").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                    .padding(.top, NoopMetrics.space2)
                ForEach(hidden, id: \.self) { id in
                    row(id, isHidden: true, canMoveUp: false, canMoveDown: false, canHide: false)
                }
            }
        }
        .onDisappear { if store.arranging { store.finish() } }
    }

    private func row(_ id: String, isHidden: Bool, canMoveUp: Bool, canMoveDown: Bool, canHide: Bool) -> some View {
        let section = ForgePageSection.of(store.page, id)
        return HStack(spacing: NoopMetrics.space3) {
            Button {
                guard isHidden || canHide else { return }
                withAnimation(.snappy) { store.update { $0.setHidden(id, !isHidden) } }
            } label: {
                Image(systemName: isHidden ? "plus.circle.fill" : "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(isHidden ? tint : (canHide ? ForgeColor.destructive : ForgeColor.tertiary))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!isHidden && !canHide)
            .accessibilityLabel(Text(isHidden ? String(localized: "Show") : String(localized: "Hide")))
            Image(systemName: section.symbol).frame(width: 24)
                .foregroundStyle(isHidden ? ForgeColor.tertiary : tint)
                .accessibilityHidden(true)
            Text(section.title).font(.system(.body, weight: .semibold))
                .foregroundStyle(isHidden ? ForgeColor.secondary : ForgeColor.text)
            Spacer()
            if !isHidden {
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.snappy) {
                            let shown = visible
                            guard let i = shown.firstIndex(of: id), i > 0 else { return }
                            store.update { $0.move(id, onto: shown[i - 1]) }
                        }
                    } label: {
                        Image(systemName: "chevron.up").frame(width: 32, height: 32)
                    }
                    .disabled(!canMoveUp)
                    .accessibilityLabel(Text("Move earlier"))
                    Button {
                        withAnimation(.snappy) {
                            let shown = visible
                            guard let i = shown.firstIndex(of: id), i + 1 < shown.count else { return }
                            store.update { $0.move(id, onto: shown[i + 1]) }
                        }
                    } label: {
                        Image(systemName: "chevron.down").frame(width: 32, height: 32)
                    }
                    .disabled(!canMoveDown)
                    .accessibilityLabel(Text("Move later"))
                }
                .buttonStyle(.plain)
                .foregroundStyle(ForgeColor.secondary)
            }
        }
        .padding(.vertical, NoopMetrics.space2)
        .padding(.horizontal, NoopMetrics.rowSpacing)
        .forgeCard(padding: 4)
        .contentShape(Rectangle())
    }
}
#endif
