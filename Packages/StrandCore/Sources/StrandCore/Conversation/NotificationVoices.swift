// i18n: data
import Foundation
import WhoopStore

/// Every notification the app posts by itself, as one voice of the conversation ledger (decision 3 of the app-wide
/// review, 2026-12-17): before it only the coach's letters and the morning advice asked the ledger, so the dial "How
/// much should Forge say?" governed two notifications out of more than twenty. Now each proactive notification names
/// its voice here, and the voice says how it asks (`candidate`), how loud it may be (`delivery`) and whether it
/// gives way to another morning voice (`morningOwner`). Pure over plain values, so the iPhone, the Mac and Android
/// (ops `conversation.voice` and `conversation.channels`) read one answer.
///
/// What is not a voice is named too (`NotificationExemption`): an alarm or a timer the wearer set and the warnings
/// that keep the strap's data from being lost. The dial may never silence those; they post without asking.
/// Analysis migration required: no.
public enum NotificationVoice: String, CaseIterable, Codable, Sendable {
    // The coach and the morning.
    case morningLetter = "morning-letter"
    case eveningLetter = "evening-letter"
    case morningAdvice = "morningAdvice"
    case coachBrief = "coach-brief"
    case coachCheckIn = "coach-checkin"
    case coachNote = "coach-note"
    case coachMessage = "coach-message"
    /// The morning summary of Charge and Rest and the summary after a workout: Android's `ScheduledReportNotifier`,
    /// Apple's `ReportSummaryNotifier` (`ReportSummary`).
    case morningReport = "morning-report"
    case workoutSummary = "workout-summary"
    // Reminders the wearer timed.
    case windDown = "wind-down"
    case journal = "journal"
    case food = "food"
    case weight = "weight"
    case trainingPlan = "training-plan"
    // Training and the day.
    case workoutRating = "workout-rating"
    case activitySuggestion = "activity-suggestion"
    case strainTarget = "strain-target"
    case trainingLoad = "training-load"
    case inactivity = "inactivity"
    case stress = "stress-checkin"
    case goals = "goals"
    case cycle = "cycle"
    // What the app noticed.
    case bodySignals = "body-signals"
    case sleepNotices = "sleep-notices"
    case strapNotices = "strap-notices"
    case dataNotices = "data-notices"
    case syncReminder = "sync-reminder"
    case reportAnswers = "report-answers"
    // Urgent: the ledger always lets them through (`ConversationLedger.admit` rule 2), so they have no switch.
    case illness = "illness"
    case battery = "battery"
    case nightMissing = "night-missing"

    /// How a voice asks the ledger.
    public struct Profile: Equatable, Sendable {
        public let topic: String
        public let moment: ConversationLedger.Moment
        public let priority: ConversationLedger.Priority
        public let sort: ConversationLedger.Sort
    }

