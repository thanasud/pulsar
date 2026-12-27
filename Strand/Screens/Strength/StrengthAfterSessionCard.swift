import SwiftUI
import StrandDesign
import StrandTraining
import WhoopStore

// After a session: one tap per muscle, what follows from it as an offer, and what the routine could keep. The page is
// one read of the core (`StrengthAfterSession`); an answer is stored at once and the page read again.
//
// Analysis migration required: no.

@MainActor
final class StrengthAfterSessionModel: ObservableObject {
    @Published private(set) var page: StrengthAfterSession?
    /// Doses taken on this page, kept so that they can be taken back here.
    @Published private(set) var taken: [StrengthRoundCards.Dose] = []
    /// The change the routine just took, for "Undo".
    @Published private(set) var routineChange: UUID?
    @Published private(set) var failed = false
    private var history: ResolvedStrengthHistory?

    func load(workoutId: UUID, repo: Repository) async {
        if history == nil { history = await repo.resolvedStrengthHistory(days: ResolvedStrengthHistory.allHistoryDays) }
        guard let store = await repo.storeHandle(), let history else { return }
        page = await StrengthRound.afterSession(store: store, workoutId: workoutId, history: history)
    }

    func answer(_ feedback: MuscleSessionFeedback, repo: Repository) async {
        let stored: Bool
        if let store = await repo.storeHandle() { stored = (try? await store.saveMuscleFeedback(feedback)) == true } else { stored = false }
        failed = !stored
        await load(workoutId: feedback.workoutId, repo: repo)
    }

    func accept(_ dose: StrengthRoundCards.Dose, workoutId: UUID, repo: Repository) async {
        StrengthRound.change { $0.accept(dose.offer, today: StrengthDraftBuilder.dayString(Date())) }
        taken.append(dose)
        await load(workoutId: workoutId, repo: repo)
    }

    func takeBack(_ dose: StrengthRoundCards.Dose, workoutId: UUID, repo: Repository) async {
        StrengthRound.change { $0.resetDose(programId: dose.offer.programId, muscleId: dose.offer.muscleId) }
        taken.removeAll { $0.id == dose.id }
        await load(workoutId: workoutId, repo: repo)
    }

    func decline(_ dose: StrengthRoundCards.Dose, workoutId: UUID, repo: Repository) async {
        StrengthRound.change { $0.decline(dose.offer.id, today: StrengthDraftBuilder.dayString(Date())) }
        await load(workoutId: workoutId, repo: repo)
    }

    func apply(_ chosen: Set<String>, workoutId: UUID, repo: Repository) async {
        guard let store = await repo.storeHandle() else { failed = true; return }
        routineChange = await StrengthRound.applyStructure(store: store, workoutId: workoutId, chosen: chosen)
        failed = routineChange == nil
    }

    func undoRoutine(workoutId: UUID, repo: Repository) async {
        guard let id = routineChange, let store = await repo.storeHandle() else { return }
        let undone = (try? await store.undoTrainingChange(id: id, now: Int(Date().timeIntervalSince1970))) == true
        failed = !undone
        if undone { routineChange = nil }
        await load(workoutId: workoutId, repo: repo)
    }
}

/// The questions and the routine's differences, under the head of the summary. Draws nothing while there is nothing to
/// ask, so a session without working sets shows no empty card.
struct StrengthAfterSessionCards: View {
    let workoutId: UUID
    var onRoutinesSaved: () -> Void = {}
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = StrengthAfterSessionModel()

    var body: some View {
        VStack(spacing: NoopMetrics.sectionGap) {
            // Always there, so the read below starts: an empty container never runs its task.
            Color.clear.frame(height: 0).accessibilityHidden(true)
            if let page = model.page {
                if !page.muscles.isEmpty { StrengthMuscleQuestions(page: page, workoutId: workoutId, model: model) }
                if !page.changes.isEmpty || model.routineChange != nil {
                    StrengthStructureCard(changes: page.changes, workoutId: workoutId, model: model,
                                          onRoutinesSaved: onRoutinesSaved)
                }
            }
            if model.failed {
                Label("That could not be saved. Nothing was changed.", systemImage: "exclamationmark.triangle.fill")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.metricAmber)
            }
        }
        .task(id: workoutId) { await model.load(workoutId: workoutId, repo: repo) }
    }
}

