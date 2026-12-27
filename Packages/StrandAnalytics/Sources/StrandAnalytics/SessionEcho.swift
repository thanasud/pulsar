import Foundation

/// How the body answered a workout: the night after it beside the wearer's own usual, and what their nights do
/// after demanding days in general.
///
/// Two separate facts, never one conclusion. A single night has many causes, so it is only placed beside the usual;
/// it is not called the workout's effect. What repeats over many nights is the pattern, and it is stated only once
/// both groups hold enough nights and differ by more than chance would explain.
///
/// Checked on one wearer's 151 nights (2026-12-24): resting heart rate sat 4 beats higher after demanding days than
/// after easy ones, in both halves of the period; draws of eight nights per group had the right sign 99 times in 100,
/// draws of three only 89. A single night after a demanding day lay above the wearer's usual range in 15 of 50 cases.
/// The evening after a workout is left out: ordinary moving about changes it more than the workout does.
///
/// Analysis migration required: no (read on demand, nothing stored).
public enum SessionEcho {
    /// One stored day: the night that ended on it and the load carried through it.
    public struct Day: Equatable, Sendable {
        public let day: String
        public let restingHr: Double?
        public let hrv: Double?
        public let load: Double?
        public init(day: String, restingHr: Double?, hrv: Double?, load: Double?) {
            self.day = day; self.restingHr = restingHr; self.hrv = hrv; self.load = load
        }
    }

    public enum Place: String, Codable, Sendable { case lower, usual, higher }

    /// One figure of the night beside the nights before the workout.
    public struct Reading: Equatable, Sendable {
        public let value: Double
        public let usual: Double
        public let place: Place
    }

    /// Resting heart rate in the nights after demanding days and after easy ones, each as the difference from what
    /// was usual at that time.
    public struct Pattern: Equatable, Sendable {
        public let demanding: [Double]
        public let easy: [Double]
        /// Beats per minute: demanding minus easy.
        public let difference: Double
        /// Whether the difference is larger than chance would explain.
        public let clear: Bool
    }

    public struct Echo: Equatable, Sendable {
        /// The night has not been read yet and still can be.
        public let waiting: Bool
        public let restingHr: Reading?
        public let hrv: Reading?
        /// The night's resting heart rate as a difference from its usual, for its place in the pattern's picture.
        public let offset: Double?
        /// Whether the workout's day itself counts as demanding or easy, nil in between.
        public let demanding: Bool?
        /// Nil until both groups hold enough nights.
        public let pattern: Pattern?
    }

    /// Nights before a day that make its usual, and how many of them it takes.
    public static let usualNights = 30
    public static let minUsualNights = 10
    /// Nights each group needs. From the check above.
    public static let minPatternNights = 8
    /// Days the pattern looks back.
    public static let patternDays = 180
    /// How many standard errors apart the two groups have to be.
    static let clearErrors = 2.0
    /// Below this many beats a difference is not worth a sentence, however sure it is.
    static let clearBeats = 1.0

