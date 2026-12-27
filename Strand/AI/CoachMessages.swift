import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The coach's own messages on the messages page (Nachrichtenseite plan, part C), shared by both phones.
///
/// The app finds the signal and its figures (the evidence pack); the model only words it, and every sentence it
/// writes is checked against that pack (`ForgeNoteFigures.guarded`). A message whose words do not survive the
/// check is dropped, never posted with figures nobody computed. Three kinds, at most five a week together:
///
/// - a question about an injury the wearer mentioned five to ten days ago, once per fact (C1);
/// - two things that went together in the journal, only when the pattern is newly clear under the one
///   significance rule, worded as "went together with" and never as a cause (C2);
/// - a smaller plan after a setback (`ProactiveCoach.detectSetback`), as an offer to take or leave. The only coach
///   message that may notify (C3).
///
/// Analysis migration required: no.
enum CoachMessagePlan {

    /// At most this many coach messages in any seven days, all kinds together.
    static let weeklyBudget = 5
    /// The days a kind waits after its last message: normally, and after the wearer said it comes too often.
    static let gapDays = 3
    static let lessOftenGapDays = 14
    /// An injury is asked about when it was mentioned this many days ago.
    static let askAfterDays = 5...10

    // MARK: Stored state (both phones keep it in the core's defaults)

    static let sentKey = "coach.messages.sent"
    static let askedFactsKey = "coach.messages.askedFacts"
    static let announcedPatternsKey = "coach.messages.patterns"
    static let refutedPatternsKey = "coach.messages.refutedPatterns"
    static let draftsKey = "coach.messages.drafts"
    static let lastRunKey = "coach.messages.lastRun"
    static func annoyedKey(_ kind: AppMessageKind) -> String { "coach.messages.annoyed.\(kind.rawValue)" }

    /// One message that went out: its kind and when, for the budget and each kind's gap.
    struct Sent: Codable, Equatable {
        let kind: String
        let at: Double
    }

    /// One candidate: the facts the app worked out, ready for the model to word.
    struct Candidate: Equatable {
        let kind: AppMessageKind
        /// The message's id on the page: one per fact, pattern or week.
        let id: String
        /// What the model is asked to do, in English.
        let instruction: String
        /// The evidence pack in the wearer's language: what the model may use, what the chat shows under the
        /// message and what every figure in the words is checked against.
        let evidence: [String]
        /// The memory fact a C1 question is about, or the journal pattern a C2 note is about, so "not true" can
        /// reach it.
        let factId: String?
        let patternKey: String?
    }

    /// A message the model worded and the check let through.
    struct Draft: Codable, Equatable {
        let kind: AppMessageKind
        let id: String
        let title: String
        let body: String
        let evidence: [String]
        let factId: String?
        let patternKey: String?
        let at: Double

        /// Whether it may become a notification: only the plan offer (C3).
        var mayNotify: Bool { kind == .coachPlan }
    }

    // MARK: Budget and feedback

    /// Whether a kind may speak now: the week's budget has room, the kind's own gap has passed and the wearer has
    /// not muted it by calling it annoying twice in a row.
    static func allowed(_ kind: AppMessageKind, sent: [Sent], annoyed: Int, now: Date) -> Bool {
        guard annoyed < 2 else { return false }
        let t = now.timeIntervalSince1970
        guard sent.filter({ $0.at > t - 7 * 86_400 }).count < weeklyBudget else { return false }
        let gap = Double(annoyed == 1 ? lessOftenGapDays : gapDays) * 86_400
        return !sent.contains { $0.kind == kind.rawValue && $0.at > t - gap }
    }

    // MARK: C1, the open question

    /// A fact as the planner reads it, apart from the memory store so the rule is testable.
    struct Fact: Equatable {
        let id: String
        let text: String
        let isInjury: Bool
        let mentioned: Date
        let inForce: Bool
    }

