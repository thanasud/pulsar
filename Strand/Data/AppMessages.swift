import Foundation
import StrandAnalytics

// AppMessages.swift — the app's one list of messages (backlog plan "Nachrichtenseite", step A). Every message the
// app raises by itself, on either phone, is one `AppMessageKind` with one priority, one lifetime and one place it
// leads to; the words are written here, once, so the iPhone and Android say the same thing; the list a phone keeps
// is one `AppMessageInbox`, stored as JSON under `AppMessageInbox.key` (UserDefaults, SharedPreferences).
//
// Shared with the core (`NoopCoreJNI/Sources/NoopCore/Shared`), so it holds no app type: destinations are the plain
// route keys both shells already know.

/// How much a message asks of the wearer, which decides whether it may become a notification at all.
enum AppMessagePriority: String, Codable, CaseIterable, Sendable {
    /// Something is lost unless the wearer acts today: the strap stops recording tonight, a night is missing, an early
    /// sign of illness.
    case urgent
    /// Worth knowing today: a strap running low, a resting heart rate above the usual.
    case important
    /// Progress: a goal reached, a week to look back on.
    case progress
    /// For the list only: a strap charged full, a reminder that happened.
    case info

    /// Whether a message of this priority may go out as a notification. Information never does.
    var mayNotify: Bool { self != .info }

    /// The budget kind it asks under (`TrainingNotificationPolicy`): urgent ones do not count toward the day's
    /// three, everything else does; nil for the list only.
    var notificationKind: TrainingNotificationKind? {
        switch self {
        case .urgent: return .urgentMessage
        case .important, .progress: return .appMessage
        case .info: return nil
        }
    }
}

/// Every message the app raises by itself.
enum AppMessageKind: String, Codable, CaseIterable, Sendable {
    case batteryLow = "battery-low"
    case batteryRuntime = "battery-runtime"
    case batteryCritical = "battery-critical"
    case batteryBedtime = "battery-bedtime"
    case batteryStale = "battery-stale"
    case batteryFull = "battery-full"
    case illness = "illness"
    case inactivity = "inactivity"
    case smartAlarm = "smart-alarm"
    case goalAchieved = "goal-achieved"
    case goalReview = "goal-review"
    case backupDeviceOnly = "backup-device-only"
    /// Backups into the folder failed twice in a row (`BackupChecks.noteRun`).
    case backupFailing = "backup-failing"
    /// The strap keeps its stored history for the official app (`StrapHistoryAccess`): said once per strap,
    /// loudly, because the wearer otherwise only sees thin nights.
    case strapLocked = "strap-locked"
    case nightMissing = "night-missing"
    case notWorn = "not-worn"
    case restingHRUp = "resting-hr-up"
    case skinTempUp = "skin-temp-up"
    case sleepDebt = "sleep-debt"
    case goalMilestone = "goal-milestone"
    case dayStreak = "day-streak"
    case personalBest = "personal-best"
    case weekRecap = "week-recap"
    /// The coach's own messages (plan C): a question about something the wearer mentioned, two things that went
    /// together in the journal, and a smaller plan after a setback.
    case coachQuestion = "coach-question"
    case coachPattern = "coach-pattern"
    case coachPlan = "coach-plan"
    /// A tip about a place in the app (2026-12-12): one a day in the first two weeks, then "Did you know?" once a
    /// week (`HelpTips.inboxTip`). Off with the tips switch, never a notification.
    case helpTip = "help-tip"
    case didYouKnow = "did-you-know"
    /// Suggestions grown from hidden patterns (memory coach package 8): an offer to try one for two weeks, and the
    /// result when the two weeks are over. Letters, never a notification; the owner's patterns switch governs them.
    case coachSuggestion = "coach-suggestion"
    case experimentResult = "experiment-result"
    /// The coach's daily letters (2026-12-12, "Briefe morgens und abends"): the morning once the night is scored,
    /// the evening at wind-down with one journal question. Written by the coach only, kept seven days.
    case morningLetter = "morning-letter"
    case eveningLetter = "evening-letter"
    /// The year read back from what is stored (wave 2, `YearReview`): offered by itself once, in the first two weeks of
    /// January for a year with enough days, and on demand from Trends and the inbox. Words from its figures
    /// (`YearLetterText`), never a notification.
    case yearLetter = "year-letter"

