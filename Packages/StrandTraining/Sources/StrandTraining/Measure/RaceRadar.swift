import Foundation

// MARK: - The radar of a race (stage 3, S3.3)
//
// Five axes per sport. Each one is what the wearer has shown divided by what THEIR race asks for, never a comparison
// with other people. An axis has a value only when enough recent measurements back it; otherwise it says why there is
// none, and the screen leaves the spoke empty.
//
// Three steps, all pure: `measure` reads the axes from the sessions, `needs` says what the race asks for, `read` puts
// them together. What a race asks for is in part the wearer's own target (a time is a speed) and in part coaching
// practice; every number of the second kind is marked as an assumption in docs/fork/training-studio/science.md,
// topic 32.
//
// Analysis migration required: no.

public enum RadarSport: String, Codable, CaseIterable, Sendable {
    case cycling, running, trail, swimming, triathlon

    /// The five axes, clockwise from the top.
    public var axes: [RadarAxis] {
        switch self {
        case .cycling: return [.threshold, .longest, .durability, .ceiling, .volume]
        case .running: return [.threshold, .ceiling, .longest, .durability, .volume]
        case .trail: return [.threshold, .climbing, .descending, .durability, .longest]
        case .swimming: return [.threshold, .sprint, .efficiency, .longest, .volume]
        case .triathlon: return [.swimThreshold, .bikeThreshold, .threshold, .runOffBike, .volume]
        }
    }
}

public enum RadarAxis: String, Codable, CaseIterable, Sendable {
    /// Watts on the bike, metres per second running and swimming. In a triathlon the run's.
    case threshold
    /// The best five minutes: watts or metres per second.
    case ceiling
    /// The longest session, seconds. On trails: the longest time on the feet.
    case longest
    /// How much was left late in a long session, 1 = all of it.
    case durability
    /// Seconds a week in this sport.
    case volume
    /// Metres climbed, and descended, per hour on the slopes themselves.
    case climbing, descending
    /// The fastest 50 m, metres per second.
    case sprint
    /// Metres per stroke against the wearer's own earlier weeks, 1 = the same. Only a trend.
    case efficiency
    case swimThreshold, bikeThreshold
    /// Running speed straight after a ride, metres per second.
    case runOffBike
}

/// The race and what the wearer wants from it.
public struct RadarRace: Codable, Equatable, Sendable {
    public var sport: RadarSport
    /// The time the wearer aims for, seconds, and the distance. In a triathlon the whole race.
    public var seconds: Double
    public var distanceM: Double
    public var ascentM: Double
    /// Mean watts the bicycle course asks for at the target time (the ride model works it out). Without it the axes in
    /// watts have no need, so no value.
    public var watts: Double?
    /// Triathlon: the three parts.
    public var swim: Part?
    public var bike: Part?
    public var run: Part?

    public struct Part: Codable, Equatable, Hashable, Sendable {
        public var seconds: Double
        public var distanceM: Double
        public init(seconds: Double, distanceM: Double) { self.seconds = seconds; self.distanceM = distanceM }
        var speed: Double? { seconds > 0 && distanceM > 0 ? distanceM / seconds : nil }
    }

    public init(sport: RadarSport, seconds: Double, distanceM: Double, ascentM: Double = 0, watts: Double? = nil,
                swim: Part? = nil, bike: Part? = nil, run: Part? = nil) {
        self.sport = sport; self.seconds = seconds; self.distanceM = distanceM; self.ascentM = ascentM
        self.watts = watts; self.swim = swim; self.bike = bike; self.run = run
    }
}

/// One measured axis.
public struct RadarMeasurement: Codable, Equatable, Hashable, Sendable {
    public var value: Double
    /// True when it was worked out rather than measured (watts from a climb).
    public var estimated: Bool
    /// How many sessions it rests on.
    public var sessions: Int
    public init(value: Double, estimated: Bool = false, sessions: Int = 1) {
        self.value = value; self.estimated = estimated; self.sessions = sessions
    }
}

