import Foundation

// MARK: - Pace on a slope (S1.5, science.md topic 17)
//
// Kay 2012 (J Quant Anal Sports 8(4), doi:10.1515/1559-0410.1456) fitted race times of elite mountain runners against
// gradient: pace on slope m over pace on the flat = 1 + 3.639 m + 17.757 m2 - 3.100 m3 - 23.834 m4. The coefficients,
// the straight continuation outside -0.2632 ... +0.3214 and the clamp at 45 percent come from ai-running-coach (MIT,
// ATTRIBUTION.md); the paper itself was found but its full text was not read here.
//
// Why not Minetti's energy cost, which the recorded-run screen uses: an energy cost is not a pace. It credits downhill
// running far more speed than people reach, which matters when a finish time is added up from it.
//
// The model is a mountain runner's. Uphill it fits amateurs within a few percent according to ai-running-coach's own
// check on about 96,000 runs; downhill amateurs gain only about 4 percent where it promises up to 19. Until the
// wearer's own runs say otherwise, the downhill gain is therefore halved (assumption).
//
// Analysis migration required: no

public enum GradientPace {

    static let upperTangent = 0.3214, lowerTangent = -0.2632, clamp = 0.45

    /// Kay's pace ratio at a gradient (a fraction): 1 on the flat, above 1 where the runner is slower.
    public static func mountainRunner(gradient: Double) -> Double {
        guard gradient.isFinite else { return 1 }
        let m = min(clamp, max(-clamp, gradient))
        func f(_ x: Double) -> Double { 1 + x * (3.639 + x * (17.757 + x * (-3.100 - x * 23.834))) }
        func slope(_ x: Double) -> Double { 3.639 + x * (2 * 17.757 + x * (-3 * 3.100 - x * 4 * 23.834)) }
        if m > upperTangent { return f(upperTangent) + slope(upperTangent) * (m - upperTangent) }
        if m < lowerTangent { return f(lowerTangent) + slope(lowerTangent) * (m - lowerTangent) }
        return f(m)
    }

    /// Share of the mountain runner's downhill gain an everyday runner is credited with (assumption, see above).
    static let downhillShare = 0.5

    /// The pace ratio used for a runner nothing is known about: Kay uphill, half of his gain downhill.
    public static func everydayRunner(gradient: Double) -> Double {
        let r = mountainRunner(gradient: gradient)
        return gradient < 0 && r < 1 ? 1 - (1 - r) * downhillShare : r
    }

    /// From about this gradient walking costs less than running at the same climbing rate: Giovanelli et al. 2016
    /// (J Appl Physiol 120:370-375, doi:10.1152/japplphysiol.00546.2015) found walking 8 percent cheaper at 15.8
    /// degrees (28 percent) and steeper, but not at 9.4 degrees (17 percent). The hint starts between the two.
    public static let walkingGradient = 0.20
}

/// How this runner's pace changes with the slope, learned from their own runs. Every class of gradient starts at the
/// everyday model and moves towards the runner's own ratio with the distance they have run on it.
public struct PersonalGradient: Codable, Equatable, Hashable, Sendable {

    /// One stretch of a recorded run compared with the same runner's flat pace at the same effort.
    public struct Observation: Codable, Equatable, Hashable, Sendable {
        public var gradient: Double
        /// Pace on the stretch over flat pace; above 1 is slower.
        public var paceRatio: Double
        public var distanceM: Double

        public init(gradient: Double, paceRatio: Double, distanceM: Double) {
            self.gradient = gradient; self.paceRatio = paceRatio; self.distanceM = distanceM
        }
    }

    struct Bin: Codable, Equatable, Hashable, Sendable { var gradient: Double; var factor: Double }

    /// Correction on the everyday model per gradient class, in order of gradient.
    var bins: [Bin]
    /// Distance the model has learned from, on slopes only.
    public var learnedM: Double

    /// The everyday runner.
    public static let everyday = PersonalGradient(bins: [], learnedM: 0)

    // Assumptions: classes of 4 percent, half the runner's own weight after 3 km on a class, and no correction beyond
    // what separates a careful from a gifted downhill runner.
    static let binWidth = 0.04, priorM = 3_000.0, factorRange = 0.7...1.5

