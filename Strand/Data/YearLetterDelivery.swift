import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// How the year letter reaches the wearer on Apple (wave 2, package W2-4): once a year by itself, after the core's
/// rule and the conversation ledger let it (`YearReviewRead.annual`), into the inbox only; and on demand from Trends
/// and the inbox, read and opened at once. The figures and the rule are the core's; the words `YearLetterText`'s.
/// Android does the same through op `longview.yearLetter`. Analysis migration required: no.
@MainActor
enum YearLetterDelivery {
    /// The goals closed as reached in this year and the one before, from the stored goals, read here on the main
    /// actor so the core's read gets plain values.
    private static func goalTable(now: Date = Date()) -> [Int: YearReview.Goals] {
        let year = Calendar.current.gregorianForDayKeys.component(.year, from: now)
        let goals = CoachGoalStore.shared.goals
        return [year: YearLetterText.goals(goals, year: year), year - 1: YearLetterText.goals(goals, year: year - 1)]
    }

    /// Posts the message for `letter` and returns it as the inbox holds it now.
    @discardableResult
    private static func post(_ letter: YearReview.Letter, markRead: Bool) -> AppMessage? {
        let words = YearLetterText.words(letter.numbers)
        let store = UpdateStore.shared
        store.postMessage(.yearLetter, id: letter.id, title: words.title, body: words.body, numbers: letter.numbers)
        if markRead { store.markMessageRead(letter.id) }
        return store.messageInbox.messages.first { $0.id == letter.id }
    }

    /// The letter offered by itself in the first two weeks of January: on the page only, never a notification.
    static func checkAnnual(repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        let table = goalTable()
        guard let letter = await YearReviewRead.annual(reader: repo.storeReader(store), goals: { table[$0] },
                                                       dismissedDetectedSpans: repo.dismissedDetectedWorkoutSpans)
        else { return }
        post(letter, markRead: false)
    }

    /// The letter for a wearer who asked for it: built now, kept in the inbox as read, returned to open. Nil while
    /// the year holds too few days.
    static func onDemand(repo: Repository) async -> AppMessage? {
        guard let store = await repo.storeHandle() else { return nil }
        let table = goalTable()
        guard let letter = await YearReviewRead.onDemand(reader: repo.storeReader(store),
                                                         today: StoreReader.localDayKey(Date()), goals: { table[$0] },
                                                         dismissedDetectedSpans: repo.dismissedDetectedWorkoutSpans)
        else { return nil }
        return post(letter, markRead: true)
    }

    #if DEBUG
    /// The demo account's year so far as an unread letter in the inbox (`--demo-data`), so the inbox and the letter
    /// page can be photographed without waiting for January. Built by the same core read as `onDemand`; nothing is
    /// posted when the inbox already holds a year letter. Android posts the same letter after its demo seed
    /// (`seedDemoYearLetter`). Called right after the seed, from the store's own open, with the store already set.
    static func seedDemoInbox(repo: Repository) async {
        guard !UpdateStore.shared.messageInbox.messages.contains(where: { $0.kind == .yearLetter }),
              let store = await repo.storeHandle() else { return }
        let table = goalTable()
        guard let letter = await YearReviewRead.onDemand(reader: repo.storeReader(store),
                                                         today: StoreReader.localDayKey(Date()), goals: { table[$0] },
                                                         dismissedDetectedSpans: repo.dismissedDetectedWorkoutSpans)
        else { return }
        post(letter, markRead: false)
    }
    #endif
}