/// Why an axis has no value.
public enum RadarGap: String, Codable, Error, CaseIterable, Sendable {
    /// Nothing in the last weeks measured it.
    case notMeasured
    /// Something did, but too little to rely on.
    case tooLittle
    /// The race, as described, does not say what it asks for on this axis.
    case needUnknown
    /// The race is too short for this to matter.
    case notForThisRace
}

public struct RadarReading: Codable, Equatable, Sendable {
    public var axis: RadarAxis
    public var measured: RadarMeasurement?
    public var need: Double?
    /// Measured / need. nil when there is no value; more than 1 when the wearer has more than the race asks for.
    public var ratio: Double?
    public var gap: RadarGap?
    /// The ratio at the earlier date, only when it was valid then and the difference is more than measuring noise.
    public var before: Double?
}

public struct RadarPicture: Codable, Equatable, Sendable {
    public var sport: RadarSport
    public var axes: [RadarReading]
    /// Where training pays off most before this race. nil when no axis falls short by more than its noise.
    public var focus: RadarAxis?
}

/// One session as the radar reads it.
public struct RadarSession: Sendable {
    public var day: String
    public var trace: SessionTrace
    public var distanceM: Double?
    public var lengths: [PoolLength]
    public init(day: String, trace: SessionTrace, distanceM: Double? = nil, lengths: [PoolLength] = []) {
        self.day = day; self.trace = trace; self.distanceM = distanceM; self.lengths = lengths
    }
    /// The parts of it the threshold learning reads.
    public var ride: RideTrace {
        RideTrace(day: day, power: trace.series[.power], heartRate: trace.heartRate, speed: trace.series[.speed],
                  altitude: trace.series[.altitude])
    }
}

/// What is known about the wearer besides the sessions.
public struct RadarAthlete: Sendable {
    public var weightKg: Double?
    public var maxHeartRate: Double?
    /// The thresholds in force: critical speed the athlete model learned, watts and swim speed the wearer accepted or
    /// typed in. `powerEstimated` when the watts come from climbs.
    public var criticalSpeed: Double?
    public var cyclingPower: Double?
    public var powerEstimated: Bool
    public var swimSpeed: Double?
    public init(weightKg: Double? = nil, maxHeartRate: Double? = nil, criticalSpeed: Double? = nil,
                cyclingPower: Double? = nil, powerEstimated: Bool = false, swimSpeed: Double? = nil) {
        self.weightKg = weightKg; self.maxHeartRate = maxHeartRate; self.criticalSpeed = criticalSpeed
        self.cyclingPower = cyclingPower; self.powerEstimated = powerEstimated; self.swimSpeed = swimSpeed
    }
}

public enum RaceRadar {

    // MARK: What the race asks for

    /// Share of threshold a race of this length is held at. A threshold lasts about 20 to 30 minutes (Jones et al.
    /// 2019), so a race of up to half an hour is at the full threshold; 93.0 % at 2 h 30 and 78.9 % at 6 h were measured
    /// on 25,000 marathon runners (Smyth and Muniz-Pumares 2020). Between them linear in time. Cycling, swimming and
    /// everything longer (falling to 55 % at 24 h) read the same curve as an assumption.
    public static func raceShare(seconds: Double) -> Double {
        let points: [(Double, Double)] = [(1_800, 1), (9_000, 0.930), (21_600, 0.789), (86_400, 0.55)]
        if seconds <= points[0].0 { return points[0].1 }
        for (a, b) in zip(points, points.dropFirst()) where seconds <= b.0 {
            return a.1 + (b.1 - a.1) * (seconds - a.0) / (b.0 - a.0)
        }
        return points[points.count - 1].1
    }

