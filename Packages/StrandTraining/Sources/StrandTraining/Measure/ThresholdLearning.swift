import Foundation

// MARK: - Learning a threshold from ordinary sessions (stage 3, S3.2)
//
// Three ways to a number the wearer would otherwise have to test for or type in:
//
//   - critical power from rides with a power meter: work = CP x time + W', the linear form of the two-parameter model
//     (Monod and Scherrer 1965; Jones et al. 2010; Karsten et al. 2015 for efforts taken from training);
//   - critical swim speed from pool lengths: distance = CSS x time + D' (Wakayoshi et al. 1992). With a 200 and a 400
//     this is exactly Wakayoshi's and Dekerle's 200 / (t400 - t200), which `StudioSwim.css` uses for the stated test;
//   - hour power from climbs without a power meter: weight, rolling and air on a measured height gain (Martin et al.
//     1998), brought to an hour by the 95 % rule.
//
// Every one of them answers with a value, its range and what it rests on, or with the reason there is none. None of them
// changes anything: `ThresholdOffers` turns the answer into an offer, and only the wearer's yes makes it count.
// Sources, limits and assumptions: docs/fork/training-studio/science.md, topic 30.
//
// Analysis migration required: no. Computed when asked for; nothing derived is stored.

/// A line through points by least squares.
public struct FittedLine: Equatable, Sendable {
    public let slope: Double
    public let intercept: Double
    public let rSquared: Double
    /// Standard error of the slope; 0 for two points, which say nothing about their own error.
    public let slopeError: Double

    public init?(_ points: [(x: Double, y: Double)]) {
        let n = Double(points.count)
        guard points.count >= 2 else { return nil }
        let mx = points.reduce(0) { $0 + $1.x } / n, my = points.reduce(0) { $0 + $1.y } / n
        let sxx = points.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
        guard sxx > 0 else { return nil }
        let sxy = points.reduce(0) { $0 + ($1.x - mx) * ($1.y - my) }
        let syy = points.reduce(0) { $0 + ($1.y - my) * ($1.y - my) }
        slope = sxy / sxx
        intercept = my - slope * mx
        let (a, b) = (slope, intercept)
        let sse = points.reduce(0) { sum, p in
            let r = p.y - (a * p.x + b)
            return sum + r * r
        }
        rSquared = syy > 0 ? 1 - sse / syy : 1
        slopeError = points.count > 2 ? sqrt(sse / (n - 2) / sxx) : 0
    }
}

/// How a threshold was found.
public enum ThresholdMethod: String, Codable, CaseIterable, Sendable {
    case powerMeter, climbs, poolLengths
}

/// Why there is no threshold. The screen words it; no number is shown.
public enum ThresholdRefusal: String, Codable, Error, CaseIterable, Sendable {
    /// No session with the needed measurements in the window.
    case noSessions
    /// Heart rate says whether an effort was hard; without it, or without a maximum, nothing can be learned from a ride.
    case noHeartRate
    /// Fewer hard efforts than the method needs.
    case tooFewEfforts
    /// The efforts are too alike in length, or a longer one was as fast as a shorter one.
    case effortsTooSimilar
    /// The line does not fit, or what it says is not possible for a person.
    case poorFit
    /// Climbs need the wearer's weight.
    case noWeight
}

/// One effort a threshold rests on.
public struct ThresholdEffort: Codable, Equatable, Hashable, Sendable {
    public var day: String
    public var startTs: Int
    public var seconds: Double
    /// Watts, or metres per second in the pool.
    public var value: Double
    public init(day: String, startTs: Int, seconds: Double, value: Double) {
        self.day = day; self.startTs = startTs; self.seconds = seconds; self.value = value
    }
}

