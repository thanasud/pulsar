import Foundation

// TrainingNotificationPolicy.swift — how many training notifications go out and when (training plan phase 3, §9.3
// Paket 7 as amended by Q71 and Q76). One pure decision and one small ledger, asked by every training notifier on
// both phones before it posts, so a day's count is kept in one place.
//
//   - Three modes: "essentials", "normal" (the default) and "stay on it", which only ever applies when chosen.
//   - At most three training notifications a day, whatever the mode.
//   - A second reminder after an ignored one ONLY in "stay on it", once, and it counts toward the three.
//     "Ignored" means not opened by a time (`ignoredAfterSeconds` after it went out).
//   - Nothing in the two hours before the sleep window's bedtime nor inside the sleep window: a detected
//     activity and the food reminder wait for the morning (the one food safety rule says "tomorrow morning"),
//     every other prompt is dropped. Quiet hours hold the same way.
//   - Urgency changes tone and pace only, never the count.

public enum TrainingNotificationMode: String, Equatable, Sendable, Codable, CaseIterable {
    case essentials
    case normal
    case stayOnIt

    /// Stored as a string under this key on both phones; carried in the backup.
    public static let key = "notif.training.mode"

    /// The stored mode; anything unknown or absent is `normal`. "stay on it" is never preselected.
    public static func stored(_ raw: String?) -> TrainingNotificationMode {
        raw.flatMap(TrainingNotificationMode.init(rawValue:)) ?? .normal
    }
}

public enum TrainingNotificationKind: String, Equatable, Sendable, Codable, CaseIterable {
    /// The morning advice.
    case morningAdvice
    /// A lane well above the usual load.
    case trainingLoad
    /// The day's Effort reached its target.
    case strainTarget
    /// A detected walk or session to confirm.
    case activitySuggestion
    /// The evening food reminder. Not a training notification: it does not count toward the three, only the
    /// bedtime and quiet rules apply.
    case foodReminder
    /// A message from the app's one message list (`AppMessageKind`, the Nachrichtenseite plan) that asks for
    /// attention: a strap running low, an early sign of illness. It shares the day's three with the training
    /// notifications, so the whole app stays at three a day.
    case appMessage
    /// An urgent message from that list (the strap stops recording tonight, last night is missing). It does not
    /// count toward the three and may speak in the hours before bed, the one time a warning still helps; the
    /// night itself and the quiet hours hold it for the morning like everything else.
    case urgentMessage

    /// Whether it counts toward a day's count kept here. None does since the conversation ledger holds the one budget
    /// across every voice (decision 3 of the app-wide review, 2026-12-17, `NotificationVoice` in StrandCore): two
    /// budgets for one notification silenced messages the dial allowed. This policy still places a notification in
    /// time (the night, the wind-down, the quiet hours) and keeps the mode and the follow-up.
    public var countsTowardBudget: Bool { false }

    /// Whether it may still go out in the two hours before bedtime.
    public var speaksWhileWindingDown: Bool { self == .urgentMessage }

    /// Whether "essentials" still sends it: what the day's training rests on, nothing that asks for more.
    public var isEssential: Bool {
        switch self {
        case .morningAdvice, .trainingLoad, .foodReminder, .appMessage, .urgentMessage: return true
        case .strainTarget, .activitySuggestion: return false
        }
    }

    /// Whether a message held by the night goes out in the morning instead of being dropped.
    public var waitsForMorning: Bool {
        switch self {
        case .activitySuggestion, .foodReminder, .appMessage, .urgentMessage: return true
        case .morningAdvice, .trainingLoad, .strainTarget: return false
        }
    }

    /// Whether an ignored one may be followed by a second, in "stay on it" only.
    public var mayFollowUp: Bool {
        switch self {
        case .activitySuggestion, .morningAdvice: return true
        case .trainingLoad, .strainTarget, .foodReminder, .appMessage, .urgentMessage: return false
        }
    }
}

