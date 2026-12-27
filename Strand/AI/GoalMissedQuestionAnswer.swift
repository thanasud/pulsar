import Foundation

@MainActor
extension GoalMissedQuestions {
    /// Records the answer: the journal entry for a journal-linked goal, the tick for any other goal on yes;
    /// then marks the question answered and refreshes, so streaks and rings take the late tick at once.
    /// Answers whether the answer was stored (wave 3): a journal write that failed or a tick that did not land leaves
    /// the question unanswered, so the block brings it back and says so, as the saves of wave 1 do.
    @discardableResult
    static func answer(_ occurrence: GoalActionOccurrence, yes: Bool, repo: any CoachDataReading & GoalInputReading,
                       defaults: UserDefaults = .standard) async -> Bool {
        if let entry = journalAnswer(occurrence.action.requirement, yes: yes) {
            guard await repo.saveJournalAnswer(day: occurrence.day, question: entry.question,
                                               answeredYes: entry.answeredYes) else { return false }
        } else if yes, !GoalActionStore.shared.checkoffs.contains(where: { $0.id == occurrence.id }) {
            GoalActionStore.shared.toggleManual(occurrence.action.id, day: occurrence.day)
            guard GoalActionStore.shared.checkoffs.contains(where: { $0.id == occurrence.id }) else { return false }
        }
        let today = GoalActionEvaluator.dayKey(Date(), calendar: TrainingPreferences.weekCalendar)
        defaults.set(adding(occurrence.id, to: defaults.string(forKey: answeredKey) ?? "", today: today,
                            calendar: TrainingPreferences.weekCalendar), forKey: answeredKey)
        await GoalTrackingStore.shared.refresh(repo: repo)
        return true
    }
}
