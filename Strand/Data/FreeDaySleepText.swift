import Foundation
import StrandAnalytics

/// The words of the card that compares nights before free days with nights before work days (`FreeDaySleep`).
/// Compiled into the shared core too, so both phones say the same. Clock times stay with the host.
enum FreeDaySleepText {
    static var title: String { String(localized: "Free days and work days") }
    static var freeDays: String { String(localized: "Free days") }
    static var workDays: String { String(localized: "Work days") }
    static var editTitle: String { String(localized: "Your free days") }
    static var editNote: String { String(localized: "Pick the days you can sleep in. A night counts for the day you wake up on.") }
    static var measured: String { String(localized: "Compared at the middle of the night, halfway between falling asleep and waking up.") }

    static func headline(_ c: FreeDaySleep.Comparison) -> String {
        if c.isSameTime { return String(localized: "You sleep at about the same time on free days and work days.") }
        let time = MomentumBuilder.durationText(abs(c.shiftMin))
        return c.shiftMin > 0 ? String(localized: "On free days you sleep \(time) later.")
                              : String(localized: "On free days you sleep \(time) earlier.")
    }

    static func basis(_ s: FreeDaySleep.Summary) -> String {
        String(localized: "Nights in the last 12 weeks: \(s.freeNights) before free days, \(s.workNights) before work days.")
    }

    /// Shown in place of the comparison to someone who chose their own free days, so the choice stays in reach.
    static func waiting(_ s: FreeDaySleep.Summary) -> String {
        min(s.freeNights, s.workNights) < FreeDaySleep.minimumNights
            ? String(localized: "This shows once there are four nights before free days and four before work days.")
            : String(localized: "Your nights start at very different times, so there is nothing to compare yet.")
    }

    static func range(_ from: String, _ to: String) -> String { String(localized: "Asleep from \(from) to \(to)") }

    /// Hidden while there is nothing to compare, unless the wearer already chose their own free days.
    static func isShown(_ s: FreeDaySleep.Summary, stored: String?) -> Bool {
        s.comparison != nil || FreeDaySleep.weekdays(stored: stored) != FreeDaySleep.defaultWeekdays
    }
}
