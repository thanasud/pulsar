import SwiftUI
import StrandDesign
import WhoopStore

/// "Still open from the last days": the next-day question for daily goals NOOP could not see done
/// (goals plan §17j). Yes and No in one tap each; a journal-linked goal says first what the answer
/// writes to the journal, a workout goal offers to add the workout instead. On Today it shows at most
/// `limit` questions with a link to the rest on the goals page.
struct MissedGoalsBlock: View {
    var limit: Int?
    /// Draws its own card (the goals page); inside Today's goals card it is a block of that card.
    var inCard = false
    /// The Forge look of the iOS Today board: each question on one row with round Yes and No beside it.
    var forge = false

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @AppStorage(GoalMissedQuestions.answeredKey) private var answeredRaw = ""
    @State private var answering: Set<String> = []
    @State private var addingWorkout: GoalActionOccurrence?
    /// The shared undo bar (decision 7, 2026-12-17): an answer leaves the list at once and is written when the bar
    /// goes. It stands in the block itself, under the questions, since the block sits inside other cards.
    @StateObject private var undo = ForgeUndoQueue()
    @Environment(\.scenePhase) private var scenePhase

    private var calendar: Calendar { TrainingPreferences.weekCalendar }

    /// One question per goal, its most recent open day first (`GoalMissedQuestions.onePerGoal`).
    private var open: [GoalActionOccurrence] {
        GoalMissedQuestions.onePerGoal(
            GoalMissedQuestions.open(tracking.recentActions, answered: GoalMissedQuestions.parse(answeredRaw),
                                     today: GoalActionEvaluator.dayKey(Date(), calendar: calendar), calendar: calendar)
                .filter { !answering.contains($0.id) })
    }

