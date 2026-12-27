import Foundation

// MARK: - Power or pace for every section of a course (S1.5, S1.7, science.md topic 19)
//
// Even effort is the base: it is the best strategy for a long event in both the critical-power and the power-law model
// (Drake et al. 2024) and what the pacing literature recommends for events over two minutes (Abbiss & Laursen 2008,
// Sports Med 38:239-252, doi:10.2165/00007256-200838030-00004). On a course even effort is not even speed. A runner
// slows on a climb by the gradient model. A cyclist gains by pressing a little harder uphill and into the wind and
// easing off downhill (Swain 1997, Med Sci Sports Exerc 29:1104-1108, doi:10.1097/00005768-199708000-00017).
//
// Analysis migration required: no

public enum PaceStrategy: String, Codable, CaseIterable, Sendable {
    /// Well inside what is possible: a first race, a hot day, a long course.
    case safe
    /// A good race with a little left for the end.
    case steady
    /// Everything the estimate allows. Not offered when `EnduranceSafety` says so.
    case allOut

    /// Share of the best possible power or running speed (assumption). Power counts for less speed than it says on the
    /// flat, so cycling steps down further.
    func share(_ sport: CourseSport) -> Double {
        switch (self, sport) {
        case (.allOut, _): return 1
        case (.steady, .cycling): return 0.96
        case (.safe, .cycling): return 0.90
        case (.steady, _): return 0.98
        case (.safe, _): return 0.94
        }
    }
}

/// What is known about the person that limits the plan. The app fills it from the safety layer (`TrainingSafety`:
/// `warningSigns`, `knownCondition`, `pulseMedication`, `lifeState`) and the profile's age.
public struct EnduranceSafety: Codable, Equatable, Hashable, Sendable {
    /// Open warning signs: no race plan at all.
    public var stop: Bool
    /// A known heart, metabolic or kidney disease.
    public var knownCondition: Bool
    /// Medication that changes the pulse.
    public var pulseMedication: Bool
    public var pregnant: Bool
    /// Up to a year after a birth; caffeine is limited as while breastfeeding.
    public var postpartum: Bool
    public var age: Int?

    public init(stop: Bool = false, knownCondition: Bool = false, pulseMedication: Bool = false, pregnant: Bool = false,
                postpartum: Bool = false, age: Int? = nil) {
        self.stop = stop; self.knownCondition = knownCondition; self.pulseMedication = pulseMedication
        self.pregnant = pregnant; self.postpartum = postpartum; self.age = age
    }

    public var isMinor: Bool { (age ?? 30) < 18 }

    /// The strategies that may be offered.
    public var strategies: [PaceStrategy] {
        if stop { return [] }
        if pregnant { return [.safe] }
        return knownCondition || pulseMedication || postpartum || isMinor ? [.safe, .steady] : PaceStrategy.allCases
    }
}

/// A place on the course with food, drink or a time limit.
public struct AidStation: Codable, Equatable, Hashable, Sendable {
    public enum Offer: String, Codable, CaseIterable, Sendable { case water, sportsDrink, food, dropBag, crew }

    public var distanceM: Double
    public var name: String?
    public var offers: [Offer]
    /// Planned stop in seconds.
    public var stopS: Double
    /// Time limit from the start, seconds.
    public var cutoffS: Double?

    public init(distanceM: Double, name: String? = nil, offers: [Offer] = [.water, .food], stopS: Double = 90,
                cutoffS: Double? = nil) {
        self.distanceM = distanceM; self.name = name; self.offers = offers
        self.stopS = stopS.isFinite ? min(86_400, max(0, stopS)) : 0; self.cutoffS = cutoffS
    }
}

public struct SectionPlan: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var section: CourseSection
    /// Cycling: watts to hold.
    public var watts: ClosedRange<Int>?
    /// Running: seconds per km to expect at even effort.
    public var secondsPerKm: Double?
    /// Running: the slope is one to walk.
    public var walk: Bool
    /// Height gained per hour on a climb, metres.
    public var climbPerHourM: Double?
    public var movingS: Double
    /// Race clock at the end of the section, stops included.
    public var arrival: TimeRange
    /// Part of it is run or ridden in the dark. nil when the starting time or place is unknown.
    public var dark: Bool?

    public var id: Int { section.id }
}