    /// Reserve above threshold, joules on the bike and metres on foot and in the water: what turns a threshold into a
    /// five-minute best and back (value = threshold + reserve / time, the two-parameter model). Assumptions, middling
    /// values; a wearer's own reserve cannot be learned from ordinary training (science.md topic 7).
    static let reserveJ = 15_000.0, reserveRunM = 150.0, reserveSwimM = 15.0
    static let ceilingSeconds = 300.0

    /// Metres of flat running that take as long as one metre of climbing (Scarf 2007, 1:8 from fell running records).
    static let flatPerClimb = 8.0
    /// Shares of the race time spent going up and down on a mountain course. Assumptions.
    static let upShare = 0.55, downShare = 0.30
    /// Climbing per km from which up and down are abilities of their own. Assumption.
    static let hillyFromPerKm = 15.0

    /// What each axis of the race asks for; a missing axis has no need that can be named.
    public static func needs(_ race: RadarRace) -> [RadarAxis: Double] {
        guard race.seconds.isFinite, race.seconds >= 60 else { return [:] }
        var out: [RadarAxis: Double] = [:]
        /// The threshold behind a mean of `value` over `seconds`: minus the reserve in a short race, over the share in
        /// a long one.
        func threshold(_ value: Double, _ seconds: Double, reserve: Double) -> Double {
            seconds < 1_800 ? value - reserve * (1 / seconds - 1 / 1_800) : value / raceShare(seconds: seconds)
        }
        func ceiling(_ threshold: Double, _ reserve: Double) -> Double { threshold + reserve / ceilingSeconds }
        let speed = race.distanceM > 0 ? race.distanceM / race.seconds : nil
        switch race.sport {
        case .cycling:
            if let w = race.watts, w > 0 {
                let t = threshold(w, race.seconds, reserve: reserveJ)
                out[.threshold] = t
                out[.ceiling] = ceiling(t, reserveJ)
            }
            out[.longest] = min(6 * 3_600, 0.8 * race.seconds)
            out[.volume] = weekly(race.seconds, floor: 4, cap: 14)
            out[.durability] = 0.95
        case .running:
            if let v = speed {
                let t = threshold(v, race.seconds, reserve: reserveRunM)
                out[.threshold] = t
                out[.ceiling] = ceiling(t, reserveRunM)
            }
            out[.longest] = max(45 * 60, min(3 * 3_600, 0.75 * race.seconds))
            out[.volume] = weekly(race.seconds, floor: 2.5, cap: 10)
            out[.durability] = 0.95
        case .trail:
            if race.distanceM > 0 {
                out[.threshold] = threshold((race.distanceM + flatPerClimb * race.ascentM) / race.seconds, race.seconds,
                                            reserve: reserveRunM)
            }
            if race.ascentM > 0, race.distanceM > 0, race.ascentM / (race.distanceM / 1_000) >= hillyFromPerKm {
                // A course that ends where it began goes down as much as up; for another one this is the best guess.
                out[.climbing] = race.ascentM / (upShare * race.seconds) * 3_600
                out[.descending] = race.ascentM / (downShare * race.seconds) * 3_600
            }
            out[.longest] = max(3_600, min(7 * 3_600, 0.6 * race.seconds))
            out[.durability] = 0.90
        case .swimming:
            if let v = speed {
                let t = threshold(v, race.seconds, reserve: reserveSwimM)
                out[.threshold] = t
                out[.sprint] = t * 1.2
            }
            out[.efficiency] = 1
            out[.longest] = 0.8 * race.seconds
            out[.volume] = weekly(race.seconds, floor: 1.5, cap: 8)
        case .triathlon:
            let whole = race.seconds
            // Each part is swum, ridden and run at the intensity of the whole race, not of the part.
            if let v = race.swim?.speed { out[.swimThreshold] = v / raceShare(seconds: whole) }
            if let w = race.watts, w > 0 { out[.bikeThreshold] = w / raceShare(seconds: whole) }
            if let v = race.run?.speed { out[.threshold] = v / raceShare(seconds: whole); out[.runOffBike] = v }
            out[.volume] = weekly(whole, floor: 5, cap: 15)
        }
        return out.filter { $0.value.isFinite && $0.value > 0 }
    }