    public var profile: Profile {
        typealias P = Profile
        switch self {
        // The four that all say "your day today" share the morning: one of them speaks (`morningOwner`).
        case .morningLetter: return P(topic: "night", moment: .morning, priority: .progress, sort: .news)
        case .coachBrief: return P(topic: "day", moment: .morning, priority: .progress, sort: .news)
        case .coachCheckIn: return P(topic: "day", moment: .morning, priority: .progress, sort: .glance)
        case .morningAdvice: return P(topic: "training", moment: .morning, priority: .progress, sort: .glance)
        case .eveningLetter: return P(topic: "day", moment: .evening, priority: .progress, sort: .news)
        // A coach note after a workout or in the evening: its moment is the caller's (`candidate(moment:)`).
        case .coachNote: return P(topic: "coach", moment: .day, priority: .progress, sort: .glance)
        case .coachMessage: return P(topic: "coach", moment: .day, priority: .progress, sort: .news)
        case .morningReport: return P(topic: "night", moment: .morning, priority: .progress, sort: .glance)
        // A glance in the day, not the after-workout moment: that moment belongs to the rating question.
        case .workoutSummary: return P(topic: "training", moment: .day, priority: .info, sort: .glance)
        // A reminder the wearer set to a time is a task: it passes "important only" and no other voice takes its
        // moment, but "quiet", a pause and its own switch still hold it.
        case .windDown: return P(topic: "sleep", moment: .evening, priority: .important, sort: .task)
        case .journal: return P(topic: "journal", moment: .day, priority: .important, sort: .task)
        case .food: return P(topic: "food", moment: .day, priority: .important, sort: .task)
        case .weight: return P(topic: "body", moment: .day, priority: .important, sort: .task)
        case .trainingPlan: return P(topic: "training", moment: .day, priority: .important, sort: .task)
        // After a workout one voice asks: the rating card inside, or this notification outside. Its own topic, so a
        // few swiped rating questions rest only the rating, not every training voice.
        case .workoutRating: return P(topic: "rating", moment: .afterWorkout, priority: .progress, sort: .task)
        case .activitySuggestion: return P(topic: "training", moment: .day, priority: .progress, sort: .task)
        case .strainTarget: return P(topic: "training", moment: .day, priority: .info, sort: .glance)
        case .trainingLoad: return P(topic: "training", moment: .day, priority: .progress, sort: .news)
        case .inactivity: return P(topic: "activity", moment: .day, priority: .info, sort: .glance)
        case .stress: return P(topic: "stress", moment: .day, priority: .progress, sort: .task)
        case .goals: return P(topic: "goals", moment: .day, priority: .progress, sort: .news)
        case .cycle: return P(topic: "cycle", moment: .day, priority: .progress, sort: .news)
        case .bodySignals: return P(topic: "body", moment: .day, priority: .important, sort: .news)
        case .sleepNotices: return P(topic: "sleep", moment: .day, priority: .important, sort: .news)
        case .strapNotices: return P(topic: "strap", moment: .day, priority: .important, sort: .task)
        case .dataNotices: return P(topic: "data", moment: .day, priority: .important, sort: .task)
        case .syncReminder: return P(topic: "strap", moment: .day, priority: .info, sort: .task)
        case .reportAnswers: return P(topic: "reports", moment: .day, priority: .progress, sort: .news)
        case .illness: return P(topic: "body", moment: .event, priority: .urgent, sort: .news)
        case .battery: return P(topic: "strap", moment: .event, priority: .urgent, sort: .task)
        case .nightMissing: return P(topic: "sleep", moment: .event, priority: .urgent, sort: .task)
        }
    }

    /// False for a voice that speaks only for something urgent: no switch, the dial lets it through.
    public var switchable: Bool { profile.priority < .urgent }

    /// A reminder the wearer set to a time. It is theirs, not the app's: fatigue never rests it and swiping it away
    /// counts toward no topic's run (`ConversationLedger.admit` rule 5); the dial, a pause and its switch still hold.
    public var wearerTimed: Bool {
        switch self {
        case .windDown, .journal, .food, .weight, .trainingPlan: return true
        default: return false
        }
    }

    /// Whether "Rarer" (at most once a week) can hold this voice. Not for the reminders the wearer timed, nor for the
    /// check-in and the cycle reminders: the phones plan those ahead on a repeating trigger or for several days at
    /// once, where a once-a-week rule cannot be kept, so the voices page offers only on and off for them.
    public var offersRarer: Bool {
        switchable && !wearerTimed && self != .coachCheckIn && self != .cycle
    }

    /// The ledger's question for one notification of this voice. `id` is unique per saying (a day, a session, a
    /// message); `momentKey` is the session start after a workout; `moment` overrides the voice's own (a coach note
    /// after a workout); `priority` raises or lowers it for one saying (an app message keeps its own priority).
    public func candidate(id: String, momentKey: String? = nil, moment: ConversationLedger.Moment? = nil,
                          priority: ConversationLedger.Priority? = nil,
                          factKey: String? = nil) -> ConversationLedger.Candidate {
        let p = profile
        return ConversationLedger.Candidate(id: id, kind: rawValue, topic: p.topic, moment: moment ?? p.moment,
                                            momentKey: momentKey, channel: .push, priority: priority ?? p.priority,
                                            sort: p.sort, factKey: factKey)
    }

    // MARK: - Loudness

    /// How a notification is delivered, from the ledger's stage: information arrives without a sound and without
    /// lighting the screen, the ordinary ones as usual, and only urgent ones may break through a Focus.
    public enum Interruption: String, Codable, Sendable { case passive, active, timeSensitive }

    public struct Delivery: Equatable, Sendable, Encodable {
        public let interruption: Interruption
        public let sound: Bool
        /// The Android channel for this stage (`channels`).
        public let channel: String
    }

    public static func delivery(_ priority: ConversationLedger.Priority) -> Delivery {
        switch priority {
        case .info: return Delivery(interruption: .passive, sound: false, channel: Channel.quiet.id)
        case .progress, .important: return Delivery(interruption: .active, sound: true, channel: Channel.normal.id)
        case .urgent: return Delivery(interruption: .timeSensitive, sound: true, channel: Channel.urgent.id)
        }
    }

    public var delivery: Delivery { Self.delivery(profile.priority) }

