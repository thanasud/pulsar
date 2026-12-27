import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

// The coach's daily letters (owner 2026-12-12, "Coach-Briefe morgens und abends"). Shared by both phones: the iPhone
// writes them from its note run (`runForgeNotesIfDue`), Android through `coach.dailyLetter`.
//
// Both are a briefing written the way a personal trainer would after looking at the numbers (owner 2026-12-13): the
// coach's own voice in paragraphs, the real figures against the wearer's usual, what is good and what is not, and a
// position on the day; goals, the plan and a rest day when there are any. The morning one comes once the night is
// scored and never before the earliest time (06:00 unless the wearer moved the old brief's time); it never contradicts
// the app's advice. The evening one weighs the day against the plan, says what tonight needs with a bedtime, names
// what tomorrow holds and ends with one question from the wearer's own journal, answered on the letter. Both land in
// the inbox for seven days and go out as a notification; each has its own switch, on by default while the coach is
// on, and one length setting serves both. The chat model writes them with the coach's read-only tools when the
// provider takes tools, so it can look up what it needs; every figure it writes must come from what it was given or
// read.
//
// Analysis migration required: no. Coach words only; the journal answer is the wearer's own input.

enum CoachDailyLetters {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case morning, evening

        var messageKind: AppMessageKind { self == .morning ? .morningLetter : .eveningLetter }
        /// Per-letter switch, the same key on both phones. On by default: the coach itself is off by default.
        var enabledKey: String { "coachLetters.\(rawValue).enabled" }
        /// The logical day the letter was last attempted, so a check every half hour asks once a day.
        var lastDayKey: String { "coachLetters.\(rawValue).lastDay" }
    }

    /// The earliest morning time when the wearer set none: 06:00.
    static let defaultEarliestMinutes = 6 * 60
    /// The old scheduled brief's time (`CoachBriefScheduler`), which became the morning letter's earliest time.
    static let earliestKey = "coachBrief.timeMinutes"
    /// At most this many journal questions are offered to the coach to choose from.
    static let maxQuestions = 8
    /// How many earlier letters the coach is shown so it does not repeat itself.
    static let previousCount = 3
    /// The most paragraphs a letter keeps.
    static let maxParagraphs = 8

    /// How detailed the letters are, one setting for both (owner 2026-12-13); the same key on both phones.
    enum Length: String, CaseIterable, Sendable {
        case short, normal, long

        /// The rough word count the coach is asked for.
        var words: Int {
            switch self {
            case .short: return 120
            case .normal: return 250
            case .long: return 450
            }
        }

        var label: String {
            switch self {
            case .short: return String(localized: "Short")
            case .normal: return String(localized: "Normal")
            case .long: return String(localized: "Detailed")
            }
        }
    }

    static let lengthKey = "coachLetters.length"
    /// The name the coach calls the wearer by (owner 2026-12-13): the profile's name (`ProfileStore.name`, asked
    /// during setup). Android hands it in with `coach.dailyLetter`. Empty when not given.
    static let nameKey = "profile.name"

    static func wearerName(defaults: UserDefaults = .standard) -> String {
        (defaults.string(forKey: nameKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func length(defaults: UserDefaults = .standard) -> Length {
        defaults.string(forKey: lengthKey).flatMap(Length.init(rawValue:)) ?? .normal
    }

    static func isEnabled(_ kind: Kind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: kind.enabledKey) as? Bool ?? true
    }

    /// Whether a letter comes at all: its switch is on and the coach may speak unasked.
    static func isExpected(_ kind: Kind, defaults: UserDefaults = .standard) -> Bool {
        isEnabled(kind, defaults: defaults)
            && defaults.string(forKey: ProactiveLevel.storageKey) != ProactiveLevel.off.rawValue
    }

    static func earliestMinutes(defaults: UserDefaults = .standard) -> Int {
        let v = defaults.object(forKey: earliestKey) as? Int ?? defaultEarliestMinutes
        return min(max(v, 0), 24 * 60 - 1)
    }

    /// How often a letter that could not be written is tried on one day.
    static let maxAttempts = 3
    /// Today's `totalSleepMin` stored with the morning letter as "day:minutes".
    static let morningSleptMinutesKey = "coachLetters.morning.sleptMinutes"
    /// The logical day on which today's morning letter was already rewritten once.
    static let morningRewrittenKey = "coachLetters.morning.rewritten"

    static func storeMorningSleptMinutes(_ minutes: Double?, day: String, defaults: UserDefaults = .standard) {
        guard let minutes else { return }
        defaults.set("\(day):\(minutes)", forKey: morningSleptMinutesKey)
    }

    static func storedMorningSleptMinutes(day: String, defaults: UserDefaults = .standard) -> Double? {
        guard let raw = defaults.string(forKey: morningSleptMinutesKey) else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0] == day else { return nil }
        return Double(parts[1])
    }

    /// Whether today's morning letter should be written once more because the night grew by at least 45 minutes.
    static func morningRewriteDue(now: Date, lastDay: String?, rewrittenDay: String?, today: String,
                                  previousSleepMin: Double?, currentSleepMin: Double?,
                                  calendar: Calendar = .current) -> Bool {
        guard lastDay == today, rewrittenDay != today else { return false }
        guard calendar.component(.hour, from: now) < 12 else { return false }
        return MorningWake.nightGrew(fromMinutes: previousSleepMin, toMinutes: currentSleepMin)
    }

    /// A letter that could not be written stays due for a few more checks: one lost connection must not cost the day.
    static func reopenAfterFailure(_ kind: Kind, day: String, defaults: UserDefaults = .standard) {
        let key = "coachLetters.\(kind.rawValue).failures"
        let parts = (defaults.string(forKey: key) ?? "").split(separator: ":")
        let failures = (parts.count == 2 && parts[0] == day ? Int(parts[1]) ?? 0 : 0) + 1
        defaults.set("\(day):\(failures)", forKey: key)
        if failures < maxAttempts { defaults.removeObject(forKey: kind.lastDayKey) }
    }

    /// One letter per kind and logical day.
    static func messageID(_ kind: Kind, day: String) -> String { "\(kind.messageKind.rawValue):\(day)" }

    /// Whether the morning letter is due: the night is scored, it is past the earliest time, none was tried today and
    /// the evening letter's time has not come.
    static func morningDue(now: Date, earliestMinutes: Int, nightScored: Bool, lastDay: String?, today: String,
                           eveningStart: Date? = nil, calendar: Calendar = .current) -> Bool {
        guard nightScored, lastDay != today else { return false }
        if let eveningStart, now >= eveningStart { return false }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0) >= earliestMinutes
    }

    /// Whether the evening letter is due: past `start` (the wind-down time), outside quiet hours, none tried today.
    /// The evening letter's start moved before the quiet hours when it would fall inside them: a late bedtime puts
    /// "two hours before bed" or the wind-down time after the quiet hours begin, and then no evening letter would come.
    /// Half an hour before they begin is the latest; quiet hours that start before 15:00 are left alone.
    static func eveningStart(_ start: Date, quietStartMinutes: Int, day: Date, calendar: Calendar = .current) -> Date {
        guard quietStartMinutes >= 15 * 60,
              let quietStart = calendar.date(bySettingHour: quietStartMinutes / 60, minute: quietStartMinutes % 60,
                                             second: 0, of: day) else { return start }
        return min(start, quietStart.addingTimeInterval(-30 * 60))
    }

    static func eveningDue(now: Date, start: Date, lastDay: String?, today: String, quiet: Bool) -> Bool {
        lastDay != today && !quiet && now >= start
    }

    static func title(_ kind: Kind) -> String {
        kind == .morning ? String(localized: "Good morning") : String(localized: "Good evening")
    }

    /// The marker the model ends an evening letter with, naming the journal question it picked.
    static let questionMarker = "QUESTION:"

    static func rules(_ kind: Kind, hasQuestions: Bool, length: Length = .normal, toolsActive: Bool = false,
                      name: String = "") -> String {
        let address = name.isEmpty
            ? " Talk to the wearer directly."
            : " The wearer's name is \(name); talk to them directly and use the name the way a trainer would, not in every sentence."
        let shape = """
        Write in your own voice, the way a personal trainer talks to someone they know: paragraphs separated by a blank \
        line, about \(length.words) words. Use the real figures and say what they mean against the wearer's usual, for \
        example "eight hours eleven, almost an hour more than usual" rather than "a long night". Say plainly what is \
        good and what you do not like, and why. Take a position; do not hedge everything. No headings, no lists, no tables.
        """ + address
        let detail = length == .long
            ? " Go through training, sleep, food and goals, each where there is something to say."
            : length == .short ? " Keep to what matters most." : ""
        let lookup = toolsActive ? """
         Before you write, look up what you need with your tools: the goals, the training plan and today's session, \
        recent workouts, sleep detail, anything that helps you judge the day. Read only; do not propose, log or \
        remember anything.
        """ : ""
        let limits = """
         Use only figures you were given or looked up; never invent one, never claim a cause, never diagnose, never \
        name a medicine. If little is new since your recent letters, do not repeat them; say what is different. No \
        greeting line and no signature: the page adds both. No headings, no bullet lists, no technical terms.
        """
        switch kind {
        case .morning:
            return """
            Write the wearer's morning briefing as their personal trainer who has just looked at their numbers. \
            \(shape) Go through last night and today's readiness. Then say what today should be: what to do, how hard \
            and how long, inside the app's advice for today (refine it, never contradict it). If today is a rest day \
            or the plan holds a session, say so; if the wearer has goals, say where they stand and what today does \
            for them. End with the one thing that matters most today.
            """ + detail + lookup + limits
        case .evening:
            let question = hasQuestions ? """
             After the letter, on a line of its own, write \(questionMarker) followed by the id of the one journal \
            question below that fits today best. Write nothing after it.
            """ : ""
            return """
            Write the wearer's evening briefing as their personal trainer looking back on the day with them. \
            \(shape) Say what went well today and what did not, with the figures (effort against today's target, the \
            workouts, steps, food if logged), measured against the plan and today's advice. Use the after-workout \
            notes when there are any. Say what tonight's sleep needs with the bedtime under Tonight, then what \
            tomorrow holds: the plan, a rest day, a goal within reach.
            """ + detail + lookup + limits + question
        }
    }

    /// The reply split into the letter and the journal question id it named, when it named one that was offered.
    static func parse(_ reply: String, questionIds: [String]) -> (text: String, questionId: String?) {
        var lines = reply.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var picked: String?
        if let i = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix(questionMarker) }) {
            let raw = lines[i].trimmingCharacters(in: .whitespaces).dropFirst(questionMarker.count)
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "`\"'.")))
            picked = questionIds.first { $0.caseInsensitiveCompare(raw) == .orderedSame }
            lines.removeSubrange(i...)
        }
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), picked)
    }

    /// The letter's first sentence: the line the notification and Today show.
    static func headline(_ text: String) -> String {
        // Today and the notification show plain text, so a heading is passed over and bold marks go.
        let lines = text.replacingOccurrences(of: "**", with: "").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let first = lines.first { !$0.hasPrefix("#") } ?? lines.first ?? ""
        // The sentence rule of the figure check: a stop ends a sentence only before a space, so "12.4" stays whole.
        let sentences = ForgeNoteFigures.sentences(first)
        // A trainer opens with a greeting ("Morning.", "Guten Abend, Marv!"); Today shows the first sentence with
        // something in it, so a short opener is skipped while another sentence follows.
        return sentences.first { $0.split(separator: " ").count > 3 } ?? sentences.first ?? ""
    }

    /// A letter ready for the inbox.
    struct Draft: Codable, Equatable, Sendable {
        let kind: Kind
        let id: String
        let day: String
        let title: String
        let headline: String
        let text: String
        let question: LetterQuestion?
    }
}

