import Foundation
import StrandAnalytics

/// A day of a week-long days goal, as its strip draws it.
enum GoalDayState: String {
    case met, missed, today, todayMet, future, rest, noData
}

/// How Today's goals card draws one goal, worked out once for both phones: the goal's own picture, what stands at the
/// two ends of it, the figure and the words beside it. A goal is a sum on its way, a value between a start and a target,
/// kept days or weeks, columns against a line, or a value held in a band. None of them is a share of a circle, so none is
/// drawn as a ring. The figure is nil while nothing is measured, and nothing the picture's ends already say is repeated
/// in the caption.
struct GoalTodayShape: Equatable, Encodable {
    enum Kind: String, Encodable {
        /// A track filled from its left end.
        case track
        /// The way from a start value to a target, with a dot at the latest reading and a tick per waypoint.
        case way
        /// Seven days, each with its weekday under it.
        case days
        /// The last finished weeks, oldest first.
        case weeks
        /// One column per day (or run) against a dashed target line.
        case columns
        /// A value held within a band.
        case band
    }

    let kind: Kind
    /// The goal's short name; nil where the host names it (a journal habit, a long-term goal's own title).
    var title: String?
    /// Filled part of a track or a way, 0…1; nil while nothing is measured.
    var fraction: Double?
    /// Pieces of a small count goal ("2 of 4" as two of four), nil for one continuous track.
    var segments: Int?
    /// Waypoints along a way, 0…1.
    var marks: [Double] = []
    /// `GoalDayState` per day, or `PeriodOutcome` per week.
    var states: [String] = []
    /// The weekday under each day.
    var labels: [String] = []
    /// A column's height as a share of the picture, nil without a reading, and whether it met the target.
    var columns: [Double?] = []
    var met: [Bool] = []
    /// The target line's height as a share of the picture.
    var line: Double?
    /// The band's edges and the latest reading along the picture, 0…1.
    var bandLow: Double?
    var bandHigh: Double?
    var latest: Double?
    /// What stands under the picture's left and right end.
    var start: String?
    var end: String?
    var figure: String?
    var caption: String?

    // MARK: Weekly and monthly goals

    init(_ s: PeriodGoalSnapshot) {
        let goal = s.goal, metric = goal.metric, r = s.result
        let isWeek = goal.period == .week
        switch metric.aggregation {
        case .hitDays where isWeek:
            kind = .days
            states = s.periodDays.indices.map { s.dayState(at: $0).rawValue }
            labels = s.periodDays.map(GoalFormat.weekdayInitial)
            // The strip has no right end to put the target at, so the figure carries it: "2 / 4 nights".
            figure = "\(GoalFormat.number(r.current, metric)) / \(GoalFormat.amount(r.target, metric))"
        case .average:
            kind = .columns
            setColumns(s.dayValues.enumerated().map { $0.offset <= s.todayIndex ? $0.element : nil },
                       target: r.target, higherIsBetter: true)
            if isWeek {
                labels = s.periodDays.map(GoalFormat.weekdayInitial)
            } else {
                start = s.periodDays.first.flatMap(Self.shortDate)
                end = s.periodDays.last.flatMap(Self.shortDate)
            }
            figure = s.state == .noData || columns.allSatisfy({ $0 == nil }) ? nil : GoalFormat.amount(r.current, metric)
        case .count, .sum, .hitDays:
            kind = .track
            fraction = min(1, max(0, r.fraction))
            let pieces = Int(r.target.rounded())
            segments = metric.aggregation != .sum && (2...10).contains(pieces) ? pieces : nil
            start = GoalFormat.number(0, metric)
            end = GoalFormat.amount(r.target, metric)
            figure = GoalFormat.amount(r.current, metric)
        }
        title = metric == .habitDays ? nil : GoalFormat.shortName(goal)
        caption = GoalFormat.remainingLine(s)
    }

    // MARK: Long-term goals

    /// A goal measured by kind has no picture beyond its share; nil where it has no share either.
    init?(_ s: GoalTrackingSnapshot) {
        if let reading = s.reading {
            self.init(reading, target: s.goal.target)
        } else if let share = s.displayProgress {
            self.init(share: share)
        } else {
            return nil
        }
    }

    init(share: Double) {
        kind = .track
        fraction = min(1, max(0, share))
        start = String(localized: "Start")
        end = String(localized: "Goal")
    }

