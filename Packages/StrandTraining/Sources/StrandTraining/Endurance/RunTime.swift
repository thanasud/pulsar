import Foundation

// MARK: - How long a distance takes (S1.5, science.md topic 17)
//
// Riegel's relation T2 = T1 (D2 / D1)^k (Riegel 1981, Am Sci 69:285-290), the one the running planner uses with
// k = 1.06. For the marathon and beyond a single k is too kind: with k = 1.07 it was at least
// ten minutes too fast for half of the runners studied (Vickers & Vertosick 2016, BMC Sports Sci Med Rehabil 8:26,
// doi:10.1186/s13102-016-0052-y). So the exponent rises with the distance and its uncertainty is carried into the range.
//
// Analysis migration required: no

/// A time range in seconds. `lowS` is the quick end.
public struct TimeRange: Codable, Equatable, Hashable, Sendable {
    public var lowS: Double
    public var valueS: Double
    public var highS: Double

    public init(lowS: Double, valueS: Double, highS: Double) {
        self.lowS = min(lowS, valueS); self.valueS = valueS; self.highS = max(highS, valueS)
    }

    public func scaled(by f: Double) -> TimeRange { TimeRange(lowS: lowS * f, valueS: valueS * f, highS: highS * f) }
}

/// What a runner has shown they can do: a race or an all-out effort.
public struct RunReference: Codable, Equatable, Hashable, Sendable {
    public var distanceM: Double
    public var seconds: Double
    /// Relative uncertainty of the time itself.
    public var spread: Double

    public init(distanceM: Double, seconds: Double, spread: Double = 0.015) {
        self.distanceM = distanceM; self.seconds = seconds; self.spread = min(0.2, max(0, spread))
    }

    public var isUsable: Bool {
        distanceM.isFinite && seconds.isFinite && distanceM >= 800 && seconds >= 120
            && (1.0...8.0).contains(distanceM / seconds)
    }

    /// Critical speed read as an effort of half an hour, between 20 and 40 minutes (science.md topic 7; the plan
    /// forecast shows the time that follows from it). The spread covers both ends and the estimate's own.
    public static func criticalSpeed(_ e: StudioEstimate) -> RunReference? {
        guard e.value.isFinite, (1.0...7.5).contains(e.value) else { return nil }
        let held = 1 - pow(20.0 / 30.0, 1 - 1 / 1.06)      // moving the anchor by a third of its length
        let own = max(e.high - e.value, e.value - e.low, 0) / e.value
        return RunReference(distanceM: e.value * 1_800, seconds: 1_800, spread: (held * held + own * own).squareRoot())
    }
}

public enum RunTime {

    /// The exponent and its range for one leg of the extrapolation.
    struct Exponent: Equatable { var low, value, high: Double }

    /// Up to the half marathon: Riegel's 1.06. His own groups lie between 1.05 and 1.08 as Vickers 2016 quotes them.
    static let road = Exponent(low: 1.05, value: 1.06, high: 1.08)
    /// Half marathon to marathon. Ten minutes on a 3:51 marathon predicted from a 1:50 half with 1.07 is an exponent of
    /// 1.13; the value sits below it because faster runners lose less (assumption derived from Vickers 2016).
    static let marathon = Exponent(low: 1.06, value: 1.10, high: 1.15)
    /// Beyond the marathon (assumption). ai-running-coach uses 1.30; the 100 km record holder's own marathon and 100 km
    /// times (2:25:33 and 6:05:35, World Athletics) give 1.07. The truth for most lies between, hence the wide range.
    static let ultra = Exponent(low: 1.07, value: 1.15, high: 1.30)

    static let halfM = 21_097.5, marathonM = 42_195.0