/// Tonight's sleep for the evening letter and the coach's `get_tonight_sleep`: the need the Sleep tab states and,
/// when a wake time is set in Alarms, the bedtime that covers it.
enum CoachTonightSleep {
    /// Tomorrow's wake time in minutes after midnight for a weekday (1 = Sunday), from the shell: Alarms on the
    /// iPhone. nil when none is set.
    @MainActor static var wakeMinutes: ((Int) -> Int?)?
    /// Tomorrow's wake time handed in by Android with its call (`coach.dailyLetter`).
    @MainActor static var wakeTomorrow: Int?

    static func clock(minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// The facts as one line the model reads: need, and wake time with bedtime when there is one.
    static func line(needMin: Double, wake: Int?) -> String {
        let need = Int(needMin.rounded())
        var out = "Sleep need tonight: \(need / 60) h \(need % 60) min."
        if let wake {
            out += " Wake time tomorrow: \(clock(minutes: wake)). Bedtime for that: \(clock(minutes: wake - need))."
        } else {
            out += " No wake time is set."
        }
        return out
    }
}

extension AICoachEngine {
    /// True while a letter or note is being written.
    @MainActor static var forgeNotesRunning = false

    /// Whether the coach is allowed to speak unasked right now (feature on, proactive, configured, consented, acknowledged).
    var forgeNotesAllowed: Bool {
        CoachFeaturePrefs.isEnabled && proactiveLevel != .off && isConfigured && dataConsent
            && UserDefaults.standard.bool(forKey: CoachFirstUse.acknowledgedKey)
    }

