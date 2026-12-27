import SwiftUI
import StrandDesign
import StrandCore
import StrandTraining
import WhoopStore

// How one exercise moves on: the method in a sentence, the few numbers it needs, the training max with its week, the
// exercise's own warm-up and the hold. Form sections of the exercise editor.
//
// Analysis migration required: no.

struct ExerciseProgressionSections: View {
    @Binding var entry: RoutineExercise
    let exercise: TrainingExercise?
    var weightUnitSetting = TrainingWeightUnitSetting()
    @EnvironmentObject private var repo: Repository
    @State private var view: StrengthRound.TrainingMaxView?
    @State private var history: ResolvedStrengthHistory?

    private var unit: TrainingWeightUnit { weightUnitSetting.unit }
    private var usesWeight: Bool { exercise?.mode == .weightReps }

    var body: some View {
        methodSection
        if entry.progression?.policy == .trainingMax { trainingMaxSections }
        if usesWeight { warmupSection }
        if exercise?.mode.recordsRepetitions == true, exercise?.isUnilateral != true { holdSection }
    }

    // MARK: Method

    /// nil follows the routine; choosing a method keeps the numbers of the one before.
    private var policy: Binding<ProgressionPolicy?> {
        Binding(get: { entry.progression?.policy }, set: { value in
            guard let value else { entry.progression = nil; return }
            var next = entry.progression ?? ProgressionConfiguration(
                policy: value, weightIncrementKg: TrainingPreferences.weightStep(for: exercise?.equipmentIds ?? []))
            next.policy = value
            if value == .trainingMax, next.trainingMax == nil, let kg = view?.suggestedKg { next.trainingMax = newPlan(kg) }
            entry.progression = next
        })
    }

    private var methodSection: some View {
        Section {
            Picker("Method", selection: policy) {
                Text("Use routine default").tag(ProgressionPolicy?.none)
                ForEach(ProgressionPolicy.allCases.filter { $0 != .trainingMax || usesWeight }, id: \.self) {
                    Text(StrengthRoundText.method($0)).tag(Optional($0))
                }
            }
            if let progression = entry.progression { numbers(progression) }
            if let range = view?.range {
                LabeledContent {
                    Text(StrengthRoundText.range(range)).monospacedDigit()
                } label: {
                    Text(range.isRough ? String(localized: "Your best single, rough estimate")
                         : String(localized: "Your best single, estimate"))
                }
            }
        } header: {
            Text("Progression")
        } footer: {
            if let policy = entry.progression?.policy { Text(StrengthRoundText.methodLine(policy)) }
        }
        .task(id: entry.progression?.trainingMax) { await load() }
    }

    @ViewBuilder private func numbers(_ progression: ProgressionConfiguration) -> some View {
        switch progression.policy {
        case .linear, .doubleProgression, .tripleProgression, .greyskullLP:
            if progression.policy == .doubleProgression || progression.policy == .tripleProgression {
                Stepper("From \(progression.repsMin) repetitions", value: value(\.repsMin, 8), in: 1...progression.repsMax)
                Stepper("Up to \(progression.repsMax) repetitions", value: value(\.repsMax, 12), in: progression.repsMin...50)
            }
            if progression.policy == .tripleProgression {
                Stepper("Up to \(progression.extraSets ?? TrainingProgressionEngine.defaultExtraSets) more sets",
                        value: Binding(get: { entry.progression?.extraSets ?? TrainingProgressionEngine.defaultExtraSets },
                                       set: { entry.progression?.extraSets = $0 }), in: 1...4)
            }
            if usesWeight {
                Stepper("Weight step: \(TrainingPreferences.formattedWeight(progression.weightIncrementKg, unit: unit))",
                        value: weight(get: { entry.progression?.weightIncrementKg ?? 2.5 }) { kg in
                            entry.progression?.weightIncrementKg = kg
                            entry.progression?.equipmentStep = nil
                        }, in: unit == .pounds ? 1...50 : 0.5...20, step: unit == .pounds ? 1 : 0.5)
            }
        case .off, .time, .trainingMax: EmptyView()
        }
    }