    /// The time for a flat distance. nil when the reference is not usable or the distance is outside 1 to 400 km.
    /// With a second reference of a clearly different length the runner's own exponent replaces the general one.
    public static func predict(distanceM d: Double, from ref: RunReference, second: RunReference? = nil) -> TimeRange? {
        guard ref.isUsable, d.isFinite, (1_000...400_000).contains(d) else { return nil }
        let own = second.flatMap { personalExponent(ref, $0) }
        func time(_ pick: (Exponent) -> Double) -> Double {
            // Leg by leg from the reference to the target; going down in distance the same legs are run backwards.
            let bounds = [0, halfM, marathonM, .infinity], legs = [road, marathon, ultra]
            let from = min(ref.distanceM, d), to = max(ref.distanceM, d)
            var log = 0.0
            for (i, leg) in legs.enumerated() {
                let a = max(from, bounds[i]), b = min(to, bounds[i + 1])
                if b > a { log += pick(own ?? leg) * Foundation.log(b / a) }
            }
            return ref.seconds * exp(d >= ref.distanceM ? log : -log)
        }
        let v = time(\.value), x = time(\.low), y = time(\.high)
        let down = combine((v - min(x, y)) / v, ref.spread), up = combine((max(x, y) - v) / v, ref.spread)
        return TimeRange(lowS: v * (1 - down), valueS: v, highS: v * (1 + up))
    }

    /// ln(T2/T1) / ln(D2/D1) from two efforts, used only when one is at least half as long again as the other, and kept
    /// between 1.03 and 1.20: outside that one of the two was not an all-out effort (assumption).
    static func personalExponent(_ a: RunReference, _ b: RunReference) -> Exponent? {
        let (s, l) = a.distanceM < b.distanceM ? (a, b) : (b, a)
        guard s.isUsable, l.isUsable, l.distanceM >= 1.5 * s.distanceM else { return nil }
        let k = log(l.seconds / s.seconds) / log(l.distanceM / s.distanceM)
        guard (1.03...1.20).contains(k) else { return nil }
        return Exponent(low: max(1.02, k - 0.03), value: k, high: k + 0.03)
    }

    /// Independent relative uncertainties added as squares.
    static func combine(_ parts: Double...) -> Double { parts.reduce(0) { $0 + $1 * $1 }.squareRoot() }
}

// MARK: - Power over time

/// What a rider can hold: critical power carried to longer rides by a power law, which describes 5805 cyclists better
/// than the critical-power curve outside 2 to 15 minutes (Drake, Finke & Ferguson 2024, Eur J Appl Physiol 124:507-526,
/// doi:10.1007/s00421-023-05274-5).
public struct RidePower: Codable, Equatable, Hashable, Sendable {
    /// Critical power in watts.
    public var critical: StudioEstimate

    public init(critical: StudioEstimate) { self.critical = critical }

    /// Critical power is read as a 30 minute effort, like critical speed.
    static let anchorS = 1_800.0
    /// Loss with duration, P = CP (T / 30 min)^-loss, and its range (assumption: the paper shows the shape, the values
    /// for the 5805 cyclists were not read). 0.10 leaves 79 percent of critical power after five hours.
    static let loss = (low: 0.07, value: 0.10, high: 0.15)

    /// A power outside `StudioConstants.criticalPowerRangeW` is a typing error, not a rider.
    public var isUsable: Bool { critical.value >= Double(StudioConstants.criticalPowerRangeW.lowerBound)
        && critical.value <= Double(StudioConstants.criticalPowerRangeW.upperBound) }

    /// The highest even power for a duration, watts.
    public func sustainable(seconds t: Double) -> Double {
        critical.value * pow(max(60, t) / Self.anchorS, -Self.loss.value)
    }

    /// How much of the rider an effort uses, 1 being everything. The rate at which it is spent rises with power to the
    /// 1 / loss, Drake's "rate of exertion" (their equations 4 and 5): uneven riding costs more than its average.
    public func spent(_ parts: [(watts: Double, seconds: Double)]) -> Double {
        let s = critical.value * pow(Self.anchorS, Self.loss.value)
        return parts.reduce(0) { $0 + pow(max(0, $1.watts) / s, 1 / Self.loss.value) * max(0, $1.seconds) }
    }

    /// Relative uncertainty of the sustainable power at a duration.
    public func spread(seconds t: Double) -> Double {
        let x = abs(log(max(60, t) / Self.anchorS))
        let own = max(critical.high - critical.value, critical.value - critical.low, 0) / max(1, critical.value)
        return RunTime.combine(own, x * (Self.loss.high - Self.loss.low) / 2)
    }
}