    /// Whether the morning letter may still be written for `today`, or is being written now. Not once it failed for the
    /// day (`CoachDailyLetters.reopenAfterFailure`): the brief takes its place then.
    func morningLetterIsToCome(today: String, defaults: UserDefaults = .standard) -> Bool {
        Self.writesTimelineNotes && forgeNotesAllowed && CoachDailyLetters.isEnabled(.morning, defaults: defaults)
            && (Self.forgeNotesRunning || defaults.string(forKey: CoachDailyLetters.Kind.morning.lastDayKey) != today)
    }

    /// Tonight's need and bedtime (`CoachTonightSleep`).
    func tonightSleepLine(now: Date = Date(), calendar: Calendar = .current) -> String {
        let need = repo.restTraits.currentNeedMin(days: repo.days.map(\.day))
        var wake = CoachTonightSleep.wakeTomorrow
        if wake == nil, let provider = CoachTonightSleep.wakeMinutes,
           let tomorrow = calendar.date(byAdding: .day, value: 1, to: LogicalDay.date(now, calendar: calendar)) {
            wake = provider(calendar.component(.weekday, from: tomorrow))
        }
        return CoachTonightSleep.line(needMin: need, wake: wake)
    }

    /// Whether today's night is scored: the app's advice no longer waits for it.
    var dailyNightScored: Bool {
        guard let advice = repo.trainingGuidance?.advice else { return false }
        return advice.state != .waitingForNight
    }

