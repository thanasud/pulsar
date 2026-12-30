import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandTraining
import WhoopStore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// The routine list's "Add" actions, in the same sheet presentation as editing a routine — replaces a
/// `Menu` popup so the two interactions feel like one component instead of two.
struct AddRoutineActionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onLibrary: () -> Void
    let onNewRoutine: () -> Void
    let onBuildPlan: () -> Void
    let onTemplates: () -> Void
    let onAddRoutine: () -> Void
    let onShare: () -> Void
    let onExportPDF: () -> Void
    let onImportPlan: () -> Void
    let onImportHistory: () -> Void
    let onImportHevyRoutines: () -> Void
    let onImportOpenGymPlan: () -> Void
    let onLogPastWorkout: () -> Void

    var body: some View {
        List {
            Section {
                actionRow("Build a plan", systemImage: "wand.and.stars", action: onBuildPlan)
                actionRow("Ready-made plans", systemImage: "square.grid.2x2", action: onTemplates)
            } footer: {
                Text("A new plan rests until you follow it.")
            }
            Section {
                actionRow("New routine", systemImage: "plus.rectangle.on.rectangle", action: onNewRoutine)
                actionRow("A routine from a template", systemImage: "doc.on.doc", action: onAddRoutine)
                actionRow("Exercise library", systemImage: "books.vertical", action: onLibrary)
            }
            Section("Import & export") {
                actionRow("Share training plan", systemImage: "square.and.arrow.up", action: onShare)
                actionRow("Export plan as PDF", systemImage: "doc.richtext", action: onExportPDF)
                actionRow("Import training plan", systemImage: "square.and.arrow.down", action: onImportPlan)
                actionRow("Import Hevy routines", systemImage: "list.bullet.rectangle", action: onImportHevyRoutines)
                actionRow("Import OpenGym plan", systemImage: "doc.badge.arrow.up", action: onImportOpenGymPlan)
                actionRow("Import FitNotes or Strong history", systemImage: "clock.arrow.circlepath",
                          action: onImportHistory)
                actionRow("Log past workout", systemImage: "calendar.badge.clock", action: onLogPastWorkout)
            }
        }
        .forgeListBackground()
        .navigationTitle(Text("Add"))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func actionRow(_ title: LocalizedStringKey, systemImage: String,
                           action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            action()
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

/// One routine's actions, in the same sheet presentation as editing it — replaces the "⋯" `Menu` popup.
struct RoutineActionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let routine: TrainingRoutine
    let onPreview: () -> Void
    let onEdit: () -> Void
    let onDuplicate: () -> Void

    var body: some View {
        List {
            Button { dismiss(); onPreview() } label: { Label("Preview", systemImage: "eye") }
            Button { dismiss(); onEdit() } label: { Label("Edit", systemImage: "slider.horizontal.3") }
            Button { dismiss(); onDuplicate() } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
        }
        .forgeListBackground()
        .navigationTitle(Text(routine.title))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

/// One day of the week in the new design's routine editor.
private struct ForgeWeekdayChip: View {
    let title: LocalizedStringKey
    let short: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: short)
                .font(StrandFont.caption.weight(.semibold))
                .foregroundStyle(isOn ? StrandPalette.forgeOnAccent : StrandPalette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Circle().fill(isOn ? StrandPalette.forgeAccent : StrandPalette.surfaceInset))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct RoutineEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State var routine: TrainingRoutine
    /// A routine that does not exist yet: nothing to delete, and nothing scheduled.
    let isNew: Bool
    @State var weekdays: Set<TrainingWeekday>
    let exercises: [TrainingExercise]
    /// The plan this routine belongs to, named so the wearer can see where it will appear.
    let programTitle: String?
    let onSave: (TrainingRoutine, Set<TrainingWeekday>) -> Void
    let onDelete: (UUID) -> Void
    @State private var showingExercises = false
    @State private var confirmingDelete = false
    @State private var circuitGroup: CircuitGroupRequest?
    @AppStorage(TrainingPreferences.newExerciseSetsKey) private var newExerciseSets =
        TrainingPreferences.defaultNewExerciseSets
    @AppStorage(TrainingPreferences.defaultRestKey) private var defaultRest =
        TrainingPreferences.defaultRestSeconds
    @AppStorage(TrainingPreferences.warmupRestKey) private var warmupRest =
        TrainingPreferences.defaultWarmupRestSeconds
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $routine.title)
                TextField("Notes", text: Binding(get: { routine.notes ?? "" },
                                                  set: { routine.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                Toggle("Exclude from automatic progression", isOn: $routine.excludeFromProgression)
            } header: {
                Text("Routine")
            } footer: {
                if let programTitle, !programTitle.isEmpty {
                    Text("Goes into \(programTitle).")
                }
            }
            Section {
                let muscles = TrainingMuscleProjection.routine(routine, exercises: exerciseById)
                if muscles.isEmpty {
                    Text("Muscle distribution becomes available after exercises are mapped.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    HStack(spacing: NoopMetrics.space3) {
                        TrainingMiniMusclePreview(values: muscles)
                        Text(TrainingRoutineMuscles.topNames(muscles).joined(separator: " · "))
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Muscle preview")
            } footer: {
                Text("The preview uses the same muscle mapping as completed-workout analytics.")
            }
            Section {
                if NoopVisualStyle.skin == .forge {
                    HStack(spacing: NoopMetrics.space1) {
                        ForEach(TrainingWeekday.allCases, id: \.rawValue) { weekday in
                            ForgeWeekdayChip(title: weekday.title,
                                             short: TrainingFlagshipText.weekdayShort(weekday.rawValue % 7),
                                             isOn: weekdays.contains(weekday)) {
                                if weekdays.contains(weekday) { weekdays.remove(weekday) } else { weekdays.insert(weekday) }
                            }
                        }
                    }
                } else {
                ForEach(TrainingWeekday.allCases, id: \.rawValue) { weekday in
                    Toggle(weekday.title, isOn: Binding(
                        get: { weekdays.contains(weekday) },
                        set: { enabled in
                            if enabled { weekdays.insert(weekday) } else { weekdays.remove(weekday) }
                        }))
                }
                }
            } header: {
                Text("Scheduled days")
            } footer: {
                Text("Other routines planned on the same days stay in place. A one-day change in the week view still takes priority.")
            }
            Section {
                ForEach(Array(routine.exercises.indices), id: \.self) { index in
                    NavigationLink {
                        RoutineExerciseEditor(entry: $routine.exercises[index],
                            exercise: exercises.first { $0.id == routine.exercises[index].exerciseId })
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((exercises.first { $0.id == routine.exercises[index].exerciseId }.map { ExerciseNameText.title($0) }
                                      ?? routine.exercises[index].exerciseId) as String)
                                if routine.exercises[index].supersetId != nil {
                                    Label("Superset", systemImage: "link")
                                        .font(.caption).foregroundStyle(StrandPalette.metricCyan)
                                }
                            }
                            Spacer(); Text("\(routine.exercises[index].sets.count) sets").foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if routine.exercises.indices.contains(index + 1) {
                            Button("Superset") { supersetWithNext(index) }.tint(StrandPalette.metricCyan)
                        }
                        if routine.exercises[index].supersetId != nil {
                            Button("Remove superset") {
                                routine.exercises[index].supersetId = nil
                                cleanSupersets()
                            }.tint(StrandPalette.textSecondary)
                        }
                    }
                }
                .onDelete { routine.exercises.remove(atOffsets: $0); cleanSupersets() }
                .onMove { RoutineEditing.move(&routine.exercises, from: $0, to: $1) }
                Button("Add exercise") { showingExercises = true }
            } header: {
                Text("Exercises")
            } footer: {
                // The same estimator the plan's own readout and the builder's trim use, so the
                // figure here is the figure everywhere.
                if !routine.exercises.isEmpty {
                    Text("About \(SessionEstimate.minutes(routine)) minutes, with the rests as set.")
                }
            }
            circuitSection
            Section("Progression") {
                Picker("Method", selection: $routine.defaultProgression.policy) {
                    Text("Off").tag(ProgressionPolicy.off)
                    Text("Linear").tag(ProgressionPolicy.linear)
                    Text("Double progression").tag(ProgressionPolicy.doubleProgression)
                    Text("Greyskull LP").tag(ProgressionPolicy.greyskullLP)
                    Text("Time progression").tag(ProgressionPolicy.time)
                    Text("Triple progression").tag(ProgressionPolicy.tripleProgression)
                }
                if routine.defaultProgression.policy != .off {
                    Stepper("Rep range: \(routine.defaultProgression.repsMin)–\(routine.defaultProgression.repsMax)",
                            value: $routine.defaultProgression.repsMax,
                            in: routine.defaultProgression.repsMin...50)
                    Stepper("Weight step: \(TrainingPreferences.formattedWeight(routine.defaultProgression.weightIncrementKg, unit: weightUnit))",
                            value: progressionWeightBinding,
                            in: weightUnit == .pounds ? 1...50 : 0.5...20,
                            step: weightUnit == .pounds ? 1 : 0.5)
                    Stepper(routine.defaultProgression.failuresBeforeDeload == 1 ? "Deload after 1 miss"
                            : "Deload after \(routine.defaultProgression.failuresBeforeDeload) misses",
                            value: $routine.defaultProgression.failuresBeforeDeload, in: 1...8)
                }
            }
            if !isNew {
                Section {
                    Button("Delete routine", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .forgeListBackground()
        .navigationTitle(isNew ? Text("New routine") : Text("Edit routine"))
        #if os(iOS)
        .toolbar { EditButton() }
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { routine.updatedAt = Int(Date().timeIntervalSince1970); onSave(routine, weekdays); dismiss() }
                    .disabled(routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || routine.exercises.isEmpty)
            }
        }
        .sheet(isPresented: $showingExercises) {
            NavigationStack {
                TrainingExerciseLibraryView(exercises: exercises, mode: .addToRoutine, onPick: { exercise in
                    // Settings › Training already says how many sets and how long a rest a new
                    // exercise should get, and the live session has always honoured it. The editor
                    // wrote three sets and two minutes regardless, so one wearer's two answers to
                    // the same question disagreed depending on where the exercise was added.
                    routine.exercises.append(.init(
                        exerciseId: exercise.id,
                        sets: RoutineSetPlan.defaults(for: exercise.mode, count: newExerciseSets),
                        restSeconds: defaultRest, warmupRestSeconds: warmupRest))
                    showingExercises = false
                })
            }
        }
        .confirmationDialog("Delete this routine?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete routine", role: .destructive) { onDelete(routine.id); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Completed workouts stay in your history.")
        }
    }

    /// Every superset of the routine, and whether it runs against a clock.
    @ViewBuilder private var circuitSection: some View {
        let groups = supersetGroups
        if !groups.isEmpty {
            Section {
                ForEach(groups, id: \.self) { group in
                    Button { circuitGroup = CircuitGroupRequest(id: group) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(routine.exercises.filter { $0.supersetId == group }.map { entry in
                                exerciseById[entry.exerciseId].map { ExerciseNameText.title($0) } ?? entry.exerciseId
                            }.joined(separator: " + ")).foregroundStyle(StrandPalette.textPrimary)
                            Text(circuit(of: group).map {
                                StrengthRoundText.circuit($0.kind) + " · " + StrengthRoundText.circuitPlan($0)
                            } ?? String(localized: "Set by set, without a clock"))
                                .font(.caption).foregroundStyle(StrandPalette.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: { Text("Supersets and circuits") } footer: { Text("Tap one to run it as rounds on the clock.") }
            .sheet(item: $circuitGroup) { request in
                CircuitSetupSheet(group: request.id, plan: circuit(of: request.id), onSave: { plan in
                    routine.circuits = (routine.circuits ?? []).filter { $0.groupId != plan.groupId } + [plan]
                }, onRemove: {
                    routine.circuits?.removeAll { $0.groupId == request.id }
                    if routine.circuits?.isEmpty == true { routine.circuits = nil }
                })
            }
        }
    }

    private var supersetGroups: [UUID] {
        var seen = Set<UUID>()
        return routine.exercises.compactMap(\.supersetId).filter { seen.insert($0).inserted }
    }

    private func circuit(of group: UUID) -> CircuitPlan? { routine.circuits?.first { $0.groupId == group } }

    private var progressionWeightBinding: Binding<Double> {
        Binding(
            get: { TrainingPreferences.displayWeight(routine.defaultProgression.weightIncrementKg,
                                                      unit: weightUnit) },
            set: { routine.defaultProgression.weightIncrementKg =
                TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit) })
    }

    private var exerciseById: [String: TrainingExercise] {
        Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func supersetWithNext(_ index: Int) {
        guard routine.exercises.indices.contains(index), routine.exercises.indices.contains(index + 1) else { return }
        let group = routine.exercises[index].supersetId ?? UUID()
        routine.exercises[index].supersetId = group
        routine.exercises[index + 1].supersetId = group
    }

    private func cleanSupersets() {
        let counts = Dictionary(grouping: routine.exercises.compactMap(\.supersetId), by: { $0 }).mapValues(\.count)
        for index in routine.exercises.indices {
            if let group = routine.exercises[index].supersetId, counts[group, default: 0] < 2 {
                routine.exercises[index].supersetId = nil
            }
        }
        // A circuit without its exercises would come back with the next superset of that id.
        let left = Set(routine.exercises.compactMap(\.supersetId))
        routine.circuits?.removeAll { !left.contains($0.groupId) }
        if routine.circuits?.isEmpty == true { routine.circuits = nil }
    }
}

private struct CircuitGroupRequest: Identifiable { let id: UUID }

/// Names the most involved muscles of a planned routine for compact previews.
private enum TrainingRoutineMuscles {
    static func topNames(_ values: [String: Double], limit: Int = 5) -> [String] {
        values.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { item in TrainingDisplayNames.muscle(item.key) }
    }
}

struct TrainingRoutinePreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let routine: TrainingRoutine
    let exercises: [String: TrainingExercise]
    let weekdays: Set<TrainingWeekday>
    /// Set where this page is the way to a routine; nil hides the buttons.
    var onEdit: (() -> Void)?
    var onDuplicate: (() -> Void)?
    let onStart: () -> Void

    private var scheduledDays: String {
        let symbols = Calendar.current.standaloneWeekdaySymbols
        return TrainingWeekday.allCases.filter(weekdays.contains)
            .map { symbols[$0.rawValue % 7] }
            .formatted(.list(type: .and))
    }

    var body: some View {
        List {
            let muscles = TrainingMuscleProjection.routine(routine, exercises: exercises)
            if !muscles.isEmpty || !weekdays.isEmpty {
                Section {
                    if !muscles.isEmpty {
                        HStack(spacing: NoopMetrics.space3) {
                            TrainingMiniMusclePreview(values: muscles)
                            Text(TrainingRoutineMuscles.topNames(muscles).joined(separator: " · "))
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if !weekdays.isEmpty {
                        Label {
                            Text(scheduledDays)
                        } icon: {
                            Image(systemName: "calendar")
                        }
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                } header: {
                    Text("Muscle preview")
                }
            }
            Section {
                ForEach(Array(routine.exercises.enumerated()), id: \.element.id) { index, entry in
                    HStack(alignment: .top, spacing: NoopMetrics.space3) {
                        Text((index + 1).formatted())
                            .font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textTertiary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(exercises[entry.exerciseId].map { ExerciseNameText.title($0) } ?? entry.exerciseId)
                                .font(StrandFont.headline)
                            let working = entry.sets.filter { $0.phase == .work }.count
                            Text(working == 1 ? "1 working set · \(entry.restSeconds) sec rest"
                                              : "\(working) working sets · \(entry.restSeconds) sec rest")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            if entry.sets.contains(where: { $0.phase == .warmup }) {
                                Text("Includes warm-up sets")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.metricCyan)
                            }
                            if entry.supersetId != nil {
                                Label("Superset", systemImage: "link")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.metricCyan)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Workout preview")
            } footer: {
                let values = TrainingMuscleProjection.routine(routine, exercises: exercises)
                Text(values.isEmpty
                     ? String(localized: "Muscle distribution becomes available after exercises are mapped.")
                     : String(localized: "The preview uses the same muscle mapping as completed-workout analytics."))
            }
        }
        .forgeListBackground()
        .navigationTitle(routine.title)
        .safeAreaInset(edge: .bottom) {
            Button {
                dismiss()
                onStart()
            } label: {
                Label("Start workout", systemImage: "play.fill")
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
            }
            .buttonStyle(.noopProminent).tint(StrandPalette.accent)
            .padding(NoopMetrics.screenPadding)
            .background(.ultraThinMaterial)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItemGroup(placement: .primaryAction) {
                if let onDuplicate { Button("Duplicate") { dismiss(); onDuplicate() } }
                if let onEdit { Button("Edit") { dismiss(); onEdit() } }
            }
        }
    }
}

private struct RoutineExerciseEditor: View {
    @Binding var entry: RoutineExercise
    let exercise: TrainingExercise?
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    var body: some View {
        Form {
            Section {
                Stepper("Rest: \(entry.restSeconds) sec", value: $entry.restSeconds, in: 0...600, step: 15)
                if exercise?.mode == .weightReps {
                    HStack {
                        Text("Bar weight")
                        Spacer()
                        TextField(weightUnit.symbol, value: Binding(
                            get: { TrainingPreferences.displayWeight(entry.barWeightKg ?? 20, unit: weightUnit) },
                            set: { entry.barWeightKg = TrainingPreferences.kilograms(fromDisplay: $0,
                                                                                     unit: weightUnit) }),
                                  format: .number.precision(.fractionLength(0...2)))
                            .multilineTextAlignment(.trailing).frame(width: 90)
                        Text(weightUnit.symbol).foregroundStyle(.secondary)
                    }
                }
                TextField("Exercise notes", text: Binding(get: { entry.note ?? "" },
                    set: { entry.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
            }
            Section("Sets") {
                ForEach(Array(entry.sets.indices), id: \.self) { index in
                    RoutineSetEditor(set: $entry.sets[index], mode: exercise?.mode ?? .weightReps,
                                     number: index + 1)
                }
                .onDelete { entry.sets.remove(atOffsets: $0) }
                Button("Add working set") { entry.sets.append(.init(repsMin: 8, repsMax: 12)) }
                Button("Add warm-up set") { entry.sets.append(.init(phase: .warmup, repsMin: 8, repsMax: 8)) }
            }
            ExerciseProgressionSections(entry: $entry, exercise: exercise)
        }
        .forgeListBackground()
        .navigationTitle(exercise.map { ExerciseNameText.title($0) } ?? String(localized: "Exercise"))
    }
}

private struct RoutineSetEditor: View {
    @Binding var set: RoutineSetPlan
    let mode: TrainingMeasurementMode
    let number: Int
    var weightUnitSetting = TrainingWeightUnitSetting()
    private var weightUnit: TrainingWeightUnit {
        weightUnitSetting.unit
    }

    var body: some View {
        DisclosureGroup("Set \(number) · \(kind)") {
            Picker("Type", selection: $set.phase) {
                Text("Working set").tag(TrainingSetPhase.work)
                Text("Warm-up").tag(TrainingSetPhase.warmup)
            }
            Picker("Technique", selection: $set.intensifier) {
                Text("Normal").tag(TrainingSetIntensifier.none)
                Text("Drop set").tag(TrainingSetIntensifier.dropSet)
                Text("Rest-pause").tag(TrainingSetIntensifier.restPause)
                Text("AMRAP").tag(TrainingSetIntensifier.amrap)
                Text("To failure").tag(TrainingSetIntensifier.failure)
            }
            switch mode {
            case .weightReps, .weightedBodyweight, .assistedBodyweight:
                trainingWeight("Target weight", value: $set.targetWeightKg)
                repRange
            case .bodyweightReps, .repetitions:
                repRange
            case .weightDuration:
                trainingWeight("Target weight", value: $set.targetWeightKg)
                optionalInteger("Target time", value: $set.targetDurationS, suffix: "sec")
            case .distanceWeight:
                trainingWeight("Target weight", value: $set.targetWeightKg)
                optionalNumber("Target distance", value: $set.targetDistanceM, suffix: "m")
            case .duration:
                optionalInteger("Target time", value: $set.targetDurationS, suffix: "sec")
            case .distanceDuration:
                optionalNumber("Target distance", value: $set.targetDistanceM, suffix: "m")
                optionalInteger("Target time", value: $set.targetDurationS, suffix: "sec")
            }
        }
    }

    private var kind: String {
        if set.phase == .warmup { return String(localized: "Warm-up") }
        switch set.intensifier {
        case .none: return String(localized: "Working set")
        case .dropSet: return String(localized: "Drop set")
        case .restPause: return String(localized: "Rest-pause")
        case .amrap: return "AMRAP"
        case .failure: return String(localized: "To failure")
        }
    }

    private var repRange: some View {
        VStack {
            optionalInteger("Minimum reps", value: $set.repsMin, suffix: "")
            optionalInteger("Maximum reps", value: $set.repsMax, suffix: "")
        }
    }

    private func optionalNumber(_ title: LocalizedStringKey, value: Binding<Double?>,
                                suffix: String) -> some View {
        HStack {
            Text(title); Spacer()
            TextField("—", value: value, format: .number.precision(.fractionLength(0...2)))
                .multilineTextAlignment(.trailing).frame(width: 90)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
        }
    }

    private func trainingWeight(_ title: LocalizedStringKey, value: Binding<Double?>) -> some View {
        let displayed = Binding<Double?>(
            get: { value.wrappedValue.map { TrainingPreferences.displayWeight($0, unit: weightUnit) } },
            set: { newValue in
                value.wrappedValue = newValue.map {
                    TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit)
                }
            })
        return optionalNumber(title, value: displayed, suffix: weightUnit.symbol)
    }

    private func optionalInteger(_ title: LocalizedStringKey, value: Binding<Int?>,
                                 suffix: String) -> some View {
        HStack {
            Text(title); Spacer()
            TextField("—", value: value, format: .number)
                .multilineTextAlignment(.trailing).frame(width: 90)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
        }
    }
}

struct TrainingScheduleEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let routines: [TrainingRoutine]
    let planTitle: String?
    let onSave: ([TrainingWeekday: [UUID]]) -> Void
    @State private var schedule: [TrainingWeekday: [UUID]]

    init(program: TrainingProgram?, routines: [TrainingRoutine],
         onSave: @escaping ([TrainingWeekday: [UUID]]) -> Void) {
        self.routines = routines
        planTitle = program?.title
        self.onSave = onSave
        _schedule = State(initialValue: program?.schedule ?? [:])
    }

    var body: some View {
        List {
            if routines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.title2).foregroundStyle(StrandPalette.textTertiary)
                    Text("No routines yet").font(StrandFont.subhead.weight(.semibold))
                    Text("Create or add a routine before building your week.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                ForEach(TrainingWeekday.allCases, id: \.rawValue) { weekday in
                    Section(weekday.title) {
                        ForEach(routines) { routine in
                            Toggle(routine.title, isOn: Binding(
                                get: { schedule[weekday, default: []].contains(routine.id) },
                                set: { enabled in set(routine.id, on: weekday, enabled: enabled) }))
                        }
                    }
                }
            }
        }
        .forgeListBackground()
        .navigationTitle(NoopVisualStyle.skin == .forge
                         ? Text("Every week") : planTitle.map { Text(verbatim: $0) } ?? Text("Weekly schedule"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { onSave(schedule); dismiss() }.disabled(routines.isEmpty)
            }
        }
    }

    private func set(_ routineId: UUID, on weekday: TrainingWeekday, enabled: Bool) {
        var ids = schedule[weekday] ?? []
        if enabled {
            if !ids.contains(routineId) { ids.append(routineId) }
        } else {
            ids.removeAll { $0 == routineId }
        }
        schedule[weekday] = ids
    }
}

struct TrainingDayEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let date: Date
    let routines: [TrainingRoutine]
    let onSave: (TrainingDayOverride) -> Void
    let onReset: (String) -> Void
    @State private var selected: Set<UUID>
    @State private var isRest: Bool
    private let day: String

    init(date: Date, plan: TrainingPlan,
         onSave: @escaping (TrainingDayOverride) -> Void,
         onReset: @escaping (String) -> Void) {
        self.date = date
        routines = plan.routines
        self.onSave = onSave
        self.onReset = onReset
        let dayKey = TrainingHubModel.dayString(date)
        day = dayKey
        let existing = plan.overrides.last { $0.day == dayKey }
        // The day as it stands, a rotation's turn included (L7), not the weekday's first routine.
        let weekly = plan.effectiveRoutineIds(day: dayKey, weekday: TrainingHubModel.weekday(date))
        _selected = State(initialValue: Set(existing?.routineIds ?? weekly))
        _isRest = State(initialValue: existing?.isRest ?? false)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Rest day", isOn: $isRest)
            } footer: {
                Text("A day change affects this date only. Your weekly schedule stays intact.")
            }
            if !isRest {
                Section("Routines") {
                    ForEach(routines) { routine in
                        Toggle(routine.title, isOn: Binding(
                            get: { selected.contains(routine.id) },
                            set: { enabled in
                                if enabled { selected.insert(routine.id) }
                                else { selected.remove(routine.id) }
                            }))
                    }
                }
            }
            Section {
                Button("Use weekly schedule") { onReset(day); dismiss() }
            }
        }
        .forgeListBackground()
        .navigationTitle(date.formatted(.dateTime.weekday(.wide).day().month()))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let ordered = routines.map(\.id).filter(selected.contains)
                    onSave(TrainingDayOverride(day: day, routineIds: ordered, isRest: isRest))
                    dismiss()
                }
            }
        }
    }
}

extension TrainingWeekday {
    var title: LocalizedStringKey {
        switch self {
        case .monday: return "Monday"
        case .tuesday: return "Tuesday"
        case .wednesday: return "Wednesday"
        case .thursday: return "Thursday"
        case .friday: return "Friday"
        case .saturday: return "Saturday"
        case .sunday: return "Sunday"
        }
    }
}