/// A learned threshold: watts for cycling, metres per second for swimming.
public struct LearnedThreshold: Codable, Equatable, Sendable {
    public var method: ThresholdMethod
    public var value: Double
    public var low: Double
    public var high: Double
    /// Shortest first.
    public var efforts: [ThresholdEffort]
    /// Work above the threshold the fit implies, joules or metres. Shown to nobody and never planned with: values from
    /// ordinary training do not agree with tests (Hunter et al. 2023; Galbraith et al. 2014).
    public var reserve: Double?
    /// True when nothing proves the efforts were all-out, so the real threshold may be higher ("at least").
    public var atLeast: Bool
}

/// A ride as the learning reads it.
public struct RideTrace: Sendable {
    public var day: String
    /// Measured watts, for `ThresholdLearning.criticalPower`.
    public var power: SecondGrid?
    public var heartRate: SecondGrid?
    /// Metres per second and metres, for the climbs.
    public var speed: SecondGrid?
    public var altitude: SecondGrid?
    public init(day: String, power: SecondGrid? = nil, heartRate: SecondGrid? = nil, speed: SecondGrid? = nil,
                altitude: SecondGrid? = nil) {
        self.day = day; self.power = power; self.heartRate = heartRate; self.speed = speed; self.altitude = altitude
    }
}

public enum ThresholdLearning {

    /// Days of training the efforts are taken from, `StudioConstants.csWindowWeeks` (6 to 8 weeks in Hunter 2023).
    public static let windowDays = StudioConstants.csWindowWeeks * 7
    /// An effort counts as hard when heart rate in its last minute reached this share of the maximum. The same rule as
    /// the running pace the athlete model learns (`AthleteModel.csNearMaxHRFraction`). Assumption.
    static let nearMaxShare = 0.90
    /// A longer effort within 1 % of a shorter one shows the shorter one was not all-out. Assumption.
    static let dominance = 0.01
    /// No quarter of an effort below this share of its mean: a hard stretch with easy riding in front of it has a high
    /// enough mean and a high enough pulse at the end, but says nothing about how long that power can be held.
    /// Assumption (the running model asks the same of a run, `AthleteModel.csEvenPaceShare`).
    static let evenShare = 0.85
    /// Longest effort at least this many times the shortest. Assumption (tests use about 3 to 12 minutes).
    static let minDurationRatio = 2.5
    static let minRSquared = 0.99
    static let maxRelativeError = 0.05

    // MARK: Critical power

    /// Durations the best efforts are read at, seconds: 3 to 15 minutes, inside the 2 to 15 the model holds for
    /// (science.md topic 7). The steps are NOOP's.
    static let powerDurations = [180, 240, 300, 360, 480, 600, 720, 900]
    /// W' a person can have, joules. Assumption, wide around the 10 to 25 kJ usually reported.
    static let plausibleWPrime: ClosedRange<Double> = 4_000...50_000
    /// The narrowest range shown: 5 %. Critical power from training or field efforts had a standard error of estimate of
    /// 4.5 to 5.8 % (Karsten et al. 2015).
    static let powerBand = 0.05

    /// Critical power from the best hard efforts of the last `windowDays`.
    public static func criticalPower(rides: [RideTrace], maxHeartRate: Double?, today: String)
        -> Result<LearnedThreshold, ThresholdRefusal> {
        let recent = inWindow(rides, today: today).filter { $0.power != nil }
        guard !recent.isEmpty else { return .failure(.noSessions) }
        guard let maxHeartRate, maxHeartRate > 0, recent.contains(where: { $0.heartRate != nil }) else {
            return .failure(.noHeartRate)
        }
        var efforts: [ThresholdEffort] = []
        for seconds in powerDurations {
            let candidates = recent.compactMap { ride -> ThresholdEffort? in
                guard let power = ride.power, let best = power.best(seconds: seconds),
                      isEven(power, from: best.startTs, seconds: seconds, mean: best.mean),
                      wasHard(ride.heartRate, endTs: best.startTs + seconds, maxHeartRate: maxHeartRate) else { return nil }
                return ThresholdEffort(day: ride.day, startTs: best.startTs, seconds: Double(seconds), value: best.mean)
            }
            if let best = candidates.max(by: { $0.value < $1.value }) { efforts.append(best) }
        }
        return fit(allOut(efforts), minEfforts: StudioConstants.csMinEfforts).flatMap { line, used in
            guard line.slope > 0, plausibleWPrime.contains(line.intercept) else { return .failure(.poorFit) }
            let half = max(1.96 * line.slopeError, powerBand * line.slope)
            return .success(LearnedThreshold(method: .powerMeter, value: line.slope, low: line.slope - half,
                                             high: line.slope + half, efforts: used, reserve: line.intercept,
                                             atLeast: false))
        }
    }