    /// Hours a week a race of this length is usually prepared with, in seconds: 1.2 times the race, between a floor and
    /// a cap in hours. Assumption (coaching practice).
    static func weekly(_ seconds: Double, floor: Double, cap: Double) -> Double {
        min(cap * 3_600, max(floor * 3_600, 1.2 * seconds))
    }

    /// Whether the axis matters for this race at all: endurance under fatigue does not in a race of under 90 minutes.
    /// Assumption.
    static func matters(_ axis: RadarAxis, _ race: RadarRace) -> Bool {
        switch axis {
        case .durability: return race.seconds >= 90 * 60
        case .climbing, .descending:
            return race.distanceM > 0 && race.ascentM / (race.distanceM / 1_000) >= hillyFromPerKm
        default: return true
        }
    }

    // MARK: What the wearer has shown

    /// Days the peaks are taken from, and the shorter span of what must be current: a week's volume.
    static let peakDays = ThresholdLearning.windowDays, volumeDays = 28
    /// The longest session counts for six weeks. Assumption.
    static let longestDays = 42
    /// Days of sessions `measure` can use (the stroke trend looks back furthest).
    public static let historyDays = volumeDays * 3

    /// Every axis the sessions support on `today`, or why not. The same call with an earlier day and the sessions up
    /// to it gives the picture of then.
    public static func measure(_ sport: RadarSport, sessions all: [RadarSession], athlete: RadarAthlete, today: String)
        -> [RadarAxis: Result<RadarMeasurement, RadarGap>] {
        func since(_ days: Int) -> [RadarSession] {
            let from = PlannedWeek.addDays(today, -(days - 1))
            return all.filter { $0.day >= from && $0.day <= today }
        }
        var out: [RadarAxis: Result<RadarMeasurement, RadarGap>] = [:]
        for axis in sport.axes {
            switch (sport, axis) {
            case (.cycling, .threshold), (.triathlon, .bikeThreshold):
                out[axis] = known(athlete.cyclingPower, estimated: athlete.powerEstimated)
            case (.running, .threshold), (.trail, .threshold), (.triathlon, .threshold):
                out[axis] = known(athlete.criticalSpeed)
            case (.swimming, .threshold), (.triathlon, .swimThreshold):
                out[axis] = known(athlete.swimSpeed)
            case (.cycling, .ceiling): out[axis] = rideCeiling(since(peakDays), athlete)
            case (.running, .ceiling): out[axis] = runCeiling(since(peakDays), athlete)
            case (.cycling, .durability): out[axis] = rideDurability(since(peakDays), athlete)
            case (.running, .durability): out[axis] = runDurability(since(peakDays), athlete)
            case (.trail, .durability): out[axis] = trailDurability(since(peakDays))
            case (.trail, .climbing): out[axis] = slope(since(peakDays), up: true)
            case (.trail, .descending): out[axis] = slope(since(peakDays), up: false)
            case (.swimming, .sprint): out[axis] = swimSprint(since(peakDays))
            case (.swimming, .efficiency): out[axis] = swimEfficiency(all, today: today)
            case (.triathlon, .runOffBike): out[axis] = runOffBike(since(peakDays))
            case (_, .longest): out[axis] = longest(since(longestDays), sport)
            case (_, .volume): out[axis] = volume(all, sport, today: today)
            default: out[axis] = .failure(.notMeasured)
            }
        }
        return out
    }

    static func known(_ value: Double?, estimated: Bool = false) -> Result<RadarMeasurement, RadarGap> {
        guard let value, value > 0 else { return .failure(.notMeasured) }
        return .success(RadarMeasurement(value: value, estimated: estimated))
    }

