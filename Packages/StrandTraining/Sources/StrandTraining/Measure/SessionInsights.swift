import Foundation

// MARK: - What one session says (stage 3, S3.4)
//
// Read from the measured series and heart rate of a session: how far heart rate drifted away from pace or power
// (decoupling), how a long run held up, how much power was left after a lot of work (durability), the best efforts and
// the running form. Every answer is either a value or the reason there is none. Nothing is stored and nothing feeds a
// score. Sources: docs/fork/training-studio/science.md, topic 31.
//
// Analysis migration required: no.

/// The measured values of one session on their grids.
public struct SessionTrace: Sendable {
    public var family: PlannedDay.Family
    public var startTs: Int
    public var endTs: Int
    public var heartRate: SecondGrid?
    public var series: [MeasuredKind: SecondGrid]

    public init(family: PlannedDay.Family, startTs: Int, endTs: Int, heartRate: SecondGrid? = nil,
                series: [MeasuredKind: SecondGrid] = [:]) {
        self.family = family; self.startTs = startTs; self.endTs = endTs
        self.heartRate = heartRate; self.series = series
    }

    public var seconds: Int { max(0, endTs - startTs) }

    /// Metres climbed per km, from altitude averaged over 30 seconds with a 2 m threshold (assumption, so noise is not
    /// counted as climbing). nil without altitude or speed.
    public var climbPerKm: Double? {
        guard let altitude = series[.altitude], let speed = series[.speed] else { return nil }
        let meters = speed.measured(from: startTs, to: endTs).reduce(0, +)
        guard meters > 500 else { return nil }
        var climb = 0.0
        var low: Double?
        for t in stride(from: startTs, to: endTs, by: 30) {
            guard let h = altitude.mean(from: t, to: t + 30) else { continue }
            guard let l = low else { low = h; continue }
            if h - l >= 2 { climb += h - l; low = h } else if h < l { low = h }
        }
        return climb / (meters / 1_000)
    }
}

public enum InsightRefusal: String, Codable, Error, CaseIterable, Sendable {
    case tooShort, noHeartRate
    /// No power, pace or form values, or too many seconds without them.
    case noMeasurement
    /// Pace or power went up and down too much to compare the halves.
    case uneven
    /// Too hard for an endurance reading: above threshold, heart rate drifts whatever the endurance.
    case tooHard
    /// Pace says little on a hilly course.
    case hilly
    /// No hard effort late enough to compare with a fresh one.
    case noLateEffort
}

// MARK: Decoupling

public struct Decoupling: Codable, Equatable, Sendable {
    /// What heart rate was compared with.
    public enum Output: String, Codable, CaseIterable, Sendable { case power, runningPower, speed }
    public var output: Output
    /// How much less output each heartbeat gave in the second half, percent. Negative when it gave more.
    public var percent: Double
    public var firstHeartRate: Double
    public var secondHeartRate: Double
    /// Mean watts or metres per second of each half.
    public var firstOutput: Double
    public var secondOutput: Double
}

/// The drift of a long run by the 5 km, as in Smyth et al. 2022.
public struct LongRunDrift: Codable, Equatable, Sendable {
    public enum Size: String, Codable, CaseIterable, Sendable { case low, moderate, high }
    public struct Stretch: Codable, Equatable, Sendable {
        /// Where the 5 km began, metres.
        public var fromM: Double
        /// Heart rate per speed against km 5 to 10.
        public var ratio: Double
    }
    public var stretches: [Stretch]
    /// Distance at which the ratio first passed 1.025; nil when it never did.
    public var onsetM: Double?
    /// Only for a run that reached 40 km: the classes were made for km 35 to 40 of a marathon.
    public var size: Size?
}

public enum SessionInsights {

