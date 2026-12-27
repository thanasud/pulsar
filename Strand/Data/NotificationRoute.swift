// i18n: data
import Foundation
import StrandCore

/// Where a tapped notification leads, the one table both phones and the in-app message list read (2026-12-23). Before
/// it only the message list knew a message's page, and the notification for the same message just opened the app.
///
/// Pure: a page key per message kind, per voice (`NotificationVoice`) and for the few notifications that are no voice.
/// Each shell turns the key into its own screen (iPhone `RootTabView`, Mac `RootView`, Android `ForgeRoot` through the
/// core op `messages.route`). Analysis migration required: no.
enum NotificationRoute {
    enum Page: String, CaseIterable, Sendable {
        case today
        /// The message list, where a message without a page of its own stands.
        case updates
        /// The message itself, opened as a letter from the coach.
        case letter
        /// The place a tip is about, read from the message (`HelpTips.topic(ofMessage:)`).
        case helpTopic
        case devices, backupSync, sleep, windDown, alarms, goals, trends, coach, breathe, journal, food, weight
        case training, trainingLoad, workouts, activeWorkout, cycle, jetLag
        /// The page with the reports the wearer sent.
        case reports
    }

    /// The page of a message from the app's one list. `lettersOn` false: letters are ordinary messages
    /// (`CoachLetterMode.off`).
    static func page(message kind: AppMessageKind, lettersOn: Bool) -> Page {
        if kind.isLetter, lettersOn { return .letter }
        if kind == .helpTip || kind == .didYouKnow { return .helpTopic }
        return kind.destination.flatMap(Page.init(rawValue:)) ?? .updates
    }

    /// The page of a notification that is no message of the list.
    static func page(voice: NotificationVoice) -> Page {
        switch voice {
        // A noticed activity is confirmed on Today; the iPhone opens its own sheet before it asks here.
        case .morningAdvice, .strainTarget, .inactivity, .morningReport, .activitySuggestion: return .today
        case .coachBrief, .coachCheckIn, .coachNote, .coachMessage: return .coach
        case .windDown: return .windDown
        case .journal: return .journal
        case .food: return .food
        case .weight: return .weight
        case .trainingPlan: return .training
        case .workoutSummary, .workoutRating: return .workouts
        case .trainingLoad: return .trainingLoad
        case .stress: return .breathe
        case .goals: return .goals
        case .cycle: return .cycle
        // Outside the message list this voice only carries the note about a trip across time zones.
        case .sleepNotices: return .jetLag
        case .syncReminder, .strapNotices, .battery: return .devices
        case .reportAnswers: return .reports
        // These speak only through messages of the list, which `page(message:)` answers.
        case .morningLetter, .eveningLetter, .bodySignals, .dataNotices, .illness, .nightMissing: return .updates
        }
    }

    /// The page of a notification that is neither, by its request id: the wake alarm, the rest between two sets and a
    /// warning during a workout. Nil for one that names none.
    static func page(identifier: String) -> Page? {
        if identifier.hasPrefix("smart-alarm") { return .alarms }
        if identifier.hasPrefix("training-rest-") || identifier == "noop-live-workout-warning" { return .activeWorkout }
        return nil
    }

    /// One tapped notification: the message it carries first, else its voice, else its id, else Today.
    static func page(identifier: String, voice: String?, lettersOn: Bool) -> Page {
        if let kind = AppMessageKind(rawValue: identifier) { return page(message: kind, lettersOn: lettersOn) }
        if let voice = voice.flatMap(NotificationVoice.init(rawValue:)) { return page(voice: voice) }
        return page(identifier: identifier) ?? .today
    }
}
