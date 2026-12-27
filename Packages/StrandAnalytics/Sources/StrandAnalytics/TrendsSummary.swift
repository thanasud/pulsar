import Foundation

/// What the Trends page states about one range, from one place: the points of the three score lines, their averages,
/// the headline's two halves, the weekly balance and the mornings after hard days. They come out of one `summarize`
/// call over one set of values, so no two of them can disagree.
///
/// The lines and averages are the scores the wearer knows from Today, 0 to 100. What is SAID about them is judged on
/// ranks: each value placed within the wearer's own last 90 days. Recovery is a percentage and Strain a log-compressed
/// load, so "60 against 60" means nothing; "Strain in your top quarter while Recovery is in your bottom quarter" does.
///
/// Strain grows until the day ends, so what is said about it ends with yesterday: its average, its comparison, the
/// headline, the balance. Its stretches are as long as the others and begin a day earlier. Only the line shows today.
///
/// Pure over day keys (`yyyy-MM-dd`), read from stored values, never stored itself. A missing day stays missing.
/// Analysis migration required: no.
public enum TrendsBand: String, Codable, Equatable, Sendable {
    case below, normal, above

    public init(rank: Double) {
        self = rank < TrendsRank.normalLow ? .below : rank > TrendsRank.normalHigh ? .above : .normal
    }
}

public enum TrendsRank {
    /// "Normal" is measured over the last 90 days up to and including today, whatever range is on screen.
    public static let referenceDays = 90
    /// Nothing is judged before the wearer has this many days with a value.
    public static let minimumReferenceDays = 28
    /// The middle half of the wearer's own days counts as normal.
    public static let normalLow = 25.0
    public static let normalHigh = 75.0

    /// Where `value` sits within an ascending `reference`, 0 to 100: values below it count fully, ties half.
    public static func percentile(_ value: Double, inSorted reference: [Double]) -> Double? {
        guard !reference.isEmpty else { return nil }
        let below = firstIndex(reference) { $0 >= value }
        let notAbove = firstIndex(reference) { $0 > value }
        return (Double(below) + Double(notAbove - below) / 2) / Double(reference.count) * 100
    }

    /// The ascending values of the `referenceDays` days ending at `today`.
    public static func reference(_ series: [String: Double], today: String) -> [Double] {
        let first = WeeklyDigestEngine.addDays(today, -(referenceDays - 1))
        return series.filter { $0.key >= first && $0.key <= today && $0.value.isFinite }.map(\.value).sorted()
    }

    /// The first index whose value satisfies `test` in an ascending array, by halving.
    private static func firstIndex(_ a: [Double], where test: (Double) -> Bool) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let mid = (lo + hi) / 2; if test(a[mid]) { hi = mid } else { lo = mid + 1 } }
        return lo
    }
}

/// The three scores by day, as stored.
public struct TrendsScores: Equatable, Sendable {
    public var charge: [String: Double]
    public var effort: [String: Double]
    public var rest: [String: Double]
    public init(charge: [String: Double] = [:], effort: [String: Double] = [:], rest: [String: Double] = [:]) {
        self.charge = charge; self.effort = effort; self.rest = rest
    }
    /// The first day any score was stored on.
    public var earliestDay: String? { [charge.keys.min(), effort.keys.min(), rest.keys.min()].compactMap { $0 }.min() }
}

/// One plotted point: the mean of the days from `firstDay` through `lastDay` that carry a value.
public struct TrendsPoint: Equatable, Sendable {
    public let firstDay: String
    public let lastDay: String
    public let charge: Double?
    public let effort: Double?
    public let rest: Double?
}

/// One score over the range.
public struct TrendsAverage: Equatable, Sendable {
    public let mean: Double
    /// Days of the range that carry a value.
    public let days: Int
    /// The mean of the equally long stretch before, when enough of it is there to compare with.
    public let before: Double?
}

/// How the range's Strain compares: with the equally long stretch before it, measured in the usual difference between
/// two such stretches, or, where there is no such history, by its own direction.
public enum TrendsLoad: String, Codable, Equatable, Sendable { case more, less, same, rising, falling, unclear, unknown }

