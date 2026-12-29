import Foundation
import StrandCore
import WhoopStore

/// The thumb and "Doesn't fit" made effective (owner decision 6, 2026-12-17): a rating on a chat reply or a note the
/// coach sent on its own, and "Doesn't fit" on a letter, go into the conversation ledger (`ConversationFeedback`), the
/// learned page lists what follows from them, and the coach's prompts read them back. Shared with Android through
/// `NoopCoreJNI` (`Shared/`), so a rating on either phone acts the same.
///
/// Analysis migration required: no. Wearer verdicts and prompt wording; no derived value changes meaning.
enum CoachFeedbackTopic {
    /// What a rated message is about: a note the coach sent on its own is about its voice, a reply about the chat's
    /// topic when the wearer gave one, otherwise about the area the tools it read belong to.
    static func of(_ message: ChatMessage, chatTopic: CoachChatTopic?) -> String {
        switch message.origin {
        case .reply: break
        default: return "coach.\(message.origin.rawValue)"
        }
        if let chatTopic { return "coach.\(chatTopic.rawValue)" }
        return "coach.\(area(of: message.toolsUsed)?.rawValue ?? "general")"
    }

    /// The chat area most of a reply's tools belong to, the first one read winning a tie; nil when none says.
    static func area(of tools: [String]) -> CoachChatTopic? {
        var tally: [CoachChatTopic: Int] = [:]
        var first: [CoachChatTopic: Int] = [:]
        for (index, name) in tools.enumerated() {
            guard let area = area(ofTool: name) else { continue }
            tally[area, default: 0] += 1
            if first[area] == nil { first[area] = index }
        }
        return tally.max { a, b in
            a.value != b.value ? a.value < b.value : (first[a.key] ?? 0) > (first[b.key] ?? 0)
        }?.key
    }

    /// The area of one tool by its wire name. Words in the name decide, so a new tool lands somewhere sensible
    /// without being listed; a tool that reads everything (the data overview, memory) belongs to no area.
    static func area(ofTool name: String) -> CoachChatTopic? {
        let n = name.lowercased()
        if n.contains("sleep") { return .sleep }
        if n.contains("stress") { return .stress }
        if n.contains("food") || n.contains("energy") || n.contains("diet") { return .food }
        if n.contains("readiness") || n.contains("charge") { return .recovery }
        if n.contains("plan") || n.contains("training") || n.contains("workout") || n.contains("zone")
            || n.contains("session") || n.contains("strength") || n.contains("hevy") || n.contains("exercise") {
            return .training
        }
        return nil
    }

    /// The topic of a letter's verdict.
    static func letter(_ kind: AppMessageKind) -> String { "letter.\(kind.rawValue)" }
}

/// The words of the verdicts, for the learned page and the chat.
enum CoachFeedbackText {
    /// A coach topic as "Less of this: <name>" reads it.
    static func topicName(_ topic: String) -> String {
        switch topic {
        case "coach.sleep": return String(localized: "answers about sleep")
        case "coach.training": return String(localized: "answers about training")
        case "coach.food": return String(localized: "answers about food")
        case "coach.recovery": return String(localized: "answers about recovery")
        case "coach.stress": return String(localized: "answers about stress")
        case "coach.brief": return String(localized: "the daily brief")
        case "coach.checkIn": return String(localized: "check-ins")
        case "coach.nudge": return String(localized: "notes the coach sends on its own")
        case "coach.weeklyReview": return String(localized: "the weekly review")
        case "coach.afterWorkout": return String(localized: "notes after a workout")
        case "coach.evening": return String(localized: "the evening recap")
        default:
            if topic.hasPrefix("letter.") { return letterName(topic) }
            return String(localized: "the coach's answers")
        }
    }

    /// A letter's name at the start of a sentence: "The morning letter".
    static func letterName(_ topic: String) -> String {
        switch topic {
        case CoachFeedbackTopic.letter(.morningLetter): return String(localized: "The morning letter")
        case CoachFeedbackTopic.letter(.eveningLetter): return String(localized: "The evening letter")
        case CoachFeedbackTopic.letter(.weekRecap): return String(localized: "The weekly letter")
        default: return String(localized: "A letter")
        }
    }
}