    /// The oldest injury mentioned five to ten days ago that is still in force and was never asked about.
    static func question(facts: [Fact], asked: Set<String>, now: Date, calendar: Calendar = .current) -> Candidate? {
        let today = calendar.startOfDay(for: now)
        let due = facts.filter { fact in
            guard fact.isInjury, fact.inForce, !asked.contains(fact.id) else { return false }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: fact.mentioned), to: today).day ?? 0
            return askAfterDays.contains(days)
        }.sorted { $0.mentioned < $1.mentioned }
        guard let fact = due.first else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = AppLanguage.activeLocale
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        let date = formatter.string(from: fact.mentioned)
        let evidence = [
            String(format: String(localized: "On %1$@ you told me: “%2$@”"), date, fact.text),
        ]
        let instruction = """
        A few days ago the user mentioned an injury (in the evidence below). Ask ONE short, open, friendly question \
        about how it is now. Do not give advice, do not guess a cause, do not name a diagnosis or a medicine, and \
        use no figure that is not in the evidence.
        """
        return Candidate(kind: .coachQuestion, id: "coach-question:\(fact.id)", instruction: instruction,
                         evidence: evidence, factId: fact.id, patternKey: nil)
    }

    // MARK: C2, a pattern

    /// The pattern's key: what was logged, how many days later and which way the Charge went.
    static func patternKey(_ e: CoachJournalPatternAnalyzer.WindowEvidence) -> String {
        "\(e.question)|\(e.lag)|\(e.meanWith >= e.meanWithout ? "up" : "down")"
    }

    /// The clearest 90-day pattern, when it is newly clear: never announced, never called untrue.
    static func pattern(_ windows: [CoachJournalPatternAnalyzer.WindowEvidence],
                        announced: Set<String>, refuted: Set<String>) -> Candidate? {
        guard let e = windows.first(where: { $0.identifier == "90 days" }), !e.question.isEmpty else { return nil }
        let key = patternKey(e)
        guard !announced.contains(key), !refuted.contains(key) else { return nil }
        let when: String
        switch e.lag {
        case 0: when = String(localized: "Charge was measured the same day.")
        case 1: when = String(localized: "Charge was measured the next morning.")
        default: when = String(localized: "Charge was measured two days later.")
        }
        let evidence = [
            String(format: String(localized: "Days with “%1$@” in the journal: Charge %2$@ on average."),
                   e.question, String(Int(e.meanWith.rounded()))),
            String(format: String(localized: "Days without it: Charge %@ on average."), String(Int(e.meanWithout.rounded()))),
            when,
            String(localized: "Seen again and again over the last 90 days."),
        ]
        let instruction = """
        In the user's journal two things went together over the last 90 days (in the evidence below). Tell them \
        in one or two sentences that these WENT TOGETHER. Never say or hint that one caused the other, and do not \
        tell them to change anything. You may ask whether they noticed it too. Use only figures from the evidence.
        """
        return Candidate(kind: .coachPattern, id: "coach-pattern:\(key)", instruction: instruction,
                         evidence: evidence, factId: nil, patternKey: key)
    }

    // MARK: C3, a smaller plan

    /// A setback in the plan (declined or missed sessions), as an offer to plan smaller. One per week.
    static func plan(proposals: [PlanProposal], now: Date, calendar: Calendar = .current) -> Candidate? {
        guard ProactiveCoach.detectSetback(proposals: proposals, now: now) != nil else { return nil }
        let declined = ProactiveCoach.declineStreak(proposals)
        let missed = ProactiveCoach.countStatuses(proposals, in: [.skipped], within: ProactiveCoach.windowDays, now: now)
        var evidence: [String] = []
        if declined > 0 {
            evidence.append(String(format: String(localized: "Suggested sessions declined in a row: %@"), String(declined)))
        }
        if missed > 0 {
            evidence.append(String(format: String(localized: "Planned sessions missed in the last seven days: %@"),
                                   String(missed)))
        }
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let instruction = """
        The user's training plan has not been working out lately (in the evidence below). Offer ONE concrete, \
        smaller adjustment for the coming days, for example fewer or shorter sessions, as a suggestion they can \
        take or leave. No guilt, no pressure, no diagnosis. Use only figures from the evidence.
        """
        return Candidate(kind: .coachPlan,
                         id: "coach-plan:\(week.yearForWeekOfYear ?? 0)-\(week.weekOfYear ?? 0)",
                         instruction: instruction, evidence: evidence, factId: nil, patternKey: nil)
    }

    // MARK: Words

    /// The model's reply as title and body: the first line is the title, the rest the body. Every sentence is
    /// checked against the evidence; nil when nothing is left of either.
    static func words(_ reply: String, evidence: [String], defaults: UserDefaults = .standard) -> (title: String, body: String)? {
        let lines = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        let rawTitle = lines[0].trimmingCharacters(in: CharacterSet(charactersIn: "#*\" "))
        let title = ForgeNoteFigures.guarded(rawTitle, sources: evidence, defaults: defaults)
        let body = ForgeNoteFigures.guarded(lines.dropFirst().joined(separator: " "), sources: evidence, defaults: defaults)
        guard !title.isEmpty, !body.isEmpty else { return nil }
        return (title, body)
    }

    /// The rules every coach message is written under, on top of the persona.
    static let wordingRules = """
    Reply with exactly two parts: a title of at most six words on the first line, then one or two short \
    sentences on the next line. Plain everyday language: no technical terms, no method or brand names, no \
    statistics words. Never claim a cause, never diagnose, never name a medicine.
    """

    /// What the chat opens with when the wearer taps the message: the words, then what they rest on.
    static func chatText(_ draft: Draft) -> String {
        var text = draft.title + "\n\n" + draft.body
        if !draft.evidence.isEmpty {
            // One paragraph per line: the chat bubble renders Markdown, where a single line break folds
            // the bullets into one running line.
            text += "\n\n" + String(localized: "What this is based on:") + "\n\n"
                + draft.evidence.map { "• " + $0 }.joined(separator: "\n\n")
        }
        return text
    }

    // MARK: Storage

    static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func save<T: Encodable>(_ value: T, _ key: String, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// The draft behind a message on the page, for the chat it opens and the wearer's answer to it.
    static func draft(id: String, defaults: UserDefaults = .standard) -> Draft? {
        load([Draft].self, draftsKey, defaults)?.first { $0.id == id }
    }

    /// Keeps a draft and counts it against the budget; a fact is asked once, a pattern announced once.
    static func record(_ draft: Draft, defaults: UserDefaults = .standard) {
        var drafts = load([Draft].self, draftsKey, defaults) ?? []
        drafts.removeAll { $0.id == draft.id }
        drafts.insert(draft, at: 0)
        save(Array(drafts.prefix(30)), draftsKey, defaults)
        var sent = load([Sent].self, sentKey, defaults) ?? []
        sent.append(Sent(kind: draft.kind.rawValue, at: draft.at))
        save(sent.filter { $0.at > draft.at - 30 * 86_400 }, sentKey, defaults)
        if let fact = draft.factId {
            var asked = load([String].self, askedFactsKey, defaults) ?? []
            asked.append(fact)
            save(asked, askedFactsKey, defaults)
        }
        if let key = draft.patternKey {
            var announced = load([String].self, announcedPatternsKey, defaults) ?? []
            announced.append(key)
            save(announced, announcedPatternsKey, defaults)
        }
    }

    /// The wearer's answer to a coach message.
    enum Feedback: String {
        /// "Annoying": that kind comes less often; twice in a row and it stops.
        case annoying
        /// "Not true": the fact is set aside in memory, the pattern never comes back.
        case notTrue
        /// The wearer opened it: the run of "annoying" for its kind starts over.
        case opened
    }

    /// Applies an answer. Returns the memory fact to set aside, if the answer refutes one.
    @discardableResult
    static func apply(_ feedback: Feedback, id: String, defaults: UserDefaults = .standard) -> String? {
        guard let draft = draft(id: id, defaults: defaults) else { return nil }
        let key = annoyedKey(draft.kind)
        switch feedback {
        case .annoying:
            defaults.set(min(2, defaults.integer(forKey: key) + 1), forKey: key)
            return nil
        case .opened:
            if defaults.integer(forKey: key) < 2 { defaults.set(0, forKey: key) }
            return nil
        case .notTrue:
            if let pattern = draft.patternKey {
                var refuted = load([String].self, refutedPatternsKey, defaults) ?? []
                if !refuted.contains(pattern) { refuted.append(pattern) }
                save(refuted, refutedPatternsKey, defaults)
            }
            return draft.factId
        }
    }
}