    static func belongs(_ family: PlannedDay.Family, to sport: RadarSport) -> Bool {
        switch sport {
        case .cycling: return family == .cycling
        case .running: return family == .running
        case .trail: return family == .running || family == .hiking
        case .swimming: return family == .swimming
        case .triathlon: return [.swimming, .cycling, .running].contains(family)
        }
    }

    static func longest(_ sessions: [RadarSession], _ sport: RadarSport) -> Result<RadarMeasurement, RadarGap> {
        // In the pool the longest unbroken swim, not the hour between the walls; open water counts as a whole.
        let seconds = sessions.filter { belongs($0.trace.family, to: sport) }.map { s -> Double in
            guard sport == .swimming, !s.lengths.isEmpty else { return Double(s.trace.seconds) }
            return ThresholdLearning.unbroken(s.lengths).compactMap { run in
                run.last.map { $0.endTs - run[0].startTs }
            }.max() ?? 0
        }.filter { $0 > 0 }
        guard let top = seconds.max() else { return .failure(.notMeasured) }
        return .success(RadarMeasurement(value: top, sessions: seconds.count))
    }

    /// Mean seconds a week over four weeks. Two sessions at least, and the record must reach back four weeks, or the
    /// first week with the app would read as a quarter of the real training.
    static func volume(_ all: [RadarSession], _ sport: RadarSport, today: String) -> Result<RadarMeasurement, RadarGap> {
        let from = PlannedWeek.addDays(today, -(volumeDays - 1))
        let mine = all.filter { $0.day >= from && $0.day <= today && belongs($0.trace.family, to: sport) }
        guard !mine.isEmpty else { return .failure(.notMeasured) }
        guard mine.count >= 2, all.contains(where: { $0.day <= from }) else { return .failure(.tooLittle) }
        let seconds = mine.reduce(0) { $0 + Double($1.trace.seconds) }
        return .success(RadarMeasurement(value: seconds / (Double(volumeDays) / 7), sessions: mine.count))
    }

    static func rideCeiling(_ sessions: [RadarSession], _ athlete: RadarAthlete) -> Result<RadarMeasurement, RadarGap> {
        let rides = sessions.filter { $0.trace.family == .cycling }.map(\.ride)
        guard !rides.isEmpty else { return .failure(.notMeasured) }
        guard let max = athlete.maxHeartRate else { return .failure(.tooLittle) }
        let seconds = Int(ceilingSeconds)
        func hard(_ ride: RideTrace, _ start: Int) -> Bool {
            ThresholdLearning.wasHard(ride.heartRate, endTs: start + seconds, maxHeartRate: max)
        }
        let measured = rides.compactMap { ride in
            ride.power?.best(seconds: seconds).flatMap { hard(ride, $0.startTs) ? $0.mean : nil }
        }
        if let top = measured.max() { return .success(RadarMeasurement(value: top, sessions: measured.count)) }
        if rides.contains(where: { $0.power != nil }) { return .failure(.tooLittle) }
        guard let kg = athlete.weightKg else { return .failure(.notMeasured) }
        let climbed = rides.compactMap {
            ThresholdLearning.hardestClimb($0, seconds: seconds, massKg: kg + ThresholdLearning.defaultGearKg,
                                           maxHeartRate: max)?.value
        }
        guard let top = climbed.max() else { return .failure(.notMeasured) }
        return .success(RadarMeasurement(value: top, estimated: true, sessions: climbed.count))
    }

    static func runCeiling(_ sessions: [RadarSession], _ athlete: RadarAthlete) -> Result<RadarMeasurement, RadarGap> {
        let runs = sessions.filter { $0.trace.family == .running && $0.trace.series[.speed] != nil }
        guard !runs.isEmpty else { return .failure(.notMeasured) }
        guard let max = athlete.maxHeartRate else { return .failure(.tooLittle) }
        let seconds = Int(ceilingSeconds)
        let hard = runs.compactMap { run -> Double? in
            guard let best = run.trace.series[.speed]?.best(seconds: seconds), !downhill(run.trace, best.startTs, seconds),
                  ThresholdLearning.wasHard(run.trace.heartRate, endTs: best.startTs + seconds, maxHeartRate: max)
            else { return nil }
            return best.mean
        }
        guard let top = hard.max() else { return .failure(.tooLittle) }
        return .success(RadarMeasurement(value: top, sessions: hard.count))
    }

