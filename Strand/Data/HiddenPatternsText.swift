import Foundation
import StrandCore
import WhoopStore

/// The words of the owner's hidden pattern list (memory coach plan 2026-12-12, package 5), one text for both phones
/// (Android reads it through the core op `coach.patterns`). It says what came after a factor compared with similar
/// days without it and how the days since judged the find; it never says why.
enum HiddenPatternsText {
    struct Row: Equatable, Encodable {
        let id: String
        let sentence: String
        let detail: String
        /// `confirmed`, `hypothesis`, `rejected` or `watching`.
        let state: String
        let stateLabel: String
        /// `knew`, `new` or nil.
        let reaction: String?
        /// Shown under a factor that is never suggested (a medication, the cycle, a feeling).
        let note: String?
    }

    struct Words: Equatable, Encodable {
        let title: String
        let toggle: String
        let toggleCaption: String
        let intro: String
        let empty: String
        let question: String
        let knew: String
        let new: String
        let footnote: String
        let rows: [Row]
    }

    /// `daysUntilSearch` is how many days of history the first search still needs (`HiddenPatterns.daysUntilFirstSearch`,
    /// the rule the search itself applies), so the empty card says what is missing; nil or 0 keeps the general line.
    static func words(_ stored: [HiddenPatternRow], reactions: [String: HiddenPatternsPass.Reaction],
                      daysUntilSearch: Int? = nil, name: (String) -> String) -> Words {
        Words(title: String(localized: "Hidden patterns"),
              toggle: String(localized: "Show hidden patterns"),
              toggleCaption: String(localized: "What the weekly search found in your own data. For testing: nothing of it reaches the coach yet."),
              intro: String(localized: "Each day with a factor is compared with the most similar day without it. A find counts only once the five occasions after it agree."),
              empty: (daysUntilSearch ?? 0) > 0
                ? String(localized: "Nothing found yet. The first search needs \(daysUntilSearch ?? 0) more days of history.")
                : String(localized: "Nothing found yet. The search runs once a week and needs a few months of days."),
              question: String(localized: "Did you know that already?"),
              knew: String(localized: "I knew"),
              new: String(localized: "New to me"),
              footnote: String(localized: "Patterns show what came with a factor, not what caused it."),
              rows: stored.map { row(for: $0, reaction: reactions[$0.id], name: name) })
    }

    static func row(for p: HiddenPatternRow, reaction: HiddenPatternsPass.Reaction?, name: (String) -> String) -> Row {
        let factor = factorName(p.feature, name: name)
        let outcome = outcomeName(p.outcome)
        let when = lagText(p.lag)
        let amount = amountText(p.outcome, abs(p.effect))
        let sentence: String
        if let condition = p.condition.map(conditionText) {
            sentence = p.effect >= 0
                ? String(localized: "\(condition): after \(factor) \(outcome) \(when) was higher, by about \(amount).")
                : String(localized: "\(condition): after \(factor) \(outcome) \(when) was lower, by about \(amount).")
        } else {
            sentence = p.effect >= 0
                ? String(localized: "After \(factor) \(outcome) \(when) was higher, by about \(amount).")
                : String(localized: "After \(factor) \(outcome) \(when) was lower, by about \(amount).")
        }
        let date = dayText(p.foundDay)
        let forward = forwardCount(p.forward)
        let detail: String
        let label: String
        switch p.state {
        case "confirmed":
            label = String(localized: "Holds up")
            detail = String(localized: "Found on \(date), and the five occasions since agreed. Based on \(p.pairs) of your days with it.")
        case "rejected":
            label = String(localized: "Did not hold up")
            detail = String(localized: "Found on \(date), but the five occasions since did not agree.")
        case "watching":
            label = String(localized: "Watching")
            detail = String(localized: "Not a pattern yet: not clear enough so far, from \(p.pairs) of your days.")
        default:
            label = String(localized: "Checking")
            detail = String(localized: "Found on \(date). \(forward) of the five occasions since have come.")
        }
        let note = p.suggestable ? nil : String(localized: "Counted as a known influence. The coach never suggests changing it.")
        let reactionText: String? = reaction.map { $0 == .knew ? "knew" : "new" }
        return Row(id: p.id, sentence: sentence, detail: detail, state: p.state, stateLabel: label,
                   reaction: reactionText, note: note)
    }

    static func factorName(_ feature: String, name: (String) -> String) -> String {
        switch feature {
        case HiddenPatternsPass.lateBedtime: return String(localized: "a later bedtime than usual")
        case HiddenPatternsPass.earlyBedtime: return String(localized: "an earlier bedtime than usual")
        case HiddenPatternsPass.hardDay: return String(localized: "a hard day")
        case HiddenPatternsPass.restDay: return String(localized: "a day without a workout")
        case HiddenPatternsPass.trainingStreak: return String(localized: "the third training day in a row")
        case HiddenPatternsPass.loadSpike: return String(localized: "a week much harder than the month before")
        case HiddenPatternsPass.lowSteps: return String(localized: "far fewer steps than usual")
        case HiddenPatternsPass.highSteps: return String(localized: "far more steps than usual")
        case HiddenPatternsPass.shortNight: return String(localized: "a short night")
        default: return "\u{201C}" + name(feature) + "\u{201D}"
        }
    }

    static func outcomeName(_ outcome: String) -> String {
        switch outcome {
        case "recovery": return String(localized: "your Charge")
        case "hrv": return String(localized: "your heart rate variability")
        case "rhr": return String(localized: "your resting heart rate")
        case "sleep_performance": return String(localized: "your sleep performance")
        case "sleep_minutes": return String(localized: "your sleep")
        case "deep_share": return String(localized: "your share of deep sleep")
        default: return outcome
        }
    }

    static func lagText(_ lag: Int) -> String {
        switch lag {
        case 1: return String(localized: "the next day")
        case 2: return String(localized: "two days later")
        default: return String(localized: "three days later")
        }
    }

    static func conditionText(_ condition: String) -> String {
        switch condition {
        case HiddenPatternsPass.freeEvening: return String(localized: "On Friday and Saturday evenings")
        case HiddenPatternsPass.shortNight: return String(localized: "After a short night")
        case HiddenPatternsPass.loadSpike: return String(localized: "In a hard week")
        default: return condition
        }
    }

    static func amountText(_ outcome: String, _ value: Double) -> String {
        let n = Int(value.rounded())
        switch outcome {
        case "hrv": return String(localized: "\(n) ms")
        case "rhr": return String(localized: "\(n) beats a minute")
        case "sleep_minutes": return String(localized: "\(n) minutes")
        default: return String(localized: "\(n) points")
        }
    }

    static func dayText(_ day: String) -> String {
        let parse = DateFormatter()
        parse.calendar = Calendar(identifier: .gregorian)
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: day) else { return day }
        let show = DateFormatter()
        show.locale = AppLanguage.activeLocale
        show.dateStyle = .medium
        show.timeStyle = .none
        return show.string(from: date)
    }

    static func forwardCount(_ json: String) -> Int {
        (try? JSONDecoder().decode([Double].self, from: Data(json.utf8)))?.count ?? 0
    }
}