extension AICoachEngine {
    /// Rate a reply (1 helpful, -1 not, nil clears): kept on the message, and in the conversation ledger as the
    /// wearer's verdict on what the message is about, which the learned page lists and the next prompt reads.
    /// The message may sit in any conversation (a note rated on Today); the active chat stays the active one.
    func rate(_ messageID: UUID, _ value: Int?) {
        func matches(_ m: ChatMessage) -> Bool { m.id == messageID && m.role == .assistant }
        guard let thread = conversations.first(where: { $0.messages.contains(where: matches) }),
              let idx = thread.messages.firstIndex(where: matches) else { return }
        let rated = thread.messages[idx].rated(value)
        updateConversation(thread.id) { $0.messages[idx] = rated }
        // A private chat leaves no trace, its ratings included.
        guard !thread.isPrivate else { return }
        let topic = CoachFeedbackTopic.of(rated, chatTopic: thread.topic)
        let verdict: ConversationFeedback.Verdict? = value.map { $0 > 0 ? .helpful : .notHelpful }
        Task { @MainActor in
            guard let store = await repo.storeHandle() else { return }
            await ConversationLedger.Book(store: store)
                .rate(subject: messageID.uuidString, topic: topic, verdict: verdict,
                      today: StoreReader.localDayKey(Date()))
            await refreshFeedbackClause()
        }
    }

    /// Reads the verdicts into the prompt clause the next request sends (`systemPrompt`).
    func refreshFeedbackClause() async {
        guard let store = await repo.storeHandle() else { return }
        let less = await ConversationLedger.Book(store: store).lessOfThis(today: StoreReader.localDayKey(Date()))
        feedbackClause = Self.feedbackClauseText(less)
    }

    /// The prompt clause from "Less of this". Never names the ratings as a rule to the wearer; it shapes what the
    /// coach offers unasked, and a direct question is still answered in full.
    static func feedbackClauseText(_ less: [ConversationFeedback.LessOfThis]) -> String {
        let coach = less.filter { $0.topic.hasPrefix("coach.") }
        guard !coach.isEmpty else { return "" }
        let list = coach.map { l in
            "\(l.topic.dropFirst("coach.".count)) (\(l.notHelpful) not helpful, \(l.helpful) helpful)"
        }.joined(separator: ", ")
        return "WEARER FEEDBACK: the wearer marked replies and notes on these topics as not helpful more often than "
            + "helpful: \(list). Offer fewer unasked suggestions on them and keep such parts short. When they ask "
            + "about one directly, answer it fully."
    }

    /// The letters' clause from "Doesn't fit": a letter read the night or the day differently from how it was for the
    /// wearer. Empty when none is kept.
    func letterFeedbackClause() async -> String {
        guard let store = await repo.storeHandle() else { return "" }
        let misfits = await ConversationLedger.Book(store: store).misfits(today: StoreReader.localDayKey(Date()))
        guard let latest = misfits.first else { return "" }
        return "WEARER FEEDBACK: \(misfits.count) recent letter(s) did not fit how the night or the day was for the "
            + "wearer (latest \(latest.day)). Describe what the figures show, name what they cannot tell, and never "
            + "tell the wearer how they felt."
    }
}

/// "Doesn't fit" on a letter, from the letter page on either phone.
enum CoachLetterFeedback {
    /// Records or takes back "Doesn't fit" on a letter. Saying it again after taking it back on the learned page
    /// lists it again.
    static func setDoesNotFit(_ on: Bool, messageId: String, kind: AppMessageKind, store: WhoopStore,
                              now: Date = Date()) async {
        let subject = ConversationFeedback.letterSubject(messageId)
        await ConversationLedger.Book(store: store)
            .rate(subject: subject, topic: CoachFeedbackTopic.letter(kind), verdict: on ? .doesNotFit : nil,
                  today: StoreReader.localDayKey(now), now: Int(now.timeIntervalSince1970))
        try? await LearnedAboutYou.setMark(nil, id: ConversationFeedback.misfitLineId(subject), store: store)
    }

    /// The words of the control on the letter page, the same on both phones.
    static var askTitle: String { String(localized: "Doesn't fit") }
    static var markedTitle: String { String(localized: "Marked as not fitting") }
    static var markedNote: String {
        String(localized: "The next letters take it into account. You can take it back here or on What Forge learned about you.")
    }

    /// Whether the wearer said the letter does not fit.
    static func doesNotFit(messageId: String, store: WhoopStore) async -> Bool {
        await ConversationLedger.Book(store: store).verdict(subject: ConversationFeedback.letterSubject(messageId)) == .doesNotFit
    }
}