    /// Shortest session, steadiness and effort for a decoupling reading. The same limits as the athlete model's
    /// (`AthleteModel.decouplingMinMinutes`, `decouplingMaxSpeedCV`, `decouplingMaxHRFraction`), so a run's own reading
    /// and the trend cannot come from different rules. Assumptions.
    static let minSeconds = 40 * 60
    static let maxVariation = 0.10
    /// Power moves more than pace on the same steady ride. Assumption.
    static let maxPowerVariation = 0.15
    static let maxHeartShare = 0.85
    /// Climbing per km above which pace is not compared. Assumption.
    static let maxClimbPerKm = 10.0
    /// Share of the seconds that must carry a reading. Assumption.
    public static let minMeasuredShare = 0.8

    /// (output / heart rate) of the first half against the second, percent of the first: Friel's Pa:HR and Pw:HR.
    public static func decoupling(_ s: SessionTrace, maxHeartRate: Double?) -> Result<Decoupling, InsightRefusal> {
        guard s.seconds >= minSeconds else { return .failure(.tooShort) }
        guard let heart = s.heartRate else { return .failure(.noHeartRate) }
        let choice: (Decoupling.Output, SecondGrid)?
        if s.family == .cycling { choice = s.series[.power].map { (.power, $0) } }
        else if let speed = s.series[.speed], s.climbPerKm ?? 0 <= maxClimbPerKm { choice = (.speed, speed) }
        else { choice = s.series[.runningPower].map { (.runningPower, $0) } }
        guard let (output, grid) = choice else {
            return .failure(s.family != .cycling && s.series[.speed] != nil ? .hilly : .noMeasurement)
        }
        let mid = s.startTs + s.seconds / 2
        guard let o1 = grid.mean(from: s.startTs, to: mid, share: minMeasuredShare), o1 > 0,
              let o2 = grid.mean(from: mid, to: s.endTs, share: minMeasuredShare), o2 > 0 else {
            return .failure(.noMeasurement)
        }
        guard let h1 = heart.mean(from: s.startTs, to: mid, share: minMeasuredShare), h1 > 0,
              let h2 = heart.mean(from: mid, to: s.endTs, share: minMeasuredShare), h2 > 0 else {
            return .failure(.noHeartRate)
        }
        let parts = stride(from: s.startTs, through: s.endTs - 300, by: 300).compactMap { grid.mean(from: $0, to: $0 + 300) }
        let mean = parts.reduce(0, +) / Double(max(1, parts.count))
        let spread = sqrt(parts.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, parts.count)))
        guard mean > 0, spread / mean <= (output == .speed ? maxVariation : maxPowerVariation) else {
            return .failure(.uneven)
        }
        if let maxHeartRate, maxHeartRate > 0, (h1 + h2) / 2 > maxHeartShare * maxHeartRate { return .failure(.tooHard) }
        let (e1, e2) = (o1 / h1, o2 / h2)
        return .success(Decoupling(output: output, percent: (e1 - e2) / e1 * 100, firstHeartRate: h1,
                                   secondHeartRate: h2, firstOutput: o1, secondOutput: o2))
    }

    /// Heart rate against speed per 5 km, relative to km 5 to 10 (Smyth et al. 2022; critical speed and maximal heart
    /// rate cancel out of the ratio). From 20 km, so there are two stretches to compare (assumption).
    public static func longRunDrift(_ s: SessionTrace) -> Result<LongRunDrift, InsightRefusal> {
        guard let speed = s.series[.speed] else { return .failure(.noMeasurement) }
        guard let heart = s.heartRate else { return .failure(.noHeartRate) }
        guard s.climbPerKm ?? 0 <= maxClimbPerKm else { return .failure(.hilly) }
        // The second each 5 km mark was passed.
        var marks = [s.startTs]
        var meters = 0.0, held = 0.0, measured = 0
        for t in s.startTs..<max(s.startTs + 1, s.endTs) {
            if let v = speed.value(at: t) { held = v; measured += 1 }
            meters += held
            if meters >= Double(marks.count) * 5_000 { marks.append(t + 1) }
        }
        guard Double(measured) >= minMeasuredShare * Double(max(1, s.seconds)) else { return .failure(.noMeasurement) }
        guard marks.count > 4 else { return .failure(.tooShort) }
        var ratios: [LongRunDrift.Stretch] = []
        var base: Double?
        for i in 1..<(marks.count - 1) {
            guard let h = heart.mean(from: marks[i], to: marks[i + 1], share: minMeasuredShare) else {
                return .failure(.noHeartRate)
            }
            let cost = h / (5_000 / Double(marks[i + 1] - marks[i]))
            if let base { ratios.append(.init(fromM: Double(i) * 5_000, ratio: cost / base)) } else { base = cost }
        }
        let late = ratios.first { $0.fromM == 35_000 }?.ratio
        return .success(LongRunDrift(stretches: ratios, onsetM: ratios.first { $0.ratio > 1.025 }?.fromM,
                                     size: late.map { $0 < 1.1 ? .low : ($0 < 1.2 ? .moderate : .high) }))
    }

    // MARK: Durability on the bike

    public struct Durability: Codable, Equatable, Sendable {
        /// Length of the compared efforts, seconds.
        public var seconds: Int
        public var freshWatts: Double
        public var tiredWatts: Double
        /// Work done before the later effort, kJ per kg of body weight.
        public var workPerKg: Double
        /// 0.95 = 95 % of the fresh power was left.
        public var kept: Double { tiredWatts / freshWatts }
        enum CodingKeys: String, CodingKey { case seconds, freshWatts, tiredWatts, workPerKg }
    }

    /// Below 10 kJ/kg a rider counts as fresh: up to there no loss was found in 84 professionals, above it there was
    /// (Mateo-March et al. 2025). 20 kJ/kg is the next step of the same study.
    public static let freshWorkPerKg = 10.0
    public static let tiredWorkPerKg = 20.0

    /// The best power after a lot of work against the best fresh one, over the rides given (the caller passes the last
    /// weeks). Both efforts must have been hard by heart rate, or the comparison only shows an easy ride home.
    public static func durability(rides: [RideTrace], weightKg: Double, maxHeartRate: Double, seconds: Int = 300)
        -> Result<Durability, InsightRefusal> {
        guard rides.contains(where: { $0.power != nil }), weightKg > 0 else { return .failure(.noMeasurement) }
        guard rides.contains(where: { $0.heartRate != nil }) else { return .failure(.noHeartRate) }
        var fresh: Double?, tired: (watts: Double, work: Double)?
        for ride in rides {
            guard let power = ride.power else { continue }
            // Work before each second, kJ per kg.
            var work = 0.0, freshEnd = power.endTs, tiredStart: Int?
            for (i, v) in power.values.enumerated() {
                work += (v ?? 0) / 1_000 / weightKg
                if work < freshWorkPerKg { freshEnd = power.firstTs + i + 1 }
                if tiredStart == nil, work >= tiredWorkPerKg { tiredStart = power.firstTs + i + 1 }
            }
            let early = SecondGrid(firstTs: power.firstTs, values: Array(power.values.prefix(freshEnd - power.firstTs)))
            if let b = early.best(seconds: seconds), b.mean > fresh ?? 0,
               ThresholdLearning.wasHard(ride.heartRate, endTs: b.startTs + seconds, maxHeartRate: maxHeartRate) {
                fresh = b.mean
            }
            if let from = tiredStart, let b = power.best(seconds: seconds, from: from), b.mean > tired?.watts ?? 0,
               ThresholdLearning.wasHard(ride.heartRate, endTs: b.startTs + seconds, maxHeartRate: maxHeartRate) {
                let before = power.measured(from: power.firstTs, to: b.startTs).reduce(0, +) / 1_000 / weightKg
                tired = (b.mean, before)
            }
        }
        guard let fresh, let tired else { return .failure(.noLateEffort) }
        return .success(Durability(seconds: seconds, freshWatts: fresh, tiredWatts: tired.watts, workPerKg: tired.work))
    }

    // MARK: Best efforts

    public struct BestEffort: Codable, Equatable, Hashable, Sendable {
        public var seconds: Int
        public var value: Double
        public var startTs: Int
    }

    public static let bestEffortSeconds = [5, 15, 30, 60, 120, 300, 480, 720, 1_200, 1_800, 3_600]

    /// The highest mean of a series over the usual durations; durations longer than the series are left out.
    public static func bestEfforts(_ grid: SecondGrid) -> [BestEffort] {
        bestEffortSeconds.compactMap { s in grid.best(seconds: s).map { BestEffort(seconds: s, value: $0.mean, startTs: $0.startTs) } }
    }

    // MARK: Running form

    public struct RunningForm: Codable, Equatable, Sendable {
        /// Steps per minute.
        public var cadence: Double?
        public var groundContactMs: Double?
        public var oscillationCm: Double?
        public var stepLengthM: Double?
        /// Rise per step length, percent.
        public var verticalRatio: Double?
        public var runningPower: Double?
        /// The last quarter against the first at the same pace, percent per value. nil when the pace differed by more
        /// than 5 % (form follows pace, so the comparison would only show the pace) or the run was under 20 minutes.
        public var late: [String: Double]?
    }

    /// Means over the running seconds. No judgement: what is good depends on height, pace and habit, and no value here
    /// is known to prevent injuries.
    public static func runningForm(_ s: SessionTrace) -> Result<RunningForm, InsightRefusal> {
        let kinds: [MeasuredKind] = [.cadence, .groundContact, .verticalOscillation, .stepLength, .runningPower]
        guard s.family == .running, kinds.contains(where: { s.series[$0] != nil }) else { return .failure(.noMeasurement) }
        guard s.seconds >= 300 else { return .failure(.tooShort) }
        // Walking breaks and stops are not running form: from 140 steps a minute (assumption) where cadence is known.
        let running: (Int) -> Bool = { t in s.series[.cadence]?.value(at: t).map { $0 >= 140 } ?? true }
        func mean(_ kind: MeasuredKind, _ from: Int, _ to: Int) -> Double? {
            guard let grid = s.series[kind] else { return nil }
            var sum = 0.0, n = 0
            for t in from..<to where running(t) { if let v = grid.value(at: t) { sum += v; n += 1 } }
            return n >= 30 ? sum / Double(n) : nil
        }
        func step(_ from: Int, _ to: Int) -> Double? {
            if let measured = mean(.stepLength, from, to) { return measured }
            guard let v = mean(.speed, from, to), let c = mean(.cadence, from, to), c > 0 else { return nil }
            return v * 60 / c
        }
        let (a, b) = (s.startTs, s.endTs)
        let length = step(a, b), rise = mean(.verticalOscillation, a, b)
        var form = RunningForm(cadence: mean(.cadence, a, b), groundContactMs: mean(.groundContact, a, b),
                               oscillationCm: rise, stepLengthM: length,
                               verticalRatio: rise.flatMap { r in length.flatMap { $0 > 0 ? r / $0 : nil } },
                               runningPower: mean(.runningPower, a, b))
        let quarter = s.seconds / 4
        if s.seconds >= 1_200, let v1 = mean(.speed, a, a + quarter), let v2 = mean(.speed, b - quarter, b), v1 > 0,
           abs(v2 / v1 - 1) <= 0.05 {
            var late: [String: Double] = [:]
            for kind in kinds {
                if let x = mean(kind, a, a + quarter), let y = mean(kind, b - quarter, b), x > 0 {
                    late[kind.rawValue] = (y / x - 1) * 100
                }
            }
            form.late = late.isEmpty ? nil : late
        }
        return .success(form)
    }
}