    var priority: AppMessagePriority {
        switch self {
        case .batteryCritical, .batteryBedtime, .nightMissing, .illness, .strapLocked: return .urgent
        case .batteryLow, .batteryRuntime, .batteryStale, .backupDeviceOnly, .backupFailing, .notWorn, .restingHRUp, .skinTempUp,
             .sleepDebt:
            return .important
        case .goalAchieved, .goalReview, .weekRecap, .yearLetter: return .progress
        // The plan offer is the coach's one message that may notify (plan C3).
        case .coachPlan: return .important
        // The daily letters may notify; each has its own switch (`CoachDailyLetters`).
        case .morningLetter, .eveningLetter: return .important
        case .coachQuestion, .coachPattern, .helpTip, .didYouKnow, .coachSuggestion, .experimentResult: return .info
        // Good news stays on the page: never a notification for it (plan B4).
        case .batteryFull, .inactivity, .smartAlarm, .goalMilestone, .dayStreak, .personalBest: return .info
        }
    }

    /// The group a message belongs to on the page and in the settings.
    var topic: String {
        switch self {
        case .batteryLow, .batteryRuntime, .batteryCritical, .batteryBedtime, .batteryStale, .batteryFull,
             .notWorn, .strapLocked: return "strap"
        case .nightMissing, .sleepDebt: return "sleep"
        case .illness, .restingHRUp, .skinTempUp: return "body"
        case .inactivity, .personalBest: return "activity"
        case .smartAlarm: return "sleep"
        case .goalAchieved, .goalReview, .goalMilestone, .dayStreak: return "goals"
        case .weekRecap, .yearLetter: return "data"
        case .backupDeviceOnly, .backupFailing: return "data"
        case .coachQuestion, .coachPattern, .coachPlan, .coachSuggestion, .experimentResult, .morningLetter,
             .eveningLetter: return "coach"
        // Not in `AppMessageTopics.all`: the tips switch governs them, and they never notify.
        case .helpTip, .didYouKnow: return "tips"
        }
    }

    /// How long it stays on the page after it last changed.
    var lifetime: Int {
        let day = 86_400
        switch self {
        case .batteryLow, .batteryRuntime, .batteryCritical, .batteryStale, .notWorn: return 3 * day
        case .batteryFull, .batteryBedtime, .inactivity, .smartAlarm, .nightMissing: return day
        case .illness, .goalAchieved, .goalReview, .restingHRUp, .skinTempUp, .sleepDebt, .backupFailing: return 2 * day
        case .backupDeviceOnly, .goalMilestone, .personalBest, .weekRecap, .coachQuestion, .coachPattern,
             .coachPlan, .helpTip, .didYouKnow, .morningLetter, .eveningLetter: return 7 * day
        case .coachSuggestion, .experimentResult, .strapLocked: return 14 * day
        // As long as the list keeps anything (`AppMessageInbox.keepSeconds`).
        case .yearLetter: return 30 * day
        case .dayStreak: return 2 * day
        }
    }

    /// Where tapping it leads: a route key both shells resolve (`NavRouter.Destination` on Apple), nil for nowhere.
    var destination: String? {
        switch self {
        case .batteryLow, .batteryRuntime, .batteryCritical, .batteryBedtime, .batteryStale, .batteryFull,
             .nightMissing, .notWorn, .strapLocked: return "devices"
        case .backupDeviceOnly, .backupFailing: return "backupSync"
        case .sleepDebt: return "sleep"
        case .goalMilestone, .dayStreak: return "goals"
        case .illness, .inactivity, .smartAlarm, .goalAchieved, .goalReview, .restingHRUp, .skinTempUp,
             .personalBest: return nil
        case .weekRecap: return "trends"
        case .coachQuestion, .coachPattern, .coachPlan: return "coach"
        // The answers are on the coach's memory page; the letter says so.
        case .coachSuggestion, .experimentResult: return nil
        // A daily letter and the year letter open as a letter.
        case .morningLetter, .eveningLetter, .yearLetter: return nil
        // The topic's own place, read from the message id (`HelpTips.topic(ofMessage:)`).
        case .helpTip, .didYouKnow: return nil
        }
    }