public struct CoursePlan: Codable, Equatable, Sendable {
    public enum Note: String, Codable, CaseIterable, Sendable {
        /// The file has no height: the time is the one for a flat course.
        case assumesFlat
        /// Nobody rated the ground of this trail course, so it counts as easy.
        case terrainNotRated
        /// The runner's own hills are not known yet; the everyday model is used.
        case everydayGradient
        /// Weather was not known and is not in the time.
        case noWeather
        /// Usual weather of earlier years, not a forecast.
        case usualWeather
        /// Somewhere the bike has to be pushed.
        case pushing
        /// Slopes beyond what the gradient model was made for (32 percent up, 26 percent down).
        case extremeGradient
        /// Conditions in which a race is a health risk.
        case dangerousHeat
        /// Above 2800 m the effect of height is a guess.
        case highAltitude
    }

    public var sport: CourseSport
    public var strategy: PaceStrategy
    /// Finishing time, stops included.
    public var finish: TimeRange
    public var stopsS: Double
    public var sections: [SectionPlan]
    /// Cycling: mean watts while moving.
    public var meanWatts: Double?
    /// Running: length of a flat course that costs the same.
    public var flatEquivalentM: Double?
    /// Cycling: how much of the rider the ride uses (`RidePower.spent`), 1 being everything.
    public var effort: Double?
    public var notes: [Note]

    /// Moving seconds from the start at each sample of the course, at the expected pace.
    var moving: [Double]
    /// Stations with a stop, in order.
    var stops: [AidStation]

    /// The race clock on reaching a distance, before any stop there.
    public func arrival(at distanceM: Double, on route: CourseRoute) -> TimeRange {
        let i = min(route.sampleIndex(at: distanceM), moving.count - 1), s = route.samples
        var t = moving[i]
        if i + 1 < moving.count, s[i + 1].distanceM > s[i].distanceM {
            let share = min(1, max(0, (distanceM - s[i].distanceM) / (s[i + 1].distanceM - s[i].distanceM)))
            t += (moving[i + 1] - moving[i]) * share
        }
        return range(t + stops.filter { $0.distanceM < distanceM }.reduce(0) { $0 + $1.stopS })
    }

    /// Spreads the uncertainty of the finish over the course in proportion.
    func range(_ t: Double) -> TimeRange {
        guard finish.valueS > 0 else { return TimeRange(lowS: t, valueS: t, highS: t) }
        return TimeRange(lowS: t * finish.lowS / finish.valueS, valueS: t, highS: t * finish.highS / finish.valueS)
    }
}

/// When and in what conditions the course is raced.
public struct RaceSetting: Codable, Equatable, Sendable {
    /// Start, minutes after local midnight.
    public var startMinute: Int?
    public var weather: RaceWeather?
    public var sun: Daylight.Sun?
    /// Height of the place the person lives in, metres.
    public var livesAtM: Double
    /// Has trained in heat for one to two weeks.
    public var usedToHeat: Bool
    public var stations: [AidStation]

    public init(startMinute: Int? = nil, weather: RaceWeather? = nil, sun: Daylight.Sun? = nil, livesAtM: Double = 0,
                usedToHeat: Bool = false, stations: [AidStation] = []) {
        self.startMinute = startMinute; self.weather = weather; self.sun = sun; self.livesAtM = livesAtM
        self.usedToHeat = usedToHeat; self.stations = stations
    }

    func isDark(seconds: Double) -> Bool? {
        guard let startMinute, let sun else { return nil }
        return Daylight.isDark(minute: Double(startMinute) + seconds / 60, sun: sun)
    }

    /// Stations where the runner stops. One at the very end is the finish (the last 1 percent, as GPX files and official
    /// distances rarely agree better).
    func stops(_ route: CourseRoute) -> [AidStation] {
        stations.filter { $0.distanceM > 0 && $0.distanceM < route.lengthM * 0.99 }
            .sorted { $0.distanceM < $1.distanceM }
    }

    /// Stops made before reaching each sample.
    func stopsBefore(_ route: CourseRoute) -> [Double] {
        let list = stops(route)
        var i = 0, sum = 0.0
        return route.samples.map { s in
            while i < list.count, list[i].distanceM < s.distanceM { sum += list[i].stopS; i += 1 }
            return sum
        }
    }
}

public enum CoursePacing {

    // MARK: Running

