import Foundation

/// The long view of Trends (wave 2, package W2-4): ranges past one year, the line drawn from weekly or monthly means
/// so two years read as a shape rather than a comb, and the jump to one date. Pure over day keys (`yyyy-MM-dd`), so
/// the iPhone and Android (ops `trends.window.buckets`, `trends.window.jump`) draw and jump the same way. Display
/// only: the means are taken on read and never stored. Analysis migration required: no.
public enum TrendLongView {
    /// How a line is drawn: every day, one mean per calendar week, or one per calendar month.
    public enum Granularity: String, Codable, Sendable, Equatable {
        case day, week, month
    }

    /// The two-year range, in days.
    public static let twoYearDays = 730
    /// From this span on a line is drawn from weekly means (three months).
    public static let weeklyFromDays = 90
    /// Past this span a line is drawn from monthly means (more than two years).
    public static let monthlyAfterDays = twoYearDays

    /// The granularity a line spanning `spanDays` is drawn at: every day under three months, weekly means up to two
    /// years, monthly means beyond.
    public static func granularity(spanDays: Int) -> Granularity {
        if spanDays < weeklyFromDays { return .day }
        return spanDays > monthlyAfterDays ? .month : .week
    }

    /// One drawn point: the mean of the readings in its week or month, dated at its first reading, and how many
    /// readings it rests on.
    public struct Bucket: Equatable, Sendable, Codable {
        public let day: String
        public let value: Double
        public let count: Int
        public init(day: String, value: Double, count: Int) { self.day = day; self.value = value; self.count = count }
    }

    /// The points grouped by `granularity`: `.day` keeps every reading as it is; `.week` groups by calendar week
    /// starting on `firstWeekday` (1 Sunday, 2 Monday); `.month` by calendar month. Unreadable day keys are left out.
    public static func buckets(_ points: [(day: String, value: Double)], granularity: Granularity,
                               firstWeekday: Int = 2) -> [Bucket] {
        let readable = points.compactMap { p -> (epoch: Int, day: String, value: Double)? in
            guard let e = epochDay(p.day), p.value.isFinite else { return nil }
            return (e, p.day, p.value)
        }
        if granularity == .day {
            return readable.sorted { $0.epoch < $1.epoch }.map { Bucket(day: $0.day, value: $0.value, count: 1) }
        }
        var groups: [Int: [(epoch: Int, day: String, value: Double)]] = [:]
        for p in readable {
            let key: Int
            switch granularity {
            case .week: key = weekStart(epoch: p.epoch, firstWeekday: firstWeekday)
            case .month:
                let c = civil(epoch: p.epoch)
                key = c.year * 12 + (c.month - 1)
            case .day: key = p.epoch
            }
            groups[key, default: []].append(p)
        }
        return groups.keys.sorted().compactMap { key in
            guard let g = groups[key], let first = g.min(by: { $0.epoch < $1.epoch }) else { return nil }
            return Bucket(day: first.day, value: g.map(\.value).reduce(0, +) / Double(g.count), count: g.count)
        }
    }

    /// The points of a range as a line. `spanDays` is the range's own length; nil (all history) takes the days the
    /// points actually span, first reading to `today`, so "All" over three years draws months and "All" over five
    /// weeks draws days.
    public static func line(_ points: [(day: String, value: Double)], today: String, spanDays: Int? = nil,
                            firstWeekday: Int = 2) -> (granularity: Granularity, buckets: [Bucket]) {
        let first = points.compactMap { epochDay($0.day) }.min()
        let span = spanDays ?? first.flatMap { f in epochDay(today).map { $0 - f + 1 } } ?? 0
        let g = granularity(spanDays: span)
        return (g, buckets(points, granularity: g, firstWeekday: firstWeekday))
    }

    /// Whether the two-year range is worth offering: the stored history reaches back further than one year.
    public static func offersTwoYears(earliestDay: String?, today: String) -> Bool {
        guard let e = earliestDay.flatMap(epochDay), let t = epochDay(today) else { return false }
        return t - e + 1 > 365
    }

    // MARK: Jump to a date

    /// The week step of the "Week by week" section that holds `day`: 0 for the week of `today`, -1 for the week
    /// before, and so on. Never later than this week and never earlier than the week of `earliestDay` when given.
    public static func weekOffset(to day: String, today: String, firstWeekday: Int,
                                  earliestDay: String? = nil) -> Int {
        guard let d = epochDay(day), let t = epochDay(today) else { return 0 }
        var target = min(d, t)
        if let e = earliestDay.flatMap(epochDay) { target = max(target, e) }
        let weeks = (weekStart(epoch: target, firstWeekday: firstWeekday)
                     - weekStart(epoch: t, firstWeekday: firstWeekday)) / 7
        return min(0, weeks)
    }

    // MARK: Day keys

    /// Days since 1970-01-01 for a `yyyy-MM-dd` key, nil when it is not one.
    public static func epochDay(_ key: String) -> Int? {
        let parts = key.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return daysFromCivil(year: y, month: m, day: d)
    }

    /// The `yyyy-MM-dd` key of an epoch day.
    public static func dayKey(epoch: Int) -> String {
        let c = civil(epoch: epoch)
        return String(format: "%04d-%02d-%02d", c.year, c.month, c.day)
    }

    /// The first day of the week holding `epoch`, as an epoch day. 1970-01-01 was a Thursday.
    static func weekStart(epoch: Int, firstWeekday: Int) -> Int {
        // Weekday 1 is Sunday as in `Calendar`.
        let weekday = ((epoch % 7) + 7 + 4) % 7 + 1
        let back = (weekday - (firstWeekday == 1 ? 1 : 2) + 7) % 7
        return epoch - back
    }

    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civil(epoch: Int) -> (year: Int, month: Int, day: Int) {
        let z = epoch + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}
