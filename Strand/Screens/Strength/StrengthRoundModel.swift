import Foundation
import StrandTraining
import WhoopStore

/// The strength offers of today for the screens that show them: one read of the store and the history, off the main
/// thread, and every answer written through `StrengthRound`. The words come with the cards (`StrengthRoundCards`).
///
/// Analysis migration required: no.
@MainActor
final class StrengthRoundModel: ObservableObject {
    @Published private(set) var cards: StrengthRoundCards?
    /// The history of the last read; an answer changes none of it, so the cards are drawn again from the same one.
    private var history: ResolvedStrengthHistory?

    func load(repo: Repository) async {
        history = await repo.resolvedStrengthHistory(days: ResolvedStrengthHistory.allHistoryDays)
        await refresh(repo: repo)
    }

    func take(_ way: StrengthRoundCards.Way, of day: StrengthRoundCards.Day, repo: Repository) {
        answer(repo) { $0.take(day: Self.today, choice: way.choice, offerId: day.offerId) }
    }
    func takeBackDay(repo: Repository) { answer(repo) { $0.takeBack(day: Self.today) } }
    func ease(_ stall: StrengthRoundCards.Stall, repo: Repository) {
        answer(repo) { $0.ease(stall.exerciseId, from: Self.today, offerId: stall.offerId) }
    }
    func stopEasing(_ eased: StrengthRoundCards.Eased, repo: Repository) { answer(repo) { $0.stopEasing(eased.exerciseId) } }
    func accept(_ dose: StrengthRoundCards.Dose, repo: Repository) { answer(repo) { $0.accept(dose.offer, today: Self.today) } }
    func reset(_ dose: StrengthRoundCards.ChangedDose, repo: Repository) {
        answer(repo) { $0.resetDose(programId: dose.programId, muscleId: dose.muscleId) }
    }
    func decline(_ offerId: String, repo: Repository) { answer(repo) { $0.decline(offerId, today: Self.today) } }

    private static var today: String { StrengthDraftBuilder.dayString(Date()) }

    private func answer(_ repo: Repository, _ body: (inout StrengthAdjustments) -> Void) {
        StrengthRound.change(body)
        Task { await refresh(repo: repo) }
    }

    private func refresh(repo: Repository) async {
        guard let store = await repo.storeHandle(), let history else { return }
        cards = await StrengthRound.cards(store: store, history: history)
    }
}