    /// The stages as Android channel classes, with the importance each maps to (`NotificationManager.IMPORTANCE_LOW` 2,
    /// `IMPORTANCE_DEFAULT` 3, `IMPORTANCE_HIGH` 4). A sender keeps its own channel (the strap's wrist alerts are
    /// chosen per channel) and creates it with its stage's importance; the ids name the stage.
    public enum Channel: String, CaseIterable, Sendable {
        case quiet, normal, urgent
        public var id: String { "forge_voice_\(rawValue)" }
        public var importance: Int {
            switch self {
            case .quiet: return 2
            case .normal: return 3
            case .urgent: return 4
            }
        }
    }

    // MARK: - One voice in the morning

    /// The voices that all say "your day today", in the order they own the morning: the letter, then the brief, the
    /// check-in that only announces a brief, the training advice, the morning summary and last the coach's note.
    public static let morningOrder: [NotificationVoice] = [.morningLetter, .coachBrief, .coachCheckIn, .morningAdvice,
                                                           .morningReport, .coachNote]

    /// Which switched-on morning voice holds the morning when `voice` would speak: nil when `voice` itself does (or is
    /// no morning voice). A scheduled voice that yields is not scheduled, so two notifications never say the same
    /// morning; voices posted at the moment they are ready ask the ledger as well, which keeps the first one that
    /// actually spoke.
    public static func morningOwner(over voice: NotificationVoice, enabled: Set<NotificationVoice>) -> NotificationVoice? {
        guard let mine = morningOrder.firstIndex(of: voice) else { return nil }
        return morningOrder[..<mine].first { enabled.contains($0) }
    }

    /// `morningOwner` among the voices the wearer's standing choices let speak on `day`: a switched-on voice the dial,
    /// a pause running at `now` or its own switch keeps silent holds nothing, so it cannot make the others yield. Only
    /// the standing choices, not the day's ledger: a scheduler that plans a repeating morning reminder from this
    /// answer must get the same answer tomorrow; whether the morning was already taken is each voice's own ask. One
    /// rule for the iPhone and Android, which gather `enabled` from their own settings.
    public static func morningOwner(over voice: NotificationVoice, enabled: Set<NotificationVoice>, day: String,
                                    at now: Int, preferences: ConversationLedger.Preferences) -> NotificationVoice? {
        let speaking = enabled.filter { other in
            other == voice || other.mayPlan(id: "\(other.rawValue).morning.\(day)", fireDay: day, fireAt: now,
                                            entries: [], preferences: preferences)
        }
        return morningOwner(over: voice, enabled: speaking)
    }

    // MARK: - Planned ahead

    /// Whether a notification planned for `fireDay` at `fireAt` (epoch seconds) would be let through: the dial, a
    /// pause still running at that time, its switch and "rarer", a resting topic and the morning already taken that
    /// day. The ledger's own `admit` with the planned day, so a scheduled reminder and an immediate notification
    /// follow one set of rules. Nothing is recorded: a planned notification counts once it arrives
    /// (`ConversationLedger.Book.recordArrived`).
    /// `momentKey` is the session start of a notification after a workout, so a session the app already spoke about
    /// inside (the moment's card) is not asked about outside again.
    public func mayPlan(id: String, fireDay: String, fireAt: Int, entries: [ConversationEntryRow],
                        preferences: ConversationLedger.Preferences, momentKey: String? = nil) -> Bool {
        ConversationLedger.admit(candidate(id: id, momentKey: momentKey), entries: entries.filter { $0.id != id },
                                 preferences: preferences, today: fireDay, now: fireAt).speaks
    }

    // MARK: - The workout rating's answers

    /// One answer button of the workout rating notification: a group of the 1 to 10 session scale, written as the
    /// rating the card writes (`rpe`). The card stays the place for an exact rating.
    public struct RatingAnswer: Equatable, Codable, Sendable {
        /// Stable key, for the host's label and the action's identifier.
        public let key: String
        public let rpe: Int
    }

    /// The grouped answers, on the session scale's own anchors: easy (2), moderate (3), hard (5), very hard (7) and
    /// all you had (10). Five, so they fit a notification on the phone and on the watch.
    public static let ratingAnswers: [RatingAnswer] = [
        RatingAnswer(key: "easy", rpe: 2), RatingAnswer(key: "moderate", rpe: 3), RatingAnswer(key: "hard", rpe: 5),
        RatingAnswer(key: "very-hard", rpe: 7), RatingAnswer(key: "max", rpe: 10),
    ]

    /// The action identifier prefix of the answer buttons; the rest is the rating (`noop.rating.5`).
    public static let ratingActionPrefix = "noop.rating."