    /// Whether heart rate in the last minute of an effort reached `nearMaxShare` of the maximum.
    static func wasHard(_ heart: SecondGrid?, endTs: Int, maxHeartRate: Double) -> Bool {
        guard let top = heart?.measured(from: endTs - 60, to: endTs + 5).max() else { return false }
        return top >= nearMaxShare * maxHeartRate
    }

    static func isEven(_ grid: SecondGrid, from: Int, seconds: Int, mean: Double) -> Bool {
        (0..<4).allSatisfy { q in
            (grid.mean(from: from + seconds * q / 4, to: from + seconds * (q + 1) / 4) ?? 0) >= evenShare * mean
        }
    }

    static func inWindow(_ rides: [RideTrace], today: String) -> [RideTrace] {
        let from = PlannedWeek.addDays(today, -(windowDays - 1))
        return rides.filter { $0.day >= from && $0.day <= today }
    }

    /// Leaves out every effort a longer one nearly equals.
    static func allOut(_ efforts: [ThresholdEffort]) -> [ThresholdEffort] {
        let sorted = efforts.sorted { $0.seconds < $1.seconds }
        return sorted.enumerated().filter { i, e in
            !sorted[(i + 1)...].contains { $0.value * (1 + dominance) >= e.value }
        }.map(\.element)
    }

    /// value x time against time, with the gates both models share. Two points are allowed only when asked for.
    static func fit(_ efforts: [ThresholdEffort], minEfforts: Int)
        -> Result<(FittedLine, [ThresholdEffort]), ThresholdRefusal> {
        guard efforts.count >= minEfforts else { return .failure(.tooFewEfforts) }
        guard let a = efforts.first?.seconds, let b = efforts.last?.seconds, b >= a * minDurationRatio
                || (minEfforts == 2 && b >= a * 1.9) else { return .failure(.effortsTooSimilar) }
        guard let line = FittedLine(efforts.map { (x: $0.seconds, y: $0.value * $0.seconds) }),
              line.rSquared >= minRSquared, line.slopeError <= maxRelativeError * line.slope else {
            return .failure(.poorFit)
        }
        return .success((line, efforts))
    }

    // MARK: Swimming

    /// Distances read from the lengths, metres. From 200 m (about two minutes, below which the model does not hold) up.
    static let swimDistances = [200.0, 300, 400, 600, 800, 1_000]
    /// Lengths belong to one effort while the break between them is no longer than this. Assumption: a watch counts the
    /// turn into the length, so anything longer is a rest at the wall.
    static let maxTurnSeconds = 3.0
    /// D' in the pool, metres. Assumption: Dekerle 2002 found the value itself unreliable, so only an impossible one
    /// (below zero or a whole length of a big pool) counts against the fit. Near zero means both swims were one
    /// steady pace.
    static let plausibleSwimReserve: ClosedRange<Double> = 3...60
    /// The narrowest range shown: 3.2 %, how far the 200 and 400 m value lay above a 30-minute swim (Dekerle 2002).
    static let swimBand = 0.032