    /// The daily letter due now, written, or nil. The day is stamped on the attempt, so a check every half hour asks
    /// at most once a day; a morning whose wake time still needs review waits like the brief did.
    func dailyLetterIfDue(now: Date = Date(), eveningStart: Date, quiet: Bool, previous: [String],
                          defaults: UserDefaults = .standard) async -> CoachDailyLetters.Draft? {
        guard canWriteLetter, !sending else { return nil }
        let today = LogicalDay.key(now)
        let eveningStart = CoachDailyLetters.eveningStart(eveningStart, quietStartMinutes: ForgeCoachNotes.night.start,
                                                          day: now)
        // The morning letter belongs before the evening: once the evening letter's time has come, a morning that
        // never got its letter (a wake time left unconfirmed all day) is passed over rather than sent at night.
        if CoachDailyLetters.isEnabled(.morning, defaults: defaults),
           CoachDailyLetters.morningDue(now: now, earliestMinutes: CoachDailyLetters.earliestMinutes(defaults: defaults),
                                        nightScored: dailyNightScored,
                                        lastDay: defaults.string(forKey: CoachDailyLetters.Kind.morning.lastDayKey),
                                        today: today, eveningStart: eveningStart),
           await unconfirmedWakeNeedingReview(now: now) == nil,
           await repo.wearerIsUp(now: now, defaults: defaults) {
            // Stamped first, so a second check during the model call does not write it twice.
            defaults.set(today, forKey: CoachDailyLetters.Kind.morning.lastDayKey)
            let draft = await writeDailyLetter(.morning, now: now, previous: previous, defaults: defaults)
            if draft == nil { CoachDailyLetters.reopenAfterFailure(.morning, day: today, defaults: defaults) }
            return draft
        }
        if CoachDailyLetters.isEnabled(.morning, defaults: defaults),
           let todaySleep = repo.days.first(where: { $0.day == today })?.totalSleepMin,
           CoachDailyLetters.morningRewriteDue(
               now: now,
               lastDay: defaults.string(forKey: CoachDailyLetters.Kind.morning.lastDayKey),
               rewrittenDay: defaults.string(forKey: CoachDailyLetters.morningRewrittenKey),
               today: today,
               previousSleepMin: CoachDailyLetters.storedMorningSleptMinutes(day: today, defaults: defaults),
               currentSleepMin: todaySleep
           ),
           await repo.wearerIsUp(now: now, defaults: defaults) {
            // Stamped before the call so a failure never retries; lastDayKey and failure count stay untouched.
            defaults.set(today, forKey: CoachDailyLetters.morningRewrittenKey)
            // The newest earlier letter is the one being replaced: "do not repeat it" must not apply to it.
            return await writeDailyLetter(.morning, now: now, previous: Array(previous.dropFirst()), replacing: true,
                                          defaults: defaults)
        }
        if CoachDailyLetters.isEnabled(.evening, defaults: defaults),
           CoachDailyLetters.eveningDue(now: now, start: eveningStart,
                                        lastDay: defaults.string(forKey: CoachDailyLetters.Kind.evening.lastDayKey),
                                        today: today, quiet: quiet) {
            // Stamped first, so a second check during the model call does not write it twice.
            defaults.set(today, forKey: CoachDailyLetters.Kind.evening.lastDayKey)
            let draft = await writeDailyLetter(.evening, now: now, previous: previous, defaults: defaults)
            if draft == nil { CoachDailyLetters.reopenAfterFailure(.evening, day: today, defaults: defaults) }
            return draft
        }
        return nil
    }

