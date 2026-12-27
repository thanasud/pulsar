import Foundation

/// Patterns the wearer is not aware of (plan 2026-12-12, package 5): which factors of a day are followed by a
/// different morning, compared like with like, corrected over the whole family of tests and then held to account by
/// the occasions that came after the find.
///
/// How one test works. A factor (an answer in the journal, a late bedtime, a third hard day running) on day d, an
/// outcome on day d + lag (the journal's convention: the night after day d ends on d + 1). Each day with the factor
/// is paired with the most similar day without it (`SimilarDays` over the morning it started from: Charge, HRV,
/// resting heart rate, sleep, the load the day before, weekday or weekend), and the outcome difference of every pair
/// is tested against zero (Student's t). The comparison under equals is what keeps "you drink after bad days" from
/// reading as "drinking makes bad days".
///
/// What a find has to clear:
///   - enough pairs (`minimumPairs`) and a difference of at least `minimumEffect` of the outcome's own spread;
///   - Benjamini-Hochberg at `SignificanceRule.fdrQ` over every test of the run (factors, outcomes, lags,
///     conditions), so searching more does not find more by chance;
///   - not the reverse: when the morning BEFORE the factor (lag 0) already differs as much in the same direction,
///     the factor followed the state rather than caused it, and the find is dropped;
///   - not definitional (`blocked`).
/// Then it is only a hypothesis. The search runs again at every `cutoffStep` days of history; a hypothesis is dated
/// by the first run that found it, and the next `confirmationOccasions` days with the factor after that date decide
/// (`judge`).
public enum HiddenPatterns {
    public static let minimumPairs = 8
    /// The false-discovery rate a test must clear to become a hypothesis. Measured on synthetic histories: at 0.10 a
    /// pure-noise history ends with a confirmed find about once in thirty; at 0.25 ten times in thirty, which is why
    /// the looser level only ever lists a test as watched (`watching`) and never lets it be confirmed.
    public static let entryQ = SignificanceRule.fdrQ
    /// The looser level of the watch list.
    public static let watchQ = 0.25
    /// The smallest effect worth saying: a quarter of the outcome's typical spread (MAD × 1.4826).
    public static let minimumEffect = 0.25
    /// A reverse effect at least this share of the forward one, in the same direction, drops the find.
    public static let reverseShare = 0.6
    /// The farthest a control day may be from its pair (`SimilarDays.distance`).
    public static let maximumMatchDistance = 1.5
    public static let lags = [1, 2, 3]
    public static let confirmationOccasions = 5
    /// The one-sided level the occasions after a find must reach on their own.
    public static let confirmationP = 0.10
    /// The history the first search needs, and the step between later searches.
    public static let firstCutoffDays = 120
    public static let cutoffStep = 28

    /// The days of history still missing before the first search can run, 0 once it can: the rule `findings` applies,
    /// so a "not yet" line and the search itself never disagree.
    public static func daysUntilFirstSearch(historyDays: Int) -> Int { max(0, firstCutoffDays + 1 - historyDays) }

    public struct Input: Sendable {
        /// Every calendar day of the range, ascending and without gaps.
        public var days: [String] = []
        /// Factor → day → present (true) or absent (false). A day missing from the map is unknown.
        public var features: [String: [String: Bool]] = [:]
        /// Outcome → day → value.
        public var outcomes: [String: [String: Double]] = [:]
        /// Day → the morning it started from, in the order of `contextDimensions`.
        public var context: [String: [Double?]] = [:]
        public var contextDimensions: [SimilarDays.Dimension] = []
        /// Condition → the days it holds on. A test under a condition only uses factor days where it holds.
        public var conditions: [String: Set<String>] = [:]
        /// Day → group; a control must be in its factor day's group (weekday with weekday, weekend with weekend).
        public var group: [String: Int] = [:]
        /// "factor|outcome" pairs that are true by definition.
        public var blocked: Set<String> = []
        public init() {}
    }

    public struct Test: Equatable, Sendable {
        public let feature: String
        public let outcome: String
        public let lag: Int
        public let condition: String?
        /// Mean outcome difference, factor day minus its control, in the outcome's own unit.
        public let effect: Double
        /// The same in spreads of the outcome.
        public let standardized: Double
        public let pairs: Int
        public let pValue: Double
        /// The same comparison on the morning before (lag 0), in the outcome's unit; nil without enough pairs.
        public let reverse: Double?

