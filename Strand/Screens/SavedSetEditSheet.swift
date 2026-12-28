import SwiftUI
import StrandDesign
import StrandTraining

// MARK: - Bottom sheet for editing one saved set (Design A)

struct SavedSetEditSheet: View {
    let exerciseTitle: String
    let equipmentName: String?
    let setNumber: Int
    let isWarmup: Bool
    let inputs: [TrainingSetColumns.Input]
    let unit: TrainingWeightUnit
    let e1rmKg: Double?
    let onSave: (NativeWorkoutSet) async -> Bool
    let onDelete: () async -> Bool

    @Environment(\.dismiss) private var dismiss

    /// The set as edited. A field nobody touches keeps its stored value exactly.
    @State private var edited: NativeWorkoutSet
    private let scale: TrainingEffortScale
    @State private var editing: TrainingSetColumns.Input?
    @State private var text = ""
    @State private var saving = false
    @State private var confirmingDelete = false
    @State private var errorMessage: String?
    @FocusState private var textFocused: Bool

    init(exerciseTitle: String, equipmentName: String?, setNumber: Int, isWarmup: Bool,
         set: NativeWorkoutSet, inputs: [TrainingSetColumns.Input], defaultScale: TrainingEffortScale,
         unit: TrainingWeightUnit, e1rmKg: Double?,
         onSave: @escaping (NativeWorkoutSet) async -> Bool, onDelete: @escaping () async -> Bool) {
        self.exerciseTitle = exerciseTitle
        self.equipmentName = equipmentName
        self.setNumber = setNumber
        self.isWarmup = isWarmup
        self.inputs = inputs
        self.scale = set.effort?.scale ?? defaultScale
        self.unit = unit
        self.e1rmKg = e1rmKg
        self.onSave = onSave
        self.onDelete = onDelete
        _edited = State(initialValue: set)
    }

    private var weightStep: Double { unit == .kilograms ? 2.5 : 5 }

    private var heading: String {
        if isWarmup {
            return String(localized: "\(exerciseTitle), warm-up")
        }
        return String(localized: "\(exerciseTitle), set \(setNumber)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(heading)
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(2)
                    if let equipmentName, !equipmentName.isEmpty {
                        Text(equipmentName)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Text("Delete")
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(StrandPalette.statusCritical)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(saving)
                .confirmationDialog("Delete this set?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { await runDelete() } }
                    Button("Cancel", role: .cancel) {}
                }
            }

            HStack(spacing: 8) {
                ForEach(inputs, id: \.self) { stepperCard($0) }
            }

            if let e1rmKg {
                let est = Int(TrainingPreferences.displayWeight(e1rmKg, unit: unit).rounded())
                Text(String(localized: "about \(est) \(unit.symbol) for one rep"))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(scale == .rir ? "Repetitions in reserve" : "How hard was it?")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                HStack(spacing: 8) {
                    ForEach(scale == .rir ? [4.0, 3, 2, 1, 0] : [6.0, 7, 8, 9, 10], id: \.self) { level in
                        let value = edited.effort?.value
                        let selected = value == level || value == level + 0.5
                        let shown = StrengthSessionDetailView.rpeText(value == level + 0.5 ? level + 0.5 : level)
                        Button {
                            edited.effort = SavedSetEdit.effort(tapping: level, current: edited.effort, scale: scale)
                        } label: {
                            Text(shown)
                                .font(StrandFont.headline)
                                .foregroundStyle(selected ? StrandPalette.surfaceBase : StrandPalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    selected ? StrandPalette.textPrimary : StrandPalette.surfaceInset,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: "\(scale == .rir ? "RIR" : "RPE") \(shown)"))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusCritical)
            }

            Button {
                Task { await runSave() }
            } label: {
                Text("Save")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.forgeOnTrainingAccent)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(StrandPalette.forgeTrainingAccent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(saving)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .background(StrandPalette.surfaceRaised.ignoresSafeArea())
        #if os(iOS)
        .presentationDetents([.height(380), .medium])
        .presentationDragIndicator(.visible)
        #endif
    }

    private func display(_ input: TrainingSetColumns.Input) -> String {
        let style = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
            .locale(AppLanguage.activeLocale)
        switch input {
        case .weight:
            return (edited.weightKg.map { TrainingPreferences.displayWeight($0, unit: unit) } ?? 0).formatted(style)
        case .reps: return "\(edited.reps ?? 0)"
        case .left: return "\(edited.leftReps ?? 0)"
        case .right: return "\(edited.rightReps ?? 0)"
        case .seconds: return "\(edited.durationS ?? 0)"
        case .distance: return (edited.distanceM ?? 0).formatted(style)
        }
    }

    private func label(_ input: TrainingSetColumns.Input) -> String {
        switch input {
        case .weight: return unit.symbol
        case .reps: return String(localized: "reps")
        case .left: return String(localized: "left")
        case .right: return String(localized: "right")
        case .seconds: return String(localized: "sec")
        case .distance: return "m"
        }
    }

    private func write(_ input: TrainingSetColumns.Input, _ number: Double) {
        guard number.isFinite, number >= 0 else { return }
        let whole = Int(min(number, 99_999).rounded())
        switch input {
        case .weight: edited.weightKg = TrainingPreferences.kilograms(fromDisplay: number, unit: unit)
        case .reps: edited.reps = min(999, whole)
        case .left: edited.leftReps = min(999, whole)
        case .right: edited.rightReps = min(999, whole)
        case .seconds: edited.durationS = whole
        case .distance: edited.distanceM = number
        }
    }

    private func step(_ input: TrainingSetColumns.Input, _ direction: Double) {
        commitPendingText()
        let amount: Double
        switch input {
        case .weight: amount = weightStep
        case .seconds: amount = 5
        case .distance: amount = 10
        case .reps, .left, .right: amount = 1
        }
        let now = LiftFormat.number(display(input)) ?? 0
        write(input, max(0, ((now + direction * amount) * 100).rounded() / 100))
    }

    private func stepperCard(_ input: TrainingSetColumns.Input) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button { step(input, -1) } label: {
                    Text(verbatim: "−")
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if editing == input {
                    TextField("", text: $text)
                        .font(StrandFont.rounded(26, weight: .bold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.center)
                        #if os(iOS)
                        .keyboardType(input == .weight || input == .distance ? .decimalPad : .numberPad)
                        #endif
                        .focused($textFocused)
                        .onSubmit { commitPendingText() }
                } else {
                    Button {
                        commitPendingText()
                        text = display(input)
                        editing = input
                        textFocused = true
                    } label: {
                        Text(display(input))
                            .font(StrandFont.rounded(26, weight: .bold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }

                Button { step(input, 1) } label: {
                    Text(verbatim: "+")
                        .font(StrandFont.title2)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(label(input))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// A value left unchanged in the open field is not written back, so nothing is rounded by looking at it.
    private func commitPendingText() {
        guard let input = editing else { return }
        editing = nil
        guard text != display(input), let number = LiftFormat.number(text) else { return }
        write(input, number)
    }

    @MainActor
    private func runSave() async {
        commitPendingText()
        saving = true
        errorMessage = nil
        let ok = await onSave(edited)
        saving = false
        if ok {
            dismiss()
        } else {
            errorMessage = String(localized: "Couldn't save this change. Nothing was changed.")
        }
    }

    @MainActor
    private func runDelete() async {
        saving = true
        errorMessage = nil
        let ok = await onDelete()
        saving = false
        if ok {
            dismiss()
        } else {
            errorMessage = String(localized: "Couldn't delete this set. A workout keeps at least one set.")
        }
    }
}