    /// Slower in the dark on trail (assumption, taken from ai-running-coach, MIT): 5 percent, and on descents steeper
    /// than 2 percent another 0.6 percent per percent of slope, at most 8.
    static func nightLoss(gradient: Double) -> Double {
        0.05 + min(0.08, max(0, (-gradient - 0.02) * 0.6))
    }

    /// Long races are run slower at the end than at the start. In a 100 km race the quickest quarter started slower
    /// than the others for their own average and was faster late on (Renfree et al. 2016, Eur J Sport Sci 16:409-415,
    /// doi:10.1080/17461391.2015.1041061). For efforts from four hours the pace drifts evenly from this much faster than
    /// average to this much slower; the total stays the same. The size is an assumption.
    static let longDrift = 0.05

    /// Plans a run. nil without a usable reference, or when the distance is outside what the time model covers.
    public static func run(_ route: CourseRoute, sport: CourseSport = .running, reference: RunReference,
                           second: RunReference? = nil, gradient: PersonalGradient = .everyday,
                           terrain: [TerrainMark] = [], strategy: PaceStrategy, setting: RaceSetting = RaceSetting())
        -> CoursePlan? {
        let s = route.samples, n = s.count
        guard n > 1, sport != .cycling else { return nil }
        // 1. The course as a flat one: every step costs its length times slope and ground.
        var cost = [Double](repeating: 0, count: n - 1), flat = 0.0, unhilly = 0.0
        for i in 0..<(n - 1) {
            let ds = s[i + 1].distanceM - s[i].distanceM
            let slope = route.hasElevation ? gradient.paceRatio(gradient: s[i].gradient) : 1
            cost[i] = ds * slope * (1 + CourseSections.terrainSurcharge(terrain, at: s[i].distanceM))
            flat += cost[i]; unhilly += ds
        }
        guard let base = RunTime.predict(distanceM: flat, from: reference, second: second) else { return nil }
        let pace = base.valueS / flat / strategy.share(sport)

        // 2. What the day adds: heat, height, wind and night depend on when the runner gets where, so the clock is
        // worked out three times.
        let stops = setting.stopsBefore(route)
        let drift = base.valueS > 4 * 3_600 ? longDrift : 0
        var clock = s.map { base.valueS * $0.distanceM / route.lengthM }
        var lossLow = 0.0, lossHigh = 0.0, moving = 0.0
        for _ in 0..<3 {
            var next = [0.0], low = 0.0, high = 0.0, plain = 0.0
            next.reserveCapacity(n)
            for i in 0..<(n - 1) {
                let ds = s[i + 1].distanceM - s[i].distanceM
                let own = cost[i] * pace * (1 + drift * (2 * s[i].distanceM / route.lengthM - 1))
                let day = dayLoss(route, i, seconds: clock[i], total: clock[n - 1], setting: setting)
                var extra = day.value
                if let w = setting.weather?.at(seconds: clock[i]) {
                    extra += WeatherEffect.windCost(runningMps: ds / own, headwindMps: headwind(w, s[i].bearingDeg))
                }
                if sport == .trail, setting.isDark(seconds: clock[i]) == true {
                    extra += nightLoss(gradient: s[i].gradient)
                }
                next.append(next[i] + own * (1 + extra))
                plain += own; low += own * (day.value - day.low); high += own * (day.high - day.value)
            }
            moving = next[n - 1]
            lossLow = plain > 0 ? low / plain : 0; lossHigh = plain > 0 ? high / plain : 0
            clock = zip(next, stops).map { $0 + $1 }
        }

        // 3. The range: the time itself, the weather, and the hills, whose share of the cost is uncertain by a quarter
        // for a runner whose hills are unknown and by a tenth for one with 20 km of them (assumption).
        let hilly = max(0, flat - unhilly) / flat
        let hillDoubt = hilly * (0.25 - 0.15 * min(1, gradient.learnedM / 20_000))
        let down = RunTime.combine(1 - base.lowS / base.valueS, lossLow, hillDoubt)
        let up = RunTime.combine(base.highS / base.valueS - 1, lossHigh, hillDoubt)
        let stopped = stops[n - 1]
        let finish = TimeRange(lowS: moving * (1 - min(0.5, down)) + stopped, valueS: moving + stopped,
                               highS: moving * (1 + min(1, up)) + stopped)

        var notes = dayNotes(route, setting: setting, total: finish.valueS)
        if !route.hasElevation { notes.append(.assumesFlat) } else if gradient.learnedM == 0, hilly > 0.02 {
            notes.append(.everydayGradient)
        }
        if sport == .trail, terrain.isEmpty { notes.append(.terrainNotRated) }
        if route.hasElevation, s.contains(where: { $0.gradient > GradientPace.upperTangent
            || $0.gradient < GradientPace.lowerTangent }) { notes.append(.extremeGradient) }

        var plan = CoursePlan(sport: sport, strategy: strategy, finish: finish, stopsS: stopped, sections: [],
                              meanWatts: nil, flatEquivalentM: flat, notes: notes,
                              moving: zip(clock, stops).map { $0 - $1 }, stops: setting.stops(route))
        plan.sections = sections(route, sport: sport, terrain: terrain, setting: setting, plan: plan,
                                 watts: nil)
        return plan
    }