        public init(feature: String, outcome: String, lag: Int, condition: String?, effect: Double,
                    standardized: Double, pairs: Int, pValue: Double, reverse: Double?) {
            self.feature = feature; self.outcome = outcome; self.lag = lag; self.condition = condition
            self.effect = effect; self.standardized = standardized; self.pairs = pairs; self.pValue = pValue
            self.reverse = reverse
        }

        public var id: String { [feature, outcome, String(lag), condition ?? ""].joined(separator: "|") }
    }

    public enum State: String, Sendable, Equatable {
        case hypothesis, confirmed, rejected
        /// Below the bar of a hypothesis, clear only at `watchQ` on the whole history: shown to the owner as "not a
        /// pattern yet", never confirmed, never the ground for a suggestion.
        case watching
    }

    public struct Finding: Equatable, Sendable {
        public let test: Test
        /// The last day of history the first search that found it read.
        public let foundDay: String
        /// The outcome differences of the factor days after `foundDay`, each against its own control, in order.
        public let forward: [Double]
        public let state: State

        public init(test: Test, foundDay: String, forward: [Double], state: State) {
            self.test = test; self.foundDay = foundDay; self.forward = forward; self.state = state
        }

        public var occasions: Int { forward.count }
        public var agreeing: Int { forward.filter { $0 * test.effect > 0 }.count }
    }

    /// The verdict of the occasions after the find: open until there are `confirmationOccasions`; then confirmed
    /// when their differences, tested on their own, still point the find's way (one-sided Student's t at
    /// `confirmationP`), rejected otherwise. Measured on synthetic histories (`HiddenPatternsTests`): a find made in
    /// pure noise is confirmed about one time in fourteen, a real effect of half the outcome's spread nine times in
    /// fifteen and one of three quarters fourteen in fifteen. Counting agreeing signs (four of five) confirmed noise
    /// four times in fourteen, which is why the size of the differences counts and not only their sign.
    public static func judge(_ test: Test, forward: [Double]) -> State {
        guard forward.count >= confirmationOccasions else { return .hypothesis }
        let n = Double(forward.count)
        let direction: Double = test.effect >= 0 ? 1 : -1
        let mean = forward.reduce(0, +) / n * direction
        guard mean > 0 else { return .rejected }
        let variance = forward.reduce(0) { $0 + ($1 * direction - mean) * ($1 * direction - mean) } / (n - 1)
        guard variance > 0 else { return .confirmed }
        let t = mean / (variance / n).squareRoot()
        return StudentT.twoSidedP(t: t, df: n - 1) / 2 <= confirmationP ? .confirmed : .rejected
    }

    // MARK: - Search

    /// Every test of the run that clears the bar, on the days up to `cutoff` (index into `input.days`, inclusive).
    public static func search(_ input: Input, cutoff: Int? = nil, q: Double = entryQ) -> [Test] {
        search(Indexed(input), cutoff: cutoff, q: q)
    }

    static func search(_ index: Indexed, cutoff: Int?, q: Double = entryQ) -> [Test] {
        let input = index.input
        let last = min(cutoff ?? input.days.count - 1, input.days.count - 1)
        var tests: [Test] = []
        let conditionNames: [String?] = [nil] + input.conditions.keys.sorted()
        for feature in input.features.keys.sorted() {
            for outcome in input.outcomes.keys.sorted() where !input.blocked.contains(feature + "|" + outcome) {
                for condition in conditionNames where condition != feature {
                    for lag in lags {
                        guard let result = index.compare(feature: feature, outcome: outcome, lag: lag,
                                                         condition: condition, last: last) else { continue }
                        tests.append(result)
                    }
                }
            }
        }
        let eligible = tests.indices.filter { tests[$0].pairs >= minimumPairs }
        let decided = SignificanceRule.benjaminiHochberg(eligible.map { tests[$0].pValue }, q: q)
        var clear = Array(repeating: false, count: tests.count)
        for (k, i) in eligible.enumerated() { clear[i] = decided[k] }
        var best: [String: Test] = [:]
        for (test, isClear) in zip(tests, clear) where isClear {
            guard abs(test.standardized) >= minimumEffect else { continue }
            if let reverse = test.reverse, reverse * test.effect > 0, abs(reverse) >= reverseShare * abs(test.effect) {
                continue
            }
            // One lag per factor, outcome and condition: the clearest.
            let key = [test.feature, test.outcome, test.condition ?? ""].joined(separator: "|")
            if let held = best[key], held.pValue <= test.pValue { continue }
            best[key] = test
        }
        return best.values.sorted { ($0.pValue, $0.id) < ($1.pValue, $1.id) }
    }

