import Foundation
import StrandAnalytics

/// The one quiet goals line on Today (Forge round 2026-12-17, decision 2): the goal that needs a look first, as
/// every small goal surface picks it (`GoalSpotlight`), with how far it got; today's daily goals when no other goal
/// needs a look. A tap opens Goals. One text for both phones: the iPhone reads `text`, Android reads the line the
/// core puts on `goals.snapshot` (`CoreGoals.Output.todayLine`), worded here.
enum GoalTodayLine {
    /// The line, or nil without a goal to show.
    static func text(_ spot: GoalSpotlight) -> String? {
        if let first = spot.rows.first {
            switch first {
            case .period(let s, _):
                let name = GoalFormat.shortName(s.goal)
                if s.result.state == .noData || s.result.state == .protected {
                    return "\(name) · \(GoalFormat.remainingLine(s))"
                }
                let metric = s.goal.metric
                let current = GoalFormat.amount(s.result.current, metric)
                let target = GoalFormat.amount(s.result.target, metric)
                let progress = String(localized: "\(current) / \(target)")
                return s.goal.period == .week
                    ? String(localized: "\(name) · \(progress) this week")
                    : String(localized: "\(name) · \(progress) this month")
            case .longTerm(let s, _):
                let title = s.goal.title
                switch s.reading {
                case .average(let data):
                    guard let mean = data.reading.mean else { return title }
                    let summary = String(localized: "28-day average")
                    let progress = values(mean, data.target, metric: data.metric)
                    return "\(title)\n\(summary): \(progress)"
                case .sum(let data):
                    return "\(title)\n\(values(data.reading.total, data.reading.target, metric: data.metric))"
                case .target(let data):
                    guard !data.isProvisional else { return title }
                    return "\(title)\n\(values(data.current, data.target, metric: data.metric))"
                default:
                    guard let fraction = s.progressFraction else { return title }
                    return "\(title)\n\(percent(fraction))"
                }
            }
        }
        guard spot.dailyTotal > 0 else { return nil }
        return String(localized: "Today's goals: \(spot.dailyDone) of \(spot.dailyTotal) done")
    }

    private static func values(_ current: Double, _ target: Double, metric: LongTermMetric) -> String {
        String(localized: "\(LongTermFormat.value(current, metric)) / \(LongTermFormat.value(target, metric))")
    }

    /// A share as "40 %" in the app's language.
    static func percent(_ fraction: Double) -> String {
        (min(max(fraction, 0), 9.99)).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))
    }
}