    /// The system symbol the page shows beside it.
    var symbol: String {
        switch self {
        case .nightMissing: return "moon.zzz"
        case .strapLocked: return "lock.fill"
        case .notWorn: return "applewatch.slash"
        case .restingHRUp: return "heart.text.square"
        case .sleepDebt: return "bed.double"
        case .goalMilestone: return "flag.checkered"
        case .dayStreak: return "calendar"
        case .personalBest: return "medal"
        case .weekRecap: return "calendar.badge.clock"
        case .coachQuestion: return "questionmark.bubble"
        case .coachPattern: return "link"
        case .coachPlan: return "figure.run"
        case .helpTip: return "lightbulb"
        case .didYouKnow: return "sparkles"
        case .coachSuggestion: return "wand.and.stars"
        case .experimentResult: return "testtube.2"
        case .morningLetter: return "sun.horizon"
        case .eveningLetter: return "moon.stars"
        case .yearLetter: return "calendar.badge.checkmark"
        default: break
        }
        switch topic {
        case "strap": return self == .batteryFull ? "battery.100percent" : "battery.25percent"
        case "body": return "thermometer.medium"
        case "activity": return "figure.walk"
        case "sleep": return "alarm"
        case "goals": return "target"
        default: return "externaldrive"
        }
    }
}

extension AppMessageKind {
    /// Whether the coach wrote it (plan C); everything else the app worked out by itself.
    var fromCoach: Bool { topic == "coach" }

    /// Whether it opens as a letter from the coach (`CoachLetterView`) rather than as a row (2026-12-12): the
    /// weekly review, a suggestion and an experiment's result.
    var isLetter: Bool {
        self == .weekRecap || self == .coachSuggestion || self == .experimentResult || self == .morningLetter
            || self == .eveningLetter || self == .yearLetter
    }
}

/// Where a message sits on the page: unread, read this week, or older.
enum AppMessageGroup: String, CaseIterable, Sendable {
    case new, week, older

    var title: String {
        switch self {
        case .new: return String(localized: "New")
        case .week: return String(localized: "This week")
        case .older: return String(localized: "Older")
        }
    }
}

/// The page's topics, each with a switch for its notifications: a topic switched off stays on the page and never
/// notifies. Both phones keep the switch under the same key.
enum AppMessageTopics {
    static let all = ["strap", "sleep", "body", "activity", "goals", "data", "coach"]

    static func offKey(_ topic: String) -> String { "messages.topicOff.\(topic)" }

    static func label(_ topic: String) -> String {
        switch topic {
        case "strap": return String(localized: "Strap")
        case "sleep": return String(localized: "Sleep")
        case "body": return String(localized: "Body")
        case "activity": return String(localized: "Activity")
        case "goals": return String(localized: "Goals")
        case "coach": return String(localized: "Coach")
        default: return String(localized: "Data")
        }
    }
}

/// One message on the page.
struct AppMessage: Codable, Equatable, Identifiable, Sendable {
    /// The dedupe key: one message per kind and episode (`kind:day` unless the caller names the episode).
    var id: String
    var kind: AppMessageKind
    var title: String
    var body: String
    /// The figures behind the words, kept so the coach can read the message as numbers and never re-derive them.
    var numbers: [String: Double]
    /// Unix seconds.
    var createdAt: Int
    var updatedAt: Int
    var expiresAt: Int
    var readAt: Int?
    var dismissedAt: Int?
    /// A letter's words in the coach's own voice, when the coach wrote them (`AICoachEngine.writeLetter`); the
    /// page falls back to `shownBody` without them.
    var letter: String?
    /// When the letter opened by itself (`CoachLetterMode.popup`), so it does so once.
    var poppedAt: Int?
    /// The evening letter's journal question, answered on the letter and kept as a journal entry of its day.
    var question: LetterQuestion?

    var isRead: Bool { readAt != nil }

    /// Its place on the page at `now`.
    func group(now: Int) -> AppMessageGroup {
        if !isRead { return .new }
        return updatedAt >= now - 7 * 86_400 ? .week : .older
    }

    /// What the page shows: the strap's words written again from the figures, the stored words otherwise.
    var shownTitle: String { AppMessageText.words(kind, numbers: numbers)?.title ?? title }
    var shownBody: String { AppMessageText.words(kind, numbers: numbers)?.body ?? body }
}

/// A journal question under an evening letter: one of the wearer's own journal entries, picked by the coach for the
/// day, answered yes or no on the letter and saved as that day's journal answer (`JournalBook.answer`).
struct LetterQuestion: Codable, Equatable, Sendable {
    /// The journal entry's id (`JournalBook.Entry.id`).
    var id: String
    /// Its name as the journal shows it, asked as "<name> today?".
    var text: String
    /// The journal day it is about.
    var day: String
    var answer: Bool?

    /// The line the letter asks.
    var asked: String { String(localized: "\(text) today?") }
}

/// The list one phone keeps. Plain value, every change a pure function, stored whole as JSON.
struct AppMessageInbox: Codable, Equatable, Sendable {
    static let key = "messages.inbox"
    /// How long a message is kept at most, read or not.
    static let keepSeconds = 30 * 86_400

