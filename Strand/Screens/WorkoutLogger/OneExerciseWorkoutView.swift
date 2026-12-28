#if os(iOS)
import SwiftUI
import UIKit
import StrandCore
import StrandDesign
import StrandAnalytics
import StrandTraining
import WhoopStore

/// One-exercise-at-a-time active strength workout (Design A for iPhone, `NoopVisualStyle.skin == .forge`).
///
/// The active exercise stays on screen after its last set is ticked so the wearer sees its ticks and
/// chooses "One more set", "Drop set", or "Next: …" (T1-75). High-frequency state (elapsed clock,
/// rest countdown, 1 Hz heart rate) lives in small leaf views so the page is not redrawn whole per tick.
struct OneExerciseWorkoutView: View {
    @ObservedObject var model: NativeWorkoutSessionModel
    let exercises: [TrainingExercise]
    let performance: TrainingPerformanceHistory
    let provider: WorkoutPhysiologyProvider
    let sourceText: String
    let watchFeed: WatchHeartRateFeed
    let effort: StrengthLiveEffort
    let readiness: GymRestReadiness
    let weightUnit: TrainingWeightUnit
    let effortPreference: TrainingEffortPreference
    let strapDoubleTapEnabled: Bool
    let fieldCoordinator: TrainingSetFieldCoordinator
    let hasRoutines: Bool
    let onOpenEffort: (Int, Int, NativeWorkoutSet) -> Void

    // Actions routed back to NativeWorkoutLoggerView's existing sheets, alerts and coordinators.
    let onMinimize: () -> Void
    let onRequestFinish: () -> Void
    let onDiscard: () -> Void
    let onAddExercise: () -> Void
    let onAddRoutine: () -> Void
    let onOpenDetail: (TrainingExercise) -> Void
    let onOpenPlateCalculator: (Double) -> Void
    let onOpenRest: (TrainingExercise, NativeWorkoutExercise, Bool) -> Void
    let onOpenNote: (NativeWorkoutExercise, String) -> Void
    let onOpenHistory: (NativeWorkoutExercise, TrainingExercise?) -> Void
    let onOpenSuperset: (UUID) -> Void
    let onOpenCircuit: (UUID) -> Void
    let onOpenHold: (UUID) -> Void
    let onChangeExercise: (NativeWorkoutExercise) -> Void
    let onMachineTaken: (UUID, TrainingExercise) -> Void
    let onReportPain: (UUID, TrainingExercise) -> Void
    let onSetCompletedHaptic: () -> Void

    /// The exercise currently shown. Kept explicitly so ticking the last set leaves the card on screen (T1-75).
    @State private var displayedExerciseId: UUID?
    @State private var showingHeartDetail = false
    @State private var showingEquipmentSheet = false
    @State private var customEquipmentText = ""
    @State private var showingWorkoutNoteSheet = false
    @State private var workoutNoteText = ""
    @FocusState private var focusedField: TrainingSetField?
    /// Every earlier session of each exercise here, read once: for "Last time" and the record mark.
    @State private var history: [String: [TrainingPerformanceHistory.Entry]] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var seenCursor: UUID?
    @State private var seenCompleted = 0

    /// What moves the page from outside it: the cursor, a completed set, a changed exercise list.
    private struct SessionPlace: Equatable {
        let cursor: UUID?
        let completed: Int
        let exercises: [String]
    }