    /// The hypotheses with their date and their forward record: the search at every cutoff, each find dated by the
    /// first cutoff that made it, then judged by the factor days after that date.
    public static func findings(_ input: Input) -> [Finding] {
        guard daysUntilFirstSearch(historyDays: input.days.count) == 0 else { return [] }
        let index = Indexed(input)
        // Keyed by factor, outcome and condition, not by the test id that carries the lag: a later cutoff preferring
        // another lag of the same relation must not make it a second hypothesis with a second chance (review B3).
        var first: [String: (test: Test, cutoff: Int)] = [:]
        var held: Set<String> = []
        var cutoff = firstCutoffDays - 1
        while true {
            let found = search(index, cutoff: cutoff)
            for test in found where first[relationKey(test)] == nil { first[relationKey(test)] = (test, cutoff) }
            if cutoff == input.days.count - 1 { held = Set(found.map(relationKey)); break }
            cutoff = min(cutoff + cutoffStep, input.days.count - 1)
        }
        return first.values.map { found -> Finding in
            let diffs = index.forward(found.test, after: found.cutoff)
            var state = judge(found.test, forward: diffs)
            // Many looks, one per cutoff, each corrected only within itself: a find is confirmed only while the search
            // over the whole history still makes it, so a chance find of one early look cannot stand (review B7).
            if state == .confirmed, !held.contains(relationKey(found.test)) { state = .hypothesis }
            return Finding(test: found.test, foundDay: input.days[found.cutoff], forward: diffs, state: state)
        }
        .sorted { ($0.foundDay, $0.test.pValue, $0.test.id) < ($1.foundDay, $1.test.pValue, $1.test.id) }
    }

    static func relationKey(_ test: Test) -> String {
        [test.feature, test.outcome, test.condition ?? ""].joined(separator: "|")
    }

    /// The hypotheses of `findings` plus the watch list: tests clear at `watchQ` on the whole history that no
    /// search made a hypothesis, dated by the last day.
    public static func findingsAndWatchList(_ input: Input) -> [Finding] {
        let found = findings(input)
        guard let last = input.days.last else { return found }
        let held = Set(found.map { [$0.test.feature, $0.test.outcome, $0.test.condition ?? ""].joined(separator: "|") })
        let watched = search(input, q: watchQ).filter {
            !held.contains([$0.feature, $0.outcome, $0.condition ?? ""].joined(separator: "|"))
        }
        return found + watched.map { Finding(test: $0, foundDay: last, forward: [], state: .watching) }
    }

    // MARK: - The work

    /// The input turned into arrays by day position once, so the thousands of tests of a run (and the searches at
    /// every cutoff) read by index instead of by day key: on the owner's 2084 days this took the dated search from
    /// 88 seconds to a few in a debug build.
    struct Indexed {
        let input: Input
        let count: Int
        /// Per day, the other days of its group by distance (closest first, within `maximumMatchDistance`).
        let near: [[Int]]
        let spreadOf: [String: Double]
        /// Feature → per day present, absent or unknown.
        let features: [String: [Bool?]]
        /// Feature → the days it is present on, ascending.
        let present: [String: [Int]]
        let outcomes: [String: [Double?]]
        let conditions: [String: [Bool]]

        init(_ input: Input) {
            self.input = input
            let count = input.days.count
            self.count = count
            let group = input.days.map { input.group[$0] }
            let rows: [SimilarDays.Row?] = input.days.map { day in
                input.context[day].map { SimilarDays.Row(key: day, values: $0) }
            }
            let spreads = SimilarDays.spreads(rows.compactMap { $0 }, dimensions: input.contextDimensions)
            self.near = rows.indices.map { i -> [Int] in
                guard let row = rows[i] else { return [] }
                var found: [(Int, Double)] = []
                for j in rows.indices where abs(j - i) >= 2 && (group[i] == nil || group[j] == group[i]) {
                    guard let other = rows[j],
                          let d = SimilarDays.distance(row, other, dimensions: input.contextDimensions,
                                                       spreads: spreads),
                          d.value <= HiddenPatterns.maximumMatchDistance else { continue }
                    found.append((j, d.value))
                }
                return found.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
            }
            var spreadOf: [String: Double] = [:]
            for (name, series) in input.outcomes {
                let values = series.values.sorted()
                guard values.count >= 5 else { continue }
                let median = values[values.count / 2]
                let mad = values.map { abs($0 - median) }.sorted()[values.count / 2] * 1.4826
                if mad > 0 { spreadOf[name] = mad }
            }
            self.spreadOf = spreadOf
            var features: [String: [Bool?]] = [:], present: [String: [Int]] = [:]
            for (name, map) in input.features {
                let series = input.days.map { map[$0] }
                features[name] = series
                present[name] = series.indices.filter { series[$0] == true }
            }
            self.features = features
            self.present = present
            self.outcomes = input.outcomes.mapValues { map in input.days.map { map[$0] } }
            self.conditions = input.conditions.mapValues { set in input.days.map { set.contains($0) } }
        }