    /// Critical swim speed from the fastest unbroken stretches of the last `windowDays`. A 200 and a 400 are enough, as
    /// in Dekerle's test. Heart rate is not reliable in water, so nothing shows the swims were all-out: the answer is
    /// always "at least".
    public static func swimSpeed(swims: [(day: String, lengths: [PoolLength])], today: String)
        -> Result<LearnedThreshold, ThresholdRefusal> {
        let from = PlannedWeek.addDays(today, -(windowDays - 1))
        let recent = swims.filter { $0.day >= from && $0.day <= today }
        let runs = recent.flatMap { swim in unbroken(swim.lengths).map { (day: swim.day, lengths: $0) } }
        guard !runs.isEmpty else { return .failure(.noSessions) }
        var efforts: [ThresholdEffort] = []
        for distance in swimDistances {
            let best = runs.compactMap { run in fastest(distance, in: run.lengths, day: run.day) }
                .min { $0.seconds < $1.seconds }
            if let best, best.seconds <= StudioConstants.csEffortMinutes.upperBound * 60 { efforts.append(best) }
        }
        return fit(allOut(efforts), minEfforts: 2).flatMap { line, used in
            guard (0.5...2.0).contains(line.slope), plausibleSwimReserve.contains(line.intercept) else {
                return .failure(.poorFit)
            }
            let half = max(1.96 * line.slopeError, swimBand * line.slope)
            return .success(LearnedThreshold(method: .poolLengths, value: line.slope, low: line.slope - half,
                                             high: line.slope + half, efforts: used, reserve: line.intercept,
                                             atLeast: true))
        }
    }

    /// Runs of lengths without a rest between them, crawl or unknown style only: drills, kicking and the other strokes
    /// have a threshold of their own.
    static func unbroken(_ lengths: [PoolLength]) -> [[PoolLength]] {
        var out: [[PoolLength]] = []
        for l in lengths.filter(\.isValid).sorted(by: { $0.startTs < $1.startTs }) {
            guard l.style == nil || l.style == .freestyle else { out.append([]); continue }
            if let last = out.last?.last, l.startTs - last.endTs <= maxTurnSeconds { out[out.count - 1].append(l) }
            else { out.append([l]) }
        }
        return out.filter { !$0.isEmpty }
    }

    /// The fastest whole lengths that add up to `distance` within half a percent (yard pools do not reach a round
    /// number of metres and are read at the distance they do reach).
    static func fastest(_ distance: Double, in run: [PoolLength], day: String) -> ThresholdEffort? {
        var best: ThresholdEffort?
        for i in run.indices {
            var meters = 0.0, j = i
            while j < run.count, meters < distance * 0.995 { meters += run[j].meters; j += 1 }
            guard meters >= distance * 0.995, meters <= distance * 1.1 else { continue }
            let seconds = run[j - 1].endTs - run[i].startTs
            guard seconds > 0 else { continue }
            let value = meters / seconds
            if best.map({ value > $0.value }) ?? true {
                best = ThresholdEffort(day: day, startTs: Int(run[i].startTs), seconds: seconds, value: value)
            }
        }
        return best
    }

    // MARK: Climbs without a power meter

    /// Lengths of climbing the effort is read at, seconds.
    static let climbDurations = [600, 720, 900, 1_200, 1_500, 1_800, 2_400, 3_000, 3_600]
    /// Gradients the estimate was checked on: 4.4 to 10.7 % (Millet et al. 2014). Below, air decides and nobody knows
    /// the wind; the upper end is left a little room.
    static let climbGradients = 0.044...0.12
    /// Each quarter of the climb rises at least this much, so a col with a flat valley in it is not read as one climb.
    /// Assumption.
    static let minQuarterGradient = 0.02
    /// 95 % limits of the estimate against a power meter, all wind conditions: -10.4 to +8.5 % (Millet et al. 2014).
    static let climbBand = 0.10
    /// Climbs on at least two days. Assumption: one tailwind must not set a threshold.
    static let minClimbDays = 2
    /// Bicycle, clothes and bottles when the wearer gave none, kg. Assumption.
    public static let defaultGearKg = 10.0