    // MARK: Cycling

    /// Share of the base power on each kind of slope (assumption; the direction is Swain 1997). On a descent steeper
    /// than 3 percent more watts buy little speed, and nobody pedals into a bend.
    static func share(gradient: Double, headwindMps: Double) -> Double {
        if gradient < -0.03 { return 0.4 }
        if gradient > 0.03 { return 1.08 }
        return headwindMps > 3 ? 1.04 : 1
    }

    /// Plans a ride alone on the road; a group makes it faster. nil without elevation, without a believable critical
    /// power, or with a power that cannot move the rider.
    public static func ride(_ route: CourseRoute, rider: Rider, power: RidePower, strategy: PaceStrategy,
                            setting: RaceSetting = RaceSetting()) -> CoursePlan? {
        guard route.hasElevation, power.isUsable, route.samples.count > 1 else { return nil }
        let s = route.samples, n = s.count, stops = setting.stopsBefore(route)
        let critical = power.critical.value
        let temperature = setting.weather?.hours.first?.temperatureC ?? 15
        let wet = setting.weather?.hours.contains { $0.rainMm > 0.2 } ?? false

        // The day's losses need the clock and the clock needs the power; both settle in a few rounds together. An
        // effort is `spent` with the 10th power of the watts, so the correction below lands almost at once.
        var base = critical * 0.8, clock = s.map { $0.distanceM / 7 }
        var watts = [Double](repeating: base, count: n), loss = watts.map { _ in WeatherEffect.Loss.none }
        var ride: RideModel.Ride?
        func winds(_ i: Int) -> Double {
            setting.weather?.at(seconds: clock[i]).map { headwind($0, s[i].bearingDeg) } ?? 0
        }
        func roll(_ scale: Double) -> RideModel.Ride? {
            RideModel.ride(route, rider: rider, temperatureC: temperature, wetRoad: wet, wind: winds) {
                watts[$0] * (1 - loss[$0].value) * scale
            }
        }
        for _ in 0..<8 {
            for i in 0..<n {
                loss[i] = dayLoss(route, i, seconds: clock[i], total: clock[n - 1], setting: setting)
                // Never above critical power on a climb unless the whole ride is short enough for it.
                watts[i] = min(max(critical, base), base * share(gradient: s[i].gradient, headwindMps: winds(i)))
            }
            guard let r = roll(1) else { return nil }
            ride = r
            clock = zip(r.elapsedS, stops).map { $0 + $1 }
            let spent = power.spent((0..<(n - 1)).map { (watts[$0], r.elapsedS[$0 + 1] - r.elapsedS[$0]) })
            guard spent > 0 else { return nil }
            let correction = pow(spent, -RidePower.loss.value)
            if abs(correction - 1) < 0.001 { break }
            base = min(critical * 1.3, base * correction)
        }
        // The easier strategies ride the same shape with less.
        let part = strategy.share(.cycling)
        guard ride != nil, let own = roll(part) else { return nil }

        // The range: the power itself, the weather, and 6 percent for drag, rolling and drafting (assumption).
        let mid = loss.map(\.value).reduce(0, +) / Double(n)
        let doubt = RunTime.combine(power.spread(seconds: own.movingS), 0.06)
        let strong = RunTime.combine(doubt, mid - loss.map(\.low).reduce(0, +) / Double(n))
        let weak = RunTime.combine(doubt, loss.map(\.high).reduce(0, +) / Double(n) - mid)
        guard let quick = roll(part * (1 + min(0.5, strong))), let slow = roll(part * (1 - min(0.5, weak)))
        else { return nil }
        let stopped = stops[n - 1]
        let finish = TimeRange(lowS: quick.movingS + stopped, valueS: own.movingS + stopped,
                               highS: slow.movingS + stopped)
        var notes = dayNotes(route, setting: setting, total: finish.valueS)
        if own.pushedM > 0 { notes.append(.pushing) }
        let ridden = (0..<n).map { watts[$0] * (1 - loss[$0].value) * part }
        let work = (0..<(n - 1)).reduce(0) { $0 + ridden[$1] * (own.elapsedS[$1 + 1] - own.elapsedS[$1]) }
        var plan = CoursePlan(sport: .cycling, strategy: strategy, finish: finish, stopsS: stopped, sections: [],
                              meanWatts: work / own.movingS, flatEquivalentM: nil, notes: notes,
                              moving: own.elapsedS, stops: setting.stops(route))
        plan.sections = sections(route, sport: .cycling, terrain: [], setting: setting, plan: plan,
                                 watts: ridden)
        plan.effort = power.spent((0..<(n - 1)).map { (watts[$0] * part, own.elapsedS[$0 + 1] - own.elapsedS[$0]) })
        return plan
    }

