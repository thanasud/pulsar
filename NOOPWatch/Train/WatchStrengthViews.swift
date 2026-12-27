import SwiftUI
import UIKit
import WatchKit
import StrandDesign
import StrandTraining
import StrandWatchLink

// MARK: - Strength on the wrist
//
// Pages, left to right as in Apple's Workout app: controls, the set logger (or the rest), the exercise
// list, Now Playing. How the exercise is done opens from the small animation on the logger. The logger
// is one screen without scrolling, so the Digital Crown always turns the number on the card: pick weight
// or reps with a tap, dial it, "Set done".

struct WatchStrengthSessionView: View {
    let model: WatchStrengthSessionModel
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            WatchStrengthControlsPage(model: model, onAction: { page = 1 }).tag(0)
            WatchStrengthLoggerPage(model: model).tag(1)
            WatchStrengthExerciseListPage(model: model, onSelect: { page = 1 }).tag(3)
            WatchNowPlayingPage().tag(4)
        }
        .tabViewStyle(.page)
        .toolbar(.hidden, for: .navigationBar)
        .watchCanvas()
    }
}

// MARK: Logger

struct WatchStrengthLoggerPage: View {
    let model: WatchStrengthSessionModel
    @Environment(WatchWorkoutSession.self) private var workout
    @State private var field: WatchStrengthSessionModel.Field = .weight
    /// The field being typed on the number pad (a second tap on the chosen number).
    @State private var typing: TypedField?

    struct TypedField: Identifiable {
        let field: WatchStrengthSessionModel.Field
        let focus: WatchStrengthSessionModel.Focus
        var id: String { "\(focus.exercise)-\(focus.set)-\(field.rawValue)" }
    }

    var body: some View {
        Group {
            if let asked = model.pendingEffort, let scale = model.effortScale {
                WatchEffortPrompt(model: model, focus: asked, scale: scale)
            } else if let rest = model.activeRest {
                WatchRestView(model: model, timer: rest)
            } else if let focus = model.position {
                card(focus)
            } else if model.draft?.exercises.isEmpty ?? true {
                emptyState
            } else {
                allDone
            }
        }
        .scenePadding(.horizontal)
        // OLED black: the logger's numbers carry the colour.
        .watchCanvas()
        .sheet(item: $typing) { typed in
            WatchNumberPad(title: Self.unit(typed.field, pounds: model.pounds),
                           initial: model.value(typed.field, at: typed.focus)
                               ?? model.startValue(typed.field, at: typed.focus),
                           allowsDecimal: [.weight, .distance].contains(typed.field)) { value in
                let range = model.range(typed.field)
                model.setValue(min(range.upperBound, max(range.lowerBound, value)), for: typed.field, at: typed.focus)
            }
        }
    }

