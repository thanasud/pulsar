import Foundation

// MARK: - Race day of a triathlon or duathlon (S4.3, science.md topics 41, 42 and 44)
//
// `MultisportRace.plan` is the one door: format and athlete in, one `MultisportRacePlan` out, everything the race page
// shows about a race of several sports. It is made of the models the single sports already use: the ride's speed from
// its watts (`RideModel`), the run from what the runner has shown (`RunTime`), eating and drinking (`RaceFuel`). What
// this file adds is how hard each part may be so that the next one still works, and what the ride costs the run.
//
// Codes and numbers only; the app words them and converts units. Every time is an estimate for a flat course in calm
// air and is given as a range.
//
// Analysis migration required: no

public struct MultisportRaceInput: Codable, Equatable, Sendable {
    public var format: StudioMultisport.Format
    /// Threshold swimming speed, metres per second.
    public var swimThreshold: StudioEstimate?
    /// Threshold power on the bike, watts.
    public var rideThreshold: StudioEstimate?
    /// What the runner has shown; `RunReference.criticalSpeed` reads it from the threshold speed.
    public var run: RunReference?
    /// Rider and bicycle. Without a weight there is no speed from watts.
    public var rider: Rider?
    /// One weather for the whole race; `weather` goes before it.
    public var conditions: RaceConditions?
    /// Weight and habits for eating; `seconds`, `sport`, `heat`, `startMinute` and `safety` are filled in.
    public var fuel: FuelInput?
    public var safety: EnduranceSafety
    /// The weather hour by hour from the start: each run takes the hour it falls into.
    public var weather: RaceWeather?
    public var usedToHeat = false
    /// Swum in a pool: no way around the buoys and no wetsuit.
    public var poolSwim = false
    public var wetsuit = false
    /// The wearer's own seconds for the first and the second change; nil or a missing one is the format's usual time.
    public var changeS: [Int?] = []
    public var startMinute: Int?
    public var travelMinutes = 0

    public init(format: StudioMultisport.Format, swimThreshold: StudioEstimate? = nil,
                rideThreshold: StudioEstimate? = nil, run: RunReference? = nil, rider: Rider? = nil,
                conditions: RaceConditions? = nil, fuel: FuelInput? = nil, safety: EnduranceSafety = EnduranceSafety()) {
        self.format = format; self.swimThreshold = swimThreshold; self.rideThreshold = rideThreshold; self.run = run
        self.rider = rider; self.conditions = conditions; self.fuel = fuel; self.safety = safety
    }

    /// What the weather `at` seconds after the start costs a run of this length.
    func weatherLoss(at: Double, runSeconds s: Double) -> WeatherEffect.Loss {
        if let weather { return weather.temperatureLoss(at: at, total: s, usedToHeat: usedToHeat) }
        return conditions.map { WeatherEffect.temperature($0, seconds: s, usedToHeat: usedToHeat) } ?? .none
    }

    /// The input as the planner's profile knows the athlete.
    public init(format: StudioMultisport.Format, profile: AthleteProfile, weightKg: Double?,
                conditions: RaceConditions? = nil, fuel: FuelInput? = nil, safety: EnduranceSafety = EnduranceSafety()) {
        self.init(format: format, swimThreshold: profile.criticalSwimSpeed, rideThreshold: profile.criticalPower,
                  run: profile.criticalSpeed.flatMap(RunReference.criticalSpeed), rider: weightKg.map { Rider(weightKg: $0) },
                  conditions: conditions, fuel: fuel ?? weightKg.map { FuelInput(seconds: 0, sport: .cycling, weightKg: $0) },
                  safety: safety)
    }
}

/// Race day split by discipline: what the race page draws.
public struct MultisportRacePlan: Codable, Equatable, Sendable {

    public struct Leg: Codable, Equatable, Sendable {
        public var family: PlannedDay.Family
        public var distanceM: Double
        /// How it should feel, for everyone.
        public var effort: StudioEffort
        /// nil while the ability it needs is unknown (`missing`).
        public var time: TimeRange?
        /// Ride: watts to hold.
        public var watts: ClosedRange<Int>?
        /// Ride: the share of threshold power the watts come from, shown as "Race effort on the bike".
        public var thresholdShare: Double?
        /// Swim: seconds per 100 m. Run: seconds per kilometre. Quickest first.
        public var pace: ClosedRange<Int>?
        /// Run after the ride: how much slower than a race of that length alone, a share.
        public var slowerAfterRide: WeatherEffect.Loss?
        /// What to eat and drink during the leg.
        public var carbsG: Int?
        public var drinkMl: Int?
    }