struct StrengthMuscleQuestions: View {
    let page: StrengthAfterSession
    let workoutId: UUID
    @ObservedObject var model: StrengthAfterSessionModel
    @EnvironmentObject private var repo: Repository
    @State private var detail: StrengthAfterSession.Muscle?

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("How did it feel?").font(StrandFont.headline)
                Text("One tap for each muscle. Forge sizes your next sets by it.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(page.muscles) { muscle in
                    if muscle.id != page.muscles.first?.id { Divider().overlay(StrandPalette.hairline) }
                    StrengthMuscleRow(muscle: muscle, onDetail: { detail = muscle }) { answer in
                        Task { await model.answer(answer, repo: repo) }
                    }
                }
                follow
            }
        }
        .sheet(item: $detail) { muscle in
            StrengthMuscleDetailSheet(muscle: muscle) { answer in Task { await model.answer(answer, repo: repo) } }
        }
    }

    @ViewBuilder private var follow: some View {
        let answered = Set(page.muscles.filter { $0.answer.load != nil }.map(\.muscleId))
        let follows = page.follows.filter { answered.contains($0.muscleId) }
        if !follows.isEmpty || !page.doses.isEmpty || !model.taken.isEmpty {
            Divider().overlay(StrandPalette.hairline)
            Text("What follows").font(StrandFont.subhead.weight(.semibold))
            ForEach(follows) { line in
                Label(line.text, systemImage: "calendar").font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(page.doses) { dose in
                VStack(alignment: .leading, spacing: 6) {
                    Text(dose.title).font(StrandFont.subhead.weight(.semibold))
                    Text(dose.line).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    HStack {
                        NoopButton("Take it", kind: .secondary, fullWidth: true) {
                            Task { await model.accept(dose, workoutId: workoutId, repo: repo) }
                        }
                        NoopButton("Not now", kind: .tertiary, fullWidth: true) {
                            Task { await model.decline(dose, workoutId: workoutId, repo: repo) }
                        }
                    }
                }
            }
            ForEach(model.taken) { dose in
                HStack {
                    Label("Changed: \(TrainingDisplayNames.muscle(dose.offer.muscleId))", systemImage: "checkmark.circle.fill")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.chargeColor)
                    Spacer()
                    Button("Undo") { Task { await model.takeBack(dose, workoutId: workoutId, repo: repo) } }
                        .frame(minHeight: 44)
                }
            }
        }
    }
}