    /// More than 1 % down over the effort: gravity's, not the runner's (assumption).
    static func downhill(_ t: SessionTrace, _ start: Int, _ seconds: Int) -> Bool {
        guard let altitude = t.series[.altitude], let a = altitude.mean(from: start - 5, to: start + 5),
              let b = altitude.mean(from: start + seconds - 5, to: start + seconds + 5),
              let v = t.series[.speed]?.mean(from: start, to: start + seconds), v > 0 else { return false }
        return (b - a) / (v * Double(seconds)) < -0.01
    }

    static func rideDurability(_ sessions: [RadarSession], _ athlete: RadarAthlete)
        -> Result<RadarMeasurement, RadarGap> {
        let rides = sessions.filter { $0.trace.family == .cycling && $0.trace.series[.power] != nil }.map(\.ride)
        guard !rides.isEmpty else { return .failure(.notMeasured) }
        guard let kg = athlete.weightKg, let max = athlete.maxHeartRate,
              case .success(let d) = SessionInsights.durability(rides: rides, weightKg: kg, maxHeartRate: max) else {
            return .failure(.tooLittle)
        }
        return .success(RadarMeasurement(value: d.kept, sessions: rides.count))
    }

    /// One minus the drift of steady runs of 90 minutes and more, the median of at least two.
    static func runDurability(_ sessions: [RadarSession], _ athlete: RadarAthlete)
        -> Result<RadarMeasurement, RadarGap> {
        let long = sessions.filter { $0.trace.family == .running && $0.trace.seconds >= 90 * 60 }
        guard !long.isEmpty else { return .failure(.notMeasured) }
        let kept = long.compactMap { run -> Double? in
            guard case .success(let d) = SessionInsights.decoupling(run.trace, maxHeartRate: athlete.maxHeartRate) else {
                return nil
            }
            return 1 - max(0, d.percent) / 100
        }.sorted()
        guard kept.count >= 2 else { return .failure(.tooLittle) }
        let mid = kept.count / 2
        let median = kept.count % 2 == 1 ? kept[mid] : (kept[mid - 1] + kept[mid]) / 2
        return .success(RadarMeasurement(value: median, sessions: kept.count))
    }

    /// Outings of three hours and more: speed of the last third against the first, climbing counted as distance.
    static func trailDurability(_ sessions: [RadarSession]) -> Result<RadarMeasurement, RadarGap> {
        let long = sessions.filter { belongs($0.trace.family, to: .trail) && $0.trace.seconds >= 3 * 3_600 }
        guard !long.isEmpty else { return .failure(.notMeasured) }
        let kept = long.compactMap { s -> Double? in
            let third = s.trace.seconds / 3
            guard let first = effortSpeed(s.trace, s.trace.startTs, s.trace.startTs + third),
                  let last = effortSpeed(s.trace, s.trace.endTs - third, s.trace.endTs), first > 0 else { return nil }
            return min(1, last / first)
        }
        guard let best = kept.max() else { return .failure(.tooLittle) }
        return .success(RadarMeasurement(value: best, sessions: kept.count))
    }

    /// Metres of flat running per second a stretch was worth.
    static func effortSpeed(_ t: SessionTrace, _ from: Int, _ to: Int) -> Double? {
        guard let speed = t.series[.speed], let altitude = t.series[.altitude],
              let v = speed.mean(from: from, to: to, share: SessionInsights.minMeasuredShare) else { return nil }
        var climb = 0.0
        var last: Double?
        for m in stride(from: from, to: to, by: 60) {
            guard let h = altitude.mean(from: m, to: min(to, m + 60)) else { continue }
            if let l = last, h > l { climb += h - l }
            last = h
        }
        return last == nil ? nil : v + flatPerClimb * climb / Double(to - from)
    }