    /// Hour power from the hardest climbs of the last `windowDays`: the mean of the two best days.
    public static func climbPower(rides: [RideTrace], riderKg: Double?, gearKg: Double = defaultGearKg,
                                  maxHeartRate: Double?, today: String) -> Result<LearnedThreshold, ThresholdRefusal> {
        guard let riderKg, (30...300).contains(riderKg) else { return .failure(.noWeight) }
        let recent = inWindow(rides, today: today).filter { $0.speed != nil && $0.altitude != nil }
        guard !recent.isEmpty else { return .failure(.noSessions) }
        guard let maxHeartRate, maxHeartRate > 0, recent.contains(where: { $0.heartRate != nil }) else {
            return .failure(.noHeartRate)
        }
        var bestOfDay: [String: (hour: Double, effort: ThresholdEffort)] = [:]
        for ride in recent {
            guard let speed = ride.speed, let altitude = ride.altitude else { continue }
            let reader = ClimbReader(speed: speed, altitude: altitude)
            for seconds in climbDurations {
                guard let climb = hardestClimb(ride, seconds: seconds, reader: reader, massKg: riderKg + gearKg,
                                               maxHeartRate: maxHeartRate) else { continue }
                let hour = climb.value * hourShare(seconds: Double(seconds))
                if hour > bestOfDay[ride.day]?.hour ?? 0 { bestOfDay[ride.day] = (hour, climb) }
            }
        }
        guard bestOfDay.count >= minClimbDays else { return .failure(.tooFewEfforts) }
        let top = bestOfDay.values.sorted { $0.hour > $1.hour }.prefix(minClimbDays)
        let value = top.reduce(0) { $0 + $1.hour } / Double(top.count)
        return .success(LearnedThreshold(method: .climbs, value: value, low: value * (1 - climbBand),
                                         high: value * (1 + climbBand),
                                         efforts: top.map(\.effort).sorted { $0.seconds < $1.seconds },
                                         reserve: nil, atLeast: false))
    }

    /// The share of a climb's power a rider can hold for an hour. 95 % for 20 minutes is the published rule (tested by
    /// Borszcz et al. 2018: right on average, up to about 40 W off for one person); the power law that carries it to
    /// other lengths is an assumption.
    public static func hourShare(seconds: Double) -> Double {
        let t = min(3_600, max(300, seconds))
        return pow(0.95, log(3_600 / t) / log(3))
    }

    /// The hardest `seconds` of climbing in a ride that heart rate shows to have been hard.
    static func hardestClimb(_ ride: RideTrace, seconds: Int, massKg: Double, maxHeartRate: Double) -> ThresholdEffort? {
        guard let speed = ride.speed, let altitude = ride.altitude else { return nil }
        return hardestClimb(ride, seconds: seconds, reader: ClimbReader(speed: speed, altitude: altitude),
                            massKg: massKg, maxHeartRate: maxHeartRate)
    }

    static func hardestClimb(_ ride: RideTrace, seconds: Int, reader: ClimbReader, massKg: Double,
                             maxHeartRate: Double) -> ThresholdEffort? {
        var best: ThresholdEffort?
        // Ten-second steps: the climb is minutes long, and a window every second would only find the same one again.
        for start in stride(from: reader.from, through: reader.to - seconds, by: 10) {
            guard let w = reader.watts(from: start, to: start + seconds, massKg: massKg), w > best?.value ?? 0,
                  wasHard(ride.heartRate, endTs: start + seconds, maxHeartRate: maxHeartRate) else { continue }
            best = ThresholdEffort(day: ride.day, startTs: start, seconds: Double(seconds), value: w)
        }
        return best
    }