    var messages: [AppMessage] = []

    static func decode(_ json: String?) -> AppMessageInbox {
        guard let data = json?.data(using: .utf8),
              let inbox = try? JSONDecoder().decode(AppMessageInbox.self, from: data) else { return AppMessageInbox() }
        return inbox
    }

    func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? #"{"messages":[]}"#
    }

    /// Adds a message, or refreshes the one with the same id: the words and figures change and, when they did, it
    /// counts as unread again, but a message the wearer put away stays away. Returns whether it is new.
    @discardableResult
    mutating func upsert(kind: AppMessageKind, id: String, title: String, body: String,
                         numbers: [String: Double] = [:], now: Int) -> Bool {
        prune(now: now)
        if let i = messages.firstIndex(where: { $0.id == id }) {
            // A repeat that says the same thing stays read: a check that runs every half hour must not light the
            // bell again with news the wearer has seen.
            let changed = messages[i].title != title || messages[i].body != body || messages[i].numbers != numbers
            messages[i].title = title
            messages[i].body = body
            messages[i].numbers = numbers
            messages[i].updatedAt = now
            messages[i].expiresAt = now + kind.lifetime
            if changed, messages[i].dismissedAt == nil { messages[i].readAt = nil }
            // The coach's words quoted the old figures: they go, so the letter shows the new ones and may be written
            // again, instead of prose and figures that disagree.
            if changed, messages[i].letter != nil { messages[i].letter = nil }
            return false
        }
        messages.append(AppMessage(id: id, kind: kind, title: title, body: body, numbers: numbers,
                                   createdAt: now, updatedAt: now, expiresAt: now + kind.lifetime))
        return true
    }

    mutating func markRead(_ id: String, now: Int) {
        for i in messages.indices where messages[i].id == id && messages[i].readAt == nil { messages[i].readAt = now }
    }

    /// Stores the coach's own words for a letter.
    mutating func setLetter(_ id: String, text: String) {
        for i in messages.indices where messages[i].id == id { messages[i].letter = text }
    }

    /// Stores the journal question an evening letter asks.
    mutating func setQuestion(_ id: String, question: LetterQuestion?) {
        for i in messages.indices where messages[i].id == id { messages[i].question = question }
    }

    /// Records the answer on the letter; the caller saves it to the journal. Returns the question answered.
    @discardableResult
    mutating func answerQuestion(_ id: String, answer: Bool) -> LetterQuestion? {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].question != nil else { return nil }
        messages[i].question?.answer = answer
        return messages[i].question
    }

    /// The unread letter to open by itself now: only in `.popup` mode and only a letter at most two days old.
    func nextLetter(mode: CoachLetterMode, now: Int) -> AppMessage? {
        guard mode == .popup else { return nil }
<<<<<<< HEAD
        return messages.first { m in
            m.kind.isLetter && !m.isRead && m.poppedAt == nil && m.dismissedAt == nil && m.expiresAt > now
=======
        // The morning letter never opens over the page (plan "lebendig", 2026-12-17): the morning has one voice, the
        // morning talk card, which carries the letter for whoever wants to read it.
        guard let i = messages.indices.first(where: {
            let m = messages[$0]
            // The year letter waits in the inbox: the ledger let it speak there, not over the page.
            return m.kind.isLetter && m.kind != .morningLetter && m.kind != .yearLetter && !m.isRead && m.poppedAt == nil && m.dismissedAt == nil && m.expiresAt > now
>>>>>>> v13.2.0-dx
                && m.createdAt >= now - 2 * 86_400 && Self.letterIsSettled(m, now: now)
        }
    }

    /// Marks a letter that opened by itself, so it never does so twice.
    mutating func markPopped(_ id: String, now: Int) {
        for i in messages.indices where messages[i].id == id && messages[i].poppedAt == nil { messages[i].poppedAt = now }
    }

    /// `nextLetter`, marked at once, for a host that opens it in the same step.
    mutating func popupLetter(mode: CoachLetterMode, now: Int) -> String? {
        guard let id = nextLetter(mode: mode, now: now)?.id else { return nil }
        markPopped(id, now: now)
        return id
    }

    /// How long a weekly review waits for the coach's own words before it may open by itself without them.
    static let letterWritingGrace = 10 * 60

    /// Whether a letter's words are final: the weekly review once the coach wrote it, or once the coach had time to
    /// and did not (no key, no consent, a failed call). Opening it earlier showed the app's words and marked it popped,
    /// so the coach's version never opened by itself.
    static func letterIsSettled(_ m: AppMessage, now: Int) -> Bool {
        m.kind != .weekRecap || m.letter != nil || m.createdAt <= now - letterWritingGrace
    }

    mutating func markAllRead(now: Int) {
        for i in messages.indices where messages[i].readAt == nil { messages[i].readAt = now }
    }

    mutating func dismiss(_ id: String, now: Int) {
        for i in messages.indices where messages[i].id == id {
            messages[i].dismissedAt = now
            if messages[i].readAt == nil { messages[i].readAt = now }
        }
    }

    /// Takes a message back off the page and out of the store, for a fact that stopped being true (a full strap
    /// that discharged).
    mutating func remove(kind: AppMessageKind) {
        messages.removeAll { $0.kind == kind }
    }

    /// Takes the messages whose id starts with `prefix` off the page and out of the store, and only those: the read
    /// and popped marks of every other letter stay.
    mutating func remove(idPrefix prefix: String) {
        messages.removeAll { $0.id.hasPrefix(prefix) }
    }

    /// Drops what expired and what is older than `keepSeconds`.
    mutating func prune(now: Int) {
        messages.removeAll { $0.expiresAt <= now || $0.createdAt < now - Self.keepSeconds }
    }

    /// What the page shows: not expired, not put away, newest change first.
    func visible(now: Int) -> [AppMessage] {
        messages.filter { $0.expiresAt > now && $0.dismissedAt == nil }
            .sorted { $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id < $1.id }
    }

    func unreadCount(now: Int) -> Int {
        visible(now: now).filter { !$0.isRead }.count
    }

    /// The default id: one message per kind and local day.
    static func dayID(_ kind: AppMessageKind, now: Int, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(now)))
        return String(format: "%@:%04d-%02d-%02d", kind.rawValue, parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// The words of the strap messages, written once for both phones. Plain language, the device called "the strap",
/// a figure wherever there is one.
enum AppMessageText {
    struct Words: Equatable { let title: String; let body: String }

    /// Below the low line on a live reading.
    static func batteryLow(pct: Int) -> Words {
        Words(title: String(localized: "Strap battery low"),
              body: String(localized: "The strap is at \(pct)%. Charge it before tonight."))
    }

    /// The runtime estimate fell under a day.
    static func batteryRuntime(hoursLabel: String) -> Words {
        Words(title: String(localized: "Strap battery low"),
              body: String(localized: "About \(hoursLabel) left on the strap. Charge it tonight."))
    }

    /// Close to the point where the strap stops recording.
    static func batteryCritical(pct: Int) -> Words {
        Words(title: String(localized: "Charge the strap now"),
              body: String(localized: "\(pct)% left. The strap stops recording near 10%, so tonight goes unrecorded unless you charge it."))
    }

    /// Before bed, what is left will not cover the night.
    static func batteryBedtime(leftLabel: String, neededLabel: String) -> Words {
        Words(title: String(localized: "Won't last the night"),
              body: String(localized: "\(leftLabel) of recording left, but tonight needs about \(neededLabel). Charge before bed."))
    }

    /// The last reading was low and the strap has not been heard from since.
    static func batteryStale(pct: Int, ageLabel: String) -> Words {
        Words(title: String(localized: "Strap last seen low"),
              body: String(localized: "\(pct)% when Pulsar last heard from it, \(ageLabel) ago. Charge it before tonight."))
    }

    /// How long ago, compact and plural-free ("6h", "3d"): the age is never under two hours here, and a plural rule
    /// in every language would buy nothing.
    static func ageLabel(_ seconds: Int) -> String {
        let hours = seconds / 3600
        return hours >= 48 ? "\(hours / 24)d" : "\(hours)h"
    }

    /// The words of a strap message from its figures (`pct`, `hours`, `left`, `needed`, `ageSeconds`), in the
    /// language in force now; nil for kinds whose caller writes its own words. The page reads these rather than
    /// the stored words, so a message raised before a language change reads in the new language.
    static func words(_ kind: AppMessageKind, numbers: [String: Double]) -> Words? {
        func int(_ k: String) -> Int { Int((numbers[k] ?? 0).rounded()) }
        func hours(_ k: String) -> String { BatteryEstimator.label(hours: numbers[k] ?? 0) }
        switch kind {
        case .batteryLow: return batteryLow(pct: int("pct"))
        case .batteryRuntime: return batteryRuntime(hoursLabel: hours("hours"))
        case .batteryCritical: return batteryCritical(pct: int("pct"))
        case .batteryBedtime: return batteryBedtime(leftLabel: hours("left"), neededLabel: hours("needed"))
        case .batteryStale: return batteryStale(pct: int("pct"), ageLabel: ageLabel(int("ageSeconds")))
        case .batteryFull: return batteryFull()
        case .nightMissing: return nightMissing(reason: MissingNightRule.Reason(rawValue: int(reasonKey)))
        case .strapLocked: return strapLocked()
        case .notWorn: return notWorn(nights: int("nights"), reason: MissingNightRule.Reason(rawValue: int(reasonKey)))
        case .restingHRUp: return restingHRUp(nights: int("nights"), bpm: int("bpm"))
        case .skinTempUp: return skinTempUp()
        case .sleepDebt: return sleepDebt(debtLabel: clock(numbers["debtMin"] ?? 0))
        case .dayStreak: return dayStreak(days: int("days"))
        case .personalBest:
            return personalBest(seconds: int("seconds"), previousSeconds: int("previousSeconds"), meters: numbers["meters"] ?? 1000)
        case .goalMilestone: return nil
        case .weekRecap: return weekRecap(numbers)
        case .yearLetter: return YearLetterText.words(numbers)
        case .illness, .inactivity, .smartAlarm, .goalAchieved, .goalReview, .backupDeviceOnly, .backupFailing, .coachQuestion,
             .coachPattern, .coachPlan, .helpTip, .didYouKnow, .coachSuggestion, .experimentResult, .morningLetter,
             .eveningLetter: return nil
        }
    }

    /// The strap holds its stored history back (`StrapHistoryAccess`). Names the one free way out the wearer has.
    static func strapLocked() -> Words {
        Words(title: String(localized: "Your strap is locked"),
              body: String(localized: "Its firmware keeps your sleep, steps and recovery for the official app, so Forge only sees what arrives live. Strap Lab (straplab.org) can unlock it. Open Devices to see what still works."))
    }

    /// Two hours past the usual wake time and no night has arrived (`MissingNightRule`).
    static func nightMissing(reason: MissingNightRule.Reason? = nil) -> Words {
        if let reason { return Words(title: String(localized: "Last night is missing"), body: reasonBody(reason)) }
        return Words(title: String(localized: "Last night is missing"),
              body: String(localized: "No sleep has reached NOOP since you woke. If you wore the strap, keep it near the phone and open NOOP so it can catch up."))
    }

    /// Several nights in a row without a recording.
    static func notWorn(nights: Int, reason: MissingNightRule.Reason? = nil) -> Words {
        switch reason {
        case .offWrist: return Words(title: String(localized: "Strap not worn?"), body: reasonBody(.offWrist))
        case .hardlyRecorded:
            return Words(title: String(localized: "Your strap hardly records"), body: reasonBody(.hardlyRecorded))
        case nil: break
        }
        // Without a word from the strap's own data nobody can say that it was not worn: the nights may still be on it.
        return Words(title: String(localized: "Several nights are missing"),
              body: String(localized: "Nights without sleep in NOOP: \(nights). If you wore the strap, keep it near the phone and open NOOP so it can catch up."))
    }

    /// The figure a missing night's reason is stored under (`MissingNightRule.Reason`); absent when it is not known.
    static let reasonKey = "reason"

    /// What the strap's own data says about the night, and what is worth trying before the next one.
    private static func reasonBody(_ reason: MissingNightRule.Reason) -> String {
        switch reason {
        case .offWrist:
            return String(localized: "Your strap reported that it was not on your wrist. If you did wear it, clean the sensor, wear it a little tighter and charge the strap fully before tonight.")
        case .hardlyRecorded:
            return String(localized: "The strap has handed over last night, but it recorded almost nothing. Clean the sensor, wear it a little tighter and charge the strap fully before tonight.")
        }
    }

    /// The finding as a message: its kind, figures and episode id (one per day for a missing night, one per gap for a
    /// strap left off).
    static func message(for finding: MissingNightRule.Finding, reason: MissingNightRule.Reason? = nil,
                        now: Int) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        let why = reason.map { [reasonKey: Double($0.rawValue)] } ?? [:]
        switch finding {
        case .nightMissing:
            return (.nightMissing, AppMessageInbox.dayID(.nightMissing, now: now), why)
        case .notWorn(let lastNightEnd, let nights):
            return (.notWorn, "\(AppMessageKind.notWorn.rawValue):\(lastNightEnd)",
                    ["nights": Double(nights), "lastNightEnd": Double(lastNightEnd)].merging(why) { a, _ in a })
        }
    }

    /// Resting heart rate above the wearer's usual on most of the last four nights (`BodySignalRule`).
    static func restingHRUp(nights: Int, bpm: Int) -> Words {
        Words(title: String(localized: "Resting heart rate is up"),
              body: String(localized: "Above your usual on \(nights) of the last 4 nights, by about \(bpm) beats/min. Stress, alcohol, late meals or hard training can do this; an easier day helps."))
    }

    /// Skin temperature above the wearer's usual on the last two nights (`BodySignalRule`).
    static func skinTempUp() -> Words {
        Words(title: String(localized: "Skin temperature is up"),
              body: String(localized: "Above your usual on the last 2 nights. A warm room, alcohol or a hard day can do this; an easier day helps."))
    }

    /// A body signal as a message: one per kind and day, the figures kept so the words follow the language.
    static func message(for finding: BodySignalRule.Finding, now: Int) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        switch finding {
        case .restingHRUp(let nights, let bpm):
            return (.restingHRUp, AppMessageInbox.dayID(.restingHRUp, now: now),
                    ["nights": Double(nights), "bpm": Double(bpm)])
        case .skinTempUp:
            return (.skinTempUp, AppMessageInbox.dayID(.skinTempUp, now: now), [:])
        }
    }

    /// Sleep debt has grown on several nights in a row (`SleepDebtRule`).
    static func sleepDebt(debtLabel: String) -> Words {
        Words(title: String(localized: "Sleep debt is growing"),
              body: String(localized: "It has grown night after night and is now about \(debtLabel). Going to bed a little earlier tonight helps it shrink."))
    }

    /// A length the way the Sleep tab writes it: "1:45 h".
    static func clock(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded()))
        let clock = "\(m / 60):\(String(format: "%02d", m % 60))"
        return String(localized: "\(clock) h")
    }

    /// Growing sleep debt as a message: one per run of growing nights, updated in place while the run goes on.
    static func message(for finding: SleepDebtRule.Finding) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        (.sleepDebt, "\(AppMessageKind.sleepDebt.rawValue):\(finding.runStart)",
         ["nights": Double(finding.nights), "debtMin": finding.debtMin.rounded()])
    }

    /// A run of scored days reached a round length (`DayStreakRule`); a note, no cheering.
    static func dayStreak(days: Int) -> Words {
        Words(title: String(localized: "Recorded day after day"),
              body: String(localized: "Days in a row with a recorded night: \(days)."))
    }

    static func message(for finding: DayStreakRule.Finding) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        (.dayStreak, "\(AppMessageKind.dayStreak.rawValue):\(finding.days):\(finding.runStart)", ["days": Double(finding.days)])
    }

    /// A faster split than every earlier recording of the sport (`WorkoutPersonalBest`).
    static func personalBest(seconds: Int, previousSeconds: Int, meters: Double) -> Words {
        let split = meters == 1000 ? "1 km" : "1 mi"
        return Words(title: String(localized: "New best recorded split"),
                     body: String(localized: "\(splitClock(seconds)) over \(split). Your previous best was \(splitClock(previousSeconds))."))
    }

    /// The figures of a personal best, and its id: one per recording.
    static func personalBestMessage(recordingStart: Int, seconds: Double, previousSeconds: Double,
                                    meters: Double) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        (.personalBest, "\(AppMessageKind.personalBest.rawValue):\(recordingStart)",
         ["seconds": seconds.rounded(), "previousSeconds": previousSeconds.rounded(), "meters": meters])
    }

    /// "4:32", or "1:04:32" past the hour.
    static func splitClock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Last week's sleep, Charge and steps beside the week before (`WeekRecapRule`), only the figures it has.
    static func weekRecap(_ n: [String: Double]) -> Words {
        func signedClock(_ minutes: Double) -> String {
            minutes.rounded() == 0 ? clock(0) : (minutes > 0 ? "+" : "−") + clock(abs(minutes))
        }
        func signed(_ v: Double, grouped: Bool = false) -> String {
            let text = grouped ? Int(abs(v).rounded()).formatted() : "\(Int(abs(v).rounded()))"
            return v.rounded() == 0 ? "0" : (v > 0 ? "+" : "−") + text
        }
        var parts: [String] = []
        if let sleep = n["sleepMin"] {
            let avg = clock(sleep)
            parts.append(n["sleepMinDelta"].map { String(localized: "Sleep: \(avg) a night on average, \(signedClock($0)) against the week before.") }
                         ?? String(localized: "Sleep: \(avg) a night on average."))
        }
        if let charge = n["charge"] {
            let avg = Int(charge.rounded())
            parts.append(n["chargeDelta"].map { String(localized: "Charge: \(avg) on average, \(signed($0)) against the week before.") }
                         ?? String(localized: "Charge: \(avg) on average."))
        }
        if let steps = n["steps"] {
            let avg = Int(steps.rounded()).formatted()
            parts.append(n["stepsDelta"].map { String(localized: "Steps: \(avg) a day on average, \(signed($0, grouped: true)) against the week before.") }
                         ?? String(localized: "Steps: \(avg) a day on average."))
        }
        return Words(title: String(localized: "Your last week"), body: parts.joined(separator: " "))
    }

    static func message(for finding: WeekRecapRule.Finding) -> (kind: AppMessageKind, id: String, numbers: [String: Double]) {
        (.weekRecap, "\(AppMessageKind.weekRecap.rawValue):\(finding.weekStart)", finding.numbers)
    }

    /// Charged full; for the list only.
    static func batteryFull() -> Words {
        Words(title: String(localized: "Strap fully charged"),
              body: String(localized: "The strap is at 100%."))
    }
}

