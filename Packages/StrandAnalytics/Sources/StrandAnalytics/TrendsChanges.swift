import Foundation

/// Which measures moved further over a range than they usually do, for "What changed" on the Trends page.
///
/// Each measure's mean is compared with the equally long stretch before it AND with the mean of the year before the
/// range, each move measured in the spread of its own kind: differences between neighbouring stretches for the first,
/// distances of the stretches from their mean for the second. (Using the spread of the means for a DIFFERENCE would be
/// too small by about √2 and would list every second ordinary month.) A move counts past `threshold` spreads, the
/// stronger comparison is kept, the strongest rows come first. Nothing listed is an answer, not a failure: everything
/// stayed within what is usual.
///
/// Pure over stored values. Analysis migration required: no.
public enum TrendsChangeEngine {
    /// The most rows "What changed" shows.
    public static let limit = 3
    /// How many usual spreads a move must exceed. With this many measures against two baselines, one spread would list
    /// noise every time; two is about one ordinary stretch in twenty per comparison. A display choice, not a finding.
    public static let threshold = 2.0
    /// Earlier stretches needed before a spread is trusted.
    static let minimumBlocks = 4

    /// One measure's daily values.
    public struct Series: Equatable, Sendable {
        public let key: String
        public let source: String
        public let values: [String: Double]
        /// A measure taken now and then (a weigh-in): one value stands for a stretch.
        public let sparse: Bool
        /// A count that grows until the day ends (steps): its stretches end with yesterday, as long as the others.
        public let growsOverDay: Bool
        public init(key: String, source: String, values: [String: Double], sparse: Bool = false, growsOverDay: Bool = false) {
            self.key = key; self.source = source; self.values = values; self.sparse = sparse; self.growsOverDay = growsOverDay
        }
    }

    public enum Baseline: String, Codable, Equatable, Sendable { case before, year }

    /// A measure over the range, with what it is compared with.
    public struct Row: Equatable, Sendable {
        public let key: String
        public let source: String
        public let now: Double
        /// Values the mean of the range rests on.
        public let readings: Int
        /// The mean of the equally long stretch before; nil with too few values there.
        public let before: Double?
        /// Set when the move is beyond the usual: what it is measured against, and by how many spreads.
        public let notable: Notable?
        /// The means of the earlier stretches, oldest first, ending with the range.
        public let history: [Double]
        /// Whether there was enough earlier data to say what is usual.
        public let judged: Bool
    }

    public struct Notable: Equatable, Sendable {
        public let baseline: Baseline
        public let reference: Double
        public let strength: Double
    }

    /// Every measure that has values in the range, in the order given.
    public static func rows(_ series: [Series], spanDays: Int, today: String) -> [Row] {
        series.compactMap { row($0, span: max(1, spanDays), today: today) }
    }

    /// The rows "What changed" shows: the notable ones, strongest first, at most `limit`.
    public static func notable(_ rows: [Row], limit: Int = limit) -> [Row] {
        Array(rows.filter { $0.notable != nil }
            .sorted { ($0.notable?.strength ?? 0) > ($1.notable?.strength ?? 0) }.prefix(limit))
    }

    static func row(_ series: Series, span: Int, today: String) -> Row? {
        let today = series.growsOverDay ? WeeklyDigestEngine.addDays(today, -1) : today
        let first = WeeklyDigestEngine.addDays(today, -(span - 1))
        let minimum = series.sparse ? 1 : minimumDays(span: span)
        let inRange = values(series.values, from: first, through: today)
        guard inRange.count >= minimum else { return nil }
        let now = average(inRange)
        let earlier = values(series.values, from: WeeklyDigestEngine.addDays(first, -span),
                             through: WeeklyDigestEngine.addDays(first, -1))
        let before = earlier.count >= minimum ? average(earlier) : nil

        let blocks = yearBlocks(series.values, span: span, before: first, sparse: series.sparse)
        var best: Notable?
        if blocks.count >= minimumBlocks {
            if let before, let s = differenceSpread(blocks), s > 0, abs(now - before) > threshold * s {
                best = Notable(baseline: .before, reference: before, strength: abs(now - before) / s)
            }
            let year = average(blocks)
            if let s = sampleSD(blocks), s > 0, abs(now - year) > threshold * s, abs(now - year) / s > (best?.strength ?? 0) {
                best = Notable(baseline: .year, reference: year, strength: abs(now - year) / s)
            }
        }
        return Row(key: series.key, source: series.source, now: now, readings: inRange.count, before: before,
                   notable: best, history: blocks + [now], judged: blocks.count >= minimumBlocks)
    }

    /// Fewest values a stretch needs before its mean is used: three in a week, a quarter of the days up to seven.
    static func minimumDays(span: Int) -> Int { min(7, max(3, span / 4)) }

    /// Back-to-back stretches over the year before `before`, oldest first, each as long as the range (a quarter at
    /// most, so a year still has four).
    static func yearBlocks(_ series: [String: Double], span: Int, before: String, sparse: Bool = false) -> [Double] {
        let length = min(span, 91)
        let minimum = sparse ? 1 : minimumDays(span: length)
        // One pass over the values instead of one per stretch.
        guard let end = TrendLongView.epochDay(before) else { return [] }
        let count = 364 / length
        var sums = [Double](repeating: 0, count: count), counts = [Int](repeating: 0, count: count)
        let first = TrendLongView.dayKey(epoch: end - count * length)
        for (day, value) in series where day >= first && day < before && value.isFinite {
            guard let epoch = TrendLongView.epochDay(day) else { continue }
            let block = (end - 1 - epoch) / length
            guard block >= 0, block < count else { continue }
            sums[block] += value; counts[block] += 1
        }
        return (0..<count).reversed().compactMap { counts[$0] >= minimum ? sums[$0] / Double(counts[$0]) : nil }
    }

    /// How much one stretch usually differs from the one before it.
    static func differenceSpread(_ blocks: [Double]) -> Double? {
        blocks.count < 2 ? nil : sampleSD(zip(blocks.dropFirst(), blocks).map { $0 - $1 })
    }

    static func sampleSD(_ values: [Double]) -> Double? {
        guard values.count >= 3 else { return nil }
        let mean = average(values)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)).squareRoot()
    }

    private static func average(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    private static func values(_ series: [String: Double], from first: String, through last: String) -> [Double] {
        series.filter { $0.key >= first && $0.key <= last && $0.value.isFinite }.map(\.value)
    }
}
