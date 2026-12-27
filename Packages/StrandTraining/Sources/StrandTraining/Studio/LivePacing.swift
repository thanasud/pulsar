import Foundation

// MARK: - Live pacing (training overhaul S5.4, R12)
//
// What a watch or phone shows while a guided endurance session runs: the range to hold now, where the wearer is in it,
// what comes next and when, and whether they run ahead of the plan or behind it. `GuidedPlayer` says where the session
// stands; this reads it and the latest values. The screens only draw it.
//
// Ahead and behind compare the time taken with the time the distance covered takes inside the planned pace range:
// faster than its fast end is ahead, slower than its slow end behind, anywhere inside is on plan. Only steps with a
// pace count; a ride held by watts or a run held by pulse has no ahead or behind and says none.
//
// Analysis migration required: no. Nothing here is stored.

public struct LivePacing: Equatable, Codable, Sendable {
    public enum Measure: String, Codable, CaseIterable, Sendable { case power, pace, heartRate }

    /// The range to hold. Pace in seconds per kilometre, `low` the fast end (a swim shows it per 100 m), watts, or
    /// beats a minute.
    public struct Band: Equatable, Codable, Sendable {
        public var measure: Measure
        public var low: Int
        public var high: Int

        public init(measure: Measure, low: Int, high: Int) { self.measure = measure; self.low = low; self.high = high }
    }

    /// Where the wearer is, always in terms of effort: `below` means go harder, for a pace as for watts.
    public enum Position: String, Codable, CaseIterable, Sendable { case below, inside, above }

    /// What ends the current step.
    public enum Change: Equatable, Codable, Sendable {
        case seconds(Int)
        case meters(Double)
        /// The pulse falling below `bpm`, at the latest after `atMostSeconds`.
        case pulseBelow(bpm: Int, atMostSeconds: Int)
        /// The wearer pressing Next.
        case wearer
    }

    public enum Direction: String, Codable, CaseIterable, Sendable { case harder, easier, same }

    public struct Upcoming: Equatable, Codable, Sendable {
        public var role: StudioStep.Role?
        public var effort: StudioEffort?
        public var band: Band?
        /// Against the step now; nil when neither the ranges nor the efforts can be compared.
        public var direction: Direction?
    }

    public enum Standing: String, Codable, CaseIterable, Sendable { case ahead, onPlan, behind }

    /// The latest values, nil where nothing is measured.
    public struct Reading: Equatable, Sendable {
        public var watts: Int?
        public var paceSecondsPerKm: Double?
        public var heartRate: Int?

        public init(watts: Int? = nil, paceSecondsPerKm: Double? = nil, heartRate: Int? = nil) {
            self.watts = watts; self.paceSecondsPerKm = paceSecondsPerKm; self.heartRate = heartRate
        }
    }

    public var stepIndex: Int
    public var stepCount: Int
    public var role: StudioStep.Role?
    public var effort: StudioEffort?
    public var swim: Bool
    public var paused: Bool
    public var finished: Bool
    public var band: Band?
    /// The value `band` is about, as measured now.
    public var value: Int?
    public var position: Position?
    public var change: Change?
    /// Nil in the last step.
    public var next: Upcoming?
    public var standing: Standing?
    /// Seconds ahead or behind, 0 on plan; nil without a pace to compare.
    public var standingSeconds: Int?
    /// The watts a trainer should hold now (`FTMSTrainerControl.setTarget`); nil when the step names none and no
    /// critical power is known.
    public var trainerWatts: Int?

    /// The time ahead or behind so far, kept beside the `GuidedPlayer` and fed with every tick.
    public struct Ledger: Equatable, Codable, Sendable {
        /// Seconds spent, and the seconds the covered distance takes at the fast and the slow end, in steps with a pace.
        public private(set) var spent = 0.0
        public private(set) var fastest = 0.0
        public private(set) var slowest = 0.0

        public init() {}

        /// `step` is the step that was running during these seconds: read it before the player's own `tick`.
        public mutating func add(seconds: Int, meters: Double, step: GuidedStep?) {
            guard let band = step?.paceBand, seconds >= 0, meters.isFinite else { return }
            spent += Double(seconds)
            fastest += max(0, meters) / 1000 * Double(band.lowerBound)
            slowest += max(0, meters) / 1000 * Double(band.upperBound)
        }