    /// The open journal questions of today a letter may ask: the wearer's own yes or no entries, not feelings, not
    /// private to the coach and not filled in by the app.
    func letterQuestions(day: String) async -> [(id: String, name: String)] {
        guard let store = await repo.storeHandle() else { return [] }
        let reader = StoreReader(store: store, activeDeviceId: repo.deviceId, registeredWhoopIds: [repo.deviceId])
        let page = await JournalBook.dayPage(reader: reader, day: day, today: day, languageTag: JournalLanguage.tag)
        let entries = Dictionary(page.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let open = page.groups.flatMap(\.rows).filter { $0.state != "answered" }
        return open.compactMap { row -> (id: String, name: String)? in
            guard let e = entries[row.id], e.active, !e.archived, !e.isFeeling, !e.coachPrivate, !e.derived else {
                return nil
            }
            return (e.id, e.name)
        }.prefix(CoachDailyLetters.maxQuestions).map { $0 }
    }

    /// Writes one daily letter: one cheap model call over the coach's full context, tonight's sleep, today's
    /// after-workout notes and the last letters; every paragraph checked against what it was written from. The
    /// morning letter also becomes the day's brief in the chat and the line on Today, the evening letter the evening
    /// recap, so the timeline and the letter say the same.
    func writeDailyLetter(_ kind: CoachDailyLetters.Kind, now: Date, previous: [String], replacing: Bool = false,
                          defaults: UserDefaults = .standard) async -> CoachDailyLetters.Draft? {
        let day = LogicalDay.key(now)
        let context = await buildFullContext()
        let tonight = kind == .evening ? tonightSleepLine(now: now) : ""
        let notes: [String] = conversations.flatMap(\.messages).filter {
            $0.role == .assistant && $0.origin == .afterWorkout && LogicalDay.key($0.date) == day
        }.map(\.text)
        let questions = kind == .evening ? await letterQuestions(day: day) : []
        let misfit = await letterFeedbackClause()
        let system = persona.systemPreamble + "\n\n" + ForgeCoachNotes.voiceClause + "\n\n"
            + CoachDailyLetters.rules(kind, hasQuestions: !questions.isEmpty,
                                      length: CoachDailyLetters.length(defaults: defaults),
                                      toolsActive: toolCallingActive,
                                      name: CoachDailyLetters.wearerName(defaults: defaults)) + "\n\n"
            + (misfit.isEmpty ? "" : misfit + "\n\n")
            + CoachReplyLanguage.current.promptClause
        var user = "Data:\n" + context
        if !tonight.isEmpty { user += "\n\nTonight:\n" + tonight }
        if !notes.isEmpty { user += "\n\nAfter-workout notes today:\n" + notes.map { "- " + $0 }.joined(separator: "\n") }
        if !previous.isEmpty {
            user += "\n\nYour recent letters (do not repeat them):\n" + previous.map { "- " + $0 }.joined(separator: "\n")
        }
        if !questions.isEmpty {
            user += "\n\nJournal questions (id: name):\n" + questions.map { "- \($0.id): \($0.name)" }.joined(separator: "\n")
        }
        guard let reply = await letterReply(system: system, user: user) else { return nil }
        let parsed = CoachDailyLetters.parse(reply.text, questionIds: questions.map(\.id))
        guard let text = CoachLetterWriting.paragraphs(parsed.text, evidence: [context, tonight] + notes + reply.sources,
                                                       maxParagraphs: CoachDailyLetters.maxParagraphs,
                                                       defaults: defaults) else { return nil }
        let question = parsed.questionId.flatMap { id in questions.first { $0.id == id } }
            .map { LetterQuestion(id: $0.id, text: $0.name, day: day, answer: nil) }
        let headline = CoachDailyLetters.headline(text)
        let title = CoachDailyLetters.title(kind)
        // The day's brief or evening recap in the chat, so Today's timeline shows the letter's first line.
        // A morning rewrite replaces today's existing `.brief` message in place.
        let messageText = (kind == .morning ? String(localized: "Today's brief")
                                             : String(localized: "Evening recap")) + "\n\n" + text
        let message: ChatMessage
        if replacing,
           let convo = conversations.first(where: { !$0.isPrivate && $0.messages.contains {
               $0.role == .assistant && $0.origin == .brief && LogicalDay.key($0.date) == day
           }}),
           let mIdx = convo.messages.lastIndex(where: {
               $0.role == .assistant && $0.origin == .brief && LogicalDay.key($0.date) == day
           }) {
            let old = convo.messages[mIdx]
            message = ChatMessage(id: old.id, role: .assistant, text: messageText, date: old.date, origin: .brief)
            updateConversation(convo.id) { $0.messages[mIdx] = message }
        } else {
            // The wearer may have asked something meanwhile: the letter comes after that answer, not into it.
            // Watched rather than awaited: a card's read is not a `sendTask`. Three minutes at most.
            for _ in 0..<600 where sending { try? await Task.sleep(nanoseconds: 300_000_000) }
            message = ChatMessage(role: .assistant, text: messageText, origin: kind == .morning ? .brief : .evening)
            appendLetter(message, now: now)
        }
        if kind == .morning {
            CoachBriefStamp.stamp(day: day, defaults: defaults)
            CoachDailyLetters.storeMorningSleptMinutes(repo.days.first(where: { $0.day == day })?.totalSleepMin,
                                                       day: day, defaults: defaults)
            if let advice = repo.trainingGuidance?.advice, advice.state != .waitingForNight {
                TodayAdviceWords.store(text: headline, messageId: message.id.uuidString,
                                       adviceKey: TrainingGuidanceText.adviceKey(advice),
                                       day: StoreReader.localDayKey(now))
            }
        } else {
            defaults.set(day, forKey: ForgeCoachNotes.lastEveningDayKey)
        }
        return CoachDailyLetters.Draft(kind: kind, id: CoachDailyLetters.messageID(kind, day: day), day: day,
                                       title: title, headline: headline, text: text, question: question)
    }
}

extension AppMessageInbox {
    /// The coach's last daily letters, newest first, for the next one not to repeat them.
    func recentDailyLetters(limit: Int = CoachDailyLetters.previousCount) -> [String] {
        messages.filter { ($0.kind == .morningLetter || $0.kind == .eveningLetter) && $0.letter != nil }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(limit).compactMap(\.letter)
    }