    /// What has to be known before a leg can be timed. Each is one the wearer can test or enter.
    public enum Missing: String, Codable, CaseIterable, Sendable { case swimThreshold, rideThreshold, bodyWeight, runThreshold }

    public var format: StudioMultisport.Format
    public var legs: [Leg]
    /// The time in the changing area between leg `i` and the next.
    public var changes: [TimeRange]
    /// The whole race; nil while a leg has no time.
    public var finish: TimeRange?
    public var fuel: FuelPlan?
    public var missing: [Missing]
    /// The days around the race. The week needs no time and always stands; the race day needs a start and a finish.
    public var week: [RaceWeekItem] = []
    public var day: [RaceDayItem] = []
    public var recovery = RaceRecovery(restDays: 0, easyDays: 0, returnDays: 0)
    /// The hottest hour of the race. nil without weather.
    public var heat: HeatClass?

    /// The three parts as the radar takes them, nil while a leg has no time or for a duathlon.
    public var radarRace: RadarRace? {
        guard format.isTriathlon, let finish, legs.count == 3, let swim = legs[0].time, let ride = legs[1].time,
              let run = legs[2].time else { return nil }
        var race = RadarRace(sport: .triathlon, seconds: finish.valueS, distanceM: format.distanceM,
                             watts: legs[1].watts.map { Double($0.lowerBound + $0.upperBound) / 2 })
        race.swim = .init(seconds: swim.valueS, distanceM: legs[0].distanceM)
        race.bike = .init(seconds: ride.valueS, distanceM: legs[1].distanceM)
        race.run = .init(seconds: run.valueS, distanceM: legs[2].distanceM)
        return race
    }
}

public enum MultisportRace {

    // MARK: How hard

    /// The share of threshold power the ride is planned at, so the run still works. Measured averages: trained male
    /// triathletes rode at 83 % of the power at the respiratory compensation point in a sprint and 76 % in an Olympic
    /// distance race (Andrade 2023); trained Ironman athletes chose 69 % of the power at the ventilatory threshold for
    /// five hours (Laursen 2002). The planned values sit close to them; the half distance lies between its neighbours by
    /// assumption, since no study of it was found (science.md topic 42).
    public static func rideShare(_ f: StudioMultisport.Format) -> Double {
        switch f {
        case .triSprint, .duSprint: return 0.85
        case .triOlympic, .duStandard: return 0.80
        case .triHalf: return 0.75
        case .triFull: return 0.68
        }
    }

    /// The share of threshold swimming speed. Swimming at 80 to 85 % of the best time trial made the ride and the whole
    /// sprint race faster than swimming it all out (Peeling 2005); in races athletes swam at 102 to 106 % of critical
    /// speed (Andrade 2023) and the best over 10 km at 93 % (Fujito 2025). The values between are an assumption on the
    /// calm side.
    static func swimShare(_ f: StudioMultisport.Format) -> Double {
        switch f {
        case .triSprint, .duSprint: return 0.98
        case .triOlympic, .duStandard: return 0.97
        case .triHalf: return 0.95
        case .triFull: return 0.92
        }
    }

    /// How much slower the run is than the same distance run alone. Running after a ride cost 1.6 to 11.6 % more energy,
    /// least in elite athletes (Millet & Vleck 2000), and 7 % more oxygen after 40 km (Hue 1998). The half and the full
    /// distance are an assumption.
    static func runLoss(_ f: StudioMultisport.Format) -> WeatherEffect.Loss {
        switch f {
        case .triSprint, .duSprint, .triOlympic, .duStandard: return .init(low: 0.02, value: 0.05, high: 0.12)
        case .triHalf: return .init(low: 0.03, value: 0.08, high: 0.15)
        case .triFull: return .init(low: 0.05, value: 0.12, high: 0.25)
        }
    }

    /// The duathlon's first run is held back a little for what follows. Assumption.
    static let firstRunLoss = WeatherEffect.Loss(low: 0.01, value: 0.03, high: 0.06)
    /// Swimmers in open water cover more than the course: up to one twentieth. Assumption.
    static let detour = 0.05
    /// A wetsuit made 1500 m 3.2 % and 400 m 5.0 % faster in fourteen swimmers (Cordain & Kopriva 1991); a review calls
    /// the size of the gain uncertain (Quagliarotti 2021). Taken a little below the longer distance, from nothing to 5 %.
    static let wetsuitGain = 0.03
    /// Wind, corners and traffic on the ride, as a share of its time. Assumption.
    static let rideSpread = 0.05

