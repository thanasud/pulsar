import Foundation
import StrandCore
import WhoopStore

/// The words of the voices page "How much should Forge say?" (`ConversationVoices`, plan "lebendig"): each voice's
/// name and what it says, its switch, when it last spoke and how long a pause runs. Shared with Android through
/// `NoopCoreJNI` (`Shared/`, op `conversation.voices`), so both phones word the page from one source.
enum ConversationVoicesText {
    /// A voice's name on the page.
    static func name(_ kind: String) -> String {
        switch kind {
        case "morningTalk": return String(localized: "Morning talk")
        case "workoutMoment": return String(localized: "After a workout")
        case GymCoach.voiceKind: return String(localized: "In the gym")
        case ForgeUnlocks.kind: return String(localized: "Something new learned")
        case ConversationVoices.morningLetterKind: return String(localized: "Morning letter")
        case ConversationVoices.eveningLetterKind: return String(localized: "Evening letter")
        case ConversationVoices.morningAdviceKind: return String(localized: "Morning advice")
        case "coach-brief": return String(localized: "Morning brief")
        case "coach-checkin": return String(localized: "Coach check-in")
        case "coach-note": return String(localized: "Coach notes")
        case "coach-message": return String(localized: "Coach messages")
        case "morning-report": return String(localized: "Morning summary")
        case "workout-summary": return String(localized: "Workout summary")
        case "wind-down": return String(localized: "Wind-down")
        case "journal": return String(localized: "Journal reminder")
        case "food": return String(localized: "Meal reminders")
        case "weight": return String(localized: "Weigh-in reminder")
        case "training-plan": return String(localized: "Planned sessions")
        case "workout-rating": return String(localized: "Workout rating")
        case "activity-suggestion": return String(localized: "Detected activities")
        case "strain-target": return String(localized: "Daily target reached")
        case "training-load": return String(localized: "Training load")
        case "inactivity": return String(localized: "Move reminder")
        case "stress-checkin": return String(localized: "Stress check-ins")
        case "goals": return String(localized: "Goals")
        case "cycle": return String(localized: "Cycle")
        case "body-signals": return String(localized: "Body signals")
        case "sleep-notices": return String(localized: "Sleep notices")
        case "strap-notices": return String(localized: "Strap notices")
        // Named for what asks it: the backup messages stay in the list and never notify.
        case "data-notices": return String(localized: "Week and year in review")
        case "sync-reminder": return String(localized: "Strap not synced")
        case "report-answers": return String(localized: "Answers to your reports")
        case "illness": return String(localized: "Signs of getting ill")
        case "battery": return String(localized: "Strap battery")
        case "night-missing": return String(localized: "Missing night")
        default: return kind
        }
    }

    /// What the voice says, one line.
    static func line(_ kind: String) -> String {
        switch kind {
        case "morningTalk": return String(localized: "Asks how you slept and says what the night was")
        case "workoutMoment": return String(localized: "Asks after a workout how hard it was, 1 to 10")
        case GymCoach.voiceKind:
            return String(localized: "Rules of thumb during a strength session: the next weight, ready for the next set, a lighter day")
        case ForgeUnlocks.kind: return String(localized: "Says once when Forge has learned something new about you")
        case ConversationVoices.morningLetterKind:
            return String(localized: "Your coach writes a few lines once the night is in")
        case ConversationVoices.eveningLetterKind:
            return String(localized: "Your coach looks back on the day and asks one question")
        case ConversationVoices.morningAdviceKind: return String(localized: "A notification with the day's training advice")
        case "coach-brief": return String(localized: "Your coach's brief for the day, once it is written")
        case "coach-checkin": return String(localized: "A morning reminder that the coach has your day ready")
        case "coach-note": return String(localized: "A short note after a workout or in the evening")
        case "coach-message": return String(localized: "A plan or a question from your coach")
        case "morning-report": return String(localized: "Last night's scores once they are in")
        case "workout-summary": return String(localized: "A short summary after a workout")
        case "wind-down": return String(localized: "At the time you set before bed")
        case "journal": return String(localized: "At the time you set for your journal")
        case "food": return String(localized: "At the times you set for meals")
        case "weight": return String(localized: "On the days you set for weighing in")
        case "training-plan": return String(localized: "Before a session you planned")
        case "workout-rating": return String(localized: "Asks after a workout how hard it was, if the app did not ask yet")
        case "activity-suggestion": return String(localized: "Asks whether a detected walk or session was training")
        case "strain-target": return String(localized: "When the day's training reaches its target")
        case "training-load": return String(localized: "When your training runs well above your usual")
        case "inactivity": return String(localized: "After a long time sitting still")
        case "stress-checkin": return String(localized: "Offers a minute to breathe when stress rises at rest")
        case "goals": return String(localized: "When a goal is reached or due for a look")
        case "cycle": return String(localized: "Changes in your cycle")
        case "body-signals": return String(localized: "When resting heart rate or skin temperature is above your usual")
        case "sleep-notices": return String(localized: "When sleep falls short over several nights")
        case "strap-notices": return String(localized: "When the strap runs low or was not worn")
        case "data-notices": return String(localized: "The review of your week and the letter about your year")
        case "sync-reminder": return String(localized: "When the strap has not synced for a few hours")
        case "report-answers": return String(localized: "When a report you sent gets an answer")
        case "illness": return String(localized: "When your body shows signs of getting ill")
        case "battery": return String(localized: "When your strap may run out before the night is saved")
        case "night-missing": return String(localized: "When a night did not reach the app")
        default: return ""
        }
    }

    /// The switch as the page names it, short, for the value beside a voice.
    static func state(_ state: ConversationVoices.State) -> String {
        switch state {
        case .on: return String(localized: "On")
        case .rarer: return String(localized: "Rarer")
        case .off: return String(localized: "Off")
        case .alwaysOn: return String(localized: "Always on")
        }
    }

    /// When the voice last spoke: "Last: today", "Last: yesterday", "Last: 12 Dec", "Not yet". Nil for an urgent voice
    /// with no saying in the ledger, since those speak without asking it and "Not yet" could be untrue.
    static func lastSaid(_ row: ConversationVoices.Row, today: String) -> String? {
        guard let day = row.lastDay else { return row.state == .alwaysOn ? nil : String(localized: "Has not spoken yet") }
        switch ConversationLedger.dayGap(from: day, to: today) {
        case 0: return String(localized: "Last: today")
        case 1: return String(localized: "Last: yesterday")
        default:
            guard let date = dayDate(day) else { return nil }
            let when = formatted(date, template: "dMMM")
            return String(localized: "Last: \(when)")
        }
    }

    /// The running pause: "Paused until Wed 24 Dec".
    static func pausedUntil(_ epoch: Int) -> String {
        let when = formatted(Date(timeIntervalSince1970: TimeInterval(epoch)), template: "EEEdMMM")
        return String(localized: "Paused until \(when)")
    }

    private static func formatted(_ date: Date, template: String) -> String {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    /// Noon of a day key in the local calendar, so no time zone moves it to the day before.
    private static func dayDate(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.gregorianForDayKeys.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}