    /// Metres of height an hour over the best ten minutes on slopes of 8 % and more (assumption), from two outings.
    static func slope(_ sessions: [RadarSession], up: Bool) -> Result<RadarMeasurement, RadarGap> {
        let mine = sessions.filter {
            belongs($0.trace.family, to: .trail) && $0.trace.series[.altitude] != nil && $0.trace.series[.speed] != nil
        }
        guard !mine.isEmpty else { return .failure(.notMeasured) }
        let window = 600
        let rates = mine.compactMap { s -> Double? in
            guard let altitude = s.trace.series[.altitude], let speed = s.trace.series[.speed] else { return nil }
            var best: Double?
            for start in stride(from: s.trace.startTs, through: s.trace.endTs - window, by: 30) {
                guard let a = altitude.mean(from: start - 5, to: start + 5),
                      let b = altitude.mean(from: start + window - 5, to: start + window + 5) else { continue }
                let height = up ? b - a : a - b
                guard height > best ?? 0, let v = speed.mean(from: start, to: start + window, share: 0.8), v > 0,
                      height / (v * Double(window)) >= 0.08 else { continue }
                best = height
            }
            return best.map { $0 / Double(window) * 3_600 }
        }
        guard rates.count >= 2, let top = rates.max() else {
            return .failure(rates.isEmpty ? .notMeasured : .tooLittle)
        }
        return .success(RadarMeasurement(value: top, sessions: rates.count))
    }

    static func swimSprint(_ sessions: [RadarSession]) -> Result<RadarMeasurement, RadarGap> {
        let swims = sessions.filter { !$0.lengths.isEmpty }
        guard !swims.isEmpty else { return .failure(.notMeasured) }
        let speeds = swims.flatMap { s in
            ThresholdLearning.unbroken(s.lengths).compactMap { ThresholdLearning.fastest(50, in: $0, day: s.day)?.value }
        }
        guard let top = speeds.max() else { return .failure(.tooLittle) }
        return .success(RadarMeasurement(value: top, sessions: swims.count))
    }

    /// Metres per crawl stroke of the last four weeks against the eight before, both from at least 40 counted lengths of
    /// the same pool (assumption). A longer stroke is only better at the same speed, so the speed may not have fallen by
    /// more than 3 %.
    static func swimEfficiency(_ all: [RadarSession], today: String) -> Result<RadarMeasurement, RadarGap> {
        let recent = PlannedWeek.addDays(today, -(volumeDays - 1)), old = PlannedWeek.addDays(today, -(volumeDays * 3 - 1))
        func lengths(_ from: String, _ to: String) -> [PoolLength] {
            all.filter { $0.day >= from && $0.day <= to }.flatMap(\.lengths)
                .filter { $0.isValid && $0.style == .freestyle && $0.metersPerStroke != nil }
        }
        let now = lengths(recent, today), then = lengths(old, PlannedWeek.addDays(recent, -1))
        guard !now.isEmpty else { return .failure(.notMeasured) }
        let pools = Dictionary(grouping: now, by: \.meters).max { $0.value.count < $1.value.count }
        guard let pool = pools?.key else { return .failure(.tooLittle) }
        let a = now.filter { $0.meters == pool }, b = then.filter { $0.meters == pool }
        guard a.count >= 40, b.count >= 40, let m1 = PoolSwim.mean(a.compactMap(\.metersPerStroke)),
              let m0 = PoolSwim.mean(b.compactMap(\.metersPerStroke)), let v1 = PoolSwim.mean(a.map { $0.meters / $0.seconds }),
              let v0 = PoolSwim.mean(b.map { $0.meters / $0.seconds }), v1 >= 0.97 * v0 else { return .failure(.tooLittle) }
        return .success(RadarMeasurement(value: m1 / m0, sessions: a.count))
    }