    // MARK: Shared

    static func headwind(_ w: RaceConditions, _ bearing: Double) -> Double {
        guard let from = w.windFromDeg else { return 0 }   // strength alone says nothing about help or harm
        return RideModel.headwind(speedMps: w.windMps, fromDeg: from, bearingDeg: bearing)
    }

    /// Heat or cold plus height at one place and time.
    private static func dayLoss(_ route: CourseRoute, _ i: Int, seconds: Double, total: Double, setting: RaceSetting)
        -> WeatherEffect.Loss {
        let heat = setting.weather?.temperatureLoss(at: seconds, total: total, usedToHeat: setting.usedToHeat) ?? .none
        let height = route.hasElevation ? WeatherEffect.altitude(elevationM: route.samples[i].elevationM,
                                                                 livesAtM: setting.livesAtM) : .none
        return WeatherEffect.Loss(low: min(0.6, heat.low + height.low), value: min(0.6, heat.value + height.value),
                                  high: min(0.6, heat.high + height.high))
    }

    private static func dayNotes(_ route: CourseRoute, setting: RaceSetting, total: Double) -> [CoursePlan.Note] {
        var out: [CoursePlan.Note] = []
        if let w = setting.weather, !w.hours.isEmpty {
            if w.kind == .usual { out.append(.usualWeather) }
            let hours = min(w.hours.count, Int(total / 3_600) + 1)
            if w.hours.prefix(hours).contains(where: { HeatClass.of($0) == .extreme }) { out.append(.dangerousHeat) }
        } else { out.append(.noWeather) }
        if (route.highestM ?? 0) > 2_800 { out.append(.highAltitude) }
        return out
    }

    private static func sections(_ route: CourseRoute, sport: CourseSport, terrain: [TerrainMark], setting: RaceSetting,
                                 plan: CoursePlan, watts: [Double]?) -> [SectionPlan] {
        CourseSections.sections(route, sport: sport, terrain: terrain).map { sec in
            let a = route.sampleIndex(at: sec.startM), b = route.sampleIndex(at: sec.endM)
            let moving = max(0, plan.moving[b] - plan.moving[a])
            let from = plan.arrival(at: sec.startM, on: route), to = plan.arrival(at: sec.endM, on: route)
            var target: ClosedRange<Int>?
            if let watts {
                var sum = 0.0, time = 0.0
                for i in a..<max(a + 1, b) where i + 1 < plan.moving.count {
                    let dt = plan.moving[i + 1] - plan.moving[i]
                    sum += watts[i] * dt; time += dt
                }
                let mean = time > 0 ? sum / time : 0
                target = Int((mean * 0.97).rounded())...Int((mean * 1.03).rounded())
            }
            let run = sport != .cycling
            let dark = setting.isDark(seconds: from.valueS).map { $0 || setting.isDark(seconds: to.valueS) == true }
            return SectionPlan(section: sec, watts: target,
                               secondsPerKm: run && sec.lengthM > 0 ? moving / sec.lengthM * 1_000 : nil,
                               walk: run && sec.gradient >= GradientPace.walkingGradient,
                               climbPerHourM: sec.kind == .climb && moving > 0 ? sec.ascentM / moving * 3_600 : nil,
                               movingS: moving, arrival: to, dark: dark)
        }
    }
}