/// What was sent, and whether it was opened. Persisted as JSON (Apple: UserDefaults, Android: SharedPreferences,
/// both under `key`); a few days are kept, so it never grows.
public struct TrainingNotificationLedger: Equatable, Sendable, Codable {
    public struct Entry: Equatable, Sendable, Codable {
        public var id: String
        public var kind: TrainingNotificationKind
        public var sentAt: Int
        public var openedAt: Int?
        /// True for the second reminder after an ignored one.
        public var followUp: Bool
        /// True once a follow-up went out for this entry.
        public var followedUp: Bool

        public init(id: String, kind: TrainingNotificationKind, sentAt: Int, openedAt: Int? = nil,
                    followUp: Bool = false, followedUp: Bool = false) {
            self.id = id; self.kind = kind; self.sentAt = sentAt; self.openedAt = openedAt
            self.followUp = followUp; self.followedUp = followedUp
        }
    }

    public static let key = "notif.training.ledger"
    public static let keepSeconds = 3 * 86_400

    public var entries: [Entry]

    public init(entries: [Entry] = []) { self.entries = entries }

    /// The ledger stored as `json`; an empty one for anything that does not decode, so a damaged value can never
    /// stop a notification or crash a reader.
    public static func decode(_ json: String?) -> TrainingNotificationLedger {
        guard let data = json?.data(using: .utf8),
              let ledger = try? JSONDecoder().decode(TrainingNotificationLedger.self, from: data) else {
            return TrainingNotificationLedger()
        }
        return ledger
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? #"{"entries":[]}"#
    }

    /// Notes a sent notification and drops entries older than `keepSeconds`.
    public mutating func recordSent(id: String, kind: TrainingNotificationKind, at now: Int, followUp: Bool = false) {
        entries.removeAll { $0.sentAt < now - Self.keepSeconds }
        if followUp, let index = entries.lastIndex(where: { $0.id == id && !$0.followUp }) {
            entries[index].followedUp = true
        }
        entries.append(Entry(id: id, kind: kind, sentAt: now, followUp: followUp))
    }

    /// Notes that the wearer opened a notification (every entry with that id).
    public mutating func markOpened(id: String, at now: Int) {
        for index in entries.indices where entries[index].id == id && entries[index].openedAt == nil {
            entries[index].openedAt = now
        }
    }

    /// Training notifications sent on the local day of `now`.
    public func sentToday(now: Int, calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now)))
        return entries.filter {
            $0.kind.countsTowardBudget
                && calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.sentAt))) == today
        }.count
    }
}

public enum TrainingNotificationPolicy {

    /// Training notifications a day, in every mode (Q64). No kind counts toward it any more (`countsTowardBudget`): the
    /// conversation ledger's day budget took its place. Kept for the follow-up rule's reading of the ledger.
    public static let dailyBudget = 3
    /// A notification not opened within this long counts as ignored (Q71: "not opened by a time").
    public static let ignoredAfterSeconds = 3 * 3_600

    public struct Request: Equatable, Sendable {
        public var kind: TrainingNotificationKind
        public var id: String
        /// When it would go out, Unix seconds.
        public var at: Int
        /// True for the second reminder after an ignored one.
        public var followUp: Bool
        /// Whether the goal behind it is urgent. Changes the words and the pace only, never the count (Q71).
        public var urgent: Bool

        public init(kind: TrainingNotificationKind, id: String, at: Int, followUp: Bool = false, urgent: Bool = false) {
            self.kind = kind; self.id = id; self.at = at; self.followUp = followUp; self.urgent = urgent
        }
    }

    public enum Reason: String, Equatable, Sendable, Codable {
        case mode, budget, windDown, sleep, quietHours, followUpNotChosen, notIgnored, alreadyFollowedUp
    }

    public enum Decision: Equatable, Sendable {
        case send
        /// Hold it and send it at this instant (Unix seconds): half an hour after the next wake time.
        case hold(until: Int)
        case drop(Reason)

        public var sends: Bool { self == .send }

        /// Whether a once-a-day or once-an-episode notifier may mark its message as done: it went out, or the
        /// day's count or the chosen mode ruled it out for the whole day. A message held by the night, or
        /// dropped for the sleep window, the wind-down or the quiet hours, is not done: the notifier asks again
        /// later, when that rest time is over.
        public var settles: Bool {
            switch self {
            case .send: return true
            case .hold: return false
            case .drop(let reason):
                switch reason {
                case .sleep, .windDown, .quietHours: return false
                case .mode, .budget, .followUpNotChosen, .notIgnored, .alreadyFollowedUp: return true
                }
            }
        }