    private func card(_ focus: WatchStrengthSessionModel.Focus) -> some View {
        let fields = model.fields(forExercise: focus.exercise)
        let selected = fields.contains(field) ? field : (fields.first ?? .reps)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title(ofExercise: focus.exercise))
                        .font(ForgeWatchPalette.Font.label)
                        .foregroundStyle(ForgeWatchPalette.training)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    // The dots say which set this is and how many are done; the line only adds what they
                    // cannot (a superset, a pause) and the pulse.
                    HStack(spacing: 6) {
                        let marks = model.setMarks(ofExercise: focus.exercise)
                        if marks.count > 1 {
                            WatchSetDots(marks: marks, current: focus.set)
                        }
                        if let note = statusLine(focus) {
                            Text(verbatim: note)
                                .font(ForgeWatchPalette.Font.caption)
                                .foregroundStyle(ForgeWatchPalette.effort)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The movement, small and running; a tap shows it large with the muscles and steps.
                NavigationLink {
                    WatchExerciseMediaView(exerciseId: model.draft?.exercises[focus.exercise].exerciseId ?? "",
                                           definition: model.definition(ofExercise: focus.exercise))
                } label: {
                    WatchExerciseAnimation(exerciseId: model.draft?.exercises[focus.exercise].exerciseId ?? "") {
                        Image(systemName: "figure.strengthtraining.traditional")
                            .font(ForgeWatchPalette.Font.value)
                            .foregroundStyle(ForgeWatchPalette.training)
                    }
                    .frame(width: 40, height: 40)
                }
                // Below the system clock, which shares this corner.
                .padding(.top, 18)
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Show the exercise"))
                .watchDimmable(hides: true)
            }
            // Weight and reps (or whatever the exercise logs) side by side, each a big number. A tap puts
            // one under the Crown and the minus and plus; nothing is shown twice.
            let inputs = fields.filter { $0 != .rpe }
            HStack(spacing: 4) {
                ForEach(inputs) { f in
                    valueTile(f, focus: focus, selected: f == selected, large: inputs.count <= 2)
                }
            }
            .modifier(WatchCrownSteps { steps in
                let range = model.range(selected)
                let next = model.startValue(selected, at: focus) + Double(steps) * model.step(selected)
                model.setValue(min(range.upperBound, max(range.lowerBound, next)), for: selected, at: focus)
            })
            .id("\(focus.exercise)-\(focus.set)-\(selected.rawValue)")
            Button {
                model.completeCurrentSet()
            } label: {
                Label("Set done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.training))
            .watchPrimaryHandGesture()
            .disabled(model.isPaused)
            HStack(spacing: 4) {
                if let last = model.lastTime(focus) {
                    Text("Last time: \(WatchTrainFormat.setLine(last, pounds: model.pounds))")
                        .foregroundStyle(ForgeWatchPalette.tertiaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                if let bpm = workout.bpm {
                    HStack(spacing: 2) {
                        WatchBeatingHeart(bpm: bpm)
                        Text(verbatim: String(bpm))
                            .foregroundStyle(ForgeWatchPalette.heart)
                    }
                    .lineLimit(1)
                }
            }
            .font(ForgeWatchPalette.Font.caption)
            .watchDimmable(hides: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: focus) { _, _ in field = fields.first ?? .reps }
    }

    /// "Superset" or "Paused" when they apply; the set itself is in the dots.
    private func statusLine(_ focus: WatchStrengthSessionModel.Focus) -> String? {
        var parts: [String] = []
        if model.draft?.exercises[focus.exercise].supersetId != nil { parts.append(String(localized: "Superset")) }
        if model.isPaused { parts.append(String(localized: "Paused")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One field of the set: its number large, its unit under it. Ringed while the Crown turns it.
    private func valueTile(_ f: WatchStrengthSessionModel.Field, focus: WatchStrengthSessionModel.Focus,
                           selected: Bool, large: Bool) -> some View {
        Button {
            // First tap: this number goes under the Crown. Tap it again to type it.
            WKInterfaceDevice.current().play(.click)
            if selected { typing = TypedField(field: f, focus: focus) } else { field = f }
        } label: {
            VStack(spacing: 0) {
                Text(verbatim: model.value(f, at: focus).map { Self.text(f, $0) } ?? "–")
                    .font(large ? ForgeWatchPalette.Font.hero : ForgeWatchPalette.Font.large)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(Self.unit(f, pounds: model.pounds))
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(selected ? ForgeWatchPalette.training : ForgeWatchPalette.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, large ? 4 : 2)
            .frame(maxWidth: .infinity)
            .background(selected ? ForgeWatchPalette.tileRaised : ForgeWatchPalette.tile,
                        in: RoundedRectangle(cornerRadius: ForgeWatchPalette.Metrics.tileCorner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ForgeWatchPalette.Metrics.tileCorner, style: .continuous)
                .strokeBorder(selected ? ForgeWatchPalette.training : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Self.unit(f, pounds: model.pounds)))
        .accessibilityValue(Text(verbatim: model.value(f, at: focus).map { Self.text(f, $0) } ?? "–"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? Text("Tap to type the number") : Text("Tap to set it with the Digital Crown"))
    }

    static func text(_ field: WatchStrengthSessionModel.Field, _ value: Double) -> String {
        switch field {
        // The watch's decimal separator ("77,5" in German), the phone's rounding (two decimals at most).
        case .weight, .rpe, .distance:
            return ((value * 100).rounded() / 100).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        case .reps, .left, .right: return String(Int(value.rounded()))
        case .seconds: return WatchTrainFormat.clock(value)
        }
    }

    static func unit(_ field: WatchStrengthSessionModel.Field, pounds: Bool) -> String {
        switch field {
        case .weight: return WatchTrainFormat.weightUnit(pounds: pounds)
        case .reps: return String(localized: "reps")
        case .left: return String(localized: "left")
        case .right: return String(localized: "right")
        case .seconds: return String(localized: "time")
        case .distance: return String(localized: "m")
        case .rpe: return String(localized: "RPE")
        }
    }

    private var emptyState: some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            Image(systemName: "dumbbell.fill")
                .font(.title2)
                .foregroundStyle(ForgeWatchPalette.training)
            Text("Add an exercise to start logging.")
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .multilineTextAlignment(.center)
            NavigationLink {
                WatchExercisePickerView(model: model)
            } label: {
                Label("Add exercise", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.training))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var allDone: some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title)
                .foregroundStyle(ForgeWatchPalette.positive)
            Text("Every set is done")
                .font(ForgeWatchPalette.Font.value)
                .foregroundStyle(ForgeWatchPalette.primaryText)
            NavigationLink {
                WatchStrengthFinishView(model: model)
            } label: {
                Text("Finish").frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(ForgeWatchPalette.training))
            .watchPrimaryHandGesture()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Effort

/// Right after "Set done": how hard was it, on the phone's scale (RPE or reps in reserve). The Crown
/// sets it; the rest already runs underneath and shows once this is answered or skipped.
struct WatchEffortPrompt: View {
    let model: WatchStrengthSessionModel
    let focus: WatchStrengthSessionModel.Focus
    let scale: TrainingEffortScale
    @State private var value: Double = 0

    var body: some View {
        VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            (scale == .rpe ? Text("How hard was it?") : Text("Reps left in reserve?"))
                .font(ForgeWatchPalette.Font.label)
                .foregroundStyle(ForgeWatchPalette.secondaryText)
                .multilineTextAlignment(.center)
            VStack(spacing: 0) {
                Text(verbatim: value.formatted(.number.precision(.fractionLength(0...1))))
                    .font(ForgeWatchPalette.Font.hero)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .contentTransition(.numericText())
                Text(verbatim: scale == .rpe ? "RPE" : "RIR")
                    .font(ForgeWatchPalette.Font.unit)
                    .foregroundStyle(ForgeWatchPalette.training)
            }
            .frame(maxWidth: .infinity)
            .focusable()
            .digitalCrownRotation($value, from: model.effortRange(scale).lowerBound,
                                  through: model.effortRange(scale).upperBound, by: model.effortStep(scale),
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            HStack(spacing: 6) {
                Button { model.skipEffort() } label: { Text("Skip").frame(maxWidth: .infinity) }
                    .buttonStyle(.watchAction(ForgeWatchPalette.primaryText, filled: false))
                Button { model.rateEffort(value) } label: { Text("Save").frame(maxWidth: .infinity) }
                    .buttonStyle(.watchAction(ForgeWatchPalette.training))
                    .watchPrimaryHandGesture()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { value = model.effortStart(scale, at: focus) }
    }
}

// MARK: Rest

struct WatchRestView: View {
    let model: WatchStrengthSessionModel
    let timer: WorkoutTimerState
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = WorkoutTimerCoordinator.remaining(timer, now: Int(context.date.timeIntervalSince1970))
            let total = max(1, timer.endsAtTs - timer.startedAtTs)
            VStack(spacing: 10) {
                WatchDial(fraction: Double(remaining) / Double(total), color: ForgeWatchPalette.rest) { diameter in
                    VStack(spacing: 0) {
                        (timer.kind == .restPause ? Text("Rest-pause") : Text("Rest"))
                            .font(ForgeWatchPalette.Font.label)
                            .foregroundStyle(ForgeWatchPalette.rest)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(WatchTrainFormat.clock(TimeInterval(remaining)))
                            .font(ForgeWatchPalette.Font.dial(diameter))
                            .foregroundStyle(ForgeWatchPalette.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
                HStack(spacing: 6) {
                    if remaining > 0 {
                        Button { model.adjustRest(by: -15) } label: { Text(verbatim: "−15").frame(width: 34) }
                            .buttonStyle(.watchAction(ForgeWatchPalette.primaryText, filled: false))
                            .accessibilityLabel(Text("15 seconds less"))
                    }
                    exitButton(over: remaining <= 0)
                    if remaining > 0 {
                        Button { model.adjustRest(by: 15) } label: { Text(verbatim: "+15").frame(width: 34) }
                            .buttonStyle(.watchAction(ForgeWatchPalette.primaryText, filled: false))
                            .accessibilityLabel(Text("15 seconds more"))
                    }
                }
                .watchDimmable(hides: true)
                if let next = model.position {
                    VStack(spacing: 0) {
                        Text("Up next: \(model.title(ofExercise: next.exercise)) · \(model.label(next))")
                            .font(ForgeWatchPalette.Font.caption)
                            .foregroundStyle(ForgeWatchPalette.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        // Only when the next set asks for other numbers than the one just done.
                        if let preview = model.nextSetPreview {
                            Text(verbatim: WatchTrainFormat.setLine(preview, pounds: model.pounds))
                                .font(ForgeWatchPalette.Font.label)
                                .foregroundStyle(ForgeWatchPalette.training)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .watchDimmable(hides: true)
                }
            }
        }
    }

    /// The rest's way out, named after what follows: the next set, the next exercise, the start of a
    /// superset, or the end of the workout. In the rest colour while it runs, green once it is over.
    @ViewBuilder
    private func exitButton(over: Bool) -> some View {
        let color = over ? ForgeWatchPalette.positive : ForgeWatchPalette.rest
        switch model.restExit {
        case .endWorkout:
            NavigationLink {
                WatchStrengthFinishView(model: model)
            } label: {
                Text("End workout").frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(color))
            .watchPrimaryHandGesture()
        case let exit:
            Button { model.skipRest() } label: {
                Text(Self.title(exit, over: over))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.watchAction(color))
            .watchPrimaryHandGesture()
        }
    }

    private static func title(_ exit: WatchStrengthSessionModel.RestExit, over: Bool) -> String {
        switch exit {
        // While the rest runs the same button skips it, so it says so.
        case .nextSet: return over ? String(localized: "Next set") : String(localized: "Skip")
        case .nextExercise: return String(localized: "Next exercise")
        case .startSuperset: return String(localized: "Start superset")
        case .endWorkout: return String(localized: "End workout")
        }
    }
}

// MARK: Controls

struct WatchStrengthControlsPage: View {
    let model: WatchStrengthSessionModel
    var onAction: () -> Void
    @State private var voiceOn = WatchVoiceCoach.shared.isEnabled

    var body: some View {
        let columns = [GridItem(.flexible()), GridItem(.flexible())]
        ScrollView {
            LazyVGrid(columns: columns, spacing: ForgeWatchPalette.Metrics.spacing) {
                NavigationLink {
                    WatchStrengthFinishView(model: model)
                } label: {
                    tile(String(localized: "End"), symbol: "xmark", color: ForgeWatchPalette.negative)
                }
                .buttonStyle(.watchPress)
                if model.isPaused {
                    button(String(localized: "Resume"), symbol: "play.fill", color: ForgeWatchPalette.positive) {
                        model.togglePause()
                        onAction()
                    }
                } else {
                    button(String(localized: "Pause"), symbol: "pause.fill", color: ForgeWatchPalette.caution) {
                        model.togglePause()
                    }
                }
                if model.canUndoSet {
                    button(String(localized: "Undo last set"), symbol: "arrow.uturn.backward",
                           color: ForgeWatchPalette.caution) {
                        model.undoLastSet()
                        onAction()
                    }
                }
                button(String(localized: "Add set"), symbol: "plus", color: ForgeWatchPalette.training) {
                    model.addSet()
                    onAction()
                }
                if model.dropSetOrigin != nil {
                    button(String(localized: "Drop set"), symbol: "arrow.down.right", color: ForgeWatchPalette.effort) {
                        model.addDropSet()
                        onAction()
                    }
                }
                button(String(localized: "Skip exercise"), symbol: "forward.end.fill",
                       color: ForgeWatchPalette.weight) {
                    model.skipExercise()
                    onAction()
                }
                NavigationLink {
                    WatchExercisePickerView(model: model)
                } label: {
                    tile(String(localized: "Add exercise"), symbol: "plus.square.on.square", color: ForgeWatchPalette.training)
                }
                .buttonStyle(.watchPress)
                button(String(localized: "Lock"), symbol: "drop.fill", color: ForgeWatchPalette.hydration) {
                    WKInterfaceDevice.current().enableWaterLock()
                }
                // Spoken cues through headphones: on or off with one tap.
                button(voiceOn ? String(localized: "Voice on") : String(localized: "Voice off"),
                       symbol: voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                       color: ForgeWatchPalette.training) {
                    voiceOn.toggle()
                    WatchVoiceCoach.shared.isEnabled = voiceOn
                }
            }
            .scenePadding(.horizontal)
        }
        .watchCanvas()
    }

    private func tile(_ title: String, symbol: String, color: Color) -> some View {
        WatchControlTile(title: title, symbol: symbol, color: color)
    }

    private func button(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { tile(title, symbol: symbol, color: color) }
            .buttonStyle(.watchPress)
    }
}

// MARK: Exercise list

struct WatchStrengthExerciseListPage: View {
    let model: WatchStrengthSessionModel
    var onSelect: () -> Void
    /// A finished exercise that was tapped: it has no set to go to, so the wearer is asked for one more.
    @State private var finishedIndex: Int?

    var body: some View {
        List {
            if let draft = model.draft {
                ForEach(Array(draft.exercises.enumerated()), id: \.element.id) { index, exercise in
                    Button {
                        if !exercise.sets.isEmpty, exercise.sets.allSatisfy(\.isCompleted) {
                            finishedIndex = index
                        } else {
                            model.select(exercise: index)
                            onSelect()
                        }
                    } label: {
                        row(index: index, exercise: exercise, current: model.position?.exercise == index)
                    }
                }
            }
            NavigationLink {
                WatchExercisePickerView(model: model)
            } label: {
                Label("Add exercise", systemImage: "plus")
                    .foregroundStyle(ForgeWatchPalette.training)
            }
        }
        .watchCanvas()
        .confirmationDialog("Every set is done",
                            isPresented: Binding(get: { finishedIndex != nil },
                                                 set: { if !$0 { finishedIndex = nil } }),
                            titleVisibility: .visible, presenting: finishedIndex) { index in
            Button("Add set") {
                model.addSet(toExercise: index)
                onSelect()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(index: Int, exercise: NativeWorkoutExercise, current: Bool) -> some View {
        let done = model.completedCount(ofExercise: index)
        let total = exercise.sets.count
        return HStack(spacing: ForgeWatchPalette.Metrics.spacing) {
            WatchExerciseThumb(exerciseId: exercise.exerciseId)
            ZStack {
                WatchRing(fraction: total == 0 ? nil : Double(done) / Double(total),
                          color: done == total && total > 0 ? ForgeWatchPalette.positive : ForgeWatchPalette.training,
                          lineWidth: ForgeWatchPalette.Metrics.ringLineSmall)
                if done == total && total > 0 {
                    Image(systemName: "checkmark")
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.positive)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.title(ofExercise: index))
                    .font(ForgeWatchPalette.Font.label)
                    .foregroundStyle(current ? ForgeWatchPalette.training : ForgeWatchPalette.primaryText)
                    .lineLimit(2)
                Text("\(done)/\(total) sets")
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                if exercise.supersetId != nil {
                    Text("Superset")
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.effort)
                }
            }
        }
    }
}

// MARK: Exercise media

struct WatchStrengthMediaPage: View {
    let model: WatchStrengthSessionModel

    var body: some View {
        if let draft = model.draft, let index = model.position?.exercise ?? draft.exercises.indices.first {
            WatchExerciseMediaView(exerciseId: draft.exercises[index].exerciseId,
                                   definition: model.definition(ofExercise: index))
        } else {
            Text("No exercise yet")
                .font(ForgeWatchPalette.Font.caption)
                .foregroundStyle(ForgeWatchPalette.tertiaryText)
                .watchCanvas()
        }
    }
}

/// The exercise's animation from the media pack (JPEG frames cycled in a TimelineView), or, without
/// one, the muscles it works.
struct WatchExerciseMediaView: View {
    @Environment(WatchLink.self) private var link
    let exerciseId: String
    let definition: TrainingExercise?

    var body: some View {
        VStack(spacing: 4) {
            WatchExerciseAnimation(exerciseId: exerciseId) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 40))
                    .foregroundStyle(ForgeWatchPalette.training)
            }
            .frame(maxHeight: .infinity)
            if let definition, !ExerciseInstructions.steps(definition).isEmpty {
                NavigationLink {
                    WatchExerciseInstructionsView(definition: definition)
                } label: {
                    HStack(spacing: 4) {
                        Text(ExerciseTitles.title(definition))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "info.circle")
                            .foregroundStyle(ForgeWatchPalette.training)
                    }
                    .font(ForgeWatchPalette.Font.label)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows how the exercise is done"))
            } else {
                Text(definition.map { ExerciseTitles.title($0) } ?? exerciseId)
                    .font(ForgeWatchPalette.Font.label)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            if let muscles = muscleLine {
                Text(verbatim: muscles)
                    .font(ForgeWatchPalette.Font.caption)
                    .foregroundStyle(ForgeWatchPalette.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            if link.trainingPack?.progress?.exercise(exerciseId) != nil {
                NavigationLink {
                    WatchExerciseProgressView(exerciseId: exerciseId)
                } label: {
                    Label("Records", systemImage: "trophy.fill")
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.training)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .watchCanvas()
    }

    /// The catalogue's names for the muscles worked, primary first.
    private var muscleLine: String? {
        guard let definition else { return nil }
        let ids = [definition.primaryMuscleId].compactMap { $0 } + definition.secondaryMuscleIds
        let names = ids.compactMap { id in TrainingMuscleCatalog.all.first { $0.id == id }?.name }
        return names.isEmpty ? nil : names.prefix(3).joined(separator: " · ")
    }

}

/// An exercise's animation from the media pack, its JPEG frames cycled in a TimelineView (still on the
/// dimmed screen). `placeholder` stands in while the watch holds none.
struct WatchExerciseAnimation<Placeholder: View>: View {
    @Environment(WatchLink.self) private var link
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    let exerciseId: String
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var frames: [UIImage] = []

    var body: some View {
        ZStack {
            if frames.isEmpty {
                placeholder()
            } else {
                let duration = max(0.05, link.mediaManifest?.items.first { $0.exerciseId == exerciseId }?.frameDuration ?? 0.1)
                // The first frame alone on the dimmed screen and while motion is quieted (`NoopMotionState`): a
                // paused timeline keeps rendering, so the resting frame has none behind it.
                if isLuminanceReduced || motion.poseStill(reduceMotion) {
                    Image(uiImage: frames[0]).resizable().scaledToFit()
                } else {
                    TimelineView(.animation(minimumInterval: duration)) { context in
                        let index = Int(context.date.timeIntervalSinceReferenceDate / duration) % frames.count
                        Image(uiImage: frames[max(0, min(frames.count - 1, index))])
                            .resizable()
                            .scaledToFit()
                    }
                }
            }
        }
        .task(id: exerciseId) { await loadFrames() }
    }

    private func loadFrames() async {
        guard let url = link.mediaURL(forExercise: exerciseId) else {
            frames = []
            return
        }
        frames = await Task.detached(priority: .utility) { () -> [UIImage] in
            guard let file = try? Data(contentsOf: url) else { return [] }
            return ((try? WatchMediaFrames.decode(file)) ?? []).compactMap(WatchExerciseFrame.image)
        }.value
    }
}

// MARK: Adding an exercise

struct WatchExercisePickerView: View {
    let model: WatchStrengthSessionModel
    @Environment(WatchLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [TrainingExercise] = []

    var body: some View {
        List(choices) { exercise in
            Button {
                model.addExercise(exercise)
                dismiss()
            } label: {
                Text(ExerciseTitles.title(exercise))
                    .font(ForgeWatchPalette.Font.label)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
            }
        }
        .navigationTitle(Text("Add exercise"))
        .task {
            // The wearer's own exercises; before the first training pack, the bundled catalogue.
            let own = link.trainingPack?.exercises ?? []
            let source = own.isEmpty ? BundledExerciseCatalog.exercises : own
            choices = ExerciseTitles.sortedByShownTitle(
                source.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending })
        }
    }
}

// MARK: Finishing

struct WatchStrengthFinishView: View {
    let model: WatchStrengthSessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var ratesEffort = false
    @State private var rpe: Double = 7
    @State private var confirmingDiscard = false

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeWatchPalette.Metrics.spacing) {
                Text("\(model.completedSetCount) of \(model.totalSetCount) sets done")
                    .font(ForgeWatchPalette.Font.value)
                    .foregroundStyle(ForgeWatchPalette.primaryText)
                    .multilineTextAlignment(.center)
                Toggle("Rate effort", isOn: $ratesEffort)
                    .font(ForgeWatchPalette.Font.label)
                    .tint(ForgeWatchPalette.effort)
                if ratesEffort {
                    WatchCrownStepper(value: $rpe, range: 1...10, step: 0.5, color: ForgeWatchPalette.effort) { value in
                        String(localized: "RPE \(TrainingWeightDisplay.trim(value))")
                    }
                }
                if let notice = model.notice {
                    Text(notice)
                        .font(ForgeWatchPalette.Font.caption)
                        .foregroundStyle(ForgeWatchPalette.caution)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: ForgeWatchPalette.Metrics.actionGap) {
                    Button {
                        model.setSessionRPE(ratesEffort ? rpe : nil)
                        model.finish()
                    } label: {
                        if model.isFinishing { ProgressView() } else { Text("Save workout").frame(maxWidth: .infinity) }
                    }
                    .buttonStyle(.watchAction(ForgeWatchPalette.training))
                    .disabled(model.isFinishing)
                    Button(role: .destructive) {
                        confirmingDiscard = true
                    } label: {
                        Text("Discard").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.watchAction(ForgeWatchPalette.negative, filled: false))
                    .disabled(model.isFinishing)
                }
                .padding(.top, 6)
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle(Text("End workout"))
        .toolbarTitleDisplayMode(.inline)
        .watchCanvas()
        .onAppear {
            if let rated = model.sessionRPE {
                ratesEffort = true
                rpe = rated
            }
        }
        .onChange(of: model.draft == nil) { _, gone in if gone { dismiss() } }
        .confirmationDialog("Discard this workout?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { model.discard() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct WatchStrengthSummaryView: View {
    let model: WatchStrengthSessionModel
    let workout: NativeWorkout

    var body: some View {
        let summary = NativeWorkoutEngine.summary(for: workout)
        ScrollView {
            VStack(spacing: ForgeWatchPalette.Metrics.spacing + 2) {
                WatchSummaryHero(title: workout.title, symbol: "dumbbell.fill",
                                 time: WatchTrainFormat.clock(TimeInterval(summary.activeDurationS)),
                                 caption: String(localized: "Active time"))
                WatchSummaryRows(rows: rows(summary))
                WatchSummaryFooter(note: Text("Saved. Your iPhone receives it when it is in reach."),
                                   onDone: model.closeSummary)
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle(Text("Summary"))
        .watchCanvas()
    }

    private func rows(_ summary: NativeWorkoutSummary) -> [WatchSummaryRow] {
        var rows = [WatchSummaryRow(String(localized: "Exercises"), "\(summary.exerciseCount)"),
                    WatchSummaryRow(String(localized: "Working sets"), "\(summary.workingSetCount)")]
        if summary.loadedVolumeKg > 0 {
            rows.append(WatchSummaryRow(String(localized: "Volume"),
                "\(WatchTrainFormat.weightValue(summary.loadedVolumeKg, pounds: model.pounds)) \(WatchTrainFormat.weightUnit(pounds: model.pounds))"))
        }
        if let avg = model.finishedResult?.avgBpm {
            rows.append(WatchSummaryRow(String(localized: "Avg heart rate"), "\(Int(avg)) \(String(localized: "bpm"))"))
        }
        if let kcal = model.finishedResult?.activeKcal {
            rows.append(WatchSummaryRow(String(localized: "Active energy"), "\(Int(kcal)) \(String(localized: "kcal"))"))
        }
        if let rpe = workout.sessionRPE {
            rows.append(WatchSummaryRow(String(localized: "Effort"), String(localized: "RPE \(TrainingWeightDisplay.trim(rpe))")))
        }
        return rows
    }
}

// MARK: Thumbnail and instructions

/// The first frame of an exercise's animation, small, for lists. Nothing while the watch has none.
struct WatchExerciseThumb: View {
    @Environment(WatchLink.self) private var link
    let exerciseId: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        // Without a picture it takes no room (the negative padding gives back the row's gap).
        .frame(width: image == nil ? 0 : 32, height: 32)
        .padding(.trailing, image == nil ? -ForgeWatchPalette.Metrics.spacing : 0)
        .task(id: exerciseId) {
            guard let url = link.mediaURL(forExercise: exerciseId) else { image = nil; return }
            let first: Data? = await Task.detached(priority: .utility) { () -> Data? in
                guard let file = try? Data(contentsOf: url) else { return nil }
                return (try? WatchMediaFrames.decode(file))?.first
            }.value
            image = first.flatMap(WatchExerciseFrame.image)
        }
    }
}

/// How the exercise is done, step by step, from the catalogue.
struct WatchExerciseInstructionsView: View {
    let definition: TrainingExercise

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeWatchPalette.Metrics.spacing) {
                ForEach(Array(ExerciseInstructions.steps(definition).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "\(index + 1)")
                            .font(ForgeWatchPalette.Font.label)
                            .foregroundStyle(ForgeWatchPalette.training)
                        Text(verbatim: step)
                            .font(ForgeWatchPalette.Font.caption)
                            .foregroundStyle(ForgeWatchPalette.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle(ExerciseTitles.title(definition))
        .watchCanvas()
    }
}

/// Decodes one frame of an exercise animation for the black screen: frames sent before the phone cut the
/// white backdrop away get the same treatment here, so no illustration shows a white card.
enum WatchExerciseFrame {
    static func image(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        guard let cg = image.cgImage, let black = WatchMediaBackdrop.blackened(cg) else { return image }
        return UIImage(cgImage: black)
    }
}

// MARK: Number pad

/// A number typed on keys rather than dialled: digits, a decimal separator where the field takes one,
/// delete and Done. Opened by tapping the number the Crown already turns.
struct WatchNumberPad: View {
    let title: String
    let initial: Double
    let allowsDecimal: Bool
    let onDone: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var fresh = true

    private var separator: String { Locale.current.decimalSeparator ?? "." }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: text.isEmpty ? "0" : text)
                    .font(ForgeWatchPalette.Font.large)
                    .foregroundStyle(fresh ? ForgeWatchPalette.secondaryText : ForgeWatchPalette.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(verbatim: title)
                    .font(ForgeWatchPalette.Font.unit)
                    .foregroundStyle(ForgeWatchPalette.training)
            }
            let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [allowsDecimal ? separator : "", "0", "⌫"]]
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(row, id: \.self) { key in
                        if key.isEmpty {
                            Color.clear.frame(maxWidth: .infinity)
                        } else {
                            Button { press(key) } label: {
                                Group {
                                    if key == "⌫" { Image(systemName: "delete.left") } else { Text(verbatim: key) }
                                }
                                .font(ForgeWatchPalette.Font.value)
                                .foregroundStyle(ForgeWatchPalette.primaryText)
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(ForgeWatchPalette.tile, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(key == "⌫" ? Text("Delete") : Text(verbatim: key))
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    if let value = Self.parse(text, separator: separator) { onDone(value) }
                    dismiss()
                }
            }
        }
        .onAppear {
            text = initial.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        }
    }

    /// The first key replaces the shown number; later keys add to it. Every key clicks on the wrist.
    private func press(_ key: String) {
        WKInterfaceDevice.current().play(.click)
        if key == "⌫" {
            if fresh { text = "" } else if !text.isEmpty { text.removeLast() }
            fresh = false
            return
        }
        if fresh { text = ""; fresh = false }
        if key == separator {
            guard !text.contains(separator) else { return }
            text += text.isEmpty ? "0" + separator : separator
            return
        }
        // At most two decimals and five digits before the separator.
        if let range = text.range(of: separator) {
            guard text[range.upperBound...].count < 2 else { return }
        } else {
            guard text.count < 5 else { return }
        }
        text = (text == "0") ? key : text + key
    }

    static func parse(_ text: String, separator: String) -> Double? {
        guard !text.isEmpty else { return nil }
        return Double(text.replacingOccurrences(of: separator, with: "."))
    }
}

/// The Crown as steady steps, whatever the value's range (tester report 2026-12-12: the Crown turned too fast to
/// pick anything). Bound straight to a weight of 0 to 500 kg or to 3600 seconds, one turn raced through the range,
/// because the Crown's travel follows the span it is given. Here it turns a small counter instead, and each notch
/// is one step of the value, so a weight moves by its plate step and reps by one at the same calm pace.
struct WatchCrownSteps: ViewModifier {
    let onSteps: (Int) -> Void
    @State private var ticks = 0.0
    @State private var last = 0.0

    /// Notches on the counter's ring; it wraps, so it never runs into an end.
    private static let half = 20.0

    func body(content: Content) -> some View {
        content
            .focusable()
            .digitalCrownRotation($ticks, from: -Self.half, through: Self.half, by: 1, sensitivity: .low,
                                  isContinuous: true, isHapticFeedbackEnabled: true)
            .onChange(of: ticks) { _, new in
                var delta = (new - last).rounded()
                // Across the wrap from one end to the other the counter jumps by the ring's length.
                let ring = 2 * Self.half + 1
                if delta > Self.half { delta -= ring } else if delta < -Self.half { delta += ring }
                // Only the whole steps are taken: the rest of a slow turn stays and adds up with the next one.
                last += delta
                if last > Self.half { last -= ring } else if last < -Self.half { last += ring }
                if delta != 0 { onSteps(Int(delta)) }
            }
    }
}