    // MARK: The plan

    public static func plan(_ x: MultisportRaceInput) -> MultisportRacePlan? {
        guard !x.safety.stop else { return nil }
        var missing: [MultisportRacePlan.Missing] = []
        func lacks(_ m: MultisportRacePlan.Missing) { if !missing.contains(m) { missing.append(m) } }
        let effort = MultisportContent.effort(x.format)
        var legs: [MultisportRacePlan.Leg] = []
        for (i, part) in x.format.legs.enumerated() {
            var leg = MultisportRacePlan.Leg(family: part.family, distanceM: part.distanceM, effort: effort)
            switch part.family {
            case .swimming:
                guard let css = x.swimThreshold, css.value > 0 else { lacks(.swimThreshold); break }
                let suit = x.wetsuit && !x.poolSwim ? wetsuitGain : 0
                let share = swimShare(x.format), speed = css.value / (1 - suit)
                let time = part.distanceM / (speed * share)
                let own = spread(css)
                leg.time = TimeRange(lowS: time * (1 - own - 0.02), valueS: time,
                                     highS: time * (1 + RunTime.combine(own, x.poolSwim ? 0 : detour, suit)))
                leg.pace = whole(100 / (speed * (share + 0.02))...100 / (speed * (share - 0.02)))
            case .cycling:
                leg.thresholdShare = rideShare(x.format)
                guard let cp = x.rideThreshold, RidePower(critical: cp).isUsable else { lacks(.rideThreshold); break }
                let ride = watts(distanceM: part.distanceM, share: rideShare(x.format), power: RidePower(critical: cp),
                                 rider: x.rider)
                leg.watts = whole(ride.watts * 0.97...ride.watts * 1.03)
                leg.thresholdShare = ride.watts / cp.value
                guard let rider = x.rider else { lacks(.bodyWeight); break }
                let wide = RunTime.combine(RidePower(critical: cp).spread(seconds: ride.seconds), 0.02)
                func seconds(_ w: Double) -> Double {
                    RideModel.speed(powerW: w, gradient: 0, rider: rider).map { part.distanceM / max(1, $0) } ?? ride.seconds
                }
                leg.time = TimeRange(lowS: seconds(ride.watts * (1 + wide)) * (1 - rideSpread / 2), valueS: ride.seconds,
                                     highS: seconds(ride.watts * (1 - wide)) * (1 + rideSpread))
            default:
                guard let ref = x.run, let alone = RunTime.predict(distanceM: part.distanceM, from: ref) else {
                    lacks(.runThreshold); break
                }
                let loss = i == 0 ? firstRunLoss : runLoss(x.format)
                if i > 0 { leg.slowerAfterRide = loss }
                let before = legs.indices.reduce(0.0) { $0 + (legs[$1].time?.valueS ?? 0) + changeS(x, $1).valueS }
                let heat = x.weatherLoss(at: before + alone.valueS / 2, runSeconds: alone.valueS)
                let time = alone.valueS * (1 + loss.value) * (1 + heat.value)
                let up = RunTime.combine(alone.highS / alone.valueS - 1, loss.high - loss.value, heat.high - heat.value)
                let down = RunTime.combine(1 - alone.lowS / alone.valueS, loss.value - loss.low, heat.value - heat.low)
                leg.time = TimeRange(lowS: time * (1 - down), valueS: time, highS: time * (1 + up))
                let pace = time / (part.distanceM / 1_000)
                leg.pace = whole(pace * 0.98...pace * 1.02)
            }
            legs.append(leg)
        }
        let changes = (0..<x.format.legs.count - 1).map { changeS(x, $0) }
        let times = legs.compactMap(\.time)
        let finish = times.count == legs.count ? sum(times + changes) : nil
        let during = x.weather.map { Array($0.hours.prefix(Int((finish?.valueS ?? 0) / 3_600) + 1)) }
            ?? x.conditions.map { [$0] } ?? []
        let heat = during.max { $0.heatLoad < $1.heatLoad }.map(HeatClass.of)
        var fuel: FuelPlan?
        if let finish, var f = x.fuel {
            f.seconds = finish.valueS; f.sport = .cycling; f.safety = x.safety
            f.startMinute = x.startMinute
            f.heat = heat ?? f.heat
            fuel = RaceFuel.plan(f)
            if let fuel { share(fuel, over: &legs) }
        }
        // Without a time the days around the race go by the planner's round paces.
        let usual = x.format.legs.map { $0.distanceM / 1_000 * (StudioDuration.defaultPaceSPerKm[$0.family] ?? 360) }
        let each = zip(legs, usual).map { (family: $0.family, s: $0.time?.valueS ?? $1) }
        let seconds = finish?.valueS ?? each.reduce(0) { $0 + $1.s }
        let runS = each.filter { $0.family == .running }.reduce(0) { $0 + $1.s }
        return MultisportRacePlan(
            format: x.format, legs: legs, changes: changes, finish: finish, fuel: fuel, missing: missing,
            week: RaceCalendar.week(multisportSeconds: seconds, fuel: fuel),
            day: finish.flatMap { f in x.startMinute.map {
                RaceCalendar.day(startMinute: $0, multisportFinish: f, fuel: fuel, travelMinutes: x.travelMinutes)
            } } ?? [],
            recovery: .after(multisportSeconds: seconds, runSeconds: runS),
            heat: heat)
    }