/// Where the range's Recovery sits: against the last 90 days for a range that short, by its direction for a longer one
/// (measured against a part of itself a long range would always read as normal).
public enum TrendsRecovery: String, Codable, Equatable, Sendable { case below, normal, above, rising, falling, unclear, unknown }

/// Recovery on the mornings after the wearer's hardest days against the mornings after the others.
public struct TrendsNextMorning: Equatable, Sendable {
    public let hardDays: Int
    public let otherDays: Int
    public let afterHard: Double
    public let afterOther: Double
    /// Positive when Recovery was LOWER after the hardest days.
    public var drop: Double { afterOther - afterHard }
}

public enum TrendsBalanceZone: String, Codable, Equatable, Sendable { case harder, balanced, easier }

/// One calendar week of the balance: how far Strain's mean rank stood above Recovery's.
public struct TrendsBalanceWeek: Equatable, Sendable {
    public let firstDay: String
    public let lastDay: String
    /// -100 to 100; positive when Strain ranked higher than Recovery.
    public let gap: Double
    public var zone: TrendsBalanceZone { TrendsSummaryEngine.zone(gap: gap) }
}

public struct TrendsSummary: Equatable, Sendable {
    public let firstDay: String
    public let lastDay: String
    public let granularity: TrendLongView.Granularity
    /// Days with a Recovery in the last 90, and whether they are enough to say what is normal.
    public let referenceCount: Int
    public var hasReference: Bool { referenceCount >= TrendsRank.minimumReferenceDays }
    public let points: [TrendsPoint]
    public let charge: TrendsAverage?
    public let effort: TrendsAverage?
    public let rest: TrendsAverage?
    public let load: TrendsLoad
    public let recovery: TrendsRecovery
    public let nextMorning: TrendsNextMorning?
    public let balance: [TrendsBalanceWeek]
}

public enum TrendsSummaryEngine {
    /// Rank points Strain must lead or trail Recovery by before a week leaves "balanced". Set by the owner (Trends
    /// plan, Q19), not taken from a study.
    public static let balanceBand = 15.0
    /// The next-morning sentence needs this many days on each side.
    public static let nextMorningMinimum = 10
    /// The balance shows at least this many weeks, so a short range still has a path to read, and never more than a
    /// year of them.
    public static let minimumBalanceWeeks = 12
    public static let maximumBalanceWeeks = 53
    /// Days of a week that must carry both scores before the week is placed.
    static let minimumBalanceDays = 3

    public static func zone(gap: Double) -> TrendsBalanceZone {
        gap > balanceBand ? .harder : gap < -balanceBand ? .easier : .balanced
    }

    /// The first day of a range of `spanDays` days ending `today`; nil takes everything from the first stored day.
    public static func firstDay(spanDays: Int?, scores: TrendsScores, today: String) -> String {
        if let spanDays { return WeeklyDigestEngine.addDays(today, -(max(1, spanDays) - 1)) }
        return min(scores.earliestDay ?? today, today)
    }