    /// Mean power over a climb from its height gain and speed: weight, rolling and still-air drag, divided by the
    /// drivetrain's efficiency (Martin et al. 1998; wheel bearings and acceleration left out, together under 1 % on a
    /// climb). nil when the stretch is no steady climb or was not recorded densely enough.
    public static func climbWatts(speed: SecondGrid, altitude: SecondGrid, from: Int, to: Int, massKg: Double) -> Double? {
        ClimbReader(speed: speed, altitude: altitude).watts(from: from, to: to, massKg: massKg)
    }

    /// Speed and height of a ride with running sums, so a climb is read in constant time wherever it starts.
    struct ClimbReader {
        /// Running sums of a grid: `sums[i]` and `counts[i]` cover the first `i` seconds.
        private struct Sums {
            let firstTs: Int
            var sums = [0.0], counts = [0]
            init(_ grid: SecondGrid, _ f: (Double) -> Double = { $0 }) {
                firstTs = grid.firstTs
                sums.reserveCapacity(grid.values.count + 1); counts.reserveCapacity(grid.values.count + 1)
                var sum = 0.0, count = 0
                for v in grid.values {
                    if let v { sum += f(v); count += 1 }
                    sums.append(sum); counts.append(count)
                }
            }
            func mean(from: Int, to: Int, share: Double = 0) -> Double? {
                let last = sums.count - 1
                let a = min(last, max(0, from - firstTs)), b = min(last, max(0, to - firstTs))
                let n = counts[b] - counts[a]
                guard n > 0, Double(n) >= share * Double(to - from) else { return nil }
                return (sums[b] - sums[a]) / Double(n)
            }
        }
        private let speed: Sums, cubes: Sums, altitude: Sums
        let from: Int, to: Int

        init(speed: SecondGrid, altitude: SecondGrid) {
            self.speed = Sums(speed); cubes = Sums(speed) { $0 * $0 * $0 }; self.altitude = Sums(altitude)
            from = max(speed.firstTs, altitude.firstTs); to = min(speed.endTs, altitude.endTs)
        }

        func watts(from: Int, to: Int, massKg: Double) -> Double? {
            let seconds = Double(to - from)
            guard seconds > 0, let v = speed.mean(from: from, to: to, share: 0.9), v > 0,
                  let v3 = cubes.mean(from: from, to: to) else { return nil }
            // Height at the ends and the quarter marks, each from the ten seconds around it: one noisy reading must not
            // tilt the climb.
            let marks = (0...4).map { from + (to - from) * $0 / 4 }
            let heights = marks.compactMap { altitude.mean(from: $0 - 5, to: $0 + 5) }
            guard heights.count == 5 else { return nil }
            let gain = heights[4] - heights[0], meters = v * seconds
            guard climbGradients.contains(gain / meters) else { return nil }
            for q in 0..<4 {
                guard let part = speed.mean(from: marks[q], to: marks[q + 1]), part > 0,
                      (heights[q + 1] - heights[q]) / (part * Double(marks[q + 1] - marks[q])) >= minQuarterGradient
                else { return nil }
            }
            let weight = massKg * gravity
            let rolling = weight * cos(atan(gain / meters)) * rollingResistance * v
            let air = 0.5 * airDensity(altitudeM: (heights[0] + heights[4]) / 2) * dragArea * v3
            return (weight * gain / seconds + rolling + air) / drivetrainEfficiency
        }
    }

    static let gravity = 9.80665
    /// Good road tyres on asphalt. Assumption.
    static let rollingResistance = 0.004
    /// Rider on the hoods, m2. Assumption; on a climb of 6 % a third more or less changes the result by about 3 %.
    static let dragArea = 0.35
    /// Martin et al. 1998 (the value itself not seen in the abstract, so unverified here).
    static let drivetrainEfficiency = 0.976

    /// Density of dry air at 15 degrees C on the ground, standard atmosphere (ISO 2533).
    static func airDensity(altitudeM h: Double) -> Double {
        let t = 288.15 - 0.0065 * min(6_000, max(-500, h))
        return 1.225 * pow(t / 288.15, 4.2559)
    }
}
