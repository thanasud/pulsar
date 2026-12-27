import Foundation
import StrandAnalytics
import StrandCore

/// The words of a score page showing a past day (`ScoreDay`). Compiled into the shared core too, so both phones say
/// the same. Dates, clock times and the figures themselves are formatted by the host, in the reader's own style.
enum ScoreDayText {
    static var previous: String { String(localized: "Previous day") }
    static var next: String { String(localized: "Next day") }
    static var pick: String { String(localized: "Choose a day") }
    static var chartTitle: String { String(localized: "The 14 days up to this one") }

    /// Under a chart or calendar whose days open.
    static var tapHint: String { String(localized: "Tap a day to open it.") }

    /// Under the drivers: a past day is judged by what was usual then, not by today's usual.
    static var comparedThen: String { String(localized: "Compared with what was usual for you at that time.") }
    /// A Charge without drivers: an imported one, with too few nights of its own before it.
    static var noDrivers: String { String(localized: "There were too few nights before this day to say what shaped it.") }

    static var whatAddedToIt: String { String(localized: "What added to it") }
    static var noWorkout: String {
        String(localized: "No workout on this day. Effort also counts everyday movement and heart rate through the day.")
    }

    static func missing(_ m: ScoreDay.Missing, kind: ScoreDay.Kind) -> String {
        switch (m, kind) {
        case (.nothing, _): return String(localized: "Nothing was recorded on this day.")
        case (.learning, _): return String(localized: "Your usual values were still being learned, so this day has no Charge.")
        case (.notScored, _): return String(localized: "The night was measured but never got a Charge.")
        case (.notMeasured, .charge): return String(localized: "The night before was not fully measured, so this day has no Charge.")
        case (.notMeasured, .effort): return String(localized: "No Effort was recorded on this day.")
        case (.notMeasured, .rest): return String(localized: "No night was recorded on this day.")
        }
    }

    /// The day's Effort against the range its own Charge allowed. The three figures come formatted from the host.
    static func effort(stored: Double, target: ClosedRange<Double>, value: String, low: String, high: String) -> String {
        if stored < target.lowerBound {
            return String(localized: "Effort was \(value), below that day's target of \(low) to \(high).")
        }
        if stored > target.upperBound {
            return String(localized: "Effort was \(value), above that day's target of \(low) to \(high).")
        }
        return String(localized: "Effort was \(value), inside that day's target of \(low) to \(high).")
    }

    static func factor(_ kind: ScoreDay.Factor.Kind) -> String {
        switch kind {
        case .need: return String(localized: "Hours against your need")
        case .efficiency: return String(localized: "Efficiency")
        case .steadiness: return String(localized: "Steadiness")
        case .restorative: return String(localized: "Restorative sleep")
        }
    }
}