    /// - Parameters:
    ///   - spanDays: the range's length; nil for the whole history.
    ///   - effortFromDayBefore: draws each day's Strain from the day before, so a load stands over the morning after
    ///     it. Only the line moves; averages, headline and balance stay on their own days.
    public static func summarize(_ scores: TrendsScores, spanDays: Int?, today: String, firstWeekday: Int = 2,
                                 effortFromDayBefore: Bool = false) -> TrendsSummary {
        let first = firstDay(spanDays: spanDays, scores: scores, today: today)
        let span = days(from: first, through: today)
        let granularity = TrendLongView.granularity(spanDays: span.count)

        let shifted = effortFromDayBefore
            ? Dictionary(uniqueKeysWithValues: scores.effort.map { (WeeklyDigestEngine.addDays($0.key, 1), $0.value) })
            : scores.effort
        let points = buckets(span, granularity: granularity, firstWeekday: firstWeekday).map { bucket in
            TrendsPoint(firstDay: bucket[0], lastDay: bucket[bucket.count - 1], charge: mean(scores.charge, bucket),
                        effort: mean(shifted, bucket), rest: mean(scores.rest, bucket))
        }

        // Only a range with a length has a stretch before it.
        let before = spanDays == nil ? [] : days(from: WeeklyDigestEngine.addDays(first, -span.count),
                                                 through: WeeklyDigestEngine.addDays(first, -1))
        func average(_ series: [String: Double], _ span: [String], _ before: [String]) -> TrendsAverage? {
            guard let now = mean(series, span) else { return nil }
            return TrendsAverage(mean: now, days: present(series, span).count,
                                 before: present(series, before).count >= TrendsChangeEngine.minimumDays(span: span.count)
                                    ? mean(series, before) : nil)
        }

        // Strain without the unfinished day: the same lengths, a day earlier. The whole history has no day to add.
        let yesterday = WeeklyDigestEngine.addDays(today, -1)
        var finished = scores
        finished.effort = scores.effort.filter { $0.key <= yesterday }
        let effortSpan = days(from: spanDays == nil ? first : WeeklyDigestEngine.addDays(first, -1), through: yesterday)
        let effort = average(finished.effort, effortSpan, before.map { WeeklyDigestEngine.addDays($0, -1) })

        let reference = TrendsRank.reference(scores.charge, today: today)
        let effortReference = TrendsRank.reference(finished.effort, today: yesterday)
        let trusted = reference.count >= TrendsRank.minimumReferenceDays

        return TrendsSummary(
            firstDay: first, lastDay: today, granularity: granularity, referenceCount: reference.count, points: points,
            charge: average(scores.charge, span, before), effort: effort, rest: average(scores.rest, span, before),
            load: trusted ? load(finished.effort, now: effort, span: span, first: effortSpan.first ?? first,
                                 granularity: granularity, firstWeekday: firstWeekday) : .unknown,
            recovery: trusted ? recovery(scores.charge, reference: reference, span: span, points: points) : .unknown,
            nextMorning: trusted ? nextMorning(charge: scores.charge, effort: scores.effort, today: today) : nil,
            balance: trusted && !effortReference.isEmpty
                ? balance(finished, chargeReference: reference, effortReference: effortReference, span: span.count,
                          through: yesterday, firstWeekday: firstWeekday) : [])
    }

    // MARK: - The headline's halves

    private static func load(_ effort: [String: Double], now: TrendsAverage?, span: [String], first: String,
                             granularity: TrendLongView.Granularity, firstWeekday: Int) -> TrendsLoad {
        guard let now else { return .unknown }
        if let before = now.before,
           let spread = TrendsChangeEngine.differenceSpread(TrendsChangeEngine.yearBlocks(effort, span: span.count, before: first)),
           spread > 0 {
            let line = TrendsChangeEngine.threshold * spread
            return now.mean - before > line ? .more : now.mean - before < -line ? .less : .same
        }
        switch direction(buckets(span, granularity: granularity, firstWeekday: firstWeekday).map { mean(effort, $0) }) {
        case .rising?: return .rising
        case .falling?: return .falling
        case .unclear?: return .unclear
        case nil: return .unknown
        }
    }

    private static func recovery(_ charge: [String: Double], reference: [Double], span: [String],
                                 points: [TrendsPoint]) -> TrendsRecovery {
        guard span.count > TrendsRank.referenceDays else {
            guard let rank = meanRank(charge, reference, span) else { return .unknown }
            switch TrendsBand(rank: rank) {
            case .below: return .below
            case .normal: return .normal
            case .above: return .above
            }
        }
        switch direction(points.map(\.charge)) {
        case .rising?: return .rising
        case .falling?: return .falling
        case .unclear?: return .unclear
        case nil: return .unknown
        }
    }

    private static func direction(_ values: [Double?]) -> SeriesDirection? { SeriesDirection.read(values.compactMap { $0 }) }

    // MARK: - Next morning and balance

