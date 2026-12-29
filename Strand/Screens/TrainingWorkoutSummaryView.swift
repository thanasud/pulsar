import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

struct StrengthWorkoutSummaryView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    @StateObject private var profile = ProfileStore()
    @State private var workout: NativeWorkout
    let exercises: [TrainingExercise]
    let performance: TrainingPerformanceHistory
    /// The routines the workout may have been started from, read once at finish.
    let routines: [TrainingRoutine]
    /// Called after the routines were saved with this workout's numbers, so screens holding the plan reload.
    let onRoutinesSaved: () -> Void
    @State private var targetUpdate: RoutineTargetUpdate?
    @State private var targetUpdateState = TargetUpdateState.offered
    @State private var highlights: StrengthSessionHighlights?
    /// The one sentence on what the session brought.
    @State private var takeaway: String?
    @State private var canonicalRow: WorkoutRow?
    @State private var hrPoints: [TrendPoint] = []
    @State private var zoneMinutes: [Double]?
    @State private var loadedPhysiology = false
    @State private var titleSaveTask: Task<Void, Never>?
    @State private var showsPicture = false
    @State private var showsRoutineSheet = false
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    /// The guided level shows the sentence and what is asked, and the rest on a tap (`WorkoutDetail`).
    @AppStorage(WorkoutDetail.key) private var detailRaw = ""
    @State private var showsEverything = false
    /// The night to come (`SessionEchoCardView`).
    @State private var echo: SessionEchoCard?
    private var brief: Bool { WorkoutDetail.resolve(detailRaw) == .guided && !showsEverything }
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    private enum TargetUpdateState { case offered, saving, saved, failed }


    init(workout: NativeWorkout, exercises: [TrainingExercise], performance: TrainingPerformanceHistory,
         routines: [TrainingRoutine] = [], onRoutinesSaved: @escaping () -> Void = {}) {
        _workout = State(initialValue: workout)
        self.exercises = exercises
        self.performance = performance
        self.routines = routines
        self.onRoutinesSaved = onRoutinesSaved
        let update = RoutineTargetUpdate.make(workout: workout, routines: routines,
                                              now: Int(Date().timeIntervalSince1970))
        _targetUpdate = State(initialValue: update.isEmpty ? nil : update)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: NoopMetrics.sectionGap) {
                    NoopCard(tint: StrandPalette.chargeColor) {
                        VStack(spacing: NoopMetrics.space3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 46)).foregroundStyle(StrandPalette.chargeColor)
                            Text("Workout complete").font(StrandFont.title1.weight(.bold))
                            Text(workout.title).font(StrandFont.subhead)
                                .foregroundStyle(StrandPalette.textSecondary)
                            if let takeaway {
                                Text(takeaway).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: NoopMetrics.space4) {
                                summary("Active", duration(summary.activeDurationS))
                                summary("Work sets", summary.workingSetCount.formatted())
                                if NoopVisualStyle.skin == .forge, let strain = canonicalRow?.strain {
                                    let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
                                    let strainText = UnitFormatter.effortDisplay(strain, scale: scale)
                                    summary(LocalizedStringKey(DomainTheme.effort.productName), strainText)
                                }
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    if NoopVisualStyle.skin == .forge {
                        exerciseBreakdown
                    }
                    // Asked while the session is still felt; each muscle is one tap and none is required.
                    StrengthAfterSessionCards(workoutId: workout.id, onRoutinesSaved: onRoutinesSaved)
                    SessionEchoCardView(card: echo)
                    if brief {
                        WorkoutShowEverythingButton { showsEverything = true }
                    } else {
                        sessionFacts
                        routineTargets
                        // A session run from a routine has the card above, which updates the routine it
                        // came from; a freestyle one can become a routine of its own.
                        if NoopVisualStyle.skin != .forge, workout.routineIds.isEmpty {
                            KeepSessionAsRoutineCard(workout: workout, onSaved: onRoutinesSaved)
                        }
                        progress
                        let muscles = TrainingMuscleProjection.workout(workout, exercises: exerciseById)
                        if !muscles.isEmpty {
                            NoopCard {
                                HStack(spacing: NoopMetrics.space4) {
                                    TrainingMiniMusclePreview(values: muscles)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Muscles trained").font(StrandFont.headline)
                                        Text(topMuscles(muscles).joined(separator: " · "))
                                            .font(StrandFont.subhead)
                                            .foregroundStyle(StrandPalette.textSecondary)
                                    }
                                    Spacer()
                                }
                            }
                        }
                        heartRate
                        zones
                        if NoopVisualStyle.skin != .forge {
                            exerciseBreakdown
                        }
                        titleCard
                    sessionNote
                    SessionRPECard(startTs: workout.startedAt, sport: workout.title,
                                   durationS: canonicalRow?.durationS ?? Double(summary.activeDurationS))
                    provenance
                }
                }
                .padding(NoopMetrics.screenPadding)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle(Text("Summary"))
            .toolbar {
                if NoopVisualStyle.skin == .forge {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            if workout.routineIds.isEmpty {
                                Button { showsRoutineSheet = true } label: {
                                    Label("Save as routine", systemImage: "square.and.arrow.down")
                                }
                            }
                            Button { showsPicture = true } label: {
                                Label("Share as a picture", systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(.body, weight: .semibold))
                        }
                        .accessibilityLabel(Text("Workout actions"))
                    }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showsPicture = true } label: { Label("Share as a picture", systemImage: "square.and.arrow.up") }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showsPicture) { StrengthWorkoutPictureSheet(workout: workout, exercises: exerciseById) }
            .sheet(isPresented: $showsRoutineSheet) {
                NavigationStack {
                    ScrollView {
                        KeepSessionAsRoutineCard(workout: workout, onSaved: onRoutinesSaved)
                            .padding(NoopMetrics.screenPadding)
                    }
                    .background(StrandPalette.surfaceBase.ignoresSafeArea())
                    .navigationTitle(Text("Save as routine"))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsRoutineSheet = false } }
                    }
                }
            }
            .task { echo = await SessionEchoCardView.read(startTs: workout.startedAt, repo: repo) }
            .task {
                takeaway = SessionTakeawayText.strength(workout: workout, exercises: exerciseById, history: performance)
                highlights = StrengthSessionHighlights.make(workout: workout, exercises: exerciseById,
                                                            history: performance)
                await loadPhysiology()
            }
        }
    }

    private var summary: NativeWorkoutSummary { NativeWorkoutEngine.summary(for: workout) }

    private var exerciseById: [String: TrainingExercise] {
        Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
    }

    private var sessionFacts: some View {
        NoopCard {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: NoopMetrics.gap)],
                      alignment: .leading, spacing: NoopMetrics.gap) {
                // The time beside "Active" above, shown only when pauses made it longer: two equal times
                // in one summary read as two different facts.
                if summary.elapsedDurationS - summary.activeDurationS >= 60 {
                    fact("Elapsed", duration(summary.elapsedDurationS))
                }
                fact("Warm-up sets", summary.warmupSetCount.formatted())
                fact("Exercises", summary.exerciseCount.formatted())
                if summary.loadedVolumeKg > 0 { fact("Loaded volume", volume(summary.loadedVolumeKg)) }
            }
        }
    }

    /// Offers this workout's weights and repetitions as the routine's new targets, so a wearer who went
    /// up mid-session does not have to open the editor and type the same numbers again. Shown only when
    /// a planned set was performed with other numbers; nothing changes until the button is pressed.
    @ViewBuilder private var routineTargets: some View {
        if let update = targetUpdate {
            NoopCard(tint: StrandPalette.chargeColor) {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    Text("Update your routine").font(StrandFont.headline)
                    Text(routineTargetsText(update))
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    switch targetUpdateState {
                    case .offered, .saving:
                        NoopButton("Use today's numbers next time", systemImage: "arrow.triangle.2.circlepath",
                                   kind: .secondary, fullWidth: true) { saveRoutineTargets(update) }
                            .disabled(targetUpdateState == .saving)
                    case .saved:
                        Label("Routine updated", systemImage: "checkmark.circle.fill")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.chargeColor)
                    case .failed:
                        Label("The routine couldn't be saved. Nothing was changed; try again.", systemImage: "exclamationmark.triangle.fill")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.metricAmber)
                        NoopButton("Try again", kind: .secondary, fullWidth: true) { saveRoutineTargets(update) }
                    }
                }
            }
        }
    }

    private func routineTargetsText(_ update: RoutineTargetUpdate) -> String {
        let names = update.exerciseIds.map { exerciseById[$0].map { ExerciseNameText.title($0) } ?? $0 }
            .formatted(.list(type: .and))
        return String(localized: "Today's weights or repetitions differ from your routine for \(names). Save them as the targets for your next session?")
    }

    private func saveRoutineTargets(_ update: RoutineTargetUpdate) {
        targetUpdateState = .saving
        Task {
            do {
                for routine in update.routines { try await repo.saveNativeTrainingRoutine(routine) }
                targetUpdateState = .saved
                onRoutinesSaved()
            } catch {
                targetUpdateState = .failed
            }
        }
    }

    /// Records and per-exercise movement against this wearer's own earlier sessions.
    @ViewBuilder private var progress: some View {
        if let highlights, !highlights.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("Progress", overline: "Against your own history")
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        ForEach(highlights.records) { record in
                            HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                                Image(systemName: "trophy.fill")
                                    .font(.caption).foregroundStyle(StrandPalette.metricAmber)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.exerciseTitle).font(StrandFont.subhead.weight(.semibold))
                                    Text(recordText(record))
                                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if !highlights.changes.isEmpty {
                            if !highlights.records.isEmpty { Divider().overlay(StrandPalette.hairline) }
                            ForEach(highlights.changes) { change in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(change.exerciseTitle).font(StrandFont.subhead)
                                    Spacer(minLength: NoopMetrics.space2)
                                    Text(changeText(change))
                                        .font(StrandFont.caption.monospacedDigit())
                                        .foregroundStyle(StrandPalette.textSecondary)
                                        .multilineTextAlignment(.trailing)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        Text("A record compares this session with every earlier session of the same exercise. An estimated one-rep maximum is a projection, not a lift you performed.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func recordText(_ record: StrengthSessionHighlights.Record) -> String {
        let value = TrainingSetText.weight(record.valueKg, unit: weightUnit)
        let previous = TrainingSetText.weight(record.previousKg, unit: weightUnit)
        switch record.kind {
        case .estimatedOneRepMax:
            return String(localized: "New estimated 1RM: \(value), previously \(previous)")
        case .heaviestSet:
            return String(localized: "New heaviest set: \(value), previously \(previous)")
        }
    }

    private func changeText(_ change: StrengthSessionHighlights.Change) -> String {
        var parts: [String] = []
        if let delta = change.deltaKg {
            parts.append(TrainingPreferences.formattedWeight(delta, unit: weightUnit, signed: true))
        }
        if let reps = change.deltaReps {
            parts.append(String(localized: "\(reps.formatted(.number.sign(strategy: .always()))) reps"))
        }
        let date = Date(timeIntervalSince1970: TimeInterval(change.previousTs))
            .formatted(date: .abbreviated, time: .omitted)
        return String(localized: "\(parts.joined(separator: " · ")) versus \(date)")
    }

    /// Every exercise with the sets as they were logged, including warm-ups and exercise notes.
    private var exerciseBreakdown: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Exercises", overline: "What you logged")
            ForEach(workout.exercises) { exercise in
                let definition = exerciseById[exercise.exerciseId]
                NoopCard {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(definition.map { ExerciseNameText.title($0) } ?? exercise.exerciseId)
                                .font(StrandFont.subhead.weight(.semibold))
                            Spacer()
                            if exercise.supersetId != nil {
                                Label("Superset", systemImage: "link")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.metricCyan)
                            }
                        }
                        ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                            HStack(spacing: 8) {
                                // Numbered as in the logger: working sets from one, warm-ups as W.
                                Text(set.phase == .warmup ? "W"
                                     : NativeWorkoutEngine.workingSetNumber(of: index, in: exercise.sets)
                                        .map { $0.formatted() } ?? "—")
                                    .font(StrandFont.caption.weight(.bold)).frame(width: 22)
                                    .foregroundStyle(set.phase == .warmup ? StrandPalette.textTertiary
                                                                          : StrandPalette.textSecondary)
                                Text(TrainingSetText.summary(.init(set), mode: definition?.mode ?? .weightReps,
                                                             unilateral: definition?.isUnilateral == true))
                                    .font(StrandFont.caption.monospacedDigit())
                                Spacer()
                                if let effort = set.effort {
                                    Text(TrainingSetText.effort(effort))
                                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let note = exercise.note, !note.isEmpty {
                            Text(note).font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    /// A default title ("Freestyle workout", or the routine names) is set at start; this lets a wearer
    /// replace it once they know what the session turned out to be. Debounced like the in-session note,
    /// since every keystroke would otherwise re-write the workout's exercises and sets in SQLite.
    private var titleCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 5) {
                Text("Workout title").font(StrandFont.subhead.weight(.semibold))
                TextField("Workout title (optional)", text: Binding(
                    get: { workout.title },
                    set: { newTitle in
                        workout.title = newTitle
                        titleSaveTask?.cancel()
                        titleSaveTask = Task {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                            guard !Task.isCancelled else { return }
                            try? await repo.renameNativeWorkout(workout, title: newTitle)
                        }
                    }))
            }
        }
    }

    @ViewBuilder private var sessionNote: some View {
        if let note = workout.note, !note.isEmpty {
            NoopCard {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Session note").font(StrandFont.subhead.weight(.semibold))
                    Text(note).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var heartRate: some View {
        if hrPoints.count >= 3 {
            ChartCard(title: "HEART RATE", subtitle: "Recorded during this workout",
                      trailing: canonicalRow?.avgHr.map { String(localized: "avg \($0)") },
                      tint: StrandPalette.metricRose) {
                TrendChart(points: hrPoints, gradient: Gradient(colors: [StrandPalette.metricRose.opacity(0.3), StrandPalette.metricRose]),
                           valueRange: hrRange, height: 130,
                           valueFormat: { String(localized: "\(Int($0.rounded())) bpm") },
                           dateFormat: { $0.formatted(date: .omitted, time: .shortened) },
                           accessibilityLabel: String(localized: "Heart rate during this workout"),
                           workoutTimeAxis: hrPoints[0].date...max(hrPoints[0].date, hrPoints[hrPoints.count - 1].date), zoomable: true)
            } footer: {
                ChartFooter([
                    ("Avg", canonicalRow?.avgHr.map { "\($0) bpm" } ?? "–"),
                    ("Peak", canonicalRow?.maxHr.map { "\($0) bpm" } ?? "–")
                ])
            }
        } else if loadedPhysiology, workout.physiologyProvider != WorkoutPhysiologyProvider.none {
            NoopCard {
                Label("No heart-rate samples are available for this workout.", systemImage: "heart.slash")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    @ViewBuilder private var zones: some View {
        if let zones = zoneMinutes, zones.count == 5, zones.reduce(0, +) > 0 {
            let total = zones.reduce(0, +)
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("HR Zones", overline: "Recorded heart rate",
                              trailing: String(localized: "\(Int(total.rounded()))m in zone"))
                NoopCard(tint: StrandPalette.effortColor) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(0..<5, id: \.self) { index in
                                Rectangle().fill(StrandPalette.hrZoneColor(index + 1))
                                    .frame(width: max(0, CGFloat(zones[index] / total) * geo.size.width))
                            }
                        }
                    }
                    .frame(height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel(String(localized: "Heart-rate zone split"))
                }
            }
        }
    }

    private var provenance: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 5) {
                Text("Data source").font(StrandFont.subhead.weight(.semibold))
                Text(sourceDescription).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                if let coverage = workout.hrCoverage {
                    Text(String(localized: "Heart-rate coverage: \(Int((coverage * 100).rounded()))%"))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    private var sourceDescription: String {
        switch workout.physiologyProvider {
        case .appleWatch: return String(localized: "Sets logged in NOOP · heart rate from Apple Watch")
        case .noopBand: return String(localized: "Sets logged in NOOP · heart rate from NOOP band")
        case .externalTracker: return String(localized: "Sets logged in NOOP · heart rate from selected tracker")
        case .some(.none), nil:
            return String(localized: "Sets logged in NOOP · no heart-rate tracker selected")
        }
    }

    private var hrRange: ClosedRange<Double> {
        let values = hrPoints.map(\.value)
        guard let low = values.min(), let high = values.max(), high > low else { return 40...180 }
        let padding = max(5, (high - low) * 0.15)
        return max(30, low - padding)...(high + padding)
    }

    private func loadPhysiology() async {
        let history = await repo.resolvedStrengthHistory(days: 2)
        let id = "noop-native:\(workout.id.uuidString)"
        guard let session = history.sessions.first(where: { $0.workout.id == id }) else {
            loadedPhysiology = true
            return
        }
        canonicalRow = session.canonicalRow
        let source = session.canonicalRow?.source ?? ""
        let buckets = await repo.workoutHrBuckets(from: workout.startedAt, to: workout.endedAt, source: source)
        hrPoints = buckets.map { TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm) }
        zoneMinutes = await repo.workoutZoneMinutes(from: workout.startedAt, to: workout.endedAt,
                                                    zoneSet: profile.hrZoneSet, source: source)
        loadedPhysiology = true
    }

    /// "3 min" or "1 hr, 5 min" in the reader's language. "0:03" read as three seconds as easily as minutes.
    private func duration(_ seconds: Int) -> String {
        let minutes = WorkoutDuration.displayedMinutes(seconds: Double(seconds))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func volume(_ kilograms: Double) -> String {
        TrainingPreferences.formattedWeight(kilograms, unit: weightUnit)
    }

    private func summary(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(StrandFont.number(20)).foregroundStyle(StrandPalette.textPrimary)
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        }.frame(maxWidth: .infinity)
    }

    private func fact(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(StrandFont.number(18)).foregroundStyle(StrandPalette.textPrimary)
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        }
    }

    private func topMuscles(_ values: [String: Double]) -> [String] {
        values.sorted { $0.value > $1.value }.prefix(5).map { item in
            TrainingDisplayNames.muscle(item.key)
        }
    }
}

struct PastWorkoutStartView: View {
    @Environment(\.dismiss) private var dismiss
    let routines: [TrainingRoutine]
    let trackers: [SessionTrackerAttribution]
    let onStart: ([TrainingRoutine], SessionTrackerAttribution?, Date, Int) -> Void
    @State private var date = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
    @State private var durationMinutes = 60
    @State private var routineIds = Set<UUID>()
    @State private var trackerId: String?

    var body: some View {
        Form {
            Section("When") {
                DatePicker("Start", selection: $date, in: ...Date())
                Stepper("Duration: \(durationMinutes) min", value: $durationMinutes, in: 5...300, step: 5)
            }
            Section("Routines") {
                if routines.isEmpty {
                    Text("No routine selected. A freestyle entry will open.").foregroundStyle(.secondary)
                } else {
                    ForEach(routines) { routine in
                        Toggle(routine.title, isOn: Binding(get: { routineIds.contains(routine.id) }, set: { enabled in
                            if enabled { routineIds.insert(routine.id) } else { routineIds.remove(routine.id) }
                        }))
                    }
                }
            }
            Section("Tracker used for this workout") {
                Picker("Tracker", selection: $trackerId) {
                    Text("No tracker").tag(String?.none)
                    ForEach(trackers, id: \.trackerId) { tracker in
                        Text(tracker.model ?? tracker.manufacturer ?? String(localized: "Tracker"))
                            .tag(tracker.trackerId)
                    }
                }
                Text("Choose only the device worn for this session. NOOP does not average multiple trackers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Log past workout"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Continue") {
                    let selected = routines.filter { routineIds.contains($0.id) }
                    let tracker = trackers.first { $0.trackerId == trackerId }
                    onStart(selected, tracker, date, durationMinutes * 60)
                }
            }
        }
    }
}