    public static func ratingAction(_ answer: RatingAnswer) -> String { "\(ratingActionPrefix)\(answer.rpe)" }

    /// The rating an answer button stands for, nil for any other action (a tap, "Rate exactly", a dismissal).
    public static func rating(action: String) -> Int? {
        guard action.hasPrefix(ratingActionPrefix), let value = Int(action.dropFirst(ratingActionPrefix.count)),
              ratingAnswers.contains(where: { $0.rpe == value }) else { return nil }
        return value
    }

    /// The ledger id of one session's rating notification; after the last dot the session start, which the ledger
    /// reads as the moment's key (`ConversationLedger.momentKey(of:)`).
    public static func ratingEntryID(startTs: Int) -> String { "\(NotificationVoice.workoutRating.rawValue).\(startTs)" }

    // MARK: - App messages

    /// The voice of a message from the app's one list (`AppMessageKind`, which this package cannot see), from its raw
    /// kind and topic. The letters and the urgent kinds keep their own voice; everything else speaks for its topic.
    public static func forMessage(kind: String, topic: String) -> NotificationVoice {
        switch kind {
        case "morning-letter": return .morningLetter
        case "evening-letter": return .eveningLetter
        case "illness": return .illness
        case "battery-critical", "battery-bedtime": return .battery
        case "night-missing": return .nightMissing
        case "inactivity": return .inactivity
        default: break
        }
        switch topic {
        case "strap": return .strapNotices
        case "sleep": return .sleepNotices
        case "body": return .bodySignals
        case "goals": return .goals
        case "data": return .dataNotices
        case "activity": return .inactivity
        default: return .coachMessage
        }
    }

    /// An app message's own priority (`AppMessagePriority` raw value) in the ledger's scale.
    public static func priority(message raw: String) -> ConversationLedger.Priority {
        switch raw {
        case "urgent": return .urgent
        case "important": return .important
        case "progress": return .progress
        default: return .info
        }
    }
}

/// The notifications that are not voices: the dial never silences them and they do not ask the ledger. Named so the
/// inventory has no gap, and so a test can hold the line between the two.
public enum NotificationExemption: String, CaseIterable, Sendable {
    /// The smart alarm the wearer set, its backup wake and the strap's confirmation that it rang.
    case smartAlarm
    /// The rest timer between sets the wearer started.
    case restTimer
    /// Warnings during a live workout the wearer is recording and asked to be warned in.
    case liveWorkout
    /// The connection the app keeps to the strap (Android's foreground service).
    case strapConnection
    /// Progress of an import the wearer started.
    case importProgress
    /// The phone's own notifications the wearer chose to mirror to the strap.
    case wristMirror
    /// The running fasting timer the wearer started (Android's ongoing notification, the iPhone's Live Activity).
    case fastingTimer
}

extension ConversationLedger.Book {
    /// Records a notification that was planned ahead (a repeating reminder) and has now arrived, so the voices after
    /// it see the moment taken and the day's count. Nothing happens when it is already recorded.
    public func recordArrived(_ c: ConversationLedger.Candidate, day: String,
                              at: Int = Int(Date().timeIntervalSince1970)) async {
        guard (try? await store.conversationEntry(id: c.id)) == nil else { return }
        try? await store.recordConversation(ConversationEntryRow(
            id: c.id, kind: c.kind, topic: c.topic, moment: c.moment.rawValue, channel: c.channel.rawValue,
            day: day, factKey: c.factKey, saidAt: at))
    }

    /// The morning voice that holds the morning over `voice` on `day` (`NotificationVoice.morningOwner`), from the
    /// wearer's choices in the store.
    public func morningOwner(over voice: NotificationVoice, enabled: Set<NotificationVoice>, day: String,
                             at now: Int) async -> NotificationVoice? {
        NotificationVoice.morningOwner(over: voice, enabled: enabled, day: day, at: now, preferences: await preferences())
    }

    /// Whether a notification of `voice` planned for `fireAt` would be let through (`NotificationVoice.mayPlan`).
    public func mayPlan(_ voice: NotificationVoice, id: String, fireDay: String, fireAt: Int,
                        momentKey: String? = nil) async -> Bool {
        let entries = (try? await store.conversationEntries(fromDay: ConversationLedger.day(fireDay,
                                                                                           minus: ConversationLedger.windowDays))) ?? []
        let prefs = await preferences()
        return voice.mayPlan(id: id, fireDay: fireDay, fireAt: fireAt, entries: entries, preferences: prefs,
                             momentKey: momentKey)
    }
}