    /// Recovery the morning after the hardest quarter of days against the morning after the others, over the year up
    /// to `today`. Nil until both sides hold `nextMorningMinimum` days. It says what the mornings were like, not why.
    public static func nextMorning(charge: [String: Double], effort: [String: Double], today: String) -> TrendsNextMorning? {
        let first = WeeklyDigestEngine.addDays(today, -364)
        var pairs: [(effort: Double, next: Double)] = []
        for (day, e) in effort where day >= first && day < today && e.isFinite {
            if let c = charge[WeeklyDigestEngine.addDays(day, 1)], c.isFinite { pairs.append((e, c)) }
        }
        guard pairs.count >= 2 * nextMorningMinimum else { return nil }
        let sorted = pairs.map(\.effort).sorted()
        let line = sorted[Int((Double(sorted.count - 1) * 0.75).rounded(.up))]
        let hard = pairs.filter { $0.effort >= line }.map(\.next), other = pairs.filter { $0.effort < line }.map(\.next)
        guard hard.count >= nextMorningMinimum, other.count >= nextMorningMinimum else { return nil }
        return TrendsNextMorning(hardDays: hard.count, otherDays: other.count,
                                 afterHard: hard.reduce(0, +) / Double(hard.count),
                                 afterOther: other.reduce(0, +) / Double(other.count))
    }

    /// The weeks up to `last`, the last day both scores are finished on.
    private static func balance(_ scores: TrendsScores, chargeReference: [Double], effortReference: [Double], span: Int,
                                through last: String, firstWeekday: Int) -> [TrendsBalanceWeek] {
        let weeks = min(max(minimumBalanceWeeks, (span + 6) / 7), maximumBalanceWeeks)
        let all = days(from: WeeklyDigestEngine.addDays(last, -7 * (weeks - 1)), through: last)
        guard let start = all.first.flatMap(TrendLongView.epochDay) else { return [] }
        let first = TrendLongView.dayKey(epoch: TrendLongView.weekStart(epoch: start, firstWeekday: firstWeekday))
        return buckets(days(from: first, through: last), granularity: .week, firstWeekday: firstWeekday).compactMap { week in
            let both = week.filter { scores.charge[$0]?.isFinite == true && scores.effort[$0]?.isFinite == true }
            guard both.count >= minimumBalanceDays, let c = meanRank(scores.charge, chargeReference, both),
                  let e = meanRank(scores.effort, effortReference, both) else { return nil }
            return TrendsBalanceWeek(firstDay: week[0], lastDay: week[week.count - 1], gap: e - c)
        }
    }

    // MARK: - Helpers

    /// Every day key from `first` through `last`, ascending.
    public static func days(from first: String, through last: String) -> [String] {
        guard let a = TrendLongView.epochDay(first), let b = TrendLongView.epochDay(last), a <= b else { return [] }
        return (a...b).map(TrendLongView.dayKey(epoch:))
    }

    /// The days of a range in the groups its line is drawn from.
    static func buckets(_ days: [String], granularity: TrendLongView.Granularity, firstWeekday: Int) -> [[String]] {
        func key(_ day: String) -> Int {
            guard let epoch = TrendLongView.epochDay(day) else { return 0 }
            switch granularity {
            case .day: return epoch
            case .week: return TrendLongView.weekStart(epoch: epoch, firstWeekday: firstWeekday)
            case .month: let c = TrendLongView.civil(epoch: epoch); return c.year * 12 + c.month
            }
        }
        var out: [[String]] = [], last: Int?
        for day in days {
            let k = key(day)
            if k == last { out[out.count - 1].append(day) } else { out.append([day]); last = k }
        }
        return out
    }

    static func present(_ series: [String: Double], _ days: [String]) -> [Double] {
        days.compactMap { series[$0] }.filter(\.isFinite)
    }

    static func mean(_ series: [String: Double], _ days: [String]) -> Double? {
        let values = present(series, days)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func meanRank(_ series: [String: Double], _ reference: [Double], _ days: [String]) -> Double? {
        let ranks = present(series, days).compactMap { TrendsRank.percentile($0, inSorted: reference) }
        return ranks.isEmpty ? nil : ranks.reduce(0, +) / Double(ranks.count)
    }
}