extension AICoachEngine {

    /// Words at most one coach message, once a day, when one is due and the budget has room. Never on opening the
    /// messages page: callers run it from the daily checks. nil when nothing is due, the coach is off or the words
    /// did not survive the check.
    func composeCoachMessageIfDue(now: Date = Date(), defaults: UserDefaults = .standard) async -> CoachMessagePlan.Draft? {
        guard CoachFeaturePrefs.isEnabled, proactiveLevel != .off, isConfigured, dataConsent, !sending else { return nil }
        let today = LogicalDay.key(now)
        guard defaults.string(forKey: CoachMessagePlan.lastRunKey) != today else { return nil }
        defaults.set(today, forKey: CoachMessagePlan.lastRunKey)
        let sent = CoachMessagePlan.load([CoachMessagePlan.Sent].self, CoachMessagePlan.sentKey, defaults) ?? []
        func allowed(_ kind: AppMessageKind) -> Bool {
            CoachMessagePlan.allowed(kind, sent: sent, annoyed: defaults.integer(forKey: CoachMessagePlan.annoyedKey(kind)),
                                     now: now)
        }
        var candidate: CoachMessagePlan.Candidate?
        if allowed(.coachPlan), toolConsent.enabled.contains(.planning) {
            candidate = CoachMessagePlan.plan(proposals: CoachPlanStore.shared.proposals, now: now)
        }
        if candidate == nil, allowed(.coachQuestion), toolConsent.enabled.contains(.memory) {
            let facts = CoachMemory.shared.facts.map {
                CoachMessagePlan.Fact(id: $0.id.uuidString, text: $0.text, isInjury: $0.category == .injury,
                                      mentioned: $0.validFrom, inForce: ($0.validUntil ?? .distantFuture) > now)
            }
            let asked = Set(CoachMessagePlan.load([String].self, CoachMessagePlan.askedFactsKey, defaults) ?? [])
            candidate = CoachMessagePlan.question(facts: facts, asked: asked, now: now)
        }
        if candidate == nil, allowed(.coachPattern), toolConsent.enabled.contains(.patterns) {
            let entries = (await repo.coachJournalEntries()).filter { !CoachSensitiveJournalPolicy.isSensitive(label: $0.question) }
            let charge = Dictionary(repo.days.compactMap { d in d.recovery.map { (d.day, $0) } },
                                    uniquingKeysWith: { _, last in last })
            let windows = CoachJournalPatternAnalyzer.analyze(entries: entries, outcomeByDay: charge,
                                                              outcomeName: "Charge", now: now)
            let announced = Set(CoachMessagePlan.load([String].self, CoachMessagePlan.announcedPatternsKey, defaults) ?? [])
            let refuted = Set(CoachMessagePlan.load([String].self, CoachMessagePlan.refutedPatternsKey, defaults) ?? [])
            candidate = CoachMessagePlan.pattern(windows, announced: announced, refuted: refuted)
        }
        guard let candidate, !candidate.evidence.isEmpty else { return nil }
        let system = persona.systemPreamble + "\n\n" + ForgeCoachNotes.voiceClause + "\n\n"
            + CoachMessagePlan.wordingRules + "\n\n" + CoachReplyLanguage.current.promptClause
        let user = candidate.instruction + "\n\nEvidence:\n" + candidate.evidence.map { "- " + $0 }.joined(separator: "\n")
        guard let reply = await cheapComplete(system: system, user: user, role: .cardAnalysis),
              let words = CoachMessagePlan.words(reply, evidence: candidate.evidence, defaults: defaults) else { return nil }
        let draft = CoachMessagePlan.Draft(kind: candidate.kind, id: candidate.id, title: words.title, body: words.body,
                                           evidence: candidate.evidence, factId: candidate.factId,
                                           patternKey: candidate.patternKey, at: now.timeIntervalSince1970)
        CoachMessagePlan.record(draft, defaults: defaults)
        return draft
    }

