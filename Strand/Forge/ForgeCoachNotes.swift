import Foundation
import StrandAnalytics

/// The redesign's proactive coach notes (2026-11, coach phase b): a short note after a workout and an
/// evening recap, on top of the morning brief, check-in, nudges and weekly review that already exist.
///
/// This is the pure policy: which kinds are switched on, the daily budget, quiet hours and the once-per
/// moment stamps. The generation itself is the coach's existing seeded turn (`AICoachEngine`), so a note
/// uses the same consent, model and transcript as every other coach message. Everything stays behind the
/// coach's own master switch.
///
/// Analysis migration required: no. Coach presentation and scheduling only; no derived health value.
enum ForgeCoachNotes {

    enum Kind: String, CaseIterable {
        case morning, afterWorkout, evening

        /// Per-kind switch in UserDefaults. On by default: the coach itself is off by default, and a person
        /// who turned it on asked for it to speak; each kind can be turned off on its own.
        var enabledKey: String { "noop.forge.coachNote.\(rawValue).enabled" }
    }

    /// At most this many coach-initiated messages (brief, check-in, nudge, notes) per logical day. The
    /// weekly review is outside the budget, as agreed.
    static let dailyBudget = 3
    /// The night no note is generated or announced in, as minutes of the local day: the one quiet-hours window
    /// every reader resolves (`QuietHours`, the sleep window's times unless the wearer set their own). The host
    /// keeps it current: the iPhone when it refreshes the sleep window (`SleepWindowProvider.refresh`), the Android
    /// core whenever Kotlin asks for the quiet times (`CoreRhythm`, `notify.quiet`). 22:00 to 07:00 until then.
    static var night: (start: Int, end: Int) {
        get { nightLock.lock(); defer { nightLock.unlock() }; return storedNight }
        set { nightLock.lock(); storedNight = newValue; nightLock.unlock() }
    }
    private static let nightLock = NSLock()
    nonisolated(unsafe) private static var storedNight: (start: Int, end: Int) = (22 * 60, 7 * 60)
    /// The evening recap is offered from this hour until quiet hours begin.
    static let eveningStartHour = 19
    /// A workout is "just finished" for this long after it ends.
    static let workoutWindow: TimeInterval = 6 * 3600
    /// A shorter session gets no note of its own.
    static let minNoteMinutes = 15

    static let lastWorkoutNoteKey = "noop.forge.coachNote.lastWorkoutId"
    static let lastEveningDayKey = "noop.forge.coachNote.lastEveningDay"

