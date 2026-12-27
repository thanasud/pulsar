import Foundation
import StrandAnalytics
import WhoopStore

/// What each sport usually does to the next morning's Charge, read from the stored workouts and daily rows: the one
/// place that shapes `ActivityCostEngine`'s inputs, so the journal's list, the note after logging a workout and the
/// line on the workout's own page cannot disagree about a sport, on the iPhone or on Android (`activity.costs`, `activity.usual`).
public enum ActivityCostRead {
    /// Both sides are keyed by the calendar day in the wearer's own time zone, the one `DailyMetric.day` uses, so the
    /// engine's "next morning" is the day after the workout. The zone's offset is taken at each workout's own time,
    /// so a late session on the other side of a clock change stays on its day.
    public static func costs(workouts: [WorkoutRow], days: [DailyMetric],
                             timeZone: TimeZone = .current) -> [ActivityCost] {
        var activityDaysBySport: [String: Set<String>] = [:]
        for w in workouts {
            // The language-stable name: every unnamed activity in one "Activity" bucket, WHOOP's names spelled out.
            let sport = WorkoutSource.editableSport(w.sport)
            guard !sport.isEmpty else { continue }
            let offset = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(w.startTs)))
            activityDaysBySport[sport, default: []].insert(AnalyticsEngine.dayString(w.startTs, offsetSec: offset))
        }
        var recoveryByDay: [String: Double] = [:]
        for d in days {
            if let r = d.recovery { recoveryByDay[d.day] = r }
        }
        return ActivityCostEngine.evaluate(activityDaysBySport: activityDaysBySport, recoveryByDay: recoveryByDay)
    }

    /// The figure for one workout's sport that its page may state as "usually", or nil. Only what the engine itself
    /// calls `.solid`; and never for an activity without a name, whose sessions may be anything.
    public static func usual(sport: String, in costs: [ActivityCost]) -> ActivityCost? {
        let key = WorkoutSource.sportKey(sport)
        guard key != WorkoutSource.sportKey("detected"), key != WorkoutSource.sportKey("Other") else { return nil }
        return cost(of: sport, in: costs).flatMap { $0.confidence == .solid ? $0 : nil }
    }

    /// The sport's figure whatever its confidence, matched by the key that ignores case and spelling variants.
    public static func cost(of sport: String, in costs: [ActivityCost]) -> ActivityCost? {
        let key = WorkoutSource.sportKey(sport)
        return costs.first { WorkoutSource.sportKey($0.sport) == key }
    }
}
