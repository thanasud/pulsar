import Foundation
import StrandCore
import WhoopStore

/// The words for what an answer or a correction changed, said beside the figure it changed (forge rounds wave 3,
/// W3-B). Shared with Android through NoopCore (`learned.answerNote`, `sleep.correctionEcho`), so both phones say the
/// same line from the same core resolvers (`ConversationLedger.Book.answerFeeding`, `SleepCorrectionEcho`).
enum AnswerEchoText {
    /// The note under the session load on the Training Load page ("With your rating from yesterday"), nil when no
    /// rating given yesterday fed this week's session load.
    static func trainingLoadNote(store: WhoopStore, now: Date = Date()) async -> String? {
        let book = ConversationLedger.Book(store: store)
        guard await book.answerFeeding(.trainingLoad, today: StoreReader.localDayKey(now)) != nil else { return nil }
        return LearnedAboutYouText.effectNote(.trainingLoad)
    }

    /// The felt nights against the measured ones, for the Sleep page, and the note naming yesterday's answer.
    struct FeltLine: Encodable, Equatable {
        let text: String
        let note: String
    }

    /// The comparison the morning answer fed, only on the day after a morning answer and only once both sides of the
    /// comparison stand: before that the answer fed no figure, so the page says nothing.
    static func sleepFelt(reader: StoreReader, now: Date = Date()) async -> FeltLine? {
        let book = ConversationLedger.Book(store: reader.store)
        guard await book.answerFeeding(.sleepComparison, today: StoreReader.localDayKey(now)) != nil else { return nil }
        let felt = await LivelyMoments.feltSleep(reader: reader, now: now)
        guard felt.poorMinutes != nil, felt.restedMinutes != nil else { return nil }
        return FeltLine(text: LearnedAboutYouText.feltText(felt), note: LearnedAboutYouText.effectNote(.sleepComparison))
    }

    /// "After your correction: Rest 78 instead of 71", both scores in one line when both moved; nil for none.
    static func correctionLine(_ changes: [SleepCorrectionEcho.Change]) -> String? {
        guard !changes.isEmpty else { return nil }
        let parts = changes.map { change -> String in
            switch change.score {
            case .rest: return String(localized: "Rest \(change.after) instead of \(change.before)")
            case .charge: return String(localized: "Charge \(change.after) instead of \(change.before)")
            }
        }
        // Joined plainly: a locale's list words do not reach Android's copy of these texts.
        let list = parts.joined(separator: ", ")
        return String(localized: "After your correction: \(list)")
    }

    /// The line for the night that woke on `day`, said once: read, and the held figures settled when there is a line.
    static func takeCorrectionLine(reader: StoreReader, day: String, now: Date = Date()) async -> String? {
        let changes = await SleepCorrectionEcho.pending(reader: reader, day: day, now: Int(now.timeIntervalSince1970))
        guard let line = correctionLine(changes) else { return nil }
        await SleepCorrectionEcho.settle(store: reader.store, day: day)
        return line
    }
}