    /// Runs of 15 minutes and more that began within 30 minutes of a ride of at least 45 (assumption): the fastest.
    static func runOffBike(_ sessions: [RadarSession]) -> Result<RadarMeasurement, RadarGap> {
        let rides = sessions.filter { $0.trace.family == .cycling && $0.trace.seconds >= 45 * 60 }
        let runs = sessions.filter { run in
            run.trace.family == .running && run.trace.seconds >= 15 * 60
                && rides.contains { (0...1_800).contains(run.trace.startTs - $0.trace.endTs) }
        }
        let speeds = runs.compactMap { run -> Double? in
            if let m = run.distanceM, m > 0 { return m / Double(run.trace.seconds) }
            return run.trace.series[.speed]?.mean(from: run.trace.startTs, to: run.trace.endTs,
                                                  share: SessionInsights.minMeasuredShare)
        }
        guard let top = speeds.max() else { return .failure(.notMeasured) }
        return .success(RadarMeasurement(value: top, sessions: speeds.count))
    }

    // MARK: Together

    /// Difference an axis must show before it counts as a change or a shortfall. Thresholds: what the methods err by
    /// (science.md topics 7 and 30). The others are assumptions.
    static func noise(_ axis: RadarAxis, estimated: Bool) -> Double {
        if estimated { return ThresholdLearning.climbBand }
        switch axis {
        case .threshold, .swimThreshold, .runOffBike: return 0.03
        case .bikeThreshold, .ceiling: return ThresholdLearning.powerBand
        case .durability, .efficiency, .sprint: return 0.03
        case .longest, .volume, .climbing, .descending: return 0.10
        }
    }

    /// Weeks an axis needs to move noticeably, so a gap that cannot be closed any more does not steer the training.
    /// Assumptions.
    static func weeksToMove(_ axis: RadarAxis) -> Double {
        switch axis {
        case .longest, .ceiling, .sprint, .runOffBike: return 4
        case .volume, .climbing, .descending, .efficiency: return 6
        case .threshold, .swimThreshold, .bikeThreshold, .durability: return 8
        }
    }

    /// The radar for a race. `before` is `measure` for an earlier day (four weeks ago), left out when not wanted.
    public static func read(_ race: RadarRace, now: [RadarAxis: Result<RadarMeasurement, RadarGap>],
                            before: [RadarAxis: Result<RadarMeasurement, RadarGap>] = [:],
                            weeksLeft: Double? = nil) -> RadarPicture {
        let needs = needs(race)
        var focus: (axis: RadarAxis, weight: Double)?
        let axes = race.sport.axes.map { axis -> RadarReading in
            guard matters(axis, race) else { return RadarReading(axis: axis, gap: .notForThisRace) }
            switch now[axis] ?? .failure(.notMeasured) {
            case .failure(let gap): return RadarReading(axis: axis, need: needs[axis], gap: gap)
            case .success(let m):
                guard m.value.isFinite, let need = needs[axis] else {
                    return RadarReading(axis: axis, measured: m, gap: .needUnknown)
                }
                let ratio = m.value / need
                let noise = noise(axis, estimated: m.estimated)
                var earlier: Double?
                if case .success(let b)? = before[axis], b.estimated == m.estimated, abs(m.value / b.value - 1) > noise {
                    earlier = b.value / need
                }
                let short = 1 - ratio
                if short > noise {
                    let weight = short * min(1, (weeksLeft ?? .infinity) / weeksToMove(axis))
                    if weight > focus?.weight ?? 0 { focus = (axis, weight) }
                }
                return RadarReading(axis: axis, measured: m, need: need, ratio: ratio, before: earlier)
            }
        }
        return RadarPicture(sport: race.sport, axes: axes, focus: focus?.axis)
    }
}