    /// Puts a written daily letter in the list: the headline as its words, the letter and its question beside them.
    /// Returns whether it is new.
    @discardableResult
    mutating func postDailyLetter(_ draft: CoachDailyLetters.Draft, now: Int) -> Bool {
        let isNew = upsert(kind: draft.kind.messageKind, id: draft.id, title: draft.title, body: draft.headline, now: now)
        setLetter(draft.id, text: draft.text)
        setQuestion(draft.id, question: draft.question)
        return isNew
    }
}

/// Which chat a day's talk with the coach lives in. The day turns at 04:00 (`LogicalDay`), so a talk after midnight still
/// belongs to the evening before.
enum CoachDayChat {
    /// A talk this recent goes on, whatever the clock says: 04:00 never cuts one off.
    static let stillTalking: TimeInterval = 3600

    /// Whether the visible chat belongs to an earlier day, so the next question starts a new one. `touchedAt` is when the
    /// wearer opened it. Strictly forward: a clock that moves back never ends a chat.
    static func isOver(_ chat: CoachConversation, touchedAt: Date?, now: Date) -> Bool {
        guard let last = chat.messages.last?.date else { return false }
        let latest = max(last, touchedAt ?? last)
        return LogicalDay.key(latest) < LogicalDay.key(now) && now.timeIntervalSince(latest) > stillTalking
    }