    /// - Parameters:
    ///   - day: the workout's own day, "yyyy-MM-dd".
    ///   - today: the wearer's day now.
    /// - Returns: nil when there is nothing to show: an old workout without a night, or a coming night that could not be
    ///   placed beside a usual anyway (a newcomer, or no strap worn at night).
    public static func read(day: String, days: [Day], today: String) -> Echo? {
        guard let on = TrendLongView.epochDay(day), let now = TrendLongView.epochDay(today) else { return nil }
        // Only what the pattern and one usual before it can reach.
        let earliest = min(on, now - patternDays) - usualNights
        var stored: [Int: Day] = [:]
        for d in days { if let n = TrendLongView.epochDay(d.day), n >= earliest { stored[n] = d } }

        let bars = loadBars(stored, until: now)
        let nights = pattern(stored, bars: bars, until: now)
        let demanding: Bool? = stored[on]?.load.flatMap { value in
            guard let bars else { return nil }
            return value >= bars.high ? true : (value <= bars.low ? false : nil)
        }
        let stated = min(nights.demanding.count, nights.easy.count) >= minPatternNights ? nights : nil

        guard let next = stored[on + 1], next.restingHr != nil || next.hrv != nil else {
            // Tonight, or last night before the strap was read.
            guard on + 1 >= now, usual(upTo: on, in: stored, \.restingHr) != nil || usual(upTo: on, in: stored, \.hrv) != nil
            else { return nil }
            return Echo(waiting: true, restingHr: nil, hrv: nil, offset: nil, demanding: demanding,
                        pattern: stated)
        }
        let hr = next.restingHr.flatMap { reading($0, after: on, in: stored, \.restingHr) }
        let hrv = next.hrv.flatMap { reading($0, after: on, in: stored, \.hrv) }
        guard hr != nil || hrv != nil else { return nil }
        return Echo(waiting: false, restingHr: hr, hrv: hrv, offset: hr.map { $0.value - $0.usual },
                    demanding: demanding, pattern: stated)
    }

    private static func reading(_ value: Double, after day: Int, in days: [Int: Day],
                                _ key: KeyPath<Day, Double?>) -> Reading? {
        guard let usual = usual(upTo: day, in: days, key) else { return nil }
        let difference = value - usual.mean
        let place: Place = abs(difference) <= usual.spread ? .usual : (difference > 0 ? .higher : .lower)
        return Reading(value: value, usual: usual.mean, place: place)
    }

    /// The nights up to and including the workout's own day: the one that ended that morning came before it.
    private static func usual(upTo day: Int, in days: [Int: Day],
                              _ key: KeyPath<Day, Double?>) -> (mean: Double, spread: Double)? {
        let values = (0..<usualNights).compactMap { days[day - $0]?[keyPath: key] }
        guard values.count >= minUsualNights else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, deviation(values, mean: mean))
    }

    /// The lower and upper third of the wearer's own days. Without a real gap between them no day is demanding.
    /// Today is left out: its load is still growing.
    private static func loadBars(_ days: [Int: Day], until today: Int) -> (low: Double, high: Double)? {
        let loads = (today - patternDays..<today).compactMap { days[$0]?.load }.sorted()
        guard loads.count >= minPatternNights * 3 else { return nil }
        let third = (loads.count - 1) / 3
        let low = loads[third], high = loads[loads.count - 1 - third]
        return high > low ? (low, high) : nil
    }

    private static func pattern(_ days: [Int: Day], bars: (low: Double, high: Double)?, until today: Int) -> Pattern {
        var demanding: [Double] = [], easy: [Double] = []
        if let bars {
            for d in today - patternDays..<today {
                guard let load = days[d]?.load, load >= bars.high || load <= bars.low,
                      let value = days[d + 1]?.restingHr,
                      let usual = usual(upTo: d, in: days, \.restingHr) else { continue }
                if load >= bars.high { demanding.append(value - usual.mean) } else { easy.append(value - usual.mean) }
            }
        }
        guard demanding.count > 1, easy.count > 1 else {
            return Pattern(demanding: demanding, easy: easy, difference: 0, clear: false)
        }
        let a = demanding.reduce(0, +) / Double(demanding.count), b = easy.reduce(0, +) / Double(easy.count)
        let sa = deviation(demanding, mean: a), sb = deviation(easy, mean: b)
        let error = (sa * sa / Double(demanding.count) + sb * sb / Double(easy.count)).squareRoot()
        let difference = a - b
        return Pattern(demanding: demanding, easy: easy, difference: difference,
                       clear: abs(difference) >= clearBeats && abs(difference) >= clearErrors * error)
    }

    private static func deviation(_ values: [Double], mean: Double) -> Double {
        guard values.count > 1 else { return 0 }
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)).squareRoot()
    }
}