    static func isEnabled(_ kind: Kind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: kind.enabledKey) as? Bool ?? true
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current, night: (start: Int, end: Int)? = nil) -> Bool {
        let window = night ?? Self.night
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return SleepWindow.window(contains: minute, start: window.start, end: window.end)
    }

    /// Whether a note of `kind` may be generated now.
    ///
    /// - Parameters:
    ///   - initiatedToday: coach-initiated messages already written today (any kind except the weekly
    ///     review), the budget's input.
    ///   - eveningStart: when the evening may begin today (`ForgeToday.eveningStart`); 19:00 when nil.
    static func mayPost(_ kind: Kind, now: Date, enabled: Bool, initiatedToday: Int,
                        eveningStart: Date? = nil, calendar: Calendar = .current) -> Bool {
        guard enabled, initiatedToday < dailyBudget, !isQuiet(now, calendar: calendar) else { return false }
        if kind == .evening {
            if let eveningStart { return now >= eveningStart }
            return calendar.component(.hour, from: now) >= eveningStartHour
        }
        return true
    }

    /// The workout a post-workout note should be about: the newest one that ended within the window and
    /// has not had a note yet. `id` is the caller's stable workout key.
    static func workoutDue<W>(_ workouts: [W], now: Date, lastNotedId: String?,
                              end: (W) -> Date, id: (W) -> String) -> W? {
        let recent = workouts.filter { end($0) <= now && now.timeIntervalSince(end($0)) <= workoutWindow }
        guard let newest = recent.max(by: { end($0) < end($1) }) else { return nil }
        return id(newest) == lastNotedId ? nil : newest
    }

    /// A session worth a note: long enough to say something about and not an everyday walk. A walk is a
    /// fact for the timeline; nobody needs a coach's verdict or a rest suggestion for it.
    static func isWorthANote(sport: String, minutes: Int, isDetected: Bool) -> Bool {
        guard !isDetected, minutes >= minNoteMinutes else { return false }
        return !sport.localizedCaseInsensitiveContains("walk")
    }

    // MARK: Instructions (the model writes the words; figures come from its tools)

    /// The whole reply when the coach has nothing new to say. Nothing is posted.
    static let skipWord = "SKIP"

    /// Answers are the model's, written for this one note. A note that asks nothing offers none.
    static let repliesClause = """
    Only if your note asks the user something or offers a real choice, add a last line in exactly this form: \
    REPLIES: first answer | second answer. At most two answers of at most four words each, in the user's \
    language. Otherwise leave that line out. When an answer says how the user feels, end that answer with one \
    tag, [fresh], [tired] or [sick], written exactly so and not counted as a word. Other answers carry no tag.
    """

    /// Every note sits above figures the device fills in, so the words carry no figures of their own: a
    /// number the model writes can be wrong, out of date after a re-score, or on another scale than the
    /// rings (seen in real notes: "HRV 50" over a stored 44, Effort "13.2/21" for a 0 to 100 wearer).
    static let noFiguresClause = """
    Do not write any number, percentage, duration or unit in the note: the screen shows the figures \
    directly under your words. Say what they mean instead ("above your usual", "a short night").
    """

    /// How every note speaks: what helps rather than what was lost, no praise that was not earned, and no
    /// verdict on a single night, which can feed the very worry that spoils the next one.
    static let voiceClause = """
    Say what helps rather than what was lost. No praise unless it was earned, no alarm, and never judge \
    a single night; a pattern over several nights is worth naming, one night is not.
    """

    /// The new design's morning note: the day's one point in a headline and at most two sentences, with
    /// the night and the Charge drivers drawn under it by the device. It replaces both the long brief and
    /// the separate check-in there: one note in the morning, which may ask one thing about yesterday.
    ///
    /// Rewritten 2026-11-28 from the wearer's own transcript: from 2026-11-25 nearly every morning note was only
    /// about the proposal ("I suggested a moderate strength session, confirm it in the app"), because the note
    /// had no figures to stand on and the proposal was the one concrete thing left. The note now has to say what
    /// the body shows and why, name figures through placeholders the device fills (`ForgeNoteFigures.fill`), and
    /// leave the proposal to the card under it.
    static func morningInstruction(toolsActive: Bool) -> String {
        let read = toolsActive
            ? "You have not been given any of my numbers. First call get_readiness and get_biometric_summary; "
                + "call get_charge_drivers if my Charge is notably high or low, get_sleep_detail if sleep is the "
                + "story, and get_plan_adherence to see whether yesterday's planned session happened."
            : "Use the data above."
        let plan = toolsActive
            ? "Also record exactly one session for today with propose_plan (pass zone and duration_min whenever "
                + "you name them), the easy or short option or rest when readiness is low. Anything already "
                + "awaiting my decision or committed is recorded; do not propose it again. The screen shows the "
                + "proposal under your note, so the note never mentions it: no word about a suggestion, a "
                + "proposal, accepting, confirming or the app."
            : "You cannot record a session; the note may name the kind of session that fits today in a few words."
        return """
        \(read) The app has already decided today's training advice: you read it as TODAY'S ADVICE in \
        get_readiness (or in the data above), and the Today screen shows its headline right above your note. \
        Never contradict it and do not repeat its headline. Then write my morning note, as a coach who knows me \
        would say it to me over coffee:
        1. One sentence on why that advice fits today, from what you read: the night, the drivers, the week.
        2. One sentence on what today's choice does for my goal (my diet plan, my weekly training, my own \
        goals), concrete enough to act on: what, how hard or how long, when in the day.
        3. Only if yesterday's planned session is still open or was skipped: one short question about it, \
        reading a skip as information and never as laziness.
        At most three sentences and under 50 words in all. No greeting, no list, no headings, no dashes, no \
        bold. \(plan) Do not talk about data quality, the strap or the wake time; the screen handles those.

        \(placeholderClause)

        \(languageClause)

        \(voiceClause)
        """
    }

    /// The figures a morning note may name, each through a placeholder the device fills from what it stores.
    static var placeholderClause: String {
        let list = ForgeNoteFigures.Placeholder.allCases
            .map { "{\($0.rawValue)} for \($0.meaning)" }.joined(separator: ", ")
        return """
        Never type a number, percentage, duration or unit yourself. When a figure makes the point clearer, \
        write its placeholder instead and the device puts the real value in: \(list). Use at most two \
        placeholders and only ones you read a value for; never use them for anything else.
        """
    }

    /// Plain words in the reader's language. The German notes of November 2026 mixed in "Recovery-Focus",
    /// "Sleep-Bildschirm" and "pulling volume"; the app's own score names are the one exception, written the way
    /// the screens write them.
    static var languageClause: String {
        let names = [String(localized: "Charge"), String(localized: "Rest"), String(localized: "Effort")]
            .map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        Write the way people talk in the reply language, in everyday words. When that language is not English, \
        use no English words at all, except the app's score names, written exactly as the app shows them: \
        \(names). The answer tags [fresh], [tired] and [sick] are never translated.
        """
    }

    static func workoutInstruction(sport: String, minutes: Int, ended: String) -> String {
        """
        The user finished a workout: \(sport), about \(minutes) minutes, ended at \(ended). Unprompted, write \
        a short note about this one session. Use the tools to read it before saying anything about it; never \
        invent a figure. Say what stood out in the session and what it means for their training. Stay on the \
        session: do not bring up sleep or the scores of the day, other notes cover those. One headline \
        sentence, then at most one short sentence, under 30 words in all. No greeting, no list, no dashes. \
        If the session was routine and there is nothing worth saying about it, reply with exactly \(skipWord).

        \(noFiguresClause)

        \(languageClause)

        \(voiceClause)
        """
    }

    static func eveningInstruction() -> String {
        """
        It is evening. Unprompted, write a short recap of the user's day. Use the tools to read today's \
        Effort, any workouts and goals progress; never invent a figure. One headline sentence, then at most \
        one short sentence ending with one concrete point for tonight or tomorrow, under 30 words in all. \
        No greeting, no list, no dashes. If the day held nothing new beyond what you already told the user \
        today (no workout, no goal moved, nothing unusual), reply with exactly \(skipWord).

        \(noFiguresClause)

        \(languageClause)

        \(voiceClause)
        """
    }

    static let lastInlineAnswerKey = "noop.forge.inlineAnswer.last"

    /// Where the answer to "explain this" for one entry on one day is kept.
    static func explanationKey(_ key: String, day: String) -> String { "noop.forge.explain.\(day).\(key)" }

    /// One stored answer as the reader sees it, and the feeling its tag names. Every surface shows `words`; a
    /// bracket at the end that is no known tag (a translated one) is dropped and says nothing.
    static func spokenAnswer(_ stored: String) -> (words: String, feeling: DayFeeling?) {
        var words = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        var feeling: DayFeeling?
        while let tag = words.range(of: #"\[[^\[\]]*\][\s.。!*_]*$"#, options: .regularExpression) {
            let name = words[tag].dropFirst().prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
            feeling = feeling ?? DayFeeling(rawValue: name.lowercased())
            words = String(words[..<tag.lowerBound])
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*_")))
        }
        return (words, feeling)
    }

    /// A reply chip under a note, answered under the note. `easier` is nil for an answer without a feeling, else
    /// whether the app made today's advice easier because of it. `note` is the note's headline: a newer one may stand after it.
    static func inlineAnswerInstruction(_ question: String, to note: String? = nil, easier: Bool? = nil) -> String {
        let done = easier.map {
            $0 ? " The app has noted how the user said they feel, and today's advice is easier now."
                : " The app has noted how the user said they feel."
        } ?? ""
        return """
        The user answered your \(note.map { "note \"\($0)\"" } ?? "last note") with: "\(question)". Reply to that in at most two short sentences, \
        under 35 words, in the user's language. Read data with the tools if you need it; never invent a \
        figure. No greeting, no list, no dashes.\(done)

        \(voiceClause)
        """
    }

    /// "Explain this" on one timeline entry, with the figures the device shows beside it.
    static func explainInstruction(title: String, figures: String) -> String {
        """
        The user tapped "explain this" on an entry of their Today screen. The entry: "\(title)". What the \
        screen shows with it: \(figures). Explain in at most two short sentences, under 40 words, what this \
        means for them today and what helps. Read more with the tools only if needed; never invent a figure. \
        No greeting, no list, no dashes.

        \(voiceClause)
        """
    }

    /// Added to every unprompted turn: what the coach has already told the person today. Three notes in a row
    /// about one bad night is the failure this prevents.
    static func alreadySaidClause(_ headlines: [String]) -> String? {
        guard !headlines.isEmpty else { return nil }
        let list = headlines.map { "- \($0)" }.joined(separator: "\n")
        return """
        Earlier today you already told the user:
        \(list)
        Do not repeat any of those points or their topic. If you would only be repeating them, reply with \
        exactly \(skipWord) and nothing else.
        """
    }

    static func isSkip(_ reply: String) -> Bool {
        reply.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) == skipWord
    }

    /// Separates the REPLIES line from the note, so it is never shown as text. The line is taken wherever it
    /// stands: on 2026-11-22 a sentence followed it and the whole "REPLIES: …" line appeared in the note.
    static func splitReplies(_ reply: String) -> (text: String, replies: [String]) {
        var lines = reply.components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*_"))
                .hasPrefix("REPLIES:")
        }) else {
            return (reply.trimmingCharacters(in: .whitespacesAndNewlines), [])
        }
        let line = lines.remove(at: index).trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "*_"))
        let answers = line.dropFirst("REPLIES:".count).split(separator: "|")
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*_"))) }
            .filter { !spokenAnswer($0).words.isEmpty }
        let text = lines.joined(separator: "\n")
            .replacingOccurrences(of: "\n\n\n", with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, Array(answers.prefix(2)))
    }
}
