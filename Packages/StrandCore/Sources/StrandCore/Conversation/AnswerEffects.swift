// i18n: data (places and ids; the words live in the app layer, `LearnedAboutYouText.effectText`)
import Foundation
import StrandAnalytics
import WhoopStore

/// Where a wearer's answer acted (forge rounds 2026-12-17, package D item 8): a session rating that now counts in the
/// training load, a morning answer that now counts in how the felt nights compare with the measured ones. Read from
/// the conversation ledger, which keeps when each voice was answered and with what, so the place where the answer
/// acted can say so once, the next day: "with your rating from yesterday".
///
/// One resolver for every place that says it (the learned page today; Today, Training and Sleep may adopt
/// `effect(at:)`), with the day supplied by the caller, so two places never disagree about whether yesterday's
/// answer counts. Analysis migration required: no. It describes stored answers; nothing derived changes.
public enum AnswerEffects {
    /// Where an answer acts.
    public enum Place: String, Codable, Sendable, CaseIterable {
        /// A session rating (the after-workout question, 1 to 10) feeds the training load.
        case trainingLoad
        /// A morning answer about the night feeds the felt-against-measured sleep comparison.
        case sleepComparison
    }

    public struct Effect: Equatable, Sendable {
        /// The ledger id of the answered voice (`workoutMoment.<start>`, `morningTalk.<day>`).
        public let id: String
        public let place: Place
        /// The answer as given: the rating 1 to 10, or the morning answer 1 to 3.
        public let answer: Int
        /// The day the answer was given.
        public let answeredDay: String

        public init(id: String, place: Place, answer: Int, answeredDay: String) {
            self.id = id; self.place = place; self.answer = answer; self.answeredDay = answeredDay
        }
    }

    /// The place a voice's answer acts on, nil for a voice whose answer feeds nothing measured.
    static func place(kind: String, answer: Int) -> Place? {
        switch kind {
        case MomentumKind.workoutMoment.rawValue:
            return (1...10).contains(answer) ? .trainingLoad : nil
        case MomentumKind.morningTalk.rawValue:
            return LivelyMoments.scale(forAnswer: answer) == nil ? nil : .sleepComparison
        default:
            return nil
        }
    }

    /// The answers given the day before `today` that acted somewhere, newest first. `dayOf` turns an answer's epoch
    /// second into its local day key (`StoreReader.localDayKey`), supplied so tests and both platforms use one clock.
    /// `ignoring` holds the places whose source the wearer called untrue (the sleep comparison after "Not true").
    public static func effects(entries: [ConversationEntryRow], today: String, dayOf: (Int) -> String,
                               ignoring: Set<Place> = []) -> [Effect] {
        let yesterday = ConversationLedger.day(today, minus: 1)
        return entries.compactMap { e -> (Effect, Int)? in
            guard e.kind != ConversationFeedback.kind, let at = e.answeredAt, let answer = e.answer.flatMap(Int.init),
                  let place = place(kind: e.kind, answer: answer), !ignoring.contains(place) else { return nil }
            let day = dayOf(at)
            guard day == yesterday else { return nil }
            return (Effect(id: e.id, place: place, answer: answer, answeredDay: day), at)
        }
        .sorted { ($0.1, $0.0.id) > ($1.1, $1.0.id) }
        .map(\.0)
    }

    /// The one answer a place says it acts with today, the newest; nil when none from yesterday acts there.
    public static func effect(at place: Place, entries: [ConversationEntryRow], today: String, dayOf: (Int) -> String,
                              ignoring: Set<Place> = []) -> Effect? {
        effects(entries: entries, today: today, dayOf: dayOf, ignoring: ignoring).first { $0.place == place }
    }
}

extension ConversationLedger.Book {
    /// Yesterday's answers that act today, from the store, with the sleep comparison left out once the wearer called it
    /// untrue on the learned page.
    public func answerEffects(today: String) async -> [AnswerEffects.Effect] {
        // The whole window: a session said days ago can be rated only yesterday.
        let entries = await recent(days: ConversationLedger.windowDays, today: today)
        let marks = LearnedAboutYou.marks((try? await store.conversationPreferences()) ?? [:])
        let ignoring: Set<AnswerEffects.Place> = marks["sleep.felt"] == nil ? [] : [.sleepComparison]
        return AnswerEffects.effects(entries: entries, today: today,
                                     dayOf: { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) },
                                     ignoring: ignoring)
    }
}

extension AnswerEffects.Effect {
    /// The rated session's start (epoch seconds) for a training-load effect, from its ledger id
    /// (`workoutMoment.<start>`); nil for any other place.
    public var sessionStart: Int? {
        guard place == .trainingLoad, let dot = id.lastIndex(of: ".") else { return nil }
        return Int(id[id.index(after: dot)...])
    }
}

extension AnswerEffects {
    /// The answer a figure names beside itself ("With your rating from yesterday", wave 3), only when that answer fed
    /// the figure: a session rating only when the rated session lies in the days the figure sums (`sinceDay` on, the
    /// session load's last seven days), a morning answer as it is. One resolver for the training and the sleep page on
    /// both phones, with the day supplied, so the pages and the learned page never disagree.
    public static func feeding(_ place: Place, effects: [Effect], sinceDay: String? = nil,
                               dayOf: (Int) -> String) -> Effect? {
        effects.first { e in
            guard e.place == place else { return false }
            guard place == .trainingLoad, let sinceDay else { return true }
            guard let start = e.sessionStart else { return false }
            return dayOf(start) >= sinceDay
        }
    }
}

extension ConversationLedger.Book {
    /// Yesterday's answer that fed the figure at `place` today, nil when none did. The session load sums the
    /// `TrainingLoad.recentWindow` days up to today, so a rating of an older session feeds it no longer.
    public func answerFeeding(_ place: AnswerEffects.Place, today: String) async -> AnswerEffects.Effect? {
        let effects = await answerEffects(today: today)
        let since = place == .trainingLoad ? ConversationLedger.day(today, minus: TrainingLoad.recentWindow - 1) : nil
        return AnswerEffects.feeding(place, effects: effects, sinceDay: since,
                                     dayOf: { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0))) })
    }
}