    var body: some View {
        // One container that outlives the last question while its bar stands, so answering it leaves the bar (and
        // the answer is written when the screen goes) instead of taking the bar away with the block. With nothing
        // open and no bar it draws nothing, as before.
        if !open.isEmpty || undo.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                questions
                ForgeUndoBar(queue: undo)
            }
            .animation(.easeOut(duration: 0.2), value: undo.notice)
            .onDisappear { undo.commitNow() }
            .onChange(of: scenePhase) { phase in
                if phase == .background { undo.commitNow() }
            }
        }
    }

    @ViewBuilder
    private var questions: some View {
        let items = open
        if !items.isEmpty {
            let shown = limit.map { Array(items.prefix($0)) } ?? items
            let block = VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    if forge {
                        Text("Still open from the last days").font(.system(.subheadline, weight: .semibold))
                    } else {
                        Text("Still open from the last days").strandOverline()
                    }
                    Spacer()
                    if let limit, items.count > limit {
                        NavigationLink(value: TabRoute.goals) {
                            Text("All (\(items.count))").font(StrandFont.caption).foregroundStyle(StrandPalette.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ForEach(shown) { occurrence in
                    #if os(iOS)
                    if forge { forgeRow(occurrence) } else { row(occurrence) }
                    #else
                    row(occurrence)
                    #endif
                }
            }
            Group {
                if inCard { NoopCard(padding: 14) { block } } else { block }
            }
            .sheet(item: $addingWorkout) { occurrence in
                ManualWorkoutSheet(prefill: [template(for: occurrence)], prefillIsGuess: true, hrSource: repo) { parts, replacing, typedKcal in
                    guard await repo.saveWorkoutParts(parts, replacing: replacing, typedKcal: typedKcal) else { return false }
                    Task {
                        await tracking.refresh(repo: repo)
                        await repo.rescoreAfterWorkoutChange?()
                    }
                    return true
                }
            }
        }
    }

    private func row(_ occurrence: GoalActionOccurrence) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(occurrence.action.title)
                .font(StrandFont.footnote.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
            Text(question(occurrence)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            if let note = journalNote(occurrence) {
                Text(note).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button { answer(occurrence, yes: true) } label: { Text("Yes").frame(minWidth: 44) }
                    .buttonStyle(.noopProminent)
                Button { answer(occurrence, yes: false) } label: { Text("No").frame(minWidth: 44) }
                    .buttonStyle(.bordered)
                if case .workout = occurrence.action.requirement {
                    Button { addingWorkout = occurrence } label: {
                        Label("Add the workout", systemImage: "plus")
                            .font(StrandFont.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.accent)
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    #if os(iOS)
    /// One question as one row: the goal and the day on the left, a round check for Yes and a round cross for No on
    /// the right, so three open days take three short rows instead of three button bars.
    private func forgeRow(_ occurrence: GoalActionOccurrence) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(occurrence.action.title)
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    .lineLimit(2)
                Text(question(occurrence)).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                if let note = journalNote(occurrence) {
                    Text(note).font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .workout = occurrence.action.requirement {
                    Button { addingWorkout = occurrence } label: {
                        Label("Add the workout", systemImage: "plus").font(ForgeFont.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ForgeColor.accent)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            Button { answer(occurrence, yes: false) } label: {
                Image(systemName: "xmark").font(.system(.subheadline, weight: .bold))
                    .foregroundStyle(ForgeColor.secondary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(ForgeColor.fill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("No"))
            Button { answer(occurrence, yes: true) } label: {
                Image(systemName: "checkmark").font(.system(.subheadline, weight: .bold))
                    .foregroundStyle(ForgeColor.accent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(ForgeColor.accent.opacity(ForgeOpacity.wash)))
                    .overlay(Circle().strokeBorder(ForgeColor.accent.opacity(0.5), lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Yes"))
        }
        .padding(.vertical, 2)
    }
    #endif

    /// "Done yesterday?", or the weekday for a day further back.
    private func question(_ occurrence: GoalActionOccurrence) -> String {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())
            .map { GoalActionEvaluator.dayKey($0, calendar: calendar) }
        if occurrence.day == yesterday { return String(localized: "Done yesterday?") }
        let weekday = PeriodGoalTracker.date(occurrence.day, calendar: calendar)?
            .formatted(.dateTime.weekday(.wide)) ?? occurrence.day
        return String(localized: "Done on \(weekday)?")
    }

    /// That the answer also lands in the journal, said before either button is tapped (§17j Q10). It no longer
    /// spells out the journal question and its inverted Yes/No: the question is the import's own English text,
    /// and "Yes logs No for 'Did you drink any alcohol?'" read as a contradiction (design review 2026-11-28).
    private func journalNote(_ occurrence: GoalActionOccurrence) -> String? {
        guard GoalMissedQuestions.journalAnswer(occurrence.action.requirement, yes: true) != nil else { return nil }
        return String(localized: "Your answer is saved in your journal.")
    }

    /// The question leaves the list at once; the answer is written when the undo bar goes, and Undo asks it again.
    private func answer(_ occurrence: GoalActionOccurrence, yes: Bool) {
        let id = occurrence.id
        answering.insert(id)
        StrandHaptic.selection.play()
        let label = "\(occurrence.action.title), \(yes ? String(localized: "Yes") : String(localized: "No"))"
        undo.offer(String(localized: "Answered: \(label)"),
                   failure: String(localized: "Not saved. Your answer is still open."),
                   undo: { answering.remove(id) },
                   commit: {
                       // A journal write or a tick that did not land answers false: the bar brings the question back
                       // and says it was not saved (wave 3).
                       let saved = await GoalMissedQuestions.answer(occurrence, yes: yes, repo: repo)
                       if saved { answering.remove(id) }
                       return saved
                   })
    }

    /// A 45 minute session in the evening of that day, of the goal's own sport when it names one.
    private func template(for occurrence: GoalActionOccurrence) -> WorkoutRow {
        let noon = PeriodGoalTracker.date(occurrence.day, calendar: calendar) ?? Date()
        let start = Int(noon.timeIntervalSince1970) + 6 * 3_600
        var sport = ""
        var minutes = 45
        if case .workout(let sports, let minimum) = occurrence.action.requirement {
            sport = sports.first ?? ""
            minutes = max(minutes, minimum ?? 0)
        }
        return WorkoutRow(startTs: start, endTs: start + minutes * 60, sport: sport, source: "manual",
                          durationS: Double(minutes * 60), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                          distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }
}