    /// The chats a start of the app keeps, newest first, and the one it shows. A chat nothing was said in would hide
    /// today's talk behind a blank page, so it goes; one with a summary is an older talk a backup brought back, and
    /// stays. What is archived is never the one shown.
    static func atStart(_ saved: [CoachConversation]) -> (chats: [CoachConversation], active: UUID) {
        var chats = saved.filter { !$0.messages.isEmpty || $0.summary?.isEmpty == false }
            .sorted { $0.updatedAt > $1.updatedAt }
        if let shown = chats.first(where: { !$0.archived && !$0.messages.isEmpty }) { return (chats, shown.id) }
        let fresh = CoachConversation()
        chats.insert(fresh, at: 0)
        return (chats, fresh.id)
    }

    /// The chat a daily letter belongs to: the one that holds today's other letter, else the visible one when it is empty
    /// or from today. Never a private chat, never an older one; nil asks for a new chat.
    static func forLetter(_ chats: [CoachConversation], active: UUID?, now: Date) -> UUID? {
        let today = LogicalDay.key(now)
        if let held = chats.first(where: { chat in
            !chat.isPrivate && !chat.archived
                && chat.messages.contains { isLetter($0) && LogicalDay.key($0.date) == today }
        }) { return held.id }
        guard let chat = chats.first(where: { $0.id == active }), !chat.isPrivate,
              chat.messages.last.map({ LogicalDay.key($0.date) == today }) ?? true else { return nil }
        return chat.id
    }

    /// The message a daily letter was written into the chat as.
    static func holding(_ letter: String, in chats: [CoachConversation]) -> UUID? {
        // Compared without spaces and line breaks: the page and the chat break the paragraphs differently.
        func plain(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let wanted = plain(letter)
        guard !wanted.isEmpty else { return nil }
        for chat in chats where !chat.isPrivate {
            if let message = chat.messages.last(where: { isLetter($0) && plain($0.text).contains(wanted) }) { return message.id }
        }
        return nil
    }

    /// The chat an empty one offers to go on with: the newest the wearer said something in.
    static func toContinue(_ chats: [CoachConversation]) -> CoachConversation? {
        chats.filter { !$0.isPrivate && !$0.archived && $0.messages.contains { $0.role == .user } }
            .max { $0.updatedAt < $1.updatedAt }
    }

    private static func isLetter(_ message: ChatMessage) -> Bool {
        message.role == .assistant && (message.origin == .brief || message.origin == .evening)
    }
}
