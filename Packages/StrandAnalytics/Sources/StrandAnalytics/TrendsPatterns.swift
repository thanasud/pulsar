import Foundation

/// The slower reads of the Trends page: the weekday profile, the twelve months of the slow values, and the events the
/// score lines are marked with. Pure over stored values. Analysis migration required: no.
public struct TrendsWeekdays: Equatable, Sendable {
    /// Mean per weekday, Monday first. Nil for a weekday without enough values.
    public let means: [Double?]
    /// The fewest values any shown weekday rests on.
    public let fewest: Int
    public let firstDay: String
    public let lastDay: String
    /// Index (0 is Monday) of the highest and the lowest weekday; nil until every weekday has a mean.
    public let highest: Int?
    public let lowest: Int?
}

/// One calendar month of a slow value.
public struct TrendsMonth: Equatable, Sendable {
    /// `yyyy-MM`.
    public let month: String
    public let mean: Double?
}

/// An event the lines are marked with. The order is the priority when there is not room for all: a new sensor or a gap
/// changes what the line itself is made of.
public enum TrendsMarkerKind: Int, Codable, Comparable, Sendable, CaseIterable {
    case strapChange = 0, sick, gap, timeZone, travel, alcohol
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct TrendsMarker: Equatable, Sendable {
    public let kind: TrendsMarkerKind
    public let firstDay: String
    /// The last day of a stretch; the same day for a single one.
    public let lastDay: String
    /// A name the wearer gave, such as the strap's.
    public let detail: String?
    public init(kind: TrendsMarkerKind, firstDay: String, lastDay: String? = nil, detail: String? = nil) {
        self.kind = kind; self.firstDay = firstDay; self.lastDay = lastDay ?? firstDay; self.detail = detail
    }
}

public enum TrendsPatternEngine {
    /// A weekday profile needs twelve weeks: from one week it is seven single days.
    public static let minimumDays = 84
    /// Fewest values behind each weekday's mean.
    public static let minimumPerWeekday = 4
    /// Markers with a name on the chart; the others show while reading a point.
    public static let namedMarkers = 3
    /// This many days in a row without a value read as a gap.
    public static let minimumGapDays = 3

    /// The profile over the range, never less than twelve weeks.
    public static func weekdays(_ series: [String: Double], spanDays: Int?, today: String) -> TrendsWeekdays {
        let first = spanDays.map { WeeklyDigestEngine.addDays(today, -(max($0, minimumDays) - 1)) }
            ?? min(series.keys.min() ?? today, WeeklyDigestEngine.addDays(today, -(minimumDays - 1)))
        var sums = [Double](repeating: 0, count: 7), counts = [Int](repeating: 0, count: 7)
        for (day, value) in series where day >= first && day <= today && value.isFinite {
            guard let epoch = TrendLongView.epochDay(day) else { continue }
            let monday = epoch - TrendLongView.weekStart(epoch: epoch, firstWeekday: 2)
            sums[monday] += value; counts[monday] += 1
        }
        let means = (0..<7).map { counts[$0] >= minimumPerWeekday ? sums[$0] / Double(counts[$0]) : nil }
        let known = means.compactMap { $0 }
        let full = known.count == 7 && known.max() != known.min()
        return TrendsWeekdays(means: means, fewest: counts.filter { $0 >= minimumPerWeekday }.min() ?? 0,
                              firstDay: first, lastDay: today,
                              highest: full ? means.firstIndex { $0 == known.max() } : nil,
                              lowest: full ? means.firstIndex { $0 == known.min() } : nil)
    }

    /// The means of the twelve calendar months ending with the month of `today`, oldest first. A month without a value
    /// stays empty.
    public static func months(_ series: [String: Double], today: String) -> [TrendsMonth] {
        guard let epoch = TrendLongView.epochDay(today) else { return [] }
        var sums: [String: (total: Double, count: Int)] = [:]
        for (day, value) in series where value.isFinite && day <= today {
            sums[String(day.prefix(7)), default: (0, 0)].total += value
            sums[String(day.prefix(7)), default: (0, 0)].count += 1
        }
        let c = TrendLongView.civil(epoch: epoch)
        return (0..<12).reversed().map { back in
            let index = c.year * 12 + c.month - 1 - back
            let key = String(format: "%04d-%02d", index / 12, index % 12 + 1)
            return TrendsMonth(month: key, mean: sums[key].map { $0.total / Double($0.count) })
        }
    }

    /// Stretches of `minimumGapDays` or more days without any value between `first` and `last`.
    public static func gaps(_ days: Set<String>, from first: String, through last: String) -> [TrendsMarker] {
        stretches(TrendsSummaryEngine.days(from: first, through: last).filter { !days.contains($0) }, kind: .gap)
            .filter { (TrendLongView.epochDay($0.lastDay) ?? 0) - (TrendLongView.epochDay($0.firstDay) ?? 0) + 1 >= minimumGapDays }
    }

    /// Days in a row folded into one marker each.
    public static func stretches(_ days: [String], kind: TrendsMarkerKind) -> [TrendsMarker] {
        var out: [TrendsMarker] = []
        for day in Set(days).sorted() {
            if let last = out.last, WeeklyDigestEngine.addDays(last.lastDay, 1) == day {
                out[out.count - 1] = TrendsMarker(kind: kind, firstDay: last.firstDay, lastDay: day)
            } else {
                out.append(TrendsMarker(kind: kind, firstDay: day))
            }
        }
        return out
    }

    /// The markers that touch the range, oldest first, and which of them carry a name: by kind, then the newest.
    public static func shown(_ markers: [TrendsMarker], from first: String,
                             through last: String) -> [(marker: TrendsMarker, named: Bool)] {
        let inside = markers.filter { $0.lastDay >= first && $0.firstDay <= last }
        let named = inside.sorted { $0.kind != $1.kind ? $0.kind < $1.kind : $0.firstDay > $1.firstDay }.prefix(namedMarkers)
        return inside.sorted { ($0.firstDay, $0.kind.rawValue) < ($1.firstDay, $1.kind.rawValue) }
            .map { ($0, named.contains($0)) }
    }
}