    private func value(_ path: WritableKeyPath<ProgressionConfiguration, Int>, _ fallback: Int) -> Binding<Int> {
        Binding(get: { entry.progression?[keyPath: path] ?? fallback }, set: { entry.progression?[keyPath: path] = $0 })
    }

    private func weight(get: @escaping () -> Double, set: @escaping (Double) -> Void) -> Binding<Double> {
        Binding(get: { TrainingPreferences.displayWeight(get(), unit: unit) },
                set: { set(TrainingPreferences.kilograms(fromDisplay: $0, unit: unit)) })
    }

    // MARK: Training max

    private func newPlan(_ kg: Double) -> TrainingMaxPlan {
        TrainingMaxPlan(trainingMaxKg: kg, from: StrengthDraftBuilder.dayString(Date()),
                        incrementKg: TrainingPreferences.weightStep(for: exercise?.equipmentIds ?? []))
    }

    /// A new number starts a new round from today; the other choices keep the round running.
    private func setMax(_ kg: Double) {
        guard kg > 0 else { return }
        var plan = entry.progression?.trainingMax ?? newPlan(kg)
        plan.trainingMaxKg = kg
        plan.from = StrengthDraftBuilder.dayString(Date())
        entry.progression?.trainingMax = plan
    }

    @ViewBuilder private var trainingMaxSections: some View {
        Section {
            HStack {
                Text("Training max")
                Spacer()
                TextField(unit.symbol, value: weight(get: { entry.progression?.trainingMax?.trainingMaxKg ?? 0 }, set: setMax),
                          format: .number.precision(.fractionLength(0...2)))
                    .multilineTextAlignment(.trailing).frame(width: 90)
                #if os(iOS)
                    .keyboardType(.decimalPad)
                #endif
                Text(unit.symbol).foregroundStyle(.secondary)
            }
            if let kg = view?.suggestedKg, kg != entry.progression?.trainingMax?.trainingMaxKg {
                Button("Start from \(TrainingPreferences.formattedWeight(kg, unit: unit))") { setMax(kg) }
            }
            if let plan = entry.progression?.trainingMax {
                Stepper("After each round: +\(TrainingPreferences.formattedWeight(plan.incrementKg, unit: unit))",
                        value: weight(get: { plan.incrementKg }) { entry.progression?.trainingMax?.incrementKg = $0 },
                        in: 0...(unit == .pounds ? 20 : 10), step: unit == .pounds ? 1 : 0.5)
                Toggle("Fourth week lighter", isOn: max(\.lightWeek, true))
                Toggle("Last set with as many as you have", isOn: max(\.lastSetOpen, true))
                Picker("Sets after it", selection: max(\.backOff, .none)) {
                    ForEach(TrainingMaxPlan.BackOff.allCases, id: \.self) { Text(StrengthRoundText.backOff($0)).tag($0) }
                }
                if plan.backOff != .none {
                    Stepper("\(plan.backOffSets) sets", value: max(\.backOffSets, 5), in: 1...10)
                    Stepper("\(plan.backOffReps) repetitions", value: max(\.backOffReps, 5), in: 1...20)
                }
            }
        } header: { Text("Training max") } footer: { Text(StrengthRoundText.trainingMaxSource) }
        if let view, let state = view.state, !view.sets.isEmpty {
            Section {
                ForEach(Array(view.sets.enumerated()), id: \.offset) { index, set in
                    LabeledContent { Text(StrengthRoundText.planned(set)).monospacedDigit() } label: { Text("Set \(index + 1)") }
                }
            } header: { Text("Next session") } footer: { Text(StrengthRoundText.waveState(state)) }
        }
    }