    /// The change after leg `i`: the wearer's own time a quarter either way, else the format's usual one. The last leg
    /// has none. The widths are assumptions.
    private static func changeS(_ x: MultisportRaceInput, _ i: Int) -> TimeRange {
        guard i < x.format.legs.count - 1 else { return TimeRange(lowS: 0, valueS: 0, highS: 0) }
        if i < x.changeS.count, let own = x.changeS[i].map(Double.init), own > 0 {
            return TimeRange(lowS: own * 0.8, valueS: own, highS: own * 1.25)
        }
        let each = usualChange(x.format)
        return TimeRange(lowS: each * 0.6, valueS: each, highS: each * 1.8)
    }

    /// Seconds one change usually takes at this format (science.md topic 44, an assumption).
    public static func usualChange(_ f: StudioMultisport.Format) -> Double {
        Double(f.transitionMinutes) * 60 / Double(f.legs.count - 1)
    }

    /// The watts of the ride and the seconds they take on the flat: the format's share, never more than the rider can
    /// hold for that long.
    static func watts(distanceM: Double, share: Double, power: RidePower, rider: Rider?) -> (watts: Double, seconds: Double) {
        let planned = power.critical.value * share
        guard let rider else { return (planned, distanceM / 1_000 * 120) }
        var watts = planned, seconds = distanceM / 1_000 * 120
        for _ in 0..<4 {
            guard let v = RideModel.speed(powerW: watts, gradient: 0, rider: rider), v > 0 else { break }
            seconds = distanceM / v
            watts = min(planned, power.sustainable(seconds: seconds))
        }
        return (watts, seconds)
    }

    /// Food goes where the stomach takes it: nothing in the water, the upper amount on the bike, the lower on the run.
    /// More carbohydrate on the bike made the run after it 4 % faster (McGawley 2012); athletes who ate more in long
    /// races finished sooner and had more stomach trouble (Pfeiffer 2012). Who eats how much where is an assumption.
    private static func share(_ fuel: FuelPlan, over legs: inout [MultisportRacePlan.Leg]) {
        for i in legs.indices {
            guard let s = legs[i].time?.valueS else { continue }
            let onBike = legs[i].family == .cycling
            guard legs[i].family != .swimming else { legs[i].carbsG = 0; legs[i].drinkMl = 0; continue }
            let carbs = Double(onBike ? fuel.carbsPerHour.upperBound : fuel.carbsPerHour.lowerBound)
            let drink = Double(onBike ? fuel.drinkMlPerHour.upperBound : fuel.drinkMlPerHour.lowerBound)
            legs[i].carbsG = Int((carbs * s / 3_600 / 5).rounded()) * 5
            legs[i].drinkMl = Int((drink * s / 3_600 / 50).rounded()) * 50
        }
    }

    // MARK: Ranges

    /// The sum of several estimates. They miss independently of each other, so their widths add as squares.
    static func sum(_ all: [TimeRange]) -> TimeRange {
        let value = all.reduce(0) { $0 + $1.valueS }
        func width(_ w: (TimeRange) -> Double) -> Double { all.reduce(0) { $0 + w($1) * w($1) }.squareRoot() }
        return TimeRange(lowS: value - width { $0.valueS - $0.lowS }, valueS: value,
                         highS: value + width { $0.highS - $0.valueS })
    }

    private static func spread(_ e: StudioEstimate) -> Double {
        min(0.15, max(0.02, max(e.high - e.value, e.value - e.low, 0) / max(0.01, e.value)))
    }

    private static func whole(_ r: ClosedRange<Double>) -> ClosedRange<Int> {
        let low = Int(r.lowerBound.rounded())
        return low...max(low, Int(r.upperBound.rounded()))
    }
}
