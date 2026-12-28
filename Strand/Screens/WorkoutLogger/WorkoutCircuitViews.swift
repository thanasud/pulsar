import SwiftUI
import StrandDesign
import StrandTraining

// Circuits, supersets of any members and held repetitions in the running session. Each of these opens from the
// exercise's own menu; an ordinary set is logged exactly as before.
//
// Analysis migration required: no.

/// A circuit on its clock: what is due, one big button for a finished round, and the result.
struct WorkoutCircuitCard: View {
    let run: CircuitRun
    /// The stations in their order, with their numbers ("8 × 40 kg").
    let stations: [(title: String, detail: String)]
    @ObservedObject var model: NativeWorkoutSessionModel
    let onEdit: () -> Void
    @State private var asksForReps = false
    @State private var extraReps = 0

    private var group: UUID { run.plan.groupId }

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StrengthRoundText.circuit(run.plan.kind)).font(StrandFont.headline)
                        Text(StrengthRoundText.circuitPlan(run.plan)).font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer()
                    if run.startedAtTs == nil {
                        Button(action: onEdit) { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                            .buttonStyle(.plain).foregroundStyle(StrandPalette.textSecondary)
                            .accessibilityLabel(Text("Change the circuit"))
                    }
                }
                if let result = StrengthRoundText.circuitResult(run) {
                    Label(result, systemImage: "checkmark.circle.fill")
                        .font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.chargeColor)
                    if run.roundsDone > 0 { undoButton }
                } else if run.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        running(now: Int(context.date.timeIntervalSince1970))
                    }
                } else {
                    stationList(current: nil)
                    Button { model.startCircuit(group) } label: {
                        Label("Start", systemImage: "play.fill").font(StrandFont.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.noopProminent)
                }
            }
        }
        .tint(StrandPalette.forgeTrainingAccent)
        .alert("Repetitions of the last round", isPresented: $asksForReps) {
            TextField("Repetitions", value: $extraReps, format: .number)
            #if os(iOS)
                .keyboardType(.numberPad)
            #endif
            Button("Finish") { model.finishCircuit(group, extraReps: extraReps > 0 ? extraReps : nil) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func running(now: Int) -> some View {
        if let moment = CircuitClock.moment(run, stations: stations.count, pauses: model.draft.pauseIntervals ?? [], now: now) {
            HStack(alignment: .firstTextBaseline) {
                Text(StrengthRoundText.clock(moment.stretchRemaining ?? moment.remaining ?? moment.elapsed))
                    .font(StrandFont.number(48).monospacedDigit())
                    .foregroundStyle(moment.isResting ? StrandPalette.textSecondary : StrandPalette.textPrimary)
                    .accessibilityLabel(Text(moment.remaining == nil && moment.stretchRemaining == nil
                                             ? String(localized: "Time so far") : String(localized: "Time remaining")))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(moment.isOver ? String(localized: "Time is up")
                         : moment.isResting ? String(localized: "Rest time") : String(localized: "Round \(moment.round)"))
                        .font(StrandFont.subhead.weight(.semibold))
                    Text("\(run.roundsDone) done").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            stationList(current: moment.station)
            Button { model.logCircuitRound(group) } label: {
                Text("Round done").font(StrandFont.headline).frame(maxWidth: .infinity, minHeight: 60)
            }
            .buttonStyle(.noopProminent)
            HStack {
                if run.roundsDone > 0 { undoButton }
                Spacer()
                Button("Finish") {
                    // Only a circuit for time leaves a round half done that counts.
                    if run.plan.kind == .roundsInTime { extraReps = 0; asksForReps = true } else { model.finishCircuit(group, extraReps: nil) }
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var undoButton: some View {
        Button { model.undoCircuitRound(group) } label: { Label("Undo last round", systemImage: "arrow.uturn.backward") }
            .font(StrandFont.subhead).frame(minHeight: 44)
    }

    private func stationList(current: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stations.enumerated()), id: \.offset) { index, station in
                HStack(alignment: .firstTextBaseline) {
                    Text(station.title).font(StrandFont.subhead.weight(index == current ? .bold : .regular))
                    Spacer(minLength: 8)
                    Text(station.detail).font(StrandFont.caption.monospacedDigit()).foregroundStyle(StrandPalette.textSecondary)
                }
                .foregroundStyle(current == nil || index == current ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The circuit of a superset: which kind, and the one or two numbers that kind needs.
struct CircuitSetupSheet: View {
    let isExisting: Bool
    let onSave: (CircuitPlan) -> Void
    let onRemove: () -> Void
    @State private var kind: CircuitPlan.Kind
    @State private var rounds: Int
    @State private var minutes: Int
    @State private var isCapped: Bool
    @State private var interval: Int
    @State private var work: Int
    @State private var rest: Int
    private let group: UUID
    @Environment(\.dismiss) private var dismiss

    init(group: UUID, plan: CircuitPlan?, onSave: @escaping (CircuitPlan) -> Void, onRemove: @escaping () -> Void) {
        self.group = group
        isExisting = plan != nil
        self.onSave = onSave
        self.onRemove = onRemove
        _kind = State(initialValue: plan?.kind ?? .roundsForTime)
        _rounds = State(initialValue: plan?.rounds ?? 3)
        _minutes = State(initialValue: max(1, (plan?.capSeconds ?? 600) / 60))
        _isCapped = State(initialValue: plan?.capSeconds != nil)
        _interval = State(initialValue: plan?.intervalSeconds ?? 60)
        _work = State(initialValue: plan?.workSeconds ?? 20)
        _rest = State(initialValue: plan?.restSeconds ?? 10)
    }

    private var plan: CircuitPlan {
        CircuitPlan(groupId: group, kind: kind, rounds: rounds,
                    capSeconds: kind == .roundsInTime || (kind == .roundsForTime && isCapped) ? minutes * 60 : nil,
                    intervalSeconds: interval, workSeconds: work, restSeconds: rest)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(CircuitPlan.Kind.allCases, id: \.self) { Text(StrengthRoundText.circuit($0)).tag($0) }
                    }
                } footer: { Text(StrengthRoundText.circuitLine(kind)) }
                Section {
                    if kind != .roundsInTime { Stepper("Rounds: \(rounds)", value: $rounds, in: 1...99) }
                    if kind == .roundsForTime { Toggle("Time limit", isOn: $isCapped) }
                    if kind == .roundsInTime || (kind == .roundsForTime && isCapped) {
                        Stepper("Minutes: \(minutes)", value: $minutes, in: 1...120)
                    }
                    if kind == .onTheMinute {
                        Stepper("A round every \(StrengthRoundText.clock(interval))", value: $interval, in: 15...900, step: 15)
                    }
                    if kind == .intervals {
                        Stepper("Work: \(StrengthRoundText.clock(work))", value: $work, in: 5...900, step: 5)
                        Stepper("Rest: \(StrengthRoundText.clock(rest))", value: $rest, in: 0...900, step: 5)
                    }
                }
                if isExisting {
                    Section {
                        Button("Do it as a superset again", role: .destructive) { onRemove(); dismiss() }
                    }
                }
            }
            .forgeListBackground()
            .navigationTitle(Text("Circuit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(plan); dismiss() } }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 380, minHeight: 380)
        #endif
    }
}

/// Ticks the exercises that belong together, wherever they stand in the session.
struct SupersetPickerSheet: View {
    struct Entry: Identifiable { let id: UUID; let title: String }
    let entries: [Entry]
    let onForm: ([UUID]) -> Void
    @State private var chosen: Set<UUID>
    @Environment(\.dismiss) private var dismiss

    init(entries: [Entry], first: UUID, onForm: @escaping ([UUID]) -> Void) {
        self.entries = entries
        self.onForm = onForm
        _chosen = State(initialValue: [first])
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries) { entry in
                        Button {
                            if chosen.contains(entry.id) { chosen.remove(entry.id) } else { chosen.insert(entry.id) }
                        } label: {
                            HStack {
                                Text(entry.title).foregroundStyle(StrandPalette.textPrimary)
                                Spacer()
                                Image(systemName: chosen.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen.contains(entry.id) ? StrandPalette.accent : StrandPalette.textTertiary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen.contains(entry.id) ? .isSelected : [])
                    }
                } footer: { Text("They move together, and the rest comes after the last one.") }
            }
            .forgeListBackground()
            .navigationTitle(Text("Superset"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") { onForm(entries.map(\.id).filter(chosen.contains)); dismiss() }.disabled(chosen.count < 2)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 380, minHeight: 380)
        #endif
    }
}

/// Seconds held at the hard point of each repetition.
struct HoldPickerSheet: View {
    let title: String
    let onPick: (Int) -> Void
    @State private var seconds: Int
    @Environment(\.dismiss) private var dismiss

    init(title: String, seconds: Int, onPick: @escaping (Int) -> Void) {
        self.title = title
        self.onPick = onPick
        _seconds = State(initialValue: seconds)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $seconds, in: 0...60) {
                        Text(seconds == 0 ? String(localized: "No hold") : String(localized: "\(seconds) s each repetition")).monospacedDigit()
                    }
                } footer: { Text("Start the set from its Hold button and Forge counts every repetition for you.") }
            }
            .forgeListBackground()
            .navigationTitle(Text(title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onPick(seconds); dismiss() } }
            }
        }
        #if os(iOS)
        .presentationDetents([.height(260)])
        #else
        .frame(minWidth: 340, minHeight: 200)
        #endif
    }
}