    private func max<Value>(_ path: WritableKeyPath<TrainingMaxPlan, Value>, _ fallback: Value) -> Binding<Value> {
        Binding(get: { entry.progression?.trainingMax?[keyPath: path] ?? fallback },
                set: { entry.progression?.trainingMax?[keyPath: path] = $0 })
    }

    private func load() async {
        guard usesWeight, let id = exercise?.id, let store = await repo.storeHandle() else { return }
        if history == nil { history = await repo.resolvedStrengthHistory(days: ResolvedStrengthHistory.allHistoryDays) }
        guard let history, !Task.isCancelled else { return }
        view = await StrengthRound.trainingMax(store: store, history: history, exerciseId: id, plan: entry.progression?.trainingMax)
    }

    // MARK: Warm-up and hold

    private var warmupSection: some View {
        Section {
            Toggle("Own warm-up for this exercise", isOn: Binding(
                get: { entry.warmupSteps != nil },
                set: { entry.warmupSteps = $0 ? TrainingPreferences.warmupSteps : nil }))
            if entry.warmupSteps != nil {
                WarmupStepsRows(steps: Binding(get: { entry.warmupSteps ?? [] }, set: { entry.warmupSteps = $0 }))
            }
        } header: { Text("Warm-up") }
    }

    private var holdSection: some View {
        Section {
            let hold = entry.sets.first { $0.phase == .work }?.holdPerRepS ?? 0
            Stepper(value: Binding(get: { hold }, set: { seconds in
                for index in entry.sets.indices where entry.sets[index].phase == .work {
                    entry.sets[index].holdPerRepS = seconds > 0 ? seconds : nil
                }
            }), in: 0...60) {
                Text(hold == 0 ? String(localized: "No hold") : String(localized: "\(hold) s each repetition")).monospacedDigit()
            }
        } header: { Text("Hold each repetition") }
    }
}

/// The steps of a warm-up, each a share of the first working set and its repetitions. Rows for a form or a list.
struct WarmupStepsRows: View {
    @Binding var steps: [WarmupStep]

    var body: some View {
        ForEach(steps.indices, id: \.self) { index in
            HStack(spacing: NoopMetrics.space2) {
                Picker("Share of the working weight", selection: share(index)) {
                    ForEach(choices(index), id: \.self) { Text("\($0) %").tag($0) }
                }
                Text(verbatim: "×").foregroundStyle(StrandPalette.textSecondary)
                Picker("Repetitions", selection: reps(index)) {
                    ForEach(1...20, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                Spacer()
                if steps.count > 1 {
                    Button { steps.remove(at: index) } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                        .buttonStyle(.plain).foregroundStyle(StrandPalette.textSecondary)
                        .accessibilityLabel(Text("Remove step \(index + 1)"))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
        if steps.count < WarmupSteps.maximumSteps {
            Button("Add a step") {
                let last = steps.last ?? WarmupStep(share: 0.4, reps: 8)
                steps.append(WarmupStep(share: min(0.9, last.share + 0.1), reps: Swift.max(1, last.reps - 2)))
            }
        }
    }

    /// Fives from 20 to 90 %, and the step's own share when it lies between them (57.5 % reads as 58).
    private func choices(_ index: Int) -> [Int] {
        let fives = Array(stride(from: 20, through: 90, by: 5))
        guard steps.indices.contains(index) else { return fives }
        return Array(Set(fives + [percent(steps[index])])).sorted()
    }
    private func percent(_ step: WarmupStep) -> Int { Int((step.share * 100).rounded()) }

    private func share(_ index: Int) -> Binding<Int> {
        Binding(get: { steps.indices.contains(index) ? percent(steps[index]) : 50 },
                set: { if steps.indices.contains(index) { steps[index].share = Double($0) / 100 } })
    }
    private func reps(_ index: Int) -> Binding<Int> {
        Binding(get: { steps.indices.contains(index) ? steps[index].reps : 5 },
                set: { if steps.indices.contains(index) { steps[index].reps = $0 } })
    }
}
