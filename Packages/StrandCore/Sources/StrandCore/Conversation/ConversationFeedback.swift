// i18n: data (ids, topics and verdicts; the words live in the app layer, `LearnedAboutYouText` and `CoachFeedback`)
import Foundation
import WhoopStore

/// The wearer's verdicts on what the coach said (owner decision 6, 2026-12-17: the thumb becomes effective), kept in
/// the conversation ledger beside what the voices said. "Helpful" and "Not helpful" on a chat reply or a note the
/// coach sent on its own, and "Doesn't fit" on a letter that read the night or the day wrong.
///
/// A verdict is a ledger row of kind `feedback`: its subject (a message or a letter) in the id, what it is about in
/// the topic, the verdict as the answer. It goes into the `inbox` channel at the `event` moment, and the ledger's
/// rules leave these rows out (`ConversationLedger.admit`): a rating was never said, so it takes no moment, spends no
/// budget and is no answer in a topic's run. Like every ledger row it lasts the ledger's window
/// (`ConversationLedger.windowDays`), so an old verdict fades with it.
///
/// What follows from the verdicts, read by the coach's prompt and listed on "What Forge learned":
/// - "Less of this": a topic the wearer called not helpful more often than helpful.
/// - The letters that did not fit, newest first.
/// The wearer can take either back on the learned page; that mark (`LearnedAboutYou`, with its time) makes every
/// verdict given before it count no more, so a new "Not helpful" afterwards starts the count again.
///
/// Analysis migration required: no. Wearer verdicts and presentation; no derived value changes meaning.
public enum ConversationFeedback {
    /// The ledger kind of a verdict row.
    public static let kind = "feedback"

    public enum Verdict: String, Codable, Sendable, CaseIterable {
        case helpful, notHelpful, doesNotFit
    }

    /// The ledger id of the verdict on one subject. One verdict per subject: rating again replaces it.
    public static func id(subject: String) -> String { "\(kind).\(subject)" }

    /// The subject of a letter (an `AppMessage` id), so a letter and a chat message never share an id.
    public static func letterSubject(_ messageId: String) -> String { "letter.\(messageId)" }

    /// The row a verdict is kept as.
    public static func row(subject: String, topic: String, verdict: Verdict, day: String, now: Int) -> ConversationEntryRow {
        ConversationEntryRow(id: id(subject: subject), kind: kind, topic: topic,
                             moment: ConversationLedger.Moment.event.rawValue,
                             channel: ConversationLedger.Channel.inbox.rawValue, day: day, saidAt: now,
                             answeredAt: now, answer: verdict.rawValue)
    }

    /// The verdict a ledger row carries; nil for every row that is not one.
    public static func verdict(of e: ConversationEntryRow) -> Verdict? {
        guard e.kind == kind else { return nil }
        return e.answer.flatMap(Verdict.init(rawValue:))
    }

    // MARK: - Less of this

    /// A topic the wearer called not helpful more often than helpful.
    public struct LessOfThis: Equatable, Sendable {
        public let topic: String
        public let notHelpful: Int
        public let helpful: Int
        /// The day of the newest verdict on it.
        public let lastDay: String

        public init(topic: String, notHelpful: Int, helpful: Int, lastDay: String) {
            self.topic = topic; self.notHelpful = notHelpful; self.helpful = helpful; self.lastDay = lastDay
        }
    }

    /// The learned-page line id of a topic's "Less of this".
    public static func lessLineId(_ topic: String) -> String { "\(kind).less.\(topic)" }
    /// The learned-page line id of a letter that did not fit.
    public static func misfitLineId(_ subject: String) -> String { "\(kind).misfit.\(subject)" }