    private var sessionPlace: SessionPlace {
        SessionPlace(cursor: model.draft.cursor?.exerciseId, completed: model.completedSetCount,
                     exercises: model.draft.exercises.map { "\($0.id)|\($0.exerciseId)" })
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            progressStrip
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    if let notice = model.strapNotice {
                        StrapTapNotice(text: notice) { model.dismissStrapNotice() }
                    }
                    if let day = model.lighterDay {
                        GymLighterDayCard(day: day,
                                          onTake: { model.answerLighterDay(took: true, choice: $0) },
                                          onDismiss: { model.answerLighterDay(took: false) })
                    }
                    // A running circuit stays on top; one not started or finished shows with its exercises.
                    ForEach(visibleCircuits, id: \.plan.groupId) { run in
                        circuitBanner(run)
                    }
                    if let eIndex = displayedExerciseIndex {
                        let exercise = model.draft.exercises[eIndex]
                        let definition = definition(for: exercise)
                        exerciseHeader(eIndex, exercise, definition: definition)
                        if let note = exercise.note, !note.isEmpty {
                            Text(note)
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .lineLimit(2)
                                .padding(.horizontal, NoopMetrics.space1)
                        }
                        if exercise.supersetId != nil {
                            Label("Superset", systemImage: "link")
                                .font(StrandFont.caption.weight(.semibold))
                                .foregroundStyle(StrandPalette.metricCyan)
                                .padding(.horizontal, NoopMetrics.space1)
                        }
                        setsCard(eIndex, exercise, definition: definition)
                        if exercise.sets.contains(where: { !$0.isCompleted }) {
                            quickActionPills(eIndex, exercise, definition: definition)
                        }
                    } else {
                        emptyState
                    }
                }
                .padding(.horizontal, NoopMetrics.screenPadding)
                .padding(.top, NoopMetrics.space3)
                .padding(.bottom, NoopMetrics.space4)
            }
            .scrollDismissesKeyboard(.interactively)
            if focusedField != nil {
                numberPadBar
            } else {
                bottomArea
            }
        }
        .forgeScreenBackground()
        .onAppear {
            syncInitialExercise()
            seenCursor = model.draft.cursor?.exerciseId
            seenCompleted = model.completedSetCount
            rebuildHistoryCache()
        }
        .onChange(of: sessionPlace) { place in
            follow(place)
            rebuildHistoryCache()
        }
        .onDisappear { fieldCoordinator.commitAll() }
        // Single selectAll owner for all number inputs on this page (1.11).
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField,
                  field.keyboardType == .decimalPad || field.keyboardType == .numberPad else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .sheet(isPresented: $showingHeartDetail) {
            OneExerciseHeartSheet(provider: provider, sourceText: sourceText,
                                  watchFeed: watchFeed, effort: effort)
                .presentationDetents([.medium, .large])
                .solidSheet()
        }
        .sheet(isPresented: $showingEquipmentSheet) {
            equipmentSheet
                .presentationDetents([.medium])
                .solidSheet()
        }
        .sheet(isPresented: $showingWorkoutNoteSheet) {
            workoutNoteSheet
                .presentationDetents([.medium])
                .solidSheet()
        }
    }

    // MARK: - Top bar & progress strip (1.2)

    private var topBar: some View {
        HStack(spacing: NoopMetrics.space2) {
            Button(action: onMinimize) {
                Image(systemName: "chevron.down")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(StrandPalette.surfaceRaised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Minimize workout"))

            VStack(alignment: .leading, spacing: 1) {
                Text(model.draft.title)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                OneExerciseElapsedClock(startedAt: model.draft.startedAt,
                                        plannedEndTs: model.draft.plannedEndTs,
                                        paused: model.draft.state != .active,
                                        pauses: model.draft.pauseIntervals ?? [])
            }
            .padding(.leading, NoopMetrics.space1)

            Spacer(minLength: NoopMetrics.space1)

            if provider != .none {
                OneExerciseHeartPill(provider: provider, watchFeed: watchFeed) {
                    showingHeartDetail = true
                }
            }

            optionsMenu
        }
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.top, NoopMetrics.space2)
        .padding(.bottom, NoopMetrics.space2)
    }

    private var progressStrip: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.draft.exercises.enumerated()), id: \.element.id) { index, exercise in
                let total = max(1, exercise.sets.count)
                let done = exercise.sets.filter(\.isCompleted).count
                let fraction = Double(done) / Double(total)
                let isCurrent = index == displayedExerciseIndex
                Button {
                    commitFocusedField()
                    displayedExerciseId = exercise.id
                    model.selectExercise(at: index)
                } label: {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(StrandPalette.surfaceInset)
                            Capsule()
                                .fill(StrandPalette.forgeTrainingAccent)
                                .frame(width: geo.size.width * min(1, max(0, fraction)))
                        }
                        .overlay {
                            if isCurrent {
                                Capsule()
                                    .strokeBorder(StrandPalette.textPrimary.opacity(0.65), lineWidth: 1)
                            }
                        }
                    }
                    .frame(height: 6)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(title(for: exercise)))
                .accessibilityValue(Text("\(done) of \(exercise.sets.count)"))
            }
        }
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.bottom, NoopMetrics.space1)
    }

    // MARK: - Options menu (1.9: everything else lives in ...)

    private var optionsMenu: some View {
        Menu {
            if let eIndex = displayedExerciseIndex {
                let exercise = model.draft.exercises[eIndex]
                let def = definition(for: exercise)
                let exTitle = title(for: exercise)

                Section(exTitle) {
                    if let def, exercise.sets.contains(where: { !$0.isCompleted }) {
                        Button(LoggerHelpText.taken) { onMachineTaken(exercise.id, def) }
                    }
                    Button {
                        commitFocusedField()
                        model.addOneWarmup(to: exercise.id, mode: def?.mode ?? .weightReps,
                                           incrementKg: weightStep(eIndex))
                    } label: {
                        Label("Add warm-up set", systemImage: "flame")
                    }
                    if def?.mode == .weightReps {
                        Button {
                            let target = exercise.sets.first(where: { !$0.isCompleted && $0.phase == .work })?.weightKg
                                ?? exercise.sets.first(where: { $0.phase == .work })?.weightKg ?? 60
                            onOpenPlateCalculator(target)
                        } label: {
                            Label("Plate calculator", systemImage: "plus.forwardslash.minus")
                        }
                    }
                    if model.draft.exercises.indices.contains(eIndex + 1) {
                        Button("Superset with next exercise") {
                            commitFocusedField()
                            model.supersetWithNext(exerciseIndex: eIndex)
                        }
                    }
                    if model.draft.exercises.count > 2 {
                        Button("Superset with others") { onOpenSuperset(exercise.id) }
                    }
                    if let group = exercise.supersetId, model.circuit(of: group)?.startedAtTs == nil {
                        Button("As a circuit on the clock") { onOpenCircuit(group) }
                    }
                    if exercise.supersetId != nil, let group = exercise.supersetId {
                        Button("Remove superset") { model.dissolveSuperset(group) }
                    }
                    if def?.mode.recordsRepetitions == true, def?.isUnilateral != true {
                        Button("Hold each repetition") { onOpenHold(exercise.id) }
                    }
                    if def?.mode == .bodyweightReps || def?.mode == .repetitions {
                        let on = model.recordsAddedWeight(exerciseIndex: eIndex)
                        Button(on ? "Stop recording added weight" : "Record added weight") {
                            model.setRecordsAddedWeight(exerciseIndex: eIndex, !on)
                        }
                    }
                    if let def {
                        Button {
                            onOpenRest(def, exercise, false)
                        } label: {
                            Label("Rest timer", systemImage: "timer")
                        }
                        Button {
                            onOpenRest(def, exercise, true)
                        } label: {
                            Label("Warm-up rest timer", systemImage: "timer")
                        }
                    }
                    Button {
                        onOpenNote(exercise, exTitle)
                    } label: {
                        Label("Exercise note", systemImage: "square.and.pencil")
                    }
                    Button {
                        onOpenHistory(exercise, def)
                    } label: {
                        Label("Exercise history", systemImage: "clock.arrow.circlepath")
                    }
                    if let def {
                        Button {
                            onOpenDetail(def)
                        } label: {
                            Label("How to do it", systemImage: "play.rectangle")
                        }
                    }
                    Button {
                        commitFocusedField()
                        model.moveExercise(exercise.id, by: -1)
                    } label: {
                        Label("Move up", systemImage: "arrow.up")
                    }
                    .disabled(eIndex == 0)
                    Button {
                        commitFocusedField()
                        model.moveExercise(exercise.id, by: 1)
                    } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    .disabled(eIndex + 1 >= model.draft.exercises.count)
                    Button("Change") {
                        commitFocusedField()
                        onChangeExercise(exercise)
                    }
                    if let def {
                        Button(JointPainText.action) { onReportPain(exercise.id, def) }
                    }
                    if exercise.sets.contains(where: { !$0.isCompleted }) {
                        Button("Skip remaining sets") { model.skipExercise(exercise.id) }
                    }
                    Button("Remove", role: .destructive) {
                        commitFocusedField()
                        model.removeExercise(exercise.id)
                    }
                }
            }

            Section("Workout") {
                Button {
                    commitFocusedField()
                    onAddExercise()
                } label: { Label("Add exercise", systemImage: "plus") }
                if hasRoutines {
                    Button {
                        commitFocusedField()
                        onAddRoutine()
                    } label: { Label("Add routine", systemImage: "list.bullet.rectangle") }
                }
                if let timer = model.activeTimer {
                    Button {
                        if timer.pausedRemainingSeconds == nil { model.pauseTimer() } else { model.resumeTimer() }
                    } label: {
                        Label(timer.pausedRemainingSeconds == nil ? "Pause" : "Resume",
                              systemImage: timer.pausedRemainingSeconds == nil ? "pause" : "play")
                    }
                }
                Button {
                    workoutNoteText = model.draft.note ?? ""
                    showingWorkoutNoteSheet = true
                } label: {
                    Label("Workout note", systemImage: "note.text")
                }
                if !model.isRetrospective {
                    Button {
                        commitFocusedField()
                        model.toggleWorkoutPause()
                    } label: {
                        Label(model.draft.state == .active ? "Pause workout" : "Resume workout",
                              systemImage: model.draft.state == .active ? "pause.fill" : "play.fill")
                    }
                }
                Button {
                    commitFocusedField()
                    onRequestFinish()
                } label: { Label("Finish workout", systemImage: "checkmark") }
                Button(role: .destructive) { onDiscard() } label: {
                    Label("Discard workout", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: 40, height: 40)
                .background(StrandPalette.surfaceRaised, in: Circle())
        }
        .accessibilityLabel(Text("Workout options"))
    }

    // MARK: - Exercise header (1.3, 1.8)

    private func exerciseHeader(_ eIndex: Int, _ exercise: NativeWorkoutExercise,
                                definition: TrainingExercise?) -> some View {
        let exTitle = title(for: exercise)
        let chipText = exercise.equipmentSnapshot?.usedEquipment
            ?? defaultEquipmentLabel(for: definition)
        let lastLine = lastTimeSummary(for: exercise, definition: definition)

        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Button {
                if let definition { onOpenDetail(definition) }
            } label: {
                Text(exTitle)
                    .font(StrandFont.title1.weight(.bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .disabled(definition == nil)

            HStack(spacing: NoopMetrics.space2) {
                Button {
                    customEquipmentText = exercise.equipmentSnapshot?.usedEquipment ?? ""
                    showingEquipmentSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(chipText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(StrandFont.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, NoopMetrics.space3)
                    .padding(.vertical, 6)
                    .background(StrandPalette.surfaceRaised, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Equipment used"))
                .accessibilityValue(Text(chipText))

                if let lastLine {
                    Text(lastLine)
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .padding(.top, NoopMetrics.space1)
    }

    // MARK: - Sets card (1.3, 1.4, 1.5)

    private func setsCard(_ eIndex: Int, _ exercise: NativeWorkoutExercise,
                          definition: TrainingExercise?) -> some View {
        let mode = TrainingSetColumns.effectiveMode(definition?.mode ?? .weightReps,
                                                    semantics: exercise.equipmentSnapshot?.loadSemantics)
        let unilateral = definition?.isUnilateral == true
        let activeSetIndex = exercise.sets.firstIndex(where: { !$0.isCompleted })

        return NoopCard {
            VStack(spacing: NoopMetrics.space1) {
                ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { sIndex, set in
                    let isCurrent = sIndex == activeSetIndex && !set.isCompleted
                    Group {
                    if isCurrent {
                        activeSetBox(eIndex, sIndex, set, exercise: exercise,
                                     mode: mode, unilateral: unilateral)
                            .padding(.vertical, NoopMetrics.space1)
                            .contextMenu { setContextMenu(eIndex, sIndex, set) }
                    } else {
                        compactSetRow(eIndex, sIndex, set, exercise: exercise,
                                      mode: mode, unilateral: unilateral)
                            .contextMenu { setContextMenu(eIndex, sIndex, set) }
                    }
                    }
                    // Swipe left to remove, as on the old page.
                    .modifier(SetSwipeToDelete(enabled: model.canRemoveSet(exerciseIndex: eIndex, setIndex: sIndex)) {
                        commitFocusedField()
                        model.removeSet(exerciseIndex: eIndex, setIndex: sIndex)
                    })
                }
            }
        }
    }

    private func compactSetRow(_ eIndex: Int, _ sIndex: Int, _ set: NativeWorkoutSet,
                               exercise: NativeWorkoutExercise, mode: TrainingMeasurementMode,
                               unilateral: Bool) -> some View {
        let label = shortSetLabel(set, index: sIndex, in: exercise.sets)
        let summary = TrainingSetText.summary(.init(set), mode: mode, unilateral: unilateral, unit: weightUnit)
        let record = set.isCompleted && isRecord(exercise, sIndex)
        return HStack(spacing: NoopMetrics.space3) {
            Text(label)
                .font(StrandFont.subhead.weight(.semibold).monospacedDigit())
                .foregroundStyle(set.phase == .warmup ? StrandPalette.metricAmber
                                 : set.isCompleted ? StrandPalette.textSecondary : StrandPalette.textTertiary)
                .frame(width: 24, alignment: .center)

            Text(summary)
                .font(StrandFont.subhead.weight(set.isCompleted ? .medium : .regular).monospacedDigit())
                .foregroundStyle(set.isCompleted ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                .lineLimit(1)

            if record {
                Image(systemName: "trophy.fill")
                    .font(.caption2)
                    .foregroundStyle(StrandPalette.forgeTrainingAccent)
            }

            Spacer(minLength: NoopMetrics.space1)

            if let effort = set.effort {
                Text(TrainingSetText.effort(effort))
                    .font(StrandFont.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(StrandPalette.textSecondary)
            }

            Button {
                commitFocusedField()
                let wasDone = set.isCompleted
                model.toggleSet(exerciseIndex: eIndex, setIndex: sIndex)
                if !wasDone { onSetCompletedHaptic() }
            } label: {
                ZStack {
                    if set.isCompleted {
                        Circle()
                            .fill(StrandPalette.forgeTrainingAccent)
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                    } else {
                        Circle()
                            .strokeBorder(StrandPalette.textTertiary.opacity(0.6), lineWidth: 1.5)
                    }
                }
                .frame(width: 26, height: 26)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(set.isCompleted ? "Mark set incomplete" : "Mark set complete"))
        }
        .frame(minHeight: 40)
        .padding(.horizontal, NoopMetrics.space1)
    }

    private func activeSetBox(_ eIndex: Int, _ sIndex: Int, _ set: NativeWorkoutSet,
                              exercise: NativeWorkoutExercise, mode: TrainingMeasurementMode,
                              unilateral: Bool) -> some View {
        let label = activeSetTitle(set, index: sIndex, in: exercise.sets)
        let prior = previousWorkingSetText(exercise: exercise, setIndex: sIndex, mode: mode, unilateral: unilateral)
        let inputs = TrainingSetColumns.inputs(mode: mode,
                                               semantics: exercise.equipmentSnapshot?.loadSemantics,
                                               unilateral: unilateral)
        let offer = model.loadOffer.flatMap { $0.exerciseId == exercise.id && $0.setId == set.id ? $0 : nil }

        return VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            HStack {
                Text(label)
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                if let prior {
                    // A tap copies last time's numbers into this set.
                    Button { copyPrevious(eIndex, sIndex, mode: mode, unilateral: unilateral) } label: {
                        Text("Last time \(prior)")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(1)
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Weight advice lives INSIDE the next set's box, never inserted above the card (1.4).
            if let offer {
                HStack(spacing: NoopMetrics.space2) {
                    Image(systemName: offer.next.move == .keep ? "equal.circle.fill"
                          : offer.next.move == .up ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(StrandPalette.forgeTrainingAccent)
                    Text(GymCoachText.nextSetTitle(offer.next, unit: weightUnit))
                        .font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Use it") { model.acceptLoadOffer() }
                        .font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                        .padding(.horizontal, NoopMetrics.space2)
                        .padding(.vertical, 4)
                        .background(StrandPalette.forgeTrainingAccent, in: Capsule())
                        .buttonStyle(.plain)
                    Button { model.dismissLoadOffer() } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, NoopMetrics.space2)
                .padding(.vertical, NoopMetrics.space2)
                .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(GymCoachText.nextSetReason(offer.next, unit: weightUnit))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Three fields side by side leave no room for the number, so the first one takes its own line.
            ForEach(inputs.count > 2 ? [Array(inputs.prefix(1)), Array(inputs.dropFirst())] : [inputs], id: \.self) { row in
                HStack(spacing: NoopMetrics.space2) {
                    ForEach(row, id: \.self) { input in
                        stepperControl(for: input, eIndex: eIndex, sIndex: sIndex, set: set)
                    }
                }
            }

            // Under the fields: the plate line comes and goes with the weight and must not move them.
            guidance(exercise)

            if !model.isRetrospective, model.activeTimer?.kind != .timedSet {
                if let hold = set.holdPerRepS {
                    actionPill("Hold \(hold) s", symbol: "play.fill", tinted: true) {
                        commitFocusedField()
                        model.startTimedSet(exerciseIndex: eIndex, setIndex: sIndex)
                    }
                    .accessibilityHint(Text("Starts the set and counts each repetition"))
                } else if inputs.contains(.seconds), mode != .distanceDuration {
                    actionPill("Start timed set", symbol: "timer", tinted: true) {
                        commitFocusedField()
                        // A countdown needs a length: an empty set gets 30 s, which − and + change.
                        place(set.id) {
                            let now = model.draft.exercises[$0].sets[$1]
                            if (now.targetDurationS ?? now.durationS ?? 0) == 0 {
                                model.adjustDuration(exerciseIndex: $0, setIndex: $1, by: 30)
                            }
                        }
                        model.startTimedSet(exerciseIndex: eIndex, setIndex: sIndex)
                    }
                }
            }
        }
        .padding(NoopMetrics.space3)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func stepperControl(for input: TrainingSetColumns.Input,
                                eIndex: Int, sIndex: Int, set: NativeWorkoutSet) -> some View {
        let id = set.id
        let plain = FloatingPointFormatStyle<Double>.number.grouping(.never)
        let whole: (String) -> Int? = { Int($0.trimmingCharacters(in: .whitespaces)) }
        let unit: String
        let metric: TrainingSetField.Metric
        let stored: String
        let step: (Int) -> Void
        // Writers look the set up by id when they run: the list can have moved since the typing.
        let commit: (String) -> Void
        switch input {
        case .weight:
            let increment = weightStep(eIndex)
            unit = weightUnit.symbol
            metric = .weight
            stored = set.weightKg.map {
                TrainingPreferences.displayWeight($0, unit: weightUnit).formatted(plain.precision(.fractionLength(0...2)))
            } ?? ""
            step = { model.adjustWeight(exerciseIndex: eIndex, setIndex: sIndex, by: Double($0) * increment) }
            commit = { raw in
                let kg = LiftFormat.number(raw).map { TrainingPreferences.kilograms(fromDisplay: $0, unit: weightUnit) }
                guard kg != nil || raw.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                place(id) { model.setWeight(exerciseIndex: $0, setIndex: $1, kg: kg) }
            }
        case .reps:
            unit = String(localized: "reps")
            metric = .reps
            stored = set.reps.map(String.init) ?? ""
            step = { model.adjustReps(exerciseIndex: eIndex, setIndex: sIndex, by: $0) }
            commit = { raw in
                guard let n = whole(raw) else { return }
                place(id) { model.setReps(exerciseIndex: $0, setIndex: $1, reps: n) }
            }
        case .left, .right:
            let left = input == .left
            unit = left ? String(localized: "left") : String(localized: "right")
            metric = left ? .leftReps : .rightReps
            stored = (left ? set.leftReps : set.rightReps).map(String.init) ?? ""
            step = { model.adjustSideReps(exerciseIndex: eIndex, setIndex: sIndex, left: left, by: $0) }
            commit = { raw in
                guard let n = whole(raw) else { return }
                place(id) { model.setSideReps(exerciseIndex: $0, setIndex: $1, left: left, reps: n) }
            }
        case .seconds:
            unit = String(localized: "sec")
            metric = .duration
            stored = set.durationS.map(String.init) ?? ""
            step = { model.adjustDuration(exerciseIndex: eIndex, setIndex: sIndex, by: $0 * 5) }
            commit = { raw in
                guard let n = whole(raw) else { return }
                place(id) {
                    let old = model.draft.exercises[$0].sets[$1].durationS ?? 0
                    model.adjustDuration(exerciseIndex: $0, setIndex: $1, by: n - old)
                }
            }
        case .distance:
            unit = "m"
            metric = .distance
            stored = set.distanceM.map { $0.formatted(plain.precision(.fractionLength(0...1))) } ?? ""
            step = { model.adjustDistance(exerciseIndex: eIndex, setIndex: sIndex, by: Double($0) * 10) }
            commit = { raw in
                guard let n = LiftFormat.number(raw) else { return }
                place(id) { model.setDistance(exerciseIndex: $0, setIndex: $1, meters: n) }
            }
        }
        let field = TrainingSetField(setId: id, metric: metric)
        return OneSetStepper(unit: unit, onStep: { delta in
            commitFocusedField()
            step(delta)
        }) {
            TrainingSetNumberField(stored: stored, field: field,
                                   decimal: metric == .weight || metric == .distance, suggested: false,
                                   differentiateWithoutColor: differentiateWithoutColor,
                                   // A text field cannot shrink its own text, so a long weight such as 102.5 is set smaller.
                                   font: StrandFont.number(stored.count > 5 ? 20 : stored.count > 4 ? 24 : 30).monospacedDigit(),
                                   focusedSetField: $focusedField, coordinator: fieldCoordinator,
                                   onCommitText: commit)
                .id(field)
        }
    }

    private func place(_ setId: UUID, _ apply: (Int, Int) -> Void) {
        for (e, exercise) in model.draft.exercises.enumerated() {
            if let s = exercise.sets.firstIndex(where: { $0.id == setId }) { return apply(e, s) }
        }
    }

    /// Over the number pad: the plate calculator for a weight, and Done.
    private var numberPadBar: some View {
        HStack {
            if focusedField?.metric == .weight {
                Button {
                    let setId = focusedField?.setId
                    commitFocusedField()
                    focusedField = nil
                    let kg = model.draft.exercises.lazy.flatMap(\.sets).first { $0.id == setId }?.weightKg
                    onOpenPlateCalculator(kg ?? 60)
                } label: {
                    Label("Plate calculator", systemImage: "plus.forwardslash.minus")
                }
            }
            Spacer()
            Button("Done") {
                commitFocusedField()
                focusedField = nil
            }
            .fontWeight(.semibold)
        }
        .font(StrandFont.subhead)
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.vertical, NoopMetrics.space3)
        .background(.bar)
    }

    /// Why today's target is what it is, the plates for this set, and the first-time hint.
    @ViewBuilder private func guidance(_ exercise: NativeWorkoutExercise) -> some View {
        let definition = definition(for: exercise)
        let reason = exercise.progressionReason.flatMap(ProgressionReasonText.text)
        let plates = plateLine(exercise, definition: definition)
        let firstTime = definition.flatMap { definition in
            FirstTimeGuide.hint(sets: exercise.sets, mode: definition.mode,
                                equipmentIds: exercise.equipmentSnapshot?.equipmentIds ?? definition.equipmentIds,
                                doneBefore: performance.wasDone(exercise.exerciseId))
        }
        ForEach([firstTime.map(LoggerHelpText.firstTime), reason, plates].compactMap { $0 }, id: \.self) { line in
            Text(line)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func plateLine(_ exercise: NativeWorkoutExercise, definition: TrainingExercise?) -> String? {
        let equipment = (exercise.equipmentSnapshot?.equipmentIds ?? definition?.equipmentIds ?? [])
            .map(TrainingDisplayNames.canonicalEquipment)
        let used = exercise.equipmentSnapshot?.usedEquipment
        // Plates belong to a bar: none once the person says they used something else.
        guard used == nil || used == String(localized: "Barbell") || used == String(localized: "Smith machine"),
              equipment.contains("barbell") || exercise.equipmentSnapshot?.barWeightKg != nil,
              let kg = exercise.sets.first(where: { !$0.isCompleted })?.weightKg,
              let plates = TrainingPreferences.platesPerSide(totalKg: kg, barKg: exercise.equipmentSnapshot?.barWeightKg)
        else { return nil }
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
        let list = plates.map { TrainingPreferences.displayWeight($0, unit: weightUnit).formatted(style) }
            .joined(separator: " + ")
        return String(localized: "Per side: \(list) \(weightUnit.symbol)")
    }

    private func copyPrevious(_ eIndex: Int, _ sIndex: Int, mode: TrainingMeasurementMode, unilateral: Bool) {
        let exercise = model.draft.exercises[eIndex]
        guard let number = NativeWorkoutEngine.workingSetNumber(of: sIndex, in: exercise.sets),
              let previous = lastEntry(exercise.exerciseId)?.workingSet(number: number) else { return }
        commitFocusedField()
        if [.weightReps, .weightedBodyweight, .assistedBodyweight].contains(mode), let kg = previous.weightKg {
            model.setWeight(exerciseIndex: eIndex, setIndex: sIndex, kg: kg)
        }
        if unilateral {
            if let left = previous.leftReps ?? previous.reps {
                model.setSideReps(exerciseIndex: eIndex, setIndex: sIndex, left: true, reps: left)
            }
            if let right = previous.rightReps ?? previous.reps {
                model.setSideReps(exerciseIndex: eIndex, setIndex: sIndex, left: false, reps: right)
            }
        } else if let reps = previous.reps {
            model.setReps(exerciseIndex: eIndex, setIndex: sIndex, reps: reps)
        }
    }

    // MARK: - Quick action pills under card (1.3, 1.6)

    private func quickActionPills(_ eIndex: Int, _ exercise: NativeWorkoutExercise,
                                  definition: TrainingExercise?) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            actionPill("Set", symbol: "plus") {
                commitFocusedField()
                model.addSet(to: exercise.id)
            }
            actionPill("Drop set", symbol: "arrow.down.right") {
                commitFocusedField()
                if let targetIndex = dropSetOriginIndex(in: exercise) {
                    model.addDropSet(exerciseIndex: eIndex, setIndex: targetIndex)
                }
            }
            .disabled(dropSetOriginIndex(in: exercise) == nil)
            actionPill("Note", symbol: "square.and.pencil") {
                onOpenNote(exercise, title(for: exercise))
            }
        }
    }

    private func actionPill(_ title: LocalizedStringKey, symbol: String,
                            tinted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(StrandFont.subhead.weight(.semibold))
                .foregroundStyle(tinted ? StrandPalette.forgeTrainingAccent : StrandPalette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(tinted ? StrandPalette.forgeTrainingAccent.opacity(0.18) : StrandPalette.surfaceRaised,
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom area: lifting, resting, or finished exercise (1.3, 1.4, 1.5)

    private var bottomArea: some View {
        VStack(spacing: NoopMetrics.space2) {
            if let timer = model.activeTimer {
                restCard(timer)
            }

            if let eIndex = displayedExerciseIndex {
                let exercise = model.draft.exercises[eIndex]
                if let openIdx = exercise.sets.firstIndex(where: { !$0.isCompleted }) {
                    if model.activeTimer == nil {
                        let btnTitle = completeButtonTitle(exercise: exercise, setIndex: openIdx)
                        primaryButton(btnTitle) {
                            completeActiveSet(eIndex: eIndex, sIndex: openIdx, exercise: exercise)
                        }
                        if strapDoubleTapEnabled, !model.isRetrospective {
                            Text("or double tap the strap")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                } else {
                    // Exercise finished: keep it on screen with quick extra-set actions and Next / Finish (T1-75).
                    if model.activeTimer == nil {
                        HStack(spacing: NoopMetrics.space2) {
                            actionPill("One more set", symbol: "plus", tinted: true) {
                                commitFocusedField()
                                model.addSet(to: exercise.id)
                            }
                            actionPill("Drop set", symbol: "arrow.down.right") {
                                if let target = dropSetOriginIndex(in: exercise) {
                                    model.addDropSet(exerciseIndex: eIndex, setIndex: target)
                                }
                            }
                            .disabled(dropSetOriginIndex(in: exercise) == nil)
                        }
                    }
                    if let nextIdx = nextOpenExerciseIndex(excluding: exercise.id) {
                        let nextName = title(for: model.draft.exercises[nextIdx])
                        primaryButton(String(localized: "Next: \(nextName)")) {
                            commitFocusedField()
                            displayedExerciseId = model.draft.exercises[nextIdx].id
                            model.selectExercise(at: nextIdx)
                        }
                    } else {
                        primaryButton(String(localized: "Finish workout")) {
                            onRequestFinish()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, NoopMetrics.screenPadding)
        .padding(.top, NoopMetrics.space2)
        .padding(.bottom, NoopMetrics.space3)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(StrandFont.rounded(20, weight: .bold))
                .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(StrandPalette.forgeTrainingAccent, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func restCard(_ timer: WorkoutTimerState) -> some View {
        let eIndex = displayedExerciseIndex
        let exercise = eIndex.map { model.draft.exercises[$0] }
        let allDone = exercise?.sets.allSatisfy(\.isCompleted) == true && timer.kind != .timedSet

        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                if effortPreference != .off, let rpeTarget = rpeTargetForRest {
                    inlineRpePicker(target: rpeTarget)
                }

                OneExerciseRestClockRow(timer: timer, model: model, effort: effort, provider: provider,
                                        watchFeed: watchFeed, readiness: readiness)

                if allDone, let eIndex, let exercise {
                    HStack(spacing: NoopMetrics.space2) {
                        actionPill("One more set", symbol: "plus", tinted: true) {
                            model.addSet(to: exercise.id)
                        }
                        actionPill("Drop set", symbol: "arrow.down.right") {
                            if let target = dropSetOriginIndex(in: exercise) {
                                model.addDropSet(exerciseIndex: eIndex, setIndex: target)
                            }
                        }
                        .disabled(dropSetOriginIndex(in: exercise) == nil)
                    }
                }
            }
        }
        // Pinned over the sets: at the largest sizes it hid them and cut "Skip" to "S…".
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func inlineRpePicker(target: (exerciseIndex: Int, setIndex: Int, number: Int, current: TrainingEffortRating?)) -> some View {
        let isRir = effortPreference == .rir
        let scale: TrainingEffortScale = isRir ? .rir : .rpe
        let choices: [Double] = isRir ? [4, 3, 2, 1, 0] : [6, 7, 8, 9, 10]
        let question = isRir
            ? String(localized: "Reps left on set \(target.number)?")
            : String(localized: "How hard was set \(target.number)?")

        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(question)
                .font(StrandFont.caption.weight(.medium))
                .foregroundStyle(StrandPalette.textSecondary)

            HStack(spacing: 6) {
                ForEach(choices, id: \.self) { whole in
                    let activeVal = target.current?.scale == scale ? target.current?.value : nil
                    let isSelected = activeVal == whole || activeVal == whole + 0.5
                    let shown = (isSelected && activeVal == whole + 0.5)
                        ? String(format: "%.1f", whole + 0.5)
                        : String(Int(whole))

                    Button {
                        let newVal: Double
                        if activeVal == whole, whole < 10 {
                            newVal = whole + 0.5
                        } else if activeVal == whole + 0.5 {
                            newVal = whole
                        } else {
                            newVal = whole
                        }
                        model.setEffort(exerciseIndex: target.exerciseIndex,
                                        setIndex: target.setIndex,
                                        scale: scale,
                                        value: newVal)
                    } label: {
                        Text(shown)
                            .font(StrandFont.subhead.weight(.bold).monospacedDigit())
                            .foregroundStyle(isSelected ? StrandPalette.surfaceBase : StrandPalette.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(isSelected ? StrandPalette.textPrimary : StrandPalette.surfaceInset,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(isRir ? "RIR" : "RPE") \(shown)"))
                }
            }
        }
    }

    // MARK: - Context menu on a set (1.9)

    @ViewBuilder
    private func setContextMenu(_ eIndex: Int, _ sIndex: Int, _ set: NativeWorkoutSet) -> some View {
        if effortPreference != .off {
            Button("Rate this set") {
                commitFocusedField()
                onOpenEffort(eIndex, sIndex, set)
            }
        }
        Button("Working set") {
            model.setKind(exerciseIndex: eIndex, setIndex: sIndex, phase: .work, intensifier: .none)
        }
        Button("Warm-up") {
            model.setKind(exerciseIndex: eIndex, setIndex: sIndex, phase: .warmup, intensifier: .none)
        }
        if set.phase == .work && set.parentSetId == nil {
            Button("Drop set") {
                model.addDropSet(exerciseIndex: eIndex, setIndex: sIndex)
            }
            Button("Rest-pause") {
                model.addTechniqueSegment(exerciseIndex: eIndex, setIndex: sIndex, intensifier: .restPause)
            }
        }
        Button("AMRAP") {
            model.setKind(exerciseIndex: eIndex, setIndex: sIndex, phase: .work, intensifier: .amrap)
        }
        Button("To failure") {
            model.setKind(exerciseIndex: eIndex, setIndex: sIndex, phase: .work, intensifier: .failure)
        }
        Divider()
        Button("Copy to the sets below") {
            commitFocusedField()
            model.copySetDown(exerciseIndex: eIndex, setIndex: sIndex)
        }
        .disabled(!model.canCopySetDown(exerciseIndex: eIndex, setIndex: sIndex))
        Button("Duplicate set") {
            commitFocusedField()
            model.duplicateSet(exerciseIndex: eIndex, setIndex: sIndex)
        }
        Button("Remove this set", role: .destructive) {
            commitFocusedField()
            model.removeSet(exerciseIndex: eIndex, setIndex: sIndex)
        }
        .disabled(!model.canRemoveSet(exerciseIndex: eIndex, setIndex: sIndex))
    }

    // MARK: - Sheets

    private var equipmentSheet: some View {
        let presets = [
            String(localized: "Barbell"),
            String(localized: "Dumbbell"),
            String(localized: "Chest press machine"),
            String(localized: "Cable"),
            String(localized: "Smith machine"),
            String(localized: "Machine"),
            String(localized: "Kettlebell"),
            String(localized: "Bodyweight")
        ]
        return NavigationStack {
            List {
                Section("What did you use?") {
                    TextField("For example, Chest press machine", text: $customEquipmentText)
                        .submitLabel(.done)
                }
                Section("Quick choices") {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset) {
                            if let eIndex = displayedExerciseIndex {
                                model.setUsedEquipment(model.draft.exercises[eIndex].id, preset)
                            }
                            showingEquipmentSheet = false
                        }
                    }
                    Button("Default for this exercise", role: .destructive) {
                        if let eIndex = displayedExerciseIndex {
                            model.setUsedEquipment(model.draft.exercises[eIndex].id, nil)
                        }
                        showingEquipmentSheet = false
                    }
                }
            }
            .forgeListBackground()
            .navigationTitle(Text("Equipment used"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingEquipmentSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let eIndex = displayedExerciseIndex {
                            model.setUsedEquipment(model.draft.exercises[eIndex].id, customEquipmentText)
                        }
                        showingEquipmentSheet = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var workoutNoteSheet: some View {
        NavigationStack {
            TextField("Workout notes", text: $workoutNoteText, axis: .vertical)
                .lineLimit(3...10)
                .padding(NoopMetrics.screenPadding)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle(Text("Workout note"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingWorkoutNoteSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            model.setWorkoutNote(workoutNoteText)
                            showingWorkoutNoteSheet = false
                        }
                        .fontWeight(.semibold)
                    }
                }
        }
    }

    private func circuitBanner(_ run: CircuitRun) -> some View {
        let members = model.draft.exercises.filter { $0.supersetId == run.plan.groupId }
        return WorkoutCircuitCard(run: run,
                                  stations: members.map { (title: title(for: $0), detail: stationDetail($0)) },
                                  model: model) { onOpenCircuit(run.plan.groupId) }
    }

    private var visibleCircuits: [CircuitRun] {
        let shown = displayedExerciseIndex.flatMap { model.draft.exercises[$0].supersetId }
        return (model.draft.circuits ?? []).filter { $0.isRunning || $0.plan.groupId == shown }
    }

    /// What one round asks of a station: its next open set, else its last.
    private func stationDetail(_ exercise: NativeWorkoutExercise) -> String {
        let work = exercise.sets.filter { $0.phase == .work }
        guard let set = work.first(where: { !$0.isCompleted }) ?? work.last else { return "" }
        let definition = definition(for: exercise)
        return TrainingSetText.summary(.init(set), mode: definition?.mode ?? .weightReps,
                                       unilateral: definition?.isUnilateral == true, unit: weightUnit)
    }

    private var emptyState: some View {
        VStack(spacing: NoopMetrics.space3) {
            Text("No exercises yet")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textSecondary)
            primaryButton(String(localized: "Add exercise")) { onAddExercise() }
        }
        .padding(.top, NoopMetrics.sectionGap)
    }

    // MARK: - Helpers

    /// Keeps the page on the exercise the session is on, from wherever it moved: add, postpone, skip,
    /// swap, the strap, the Watch. A finished exercise stays on screen (T1-75).
    private func follow(_ place: SessionPlace) {
        if place.cursor != seenCursor, let cursor = place.cursor,
           model.draft.exercises.contains(where: { $0.id == cursor }) {
            displayedExerciseId = cursor
        }
        // In a superset the next set belongs to the partner.
        if place.completed > seenCompleted, let shown = displayedExerciseIndex,
           let group = model.draft.exercises[shown].supersetId,
           let next = NativeWorkoutEngine.nextOpenSet(in: model.draft),
           model.draft.exercises[next.exercise].supersetId == group {
            displayedExerciseId = model.draft.exercises[next.exercise].id
        }
        seenCursor = place.cursor
        seenCompleted = place.completed
        if !model.draft.exercises.contains(where: { $0.id == displayedExerciseId }) { syncInitialExercise() }
    }


    private var displayedExerciseIndex: Int? {
        if let id = displayedExerciseId,
           let idx = model.draft.exercises.firstIndex(where: { $0.id == id }) {
            return idx
        }
        if model.draft.exercises.indices.contains(model.activeExerciseIndex) {
            return model.activeExerciseIndex
        }
        return model.draft.exercises.isEmpty ? nil : 0
    }

    private func syncInitialExercise() {
        if let nextSetId = model.nextSetReadout?.setId,
           let ex = model.draft.exercises.first(where: { $0.sets.contains { $0.id == nextSetId } }) {
            displayedExerciseId = ex.id
        } else {
            displayedExerciseId = model.draft.exercises.first?.id
        }
    }

    private func nextOpenExerciseIndex(excluding currentId: UUID) -> Int? {
        guard let currentIndex = model.draft.exercises.firstIndex(where: { $0.id == currentId }) else {
            return model.draft.exercises.firstIndex { $0.sets.contains { !$0.isCompleted } }
        }
        let ordered = Array((currentIndex + 1)..<model.draft.exercises.count) + Array(0..<currentIndex)
        return ordered.first { model.draft.exercises[$0].sets.contains { !$0.isCompleted } }
    }

    private func completeActiveSet(eIndex: Int, sIndex: Int, exercise: NativeWorkoutExercise) {
        commitFocusedField()
        focusedField = nil
        model.toggleSet(exerciseIndex: eIndex, setIndex: sIndex)
        onSetCompletedHaptic()
    }

    /// The set the running rest follows, so a set ticked on the strap or the Watch is the one asked about.
    private var rpeTargetForRest: (exerciseIndex: Int, setIndex: Int, number: Int, current: TrainingEffortRating?)? {
        guard let timer = model.activeTimer, timer.kind != .timedSet,
              let e = model.draft.exercises.firstIndex(where: { $0.id == timer.exerciseId }),
              let s = model.draft.exercises[e].sets.firstIndex(where: { $0.id == timer.setId }) else { return nil }
        let sets = model.draft.exercises[e].sets
        guard sets[s].isCompleted, sets[s].phase == .work else { return nil }
        return (e, s, NativeWorkoutEngine.workingSetNumber(of: s, in: sets) ?? (s + 1), sets[s].effort)
    }

    private func dropSetOriginIndex(in exercise: NativeWorkoutExercise) -> Int? {
        if let lastDone = exercise.sets.lastIndex(where: { $0.isCompleted && $0.phase == .work && $0.parentSetId == nil }) {
            return lastDone
        }
        return exercise.sets.firstIndex(where: { $0.phase == .work && $0.parentSetId == nil })
    }

    /// Writes what is typed now, before anything reads or moves the sets.
    private func commitFocusedField() {
        fieldCoordinator.commitAll()
    }

    private func definition(for exercise: NativeWorkoutExercise) -> TrainingExercise? {
        exercises.first { $0.id == exercise.exerciseId }
    }

    private func title(for exercise: NativeWorkoutExercise) -> String {
        definition(for: exercise).map { ExerciseNameText.title($0) } ?? exercise.exerciseId
    }

    private func defaultEquipmentLabel(for definition: TrainingExercise?) -> String {
        guard let first = definition?.equipmentIds.first else {
            return String(localized: "Equipment")
        }
        return TrainingDisplayNames.equipment(first)
    }

    private func weightStep(_ exerciseIndex: Int) -> Double {
        let exercise = model.draft.exercises[exerciseIndex]
        let def = definition(for: exercise)
        return TrainingPreferences.weightStep(for: GymCoachReads.equipmentIds(exercise, definition: def))
    }

    private func shortSetLabel(_ set: NativeWorkoutSet, index: Int, in sets: [NativeWorkoutSet]) -> String {
        if set.phase == .warmup { return "W" }
        if set.intensifier == .dropSet { return "D" }
        if set.intensifier == .restPause { return "RP" }
        if let n = NativeWorkoutEngine.workingSetNumber(of: index, in: sets) { return "\(n)" }
        return "\(index + 1)"
    }

    private func activeSetTitle(_ set: NativeWorkoutSet, index: Int, in sets: [NativeWorkoutSet]) -> String {
        if set.phase == .warmup { return String(localized: "Warm-up") }
        if set.intensifier == .dropSet { return String(localized: "Drop set") }
        if set.intensifier == .restPause { return String(localized: "Rest-pause") }
        if let n = NativeWorkoutEngine.workingSetNumber(of: index, in: sets) {
            return String(localized: "Set \(n)")
        }
        return String(localized: "Set \(index + 1)")
    }

    private func completeButtonTitle(exercise: NativeWorkoutExercise, setIndex: Int) -> String {
        let set = exercise.sets[setIndex]
        if set.phase == .warmup { return String(localized: "Warm-up done") }
        if set.intensifier == .dropSet { return String(localized: "Drop set done") }
        if let n = NativeWorkoutEngine.workingSetNumber(of: setIndex, in: exercise.sets) {
            return String(localized: "Set \(n) done")
        }
        return String(localized: "Set done")
    }

    private func rebuildHistoryCache() {
        for exercise in model.draft.exercises where history[exercise.exerciseId] == nil {
            history[exercise.exerciseId] = performance.entries(for: exercise.exerciseId)
        }
    }

    private func lastEntry(_ exerciseId: String) -> TrainingPerformanceHistory.Entry? {
        history[exerciseId]?.last(where: { !$0.workingSets.isEmpty })
    }

    /// A finished working set that beats every earlier set of the exercise on estimated 1RM.
    private func isRecord(_ exercise: NativeWorkoutExercise, _ setIndex: Int) -> Bool {
        let set = exercise.sets[setIndex]
        guard set.isCompleted, set.phase == .work else { return false }
        func reps(_ s: NativeWorkoutSet) -> Int? {
            s.reps ?? s.leftReps.flatMap { left in s.rightReps.map { min(left, $0) } }
        }
        var earlier: [(weightKg: Double?, reps: Int?)] = (history[exercise.exerciseId] ?? [])
            .flatMap(\.workingSets).map { ($0.weightKg, $0.completedReps) }
        earlier += exercise.sets.prefix(setIndex).filter { $0.isCompleted && $0.phase == .work }
            .map { ($0.weightKg, reps($0)) }
        return LiftMetrics.isEstimatedRecord(weightKg: set.weightKg, reps: reps(set), earlier: earlier)
    }

    private func lastTimeSummary(for exercise: NativeWorkoutExercise,
                                 definition: TrainingExercise?) -> String? {
        guard let entry = lastEntry(exercise.exerciseId) else { return nil }
        let mode = TrainingSetColumns.effectiveMode(definition?.mode ?? .weightReps,
                                                    semantics: exercise.equipmentSnapshot?.loadSemantics)
        let list = TrainingSetText.compactList(Array(entry.workingSets.prefix(4)),
                                               mode: mode,
                                               unilateral: definition?.isUnilateral == true,
                                               unit: weightUnit)
        return String(localized: "Last time \(list)")
    }

    private func previousWorkingSetText(exercise: NativeWorkoutExercise, setIndex: Int,
                                        mode: TrainingMeasurementMode, unilateral: Bool) -> String? {
        guard let number = NativeWorkoutEngine.workingSetNumber(of: setIndex, in: exercise.sets),
              let entry = lastEntry(exercise.exerciseId),
              let prev = entry.workingSet(number: number) else { return nil }
        return TrainingSetText.cell(prev, mode: mode, unilateral: unilateral, unit: weightUnit)
    }
}

// MARK: - Small leaf views (1.11: only leaf views observe live ticks / heart rate)

private struct OneExerciseElapsedClock: View {
    let startedAt: Int
    /// Set for a workout logged afterwards: its length is fixed.
    let plannedEndTs: Int?
    let paused: Bool
    let pauses: [WorkoutPauseInterval]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wall = Int(context.date.timeIntervalSince1970)
            let now = plannedEndTs.map { min($0, wall) } ?? wall
            let secs = StrengthSessionHeartRate.activeSeconds(
                start: startedAt, end: now,
                pauses: pauses.map { ($0.startedAtTs, $0.endedAtTs ?? now) })
            Text(ActiveSessionMiniBar.clock(secs))
                .font(StrandFont.caption.monospacedDigit())
                .foregroundStyle(paused ? StrandPalette.metricAmber : StrandPalette.textSecondary)
        }
    }
}

private struct OneExerciseHeartPill: View {
    let provider: WorkoutPhysiologyProvider
    @ObservedObject var watchFeed: WatchHeartRateFeed
    @EnvironmentObject private var liveHR: LiveHeartRate
    let onTap: () -> Void

    private var bpm: Int? {
        #if DEBUG
        if WorkoutLoggerDemo.isOn { return 131 }
        #endif
        return provider == .appleWatch ? watchFeed.bpm : liveHR.bpm
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Image(systemName: "heart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.chargeColor)
                Text(bpm.map(String.init) ?? "—")
                    .font(StrandFont.subhead.weight(.bold).monospacedDigit())
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(StrandPalette.surfaceRaised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Heart rate"))
        .accessibilityValue(Text(bpm.map { "\($0) bpm" } ?? "—"))
    }
}

private struct OneExerciseHeartSheet: View {
    let provider: WorkoutPhysiologyProvider
    let sourceText: String
    @ObservedObject var watchFeed: WatchHeartRateFeed
    @ObservedObject var effort: StrengthLiveEffort
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var liveHR: LiveHeartRate

    private var bpm: Int? {
        #if DEBUG
        if WorkoutLoggerDemo.isOn { return 131 }
        #endif
        return provider == .appleWatch ? watchFeed.bpm : liveHR.bpm
    }
    private var zone: Int { bpm.map { app.profile.hrZoneSet.zoneNumber(forBPM: Double($0)) } ?? 0 }

    var body: some View {
        VStack(spacing: NoopMetrics.sectionGap) {
            VStack(spacing: NoopMetrics.space1) {
                Text("HEART RATE")
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textSecondary)
                LiveHeartRateValue(bpm: bpm, zone: zone, size: 72)
                Text(LiveHeartRateStyle.zoneTitle(zone))
                    .font(StrandFont.subhead)
                    .foregroundStyle(LiveHeartRateStyle.tint(zone: zone))
            }
            VStack(spacing: 2) {
                Text(DomainTheme.effort.productName)
                    .font(StrandFont.overline)
                    .tracking(StrandFont.overlineTracking)
                    .foregroundStyle(StrandPalette.textSecondary)
                LiveEffortReadout(strain: effort.strain, size: 48)
            }
            HeartRateZoneRail(zone: zone)
            Text(sourceText)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .padding(NoopMetrics.screenPadding)
    }
}

private struct OneExerciseRestClockRow: View {
    let timer: WorkoutTimerState
    @ObservedObject var model: NativeWorkoutSessionModel
    let effort: StrengthLiveEffort
    let provider: WorkoutPhysiologyProvider
    let watchFeed: WatchHeartRateFeed
    let readiness: GymRestReadiness
    @State private var showsRestPage = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let remaining = max(0, WorkoutTimerCoordinator.remaining(timer, now: now))
            let total = max(1, timer.endsAtTs - timer.startedAtTs)
            let progress = min(1, max(0, Double(total - min(remaining, total)) / Double(total)))

            VStack(spacing: NoopMetrics.space2) {
                HStack(spacing: NoopMetrics.space2) {
                    // A tap opens the rest at full size.
                    Button { showsRestPage = true } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(WorkoutRestDock.clock(timer, now: now))
                                .font(StrandFont.number(36).monospacedDigit())
                                .foregroundStyle(StrandPalette.textPrimary)
                            if let moment = model.holdMoment(now: now) {
                                Text(StrengthRoundText.hold(moment))
                                    .font(StrandFont.caption.weight(.semibold))
                                    .foregroundStyle(StrandPalette.forgeTrainingAccent)
                            } else {
                                GymRestCaption(readiness: readiness,
                                               fallback: timer.kind == .timedSet ? "Time" : "Rest time")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Opens the rest page"))

                    restChip("−15") { model.adjustTimer(by: -15) }
                        .accessibilityLabel(Text("Subtract 15 seconds"))
                    restChip("+15") { model.adjustTimer(by: 15) }
                        .accessibilityLabel(Text("Add 15 seconds"))

                    Button {
                        if timer.kind == .timedSet { model.finishTimedSet() } else { model.skipRest() }
                    } label: {
                        Text(timer.kind == .timedSet ? "Finish" : "Skip")
                            .font(StrandFont.subhead.weight(.bold))
                            .foregroundStyle(StrandPalette.surfaceBase)
                            .padding(.horizontal, NoopMetrics.space4)
                            .frame(height: 44)
                            .background(StrandPalette.textPrimary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(StrandPalette.surfaceInset)
                        Capsule()
                            .fill(StrandPalette.forgeTrainingAccent)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
        }
        .sheet(isPresented: $showsRestPage) {
            ForgeRestPage(model: model, effort: effort, provider: provider, watchFeed: watchFeed,
                          readiness: readiness)
                .presentationDetents([.large])
        }
    }

    private func restChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(StrandFont.subhead.weight(.semibold).monospacedDigit())
                .foregroundStyle(StrandPalette.textPrimary)
                .padding(.horizontal, NoopMetrics.space3)
                .frame(height: 44)
                .background(StrandPalette.surfaceInset, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct OneSetStepper<Editor: View>: View {
    let unit: String
    let onStep: (Int) -> Void
    @ViewBuilder let editor: () -> Editor

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Button { onStep(-1) } label: {
                    Text(verbatim: "−")
                        .font(StrandFont.title2.weight(.semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: 34, height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                editor()

                Button { onStep(1) } label: {
                    Text(verbatim: "+")
                        .font(StrandFont.title2.weight(.semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: 34, height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(unit)
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