        func outcome(_ series: [Double?], at i: Int) -> Double? {
            i >= 0 && i < count ? series[i] : nil
        }

        /// The control for factor day `i`: the nearest day of its group up to `last`, not yet used, where the factor
        /// is known absent and the outcome at its own lag exists.
        func control(for i: Int, feature: [Bool?], outcome: [Double?], lag: Int, last: Int,
                     excluding used: Set<Int>) -> Int? {
            near[i].first { j in
                j + lag <= last && feature[j] == false && !used.contains(j) && outcome[j + lag] != nil
            }
        }

        /// One pair per factor day, each control used once: a control shared by several factor days would put its
        /// own noise into all their differences, and the t-test, which takes them as independent, would be too sure.
        func differences(feature: [Bool?], outcome: [Double?], lag: Int, days: [Int], last: Int) -> [Double] {
            var used = Set<Int>()
            return days.compactMap { i -> Double? in
                guard let value = self.outcome(outcome, at: i + lag),
                      let j = control(for: i, feature: feature, outcome: outcome, lag: lag, last: last,
                                      excluding: used),
                      let other = outcome[j + lag] else { return nil }
                used.insert(j)
                return value - other
            }
        }

        /// The factor's days up to `last - lag` (under `condition` when one is named).
        func factorDays(_ name: String, condition: String?, last: Int, lag: Int) -> [Int] {
            guard let days = present[name] else { return [] }
            let held = condition.map { conditions[$0] ?? [] }
            var out: [Int] = []
            for i in days {
                if i + lag > last { break }
                if let held, !(i < held.count && held[i]) { continue }
                out.append(i)
            }
            return out
        }

        func compare(feature name: String, outcome outcomeName: String, lag: Int, condition: String?,
                     last: Int) -> Test? {
            guard let spread = spreadOf[outcomeName], let feature = features[name],
                  let outcome = outcomes[outcomeName] else { return nil }
            let days = factorDays(name, condition: condition, last: last, lag: lag)
            guard days.count >= HiddenPatterns.minimumPairs else { return nil }
            let diffs = differences(feature: feature, outcome: outcome, lag: lag, days: days, last: last)
            guard diffs.count >= HiddenPatterns.minimumPairs else { return nil }
            let n = Double(diffs.count)
            let mean = diffs.reduce(0, +) / n
            let variance = diffs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)
            let p: Double
            if variance <= 0 {
                p = mean == 0 ? 1 : 0
            } else {
                p = StudentT.twoSidedP(t: mean / (variance / n).squareRoot(), df: n - 1)
            }
            let reverseDiffs = differences(feature: feature, outcome: outcome, lag: 0, days: days, last: last)
            let reverse = reverseDiffs.count >= HiddenPatterns.minimumPairs
                ? reverseDiffs.reduce(0, +) / Double(reverseDiffs.count) : nil
            return Test(feature: name, outcome: outcomeName, lag: lag, condition: condition, effect: mean,
                        standardized: mean / spread, pairs: diffs.count, pValue: p, reverse: reverse)
        }

        /// The factor days after `cutoff`, in order, up to `confirmationOccasions` with a usable pair: the outcome
        /// difference of each against its own control. A control may come from anywhere up to the occasion's outcome.
        func forward(_ test: Test, after cutoff: Int) -> [Double] {
            guard let feature = features[test.feature], let outcome = outcomes[test.outcome],
                  cutoff + 1 < count else { return [] }
            let held = test.condition.map { conditions[$0] ?? [] }
            var diffs: [Double] = []
            var used = Set<Int>()
            for i in (present[test.feature] ?? []) where i > cutoff {
                if let held, !(i < held.count && held[i]) { continue }
                let last = i + test.lag
                guard let value = self.outcome(outcome, at: last),
                      let j = control(for: i, feature: feature, outcome: outcome, lag: test.lag, last: last,
                                      excluding: used),
                      let other = outcome[j + test.lag] else { continue }
                used.insert(j)
                diffs.append(value - other)
                if diffs.count == HiddenPatterns.confirmationOccasions { break }
            }
            return diffs
        }
    }
}