/// One muscle: its name, how it did against last time, and four answers in one row. Tapping the chosen one again
/// takes the answer back.
struct StrengthMuscleRow: View {
    let muscle: StrengthAfterSession.Muscle
    let onDetail: () -> Void
    let onAnswer: (MuscleSessionFeedback) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(muscle.title).font(StrandFont.subhead.weight(.semibold))
                    if let measured = muscle.measured {
                        Text(measured).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                Spacer()
                Button(action: onDetail) { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityLabel(Text("More about \(muscle.title)"))
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : 4)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(MuscleSessionFeedback.FeltLoad.allCases, id: \.self) { load in
                    choice(load)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func choice(_ load: MuscleSessionFeedback.FeltLoad) -> some View {
        let isChosen = muscle.answer.load == load
        return Button {
            var answer = muscle.answer
            answer.load = isChosen ? nil : load
            onAnswer(answer)
        } label: {
            Text(StrengthRoundText.load(load))
                .font(StrandFont.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isChosen ? StrandPalette.accent.opacity(0.22) : StrandPalette.surfaceInset))
                .foregroundStyle(isChosen ? StrandPalette.accent : StrandPalette.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(muscle.title): \(StrengthRoundText.load(load))"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// What is asked only by the way: the joint, the comparison with last time, pump and soreness.
struct StrengthMuscleDetailSheet: View {
    let muscle: StrengthAfterSession.Muscle
    let onSave: (MuscleSessionFeedback) -> Void
    @State private var answer: MuscleSessionFeedback
    @Environment(\.dismiss) private var dismiss

    init(muscle: StrengthAfterSession.Muscle, onSave: @escaping (MuscleSessionFeedback) -> Void) {
        self.muscle = muscle
        self.onSave = onSave
        _answer = State(initialValue: muscle.answer)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Pain in the joint", selection: $answer.jointPain) {
                        Text("Not answered").tag(MuscleSessionFeedback.JointPain?.none)
                        ForEach(MuscleSessionFeedback.JointPain.allCases, id: \.self) {
                            Text(StrengthRoundText.pain($0)).tag(Optional($0))
                        }
                    }
                    Picker("Against last time", selection: $answer.performance) {
                        Text(muscle.measuredValue == nil ? String(localized: "Not answered") : String(localized: "As logged")).tag(MuscleFeedback.Performance?.none)
                        ForEach(MuscleFeedback.Performance.allCases, id: \.self) {
                            Text(StrengthRoundText.performance($0)).tag(Optional($0))
                        }
                    }
                } footer: {
                    Text("Clear pain in a joint takes sets away. If it stays, let someone look at it.")
                }
                Section {
                    level("Pump", $answer.pump)
                    level("Sore before the session", $answer.soreness)
                } header: {
                    Text("For your notes")
                } footer: {
                    Text("Pump and soreness say little about growth, so they never change your sets.")
                }
            }
            .forgeListBackground()
            .navigationTitle(Text(muscle.title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(answer); dismiss() } }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }

    private func level(_ title: LocalizedStringKey, _ value: Binding<Int?>) -> some View {
        Picker(title, selection: value) {
            Text("Not answered").tag(Int?.none)
            ForEach(0..<4, id: \.self) { Text(StrengthRoundText.level($0)).tag(Optional($0)) }
        }
    }
}

/// What was different from the routine, each difference to tick, and the way back.
struct StrengthStructureCard: View {
    let changes: [StrengthAfterSession.Change]
    let workoutId: UUID
    @ObservedObject var model: StrengthAfterSessionModel
    let onRoutinesSaved: () -> Void
    @EnvironmentObject private var repo: Repository
    @State private var chosen: Set<String>
    @State private var isSaving = false

    init(changes: [StrengthAfterSession.Change], workoutId: UUID, model: StrengthAfterSessionModel,
         onRoutinesSaved: @escaping () -> Void) {
        self.changes = changes
        self.workoutId = workoutId
        self.model = model
        self.onRoutinesSaved = onRoutinesSaved
        _chosen = State(initialValue: Set(changes.filter(\.isSuggested).map(\.id)))
    }

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("Keep this for next time?").font(StrandFont.headline)
                if model.routineChange != nil {
                    HStack {
                        Label("Routine updated", systemImage: "checkmark.circle.fill")
                            .font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.chargeColor)
                        Spacer()
                        Button("Undo") { run { await model.undoRoutine(workoutId: workoutId, repo: repo) } }
                            .frame(minHeight: 44).disabled(isSaving)
                    }
                } else {
                    Text("You trained differently from your routine. Tick what should stay.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(changes) { change in
                        Toggle(isOn: Binding(get: { chosen.contains(change.id) }, set: { isOn in
                            if isOn { chosen.insert(change.id) } else { chosen.remove(change.id) }
                        })) {
                            Text(change.text).font(StrandFont.subhead).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(minHeight: 44)
                    }
                    NoopButton("Update routine", kind: .secondary, fullWidth: true) {
                        run { await model.apply(chosen, workoutId: workoutId, repo: repo) }
                    }
                    .disabled(chosen.isEmpty || isSaving)
                }
            }
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        isSaving = true
        Task {
            await work()
            isSaving = false
            onRoutinesSaved()
        }
    }
}
