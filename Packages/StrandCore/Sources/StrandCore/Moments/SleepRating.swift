import Foundation
import StrandAnalytics
import WhoopStore

/// How the wearer slept, asked by the morning sheet ("How did you sleep?", three answers). Today's morning card and the
/// journal page ask the same thing, so all of them keep ONE answer: the journal's felt sleep scale on the evening the
/// night began. The sheet used to write a rating of its own under the wake day, which neither of the other two read, so
/// a wearer who had answered there was asked again.
///
/// Analysis migration required: no. An answer of the wearer, no score reads it.
public enum SleepRating {
    /// The rating of the morning sheet up to 13.1, kept on the wake day.
    static let olderQuestion = "How did you sleep?"

    /// The day the answer is kept under: the evening before the day the night ended on.
    public static func evening(wakeDay: String) -> String { ConversationLedger.day(wakeDay, minus: 1) }

    /// The stored answer for the night that ended on `wakeDay` (1 poorly, 2 okay, 3 rested), wherever it was given.
    public static func stored(store: WhoopStore, wakeDay: String) async -> Int? {
        await LivelyMoments.sleepAnswer(store: store, day: evening(wakeDay: wakeDay), wakeDay: wakeDay)
    }

    /// Stores the answer, or takes it back with nil: then the older rating of the same night goes too, or it would
    /// stand in for the one just removed.
    public static func save(store: WhoopStore, wakeDay: String, answer: Int?) async throws {
        let day = evening(wakeDay: wakeDay)
        if let answer {
            try await LivelyMoments.answerMorning(store: store, day: day, answer: answer)
            await ConversationLedger.Book(store: store).answered("morningTalk.\(day)", answer: String(answer))
        } else {
            let manual = try await store.journalEvents(from: day, to: day, behaviourId: LivelyMoments.sleepScale)
                .filter { $0.source == JournalEvent.Source.manual }
            try await JournalBook.remove(store: store, eventIds: manual.map(\.id))
            _ = try await store.deleteJournal(deviceId: "noop-journal", day: wakeDay, question: olderQuestion)
        }
    }
}