    /// The wearer tapped a coach message: a new chat that opens with it, its evidence underneath, so every later
    /// turn reads what the message rested on. A plan offer the wearer took adds their yes as the first question.
    @discardableResult
    func openCoachMessage(id: String, accepted: Bool = false, defaults: UserDefaults = .standard) -> Bool {
        guard let draft = CoachMessagePlan.draft(id: id, defaults: defaults) else { return false }
        CoachMessagePlan.apply(.opened, id: id, defaults: defaults)
        newConversation()
        messages.append(ChatMessage(role: .assistant, text: CoachMessagePlan.chatText(draft), origin: .nudge))
        markConversationToday()
        openChatFullHeight = true
        if accepted {
            let yes = String(localized: "Yes, please adjust my plan like that.")
            Task { @MainActor in await self.send(yes) }
        }
        return true
    }

    /// The wearer's answer to a coach message ("annoying" or "not true"); "not true" on a question sets its
    /// memory fact aside (valid until now), so the coach stops relying on it.
    func answerCoachMessage(id: String, feedback: CoachMessagePlan.Feedback, defaults: UserDefaults = .standard) {
        guard let factId = CoachMessagePlan.apply(feedback, id: id, defaults: defaults),
              let uuid = UUID(uuidString: factId) else { return }
        CoachMemory.shared.setValidUntil(uuid, Date())
    }
}