    /// The topics to say less about, the most "not helpful" first. `takenBack` holds, per topic, when the wearer took
    /// its "Less of this" back (epoch seconds): only verdicts after that count.
    public static func lessOfThis(_ entries: [ConversationEntryRow], takenBack: [String: Int] = [:]) -> [LessOfThis] {
        var tally: [String: (no: Int, yes: Int, last: String)] = [:]
        for e in entries {
            guard let v = verdict(of: e), v != .doesNotFit else { continue }
            let at = e.answeredAt ?? e.saidAt
            if let since = takenBack[e.topic], at <= since { continue }
            var t = tally[e.topic] ?? (0, 0, e.day)
            if v == .notHelpful { t.no += 1 } else { t.yes += 1 }
            if e.day > t.last { t.last = e.day }
            tally[e.topic] = t
        }
        return tally.compactMap { topic, t in
            t.no > t.yes ? LessOfThis(topic: topic, notHelpful: t.no, helpful: t.yes, lastDay: t.last) : nil
        }
        .sorted { ($0.notHelpful, $1.topic) > ($1.notHelpful, $0.topic) }
    }

    // MARK: - Letters that did not fit

    public struct Misfit: Equatable, Sendable {
        /// The letter's subject (`letterSubject`).
        public let subject: String
        public let topic: String
        public let day: String
        public let at: Int

        public init(subject: String, topic: String, day: String, at: Int) {
            self.subject = subject; self.topic = topic; self.day = day; self.at = at
        }
    }

    /// Every "Doesn't fit", newest first, without the ones the wearer took back (`takenBack` holds their line ids).
    public static func misfits(_ entries: [ConversationEntryRow], takenBack: Set<String> = []) -> [Misfit] {
        entries.compactMap { e -> Misfit? in
            guard verdict(of: e) == .doesNotFit else { return nil }
            let subject = String(e.id.dropFirst(kind.count + 1))
            guard !takenBack.contains(misfitLineId(subject)) else { return nil }
            return Misfit(subject: subject, topic: e.topic, day: e.day, at: e.answeredAt ?? e.saidAt)
        }
        .sorted { ($0.at, $0.subject) > ($1.at, $1.subject) }
    }
}

// MARK: - The book

extension ConversationLedger.Book {
    /// Keeps the wearer's verdict on a subject; nil takes it back.
    public func rate(subject: String, topic: String, verdict: ConversationFeedback.Verdict?, today: String,
                     now: Int = Int(Date().timeIntervalSince1970)) async {
        let id = ConversationFeedback.id(subject: subject)
        guard let verdict else {
            try? await store.removeConversation(id: id)
            return
        }
        // Recording the same id again keeps its first day and replaces the answer and its time.
        try? await store.recordConversation(ConversationFeedback.row(subject: subject, topic: topic, verdict: verdict,
                                                                     day: today, now: now))
    }

    /// The verdict kept on a subject, nil when there is none.
    public func verdict(subject: String) async -> ConversationFeedback.Verdict? {
        guard let row = try? await store.conversationEntry(id: ConversationFeedback.id(subject: subject)) else { return nil }
        return ConversationFeedback.verdict(of: row)
    }

    /// Every verdict in the ledger's window, oldest first.
    public func feedback(today: String) async -> [ConversationEntryRow] {
        ((try? await store.conversationEntries(fromDay: ConversationLedger.day(today, minus: ConversationLedger.windowDays))) ?? [])
            .filter { $0.kind == ConversationFeedback.kind }
    }

    /// "Less of this" as it stands, with the wearer's take-backs applied.
    public func lessOfThis(today: String) async -> [ConversationFeedback.LessOfThis] {
        let entries = await feedback(today: today)
        let times = LearnedAboutYou.markTimes((try? await store.conversationPreferences()) ?? [:])
        var takenBack: [String: Int] = [:]
        for topic in Set(entries.map(\.topic)) {
            if let at = times[ConversationFeedback.lessLineId(topic)] { takenBack[topic] = at }
        }
        return ConversationFeedback.lessOfThis(entries, takenBack: takenBack)
    }

    /// The letters that did not fit, newest first, without the ones taken back.
    public func misfits(today: String) async -> [ConversationFeedback.Misfit] {
        let entries = await feedback(today: today)
        let marks = LearnedAboutYou.marks((try? await store.conversationPreferences()) ?? [:])
        return ConversationFeedback.misfits(entries, takenBack: Set(marks.keys))
    }
}