        /// Seconds ahead (positive), behind (negative) or 0; nil before any step with a pace.
        public var seconds: Int? {
            guard spent > 0 else { return nil }
            if spent < fastest { return Int((fastest - spent).rounded()) }
            if spent > slowest { return -Int((spent - slowest).rounded()) }
            return 0
        }
    }

    /// The readout for now. `criticalPower` turns a step that names only an effort into trainer watts.
    public static func now(_ player: GuidedPlayer, reading: Reading, ledger: Ledger = Ledger(),
                           criticalPower: Double? = nil) -> LivePacing {
        let step = player.isFinished ? nil : player.step
        let band = step.flatMap(band(of:))
        let value: Int? = band.flatMap {
            switch $0.measure {
            case .power: return reading.watts
            case .pace: return reading.paceSecondsPerKm.flatMap { $0 > 0 && $0 < 100_000 ? Int($0.rounded()) : nil }
            case .heartRate: return reading.heartRate.flatMap { $0 > 0 ? $0 : nil }
            }
        }
        var upcoming: Upcoming?
        if let step, let next = player.next, next.startCue != .done {
            let nextBand = Self.band(of: next)
            upcoming = Upcoming(role: next.role, effort: next.effort, band: nextBand,
                                direction: direction(from: (band, step.effort), to: (nextBand, next.effort)))
        }
        let seconds = ledger.seconds
        return LivePacing(
            stepIndex: player.current, stepCount: player.stepCount, role: step?.role, effort: step?.effort,
            swim: step?.swim ?? false, paused: player.paused, finished: player.isFinished, band: band, value: value,
            position: band.flatMap { b in value.map { position($0, in: b) } }, change: step.map { change(in: player, step: $0) },
            next: upcoming, standing: seconds.map { $0 > 0 ? .ahead : $0 < 0 ? .behind : .onPlan },
            standingSeconds: seconds.map(abs), trainerWatts: step.flatMap { trainerWatts(for: $0, criticalPower: criticalPower) })
    }

    /// The one range a step is held by: watts before pace before pulse, the order from the quickest to the slowest to
    /// answer a change of effort.
    public static func band(of step: GuidedStep) -> Band? {
        if let b = step.powerBand { return Band(measure: .power, low: b.lowerBound, high: b.upperBound) }
        if let b = step.paceBand { return Band(measure: .pace, low: b.lowerBound, high: b.upperBound) }
        if let b = step.heartRateBand { return Band(measure: .heartRate, low: b.lowerBound, high: b.upperBound) }
        return nil
    }

    static func position(_ value: Int, in band: Band) -> Position {
        if value >= band.low, value <= band.high { return .inside }
        let smaller = value < band.low
        // A smaller number is a faster pace, so more effort.
        return (band.measure == .pace) == smaller ? .above : .below
    }

    static func direction(from now: (band: Band?, effort: StudioEffort?),
                          to next: (band: Band?, effort: StudioEffort?)) -> Direction? {
        if let a = now.band, let b = next.band, a.measure == b.measure {
            let step = (b.low + b.high) - (a.low + a.high)
            if step == 0 { return .same }
            return (step > 0) == (a.measure != .pace) ? .harder : .easier
        }
        guard let a = now.effort, let b = next.effort else { return nil }
        return a == b ? .same : b > a ? .harder : .easier
    }

    private static func change(in player: GuidedPlayer, step: GuidedStep) -> Change {
        switch step.length {
        case .seconds: return .seconds(player.secondsLeft ?? 0)
        case .meters: return .meters(player.metersLeft ?? 0)
        case .untilHeartRateBelow(let bpm, _): return .pulseBelow(bpm: bpm, atMostSeconds: player.secondsLeft ?? 0)
        case .open: return .wearer
        }
    }

    /// The middle of the step's watts, else of the share its effort stands for.
    public static func trainerWatts(for step: GuidedStep, criticalPower: Double?) -> Int? {
        if let b = step.powerBand { return (b.lowerBound + b.upperBound) / 2 }
        guard let cp = criticalPower, cp > 0, cp < 3_000, let effort = step.effort,
              let share = StudioTargetResolver.criticalPowerShare[effort] else { return nil }
        return Int((cp * (share.lowerBound + share.upperBound) / 2).rounded())
    }
}