    init(_ reading: GoalShapeReading, target goalTarget: Double?) {
        switch reading {
        case .sum(let d):
            kind = .track
            fraction = min(1, max(0, d.reading.fraction))
            start = "0"
            end = LongTermFormat.value(d.reading.target, d.metric)
            figure = LongTermFormat.value(d.reading.total, d.metric)
            caption = Self.toGo(d.reading.remaining, d.metric)
        case .target(let d):
            kind = .way
            fraction = min(1, max(0, d.progress))
            if let window = d.milestones, abs(d.target - d.baseline) > 1e-9 {
                marks = window.values.map { ($0 - d.baseline) / (d.target - d.baseline) }.filter { $0 > 0.001 && $0 < 0.999 }
            }
            start = LongTermFormat.value(d.baseline, d.metric)
            end = LongTermFormat.value(d.target, d.metric)
            figure = LongTermFormat.value(d.current, d.metric)
            // A single measurement carries its date, so a reading from last week is not passed off as today's.
            caption = Self.joined([d.progress < 1 ? Self.toGo(abs(d.target - d.current), d.metric) : nil,
                                   d.currentDate.map { String(localized: "Last measured \(LongTermFormat.shortDate($0))") }])
        case .best(let d):
            kind = .track
            fraction = d.reading.best == nil ? nil : d.reading.fraction.map { min(1, max(0, $0)) }
            start = "0"
            end = goalTarget.map { LongTermFormat.value($0, .longestDistance) }
            figure = d.reading.best.map { LongTermFormat.value($0, .longestDistance) }
            if let best = d.reading.best {
                caption = Self.joined([String(localized: "best since the start"),
                                       goalTarget.flatMap { $0 > best ? Self.toGo($0 - best, .longestDistance) : nil }])
            } else {
                caption = String(localized: "Nothing measured yet")
            }
        case .consistency(let d):
            kind = .weeks
            states = d.lastWeeks.map(\.rawValue)
            start = d.lastWeekStarts.first.flatMap(Self.shortDate)
            end = d.lastWeeks.count > 1 ? String(localized: "Last week") : nil
            figure = LongTermFormat.perWeek(d.weeklyTarget, d.weeklyMetric)
            let kept = d.lastWeeks.filter { $0 == .achieved }.count
            caption = Self.joined([LongTermFormat.dayBar(d.weeklyMetric, threshold: d.weeklyThreshold),
                                   d.lastWeeks.isEmpty ? nil
                                       : String(localized: "Reached in \(kept) of \(d.lastWeeks.count) weeks")])
        case .average(let d):
            kind = .columns
            setColumns(d.days, target: d.target, higherIsBetter: d.higherIsBetter)
            // A pace goal draws one column per run, every other average one per day up to today.
            let isPace = d.metric == .paceAverage
            if isPace {
                if d.days.count > 1 {
                    start = String(localized: "First run")
                    end = String(localized: "Latest run")
                }
            } else {
                start = String(localized: "\(max(0, d.days.count - 1)) days ago")
                end = String(localized: "Today")
            }
            figure = d.reading.mean.map { LongTermFormat.value($0, d.metric) }
            let basis = d.reading.mean != nil ? String(localized: "28-day average")
                : isPace ? String(localized: "average from two runs of 3 km")
                : String(localized: "Too few days with data to judge")
            caption = Self.joined([basis, String(localized: "target \(LongTermFormat.value(d.target, d.metric))")])
        case .maintain(let d):
            kind = .band
            if d.band > 0 {
                let low = d.center - 2 * d.band, span = 4 * d.band
                func along(_ v: Double) -> Double { min(1, max(0, (v - low) / span)) }
                bandLow = along(d.center - d.band)
                bandHigh = along(d.center + d.band)
                latest = d.reading.latest.map(along)
                start = LongTermFormat.value(low, d.metric)
                end = LongTermFormat.value(low + span, d.metric)
            }
            figure = d.reading.latest.map { LongTermFormat.value($0, d.metric) }
            let range = String(localized: "\(LongTermFormat.value(d.center, d.metric)) ± \(LongTermFormat.value(d.band, d.metric))")
            caption = d.reading.latest == nil ? Self.joined([String(localized: "Nothing measured yet"), range]) : range
        }
    }

    // MARK: Parts

    private mutating func setColumns(_ values: [Double?], target: Double, higherIsBetter: Bool) {
        let top = max(target * 1.25, (values.compactMap { $0 }.max() ?? 0) * 1.05, 0.0001)
        columns = values.map { $0.map { min(1, max(0.04, $0 / top)) } }
        met = values.map { value in value.map { higherIsBetter ? $0 >= target - 1e-9 : $0 <= target + 1e-9 } ?? false }
        line = min(1, max(0, target / top))
    }

    private static func toGo(_ amount: Double, _ metric: LongTermMetric) -> String? {
        amount > 1e-9 ? String(localized: "\(LongTermFormat.value(amount, metric)) to go") : nil
    }

    private static func joined(_ parts: [String?]) -> String? {
        let said = parts.compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: " · ")
    }

    private static func shortDate(_ day: String) -> String? {
        PeriodGoalTracker.date(day, calendar: TrainingPreferences.weekCalendar).map(LongTermFormat.shortDate)
    }
}

extension PeriodGoalSnapshot {
    /// The state one day of the period is drawn in: the strip on Apple and the core's shape read it here.
    func dayState(at index: Int) -> GoalDayState {
        let day = periodDays[index]
        let value = dayValues.indices.contains(index) ? dayValues[index] : nil
        let met = (value ?? 0) > 0
        if index == todayIndex { return met ? .todayMet : .today }
        if index > todayIndex { return restDays.contains(day) ? .rest : .future }
        if value == nil { return .noData }
        if met { return .met }
        return restDays.contains(day) ? .rest : .missed
    }
}

extension GoalActionOccurrence {
    /// A daily goal's chip: today's reading against the target where the goal has numbers, else its name.
    var chipText: String {
        guard let measured, let target = measuredTarget else { return action.title }
        switch action.requirement {
        case .steps:
            return "\(Int(measured.rounded()).formatted()) / \(Int(target.rounded()).formatted())"
        case .sleep:
            let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            return String(localized: "\(measured.formatted(style)) / \(target.formatted(style)) h")
        case .activeCalories:
            // Active energy is NOOP's own estimate from heart rate; it never reads like a measured count.
            return String(localized: "≈ \(Int(measured.rounded()).formatted()) / \(Int(target.rounded()).formatted()) kcal")
        case .workout:
            return String(localized: "\(Int(measured.rounded())) / \(Int(target.rounded())) min")
        case .manual, .journal:
            return action.title
        }
    }
}