    public static func learn(_ observations: [Observation]) -> PersonalGradient {
        var groups: [Int: [Observation]] = [:]
        for o in observations where o.gradient.isFinite && abs(o.gradient) <= GradientPace.clamp
            && o.paceRatio.isFinite && o.paceRatio > 0.4 && o.paceRatio < 6 && o.distanceM > 0 && o.distanceM.isFinite {
            let k = Int((o.gradient / binWidth).rounded())
            if k != 0 { groups[k, default: []].append(o) }
        }
        var bins: [Bin] = [], learned = 0.0
        for (k, list) in groups.sorted(by: { $0.key < $1.key }) {
            let metres = list.reduce(0) { $0 + $1.distanceM }
            let own = weightedMedian(list.map {
                ($0.paceRatio / GradientPace.everydayRunner(gradient: $0.gradient), $0.distanceM) })
            let f = 1 + (own - 1) * metres / (metres + priorM)
            bins.append(Bin(gradient: Double(k) * binWidth,
                            factor: min(factorRange.upperBound, max(factorRange.lowerBound, f))))
            learned += metres
        }
        return PersonalGradient(bins: bins, learnedM: learned)
    }

    /// This runner's pace ratio. Between two classes the correction is interpolated, towards the flat it fades to
    /// none, and beyond the steepest class run it stays as it was there.
    public func paceRatio(gradient: Double) -> Double {
        let base = GradientPace.everydayRunner(gradient: gradient)
        guard gradient != 0, gradient.isFinite else { return base }
        let side = [Bin(gradient: 0, factor: 1)] + bins.filter { ($0.gradient > 0) == (gradient > 0) }
            .sorted { abs($0.gradient) < abs($1.gradient) }
        let g = abs(gradient)
        for (a, b) in zip(side, side.dropFirst()) where g <= abs(b.gradient) {
            let t = (g - abs(a.gradient)) / (abs(b.gradient) - abs(a.gradient))
            return base * (a.factor + (b.factor - a.factor) * t)
        }
        return base * side[side.count - 1].factor
    }

    /// Cuts a recorded run into stretches of about 200 m and compares each with the run's own flat pace. With heart
    /// rates only stretches within 5 percent of the flat stretches' median pulse count, so an uphill push or a downhill
    /// jog is not mistaken for ability; the comparison at equal pulse is ai-running-coach's idea. Empty when the run
    /// has under 1 km of flat to compare with.
    public static func observations(distancesM d: [Double], elevationsM e: [Double], secondsS t: [Double],
                                    heartRates: [Double?]? = nil) -> [Observation] {
        let n = min(d.count, e.count, t.count)
        guard n > 2 else { return [] }
        struct Piece { var gradient, pace, metres: Double; var pulse: Double? }
        var pieces: [Piece] = [], a = 0
        for b in 1..<n where d[b] - d[a] >= 200 {
            let metres = d[b] - d[a], seconds = t[b] - t[a]
            let pulses = heartRates.map { hr in (a...b).compactMap { $0 < hr.count ? hr[$0] : nil } } ?? []
            // 1.5 to 20 min per km; anything else is a stop or a car.
            if seconds > 0, (0.09...1.2).contains(seconds / metres), metres < 400 {
                pieces.append(Piece(gradient: (e[b] - e[a]) / metres, pace: seconds / metres, metres: metres,
                                    pulse: pulses.isEmpty ? nil : pulses.reduce(0, +) / Double(pulses.count)))
            }
            a = b
        }
        let flat = pieces.filter { abs($0.gradient) < 0.015 }
        guard flat.reduce(0, { $0 + $1.metres }) >= 1_000 else { return [] }
        let flatPace = weightedMedian(flat.map { ($0.pace, $0.metres) })
        let flatPulses = flat.compactMap { p in p.pulse.map { ($0, p.metres) } }
        let flatPulse = flatPulses.isEmpty ? nil : weightedMedian(flatPulses)
        return pieces.compactMap { p in
            guard abs(p.gradient) >= 0.02 else { return nil }
            if let flatPulse { guard let q = p.pulse, abs(q / flatPulse - 1) <= 0.05 else { return nil } }
            return Observation(gradient: p.gradient, paceRatio: p.pace / flatPace, distanceM: p.metres)
        }
    }

    static func weightedMedian(_ v: [(Double, Double)]) -> Double {
        let s = v.sorted { $0.0 < $1.0 }, half = s.reduce(0) { $0 + $1.1 } / 2
        var sum = 0.0
        for (value, weight) in s { sum += weight; if sum >= half { return value } }
        return s.last?.0 ?? 1
    }
}