        /// The instant a message counts against the day's budget: when it goes out, which for a held one is the
        /// morning it is held to. The ledger notes it there, so a held message counts on the day it arrives.
        public func countsAt(_ requestedAt: Int) -> Int {
            if case .hold(let until) = self { return until }
            return requestedAt
        }
    }

    /// Whether a notification may go out now, be held for the morning or must be dropped.
    public static func decide(_ request: Request, mode: TrainingNotificationMode,
                              ledger: TrainingNotificationLedger, sleep: SleepWindow,
                              quiet: QuietHours.Settings, calendar: Calendar = .current) -> Decision {
        if mode == .essentials, !request.kind.isEssential { return .drop(.mode) }
        if request.followUp {
            guard mode == .stayOnIt, request.kind.mayFollowUp else { return .drop(.followUpNotChosen) }
            guard let first = ledger.entries.last(where: { $0.id == request.id && !$0.followUp }) else {
                return .drop(.notIgnored)
            }
            if first.followedUp { return .drop(.alreadyFollowedUp) }
            if first.openedAt != nil || request.at - first.sentAt < ignoredAfterSeconds { return .drop(.notIgnored) }
        }
        let minute = minuteOfDay(request.at, calendar: calendar)
        let restReason: Reason? = sleep.contains(minute: minute) ? .sleep
            : sleep.isWindingDown(minute: minute) && !request.kind.speaksWhileWindingDown ? .windDown
            : QuietHours.isQuiet(minute: minute, settings: quiet, sleep: sleep) ? .quietHours : nil
        if let restReason {
            guard request.kind.waitsForMorning, !request.followUp else { return .drop(restReason) }
            let until = nextMorning(after: request.at, sleep: sleep, quiet: quiet, calendar: calendar)
            // A held message counts on the day it goes out, against everything already sent or held for it: the
            // budget is checked now, not left to a delivery that nothing asks again.
            if request.kind.countsTowardBudget, ledger.sentToday(now: until, calendar: calendar) >= dailyBudget {
                return .drop(.budget)
            }
            return .hold(until: until)
        }
        if request.kind.countsTowardBudget,
           ledger.sentToday(now: request.at, calendar: calendar) >= dailyBudget {
            return .drop(.budget)
        }
        return .send
    }

    /// The first ignored notification of today that "stay on it" may follow up once, if any.
    public static func followUpCandidate(ledger: TrainingNotificationLedger, mode: TrainingNotificationMode,
                                         now: Int, calendar: Calendar = .current) -> TrainingNotificationLedger.Entry? {
        guard mode == .stayOnIt else { return nil }
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now)))
        return ledger.entries.first {
            !$0.followUp && !$0.followedUp && $0.openedAt == nil && $0.kind.mayFollowUp
                && now - $0.sentAt >= ignoredAfterSeconds
                && calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.sentAt))) == today
        }
    }

    /// Half an hour after the next wake time, moved past the quiet hours if they end later.
    static func nextMorning(after at: Int, sleep: SleepWindow, quiet: QuietHours.Settings, calendar: Calendar) -> Int {
        var target = sleep.morningMinute
        if let window = QuietHours.window(quiet, sleep: sleep),
           SleepWindow.window(contains: target, start: window.start, end: window.end) {
            target = window.end
        }
        // The wall-clock time on the day, not minutes added to midnight: on a day the clocks change, midnight
        // plus 450 minutes is 06:30 or 08:30 on the clock, not 07:30.
        let date = Date(timeIntervalSince1970: TimeInterval(at))
        let startOfDay = calendar.startOfDay(for: date)
        func onDay(_ day: Date) -> Date? {
            calendar.date(bySettingHour: target / 60, minute: target % 60, second: 0, of: day)
        }
        var candidate = onDay(startOfDay) ?? date
        if candidate <= date {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? date
            candidate = onDay(tomorrow) ?? date
        }
        return Int(candidate.timeIntervalSince1970)
    }

    static func minuteOfDay(_ ts: Int, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