// MARK: - Letters (2026-12-12)

/// How a letter reaches the wearer: it opens by itself once when the app opens, it waits in the inbox, or the app
/// writes none (the weekly review then stays an ordinary message, suggestions and results wait on the coach's memory
/// page). Both phones keep it under the same key; default is "popup".
enum CoachLetterMode: String, CaseIterable, Sendable {
    case popup, inbox, off

    static let key = "messages.letters.mode"

    static func current(defaults: UserDefaults = .standard) -> CoachLetterMode {
        defaults.string(forKey: key).flatMap(CoachLetterMode.init(rawValue:)) ?? .popup
    }

    var label: String {
        switch self {
        case .popup: return String(localized: "Open by itself")
        case .inbox: return String(localized: "Inbox only")
        case .off: return String(localized: "Off")
        }
    }
}

/// A letter as the page lays it out: title, paragraphs, the week's figures and the coach's name under it. Pure, so both
/// phones show the same letter from the same message.
struct CoachLetter: Equatable {
    struct Figure: Equatable, Identifiable {
        let id: String
        let label: String
        let valueText: String
        /// This week's bar as a share of the larger of the two weeks, 0...1.
        let share: Double
        /// The week before on the same scale, when it had enough days.
        let beforeShare: Double?
        let changeText: String?
    }

    let title: String
    let paragraphs: [String]
    let figures: [Figure]
    let signature: String
    /// The evening letter's journal question, with its answer once given.
    let question: LetterQuestion?
    /// The year letter's own page, which the phones draw in place of the paragraphs; nil for every other letter.
    let year: YearLetterPage?

    init(message: AppMessage, coachName: String) {
        title = message.shownTitle
        let words = (message.letter?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (message.kind == .yearLetter ? YearLetterText.prose(message.numbers).joined(separator: "\n") : message.shownBody)
        year = message.kind == .yearLetter ? YearLetterPage(message.numbers) : nil
        paragraphs = words.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        figures = message.kind == .weekRecap ? Self.weekFigures(message.numbers) : []
        signature = coachName
        question = message.question
    }

    static func weekFigures(_ n: [String: Double]) -> [Figure] {
        func figure(_ key: String, label: String, text: (Double) -> String, change: (Double) -> String) -> Figure? {
            guard let now = n[key] else { return nil }
            let before = n[key + "Delta"].map { now - $0 }
            let top = max(now, before ?? 0, 1)
            return Figure(id: key, label: label, valueText: text(now), share: min(1, now / top),
                          beforeShare: before.map { min(1, max(0, $0) / top) },
                          changeText: n[key + "Delta"].map(change))
        }
        func signed(_ v: Double, _ text: String) -> String {
            v.rounded() == 0 ? String(localized: "Same as the week before") :
                (v > 0 ? String(localized: "\(text) more than the week before")
                       : String(localized: "\(text) less than the week before"))
        }
        return [
            figure("sleepMin", label: String(localized: "Sleep a night"), text: { AppMessageText.clock($0) },
                   change: { signed($0, AppMessageText.clock(abs($0))) }),
            figure("charge", label: String(localized: "Charge"), text: { "\(Int($0.rounded()))" },
                   change: { signed($0, "\(Int(abs($0).rounded()))") }),
            figure("steps", label: String(localized: "Steps a day"), text: { Int($0.rounded()).formatted() },
                   change: { signed($0, Int(abs($0).rounded()).formatted()) }),
        ].compactMap { $0 }
    }
}
