import Foundation
import StrandAnalytics
import StrandTraining
import WhoopStore

// MARK: - The race page's one snapshot (S1.8 to S1.11)
//
// `RaceSources` is everything stored about a race, read once; `RaceWork.snapshot` works it out without touching the
// store, so the setup can show its preview while the wearer still answers. The app words the result
// (`RacePageModel`), both phones draw the same words.
//
// Analysis migration required: no. Computed when shown, nothing is stored.

extension EnduranceSafety {
    /// The safety record as the race models read it. The one mapping: "all out" is offered nowhere else.
    public init(_ s: TrainingSafety.Settings, age: Int?) {
        self.init(stop: !s.warningSigns.isEmpty, knownCondition: s.knownCondition == true,
                  pulseMedication: s.pulseMedication == true, pregnant: s.lifeState == .pregnant,
                  postpartum: s.lifeState == .postpartum, age: age)
    }
}

/// Everything a race is worked out from.
public struct RaceSources: Sendable {
    public var goal: StudioGoal
    /// The athlete with the wearer's own statements laid over the measured values (`StudioSetup.effectiveProfile`).
    public var profile: AthleteProfile
    public var weightKg: Double?
    public var heightCm: Double?
    public var safety: EnduranceSafety
    public var course: StoredCourse?
    public var weather: SavedWeather?
    public var weatherConsent: Bool?
    public var forecast: StudioForecast?
    public var gradient: PersonalGradient
    public var sweat: SweatTest.Result?
    public var shoes: [RaceShoe]
    public var shoeMetres: [String: Double]
    public var today: String

    public init(goal: StudioGoal, profile: AthleteProfile, weightKg: Double? = nil, heightCm: Double? = nil,
                safety: EnduranceSafety = EnduranceSafety(), course: StoredCourse? = nil, weather: SavedWeather? = nil,
                weatherConsent: Bool? = nil, forecast: StudioForecast? = nil, gradient: PersonalGradient = .everyday,
                sweat: SweatTest.Result? = nil, shoes: [RaceShoe] = [], shoeMetres: [String: Double] = [:],
                today: String) {
        self.goal = goal; self.profile = profile; self.weightKg = weightKg; self.heightCm = heightCm
        self.safety = safety; self.course = course; self.weather = weather; self.weatherConsent = weatherConsent
        self.forecast = forecast; self.gradient = gradient; self.sweat = sweat; self.shoes = shoes
        self.shoeMetres = shoeMetres; self.today = today
    }
}

public struct RaceSnapshot: Sendable {
    /// Why there is no plan.
    public enum Problem: String, Codable, CaseIterable, Sendable {
        /// Open warning signs: only the advice to see a doctor.
        case stopped
        /// No race result, no speed from training.
        case noSpeed
        /// No threshold power.
        case noPower
        /// No body weight, needed on the bike.
        case noWeight
        /// A ride's file without heights.
        case noHeights
        /// No distance and no course.
        case noDistance
        /// The stored course is gone or damaged.
        case courseLost
        /// A sport without a race model (a swim or a row alone).
        case otherSport
    }

    public var goal: StudioGoal
    public var setup: RaceSetup
    public var sport: CourseSport?
    public var route: CourseRoute?
    /// The route is the level stand-in for a race without a file.
    public var flat: Bool
    public var courseName: String?
    public var plan: EnduranceRacePlan?
    /// A triathlon or duathlon: its parts, also when some have no time yet (`MultisportRacePlan.missing`).
    public var multisport: MultisportRacePlan? = nil
    public var problem: Problem?
    public var ifToday: TimeRange?
    public var climbs: [CourseClimb]
    public var weather: RaceWeather?
    public var sun: Daylight.Sun?
    public var form: RaceDayForm?
    public var demand: EnduranceRace.Demand?
    /// Days to the race, negative after it, nil without a date.
    public var daysLeft: Int?
    public var recovery: RaceRecovery.Phase?
    public var sources: RaceSources

    /// What every race has, of one sport or several; nil while there is no time.
    public var basics: RaceBasics? { plan?.basics ?? multisport?.basics }
}

public enum RaceWork {

    /// Hour of day the weather is read at while no start is set (assumption: most races start in the morning).
    public static let usualStart = 9 * 60

    /// The place and day of a race the weather is wanted for.
    public static func wish(_ goal: StudioGoal) -> WeatherWish? {
        guard let day = goal.dueDay, let lat = goal.race?.lat, let lon = goal.race?.lon else { return nil }
        return WeatherWish(id: goal.id, lat: lat, lon: lon, day: day)
    }

    /// Ascent, course and habits as the models take them.
    static func input(_ s: RaceSources, sport: CourseSport, route: CourseRoute, ability: RaceAbility,
                      weather: RaceWeather?, sun: Daylight.Sun?) -> EnduranceRaceInput {
        let setup = s.goal.race ?? RaceSetup()
        let fuel = s.weightKg.map { habits(s, setup, sport: sport, kg: $0) }
        return EnduranceRaceInput(
            sport: sport, route: route, ability: ability, strategy: setup.strategy,
            setting: RaceSetting(startMinute: setup.startMinute, weather: weather, sun: sun, livesAtM: setup.livesAtM,
                                 usedToHeat: setup.usedToHeat, stations: setup.stations),
            terrain: setup.terrain, fuel: fuel, safety: s.safety, travelMinutes: setup.travelMinutes)
    }

    public static func snapshot(_ s: RaceSources) -> RaceSnapshot {
        let setup = s.goal.race ?? RaceSetup(), sport = setup.sport(of: s.goal)
        var out = RaceSnapshot(goal: s.goal, setup: setup, sport: sport, route: nil, flat: false,
                               courseName: s.course?.name, plan: nil, problem: nil, ifToday: nil, climbs: [], weather: nil,
                               sun: nil, form: nil, demand: nil,
                               daysLeft: s.goal.dueDay.flatMap { StudioDay.days(from: s.today, to: $0) },
                               recovery: nil, sources: s)
        if let day = s.goal.dueDay, let forecast = s.forecast {
            out.form = RaceDayForm.read(forecast, raceDay: day, today: s.today)
        }
        guard !s.safety.stop else { out.problem = .stopped; return out }
        if s.goal.multisport != nil {
            multisport(s, into: &out)
            return out
        }
        guard let sport else { out.problem = .otherSport; return out }
        if setup.courseId != nil {
            guard let route = s.course?.route else { out.problem = .courseLost; return out }
            out.route = route
        } else if let d = s.goal.distanceM, let route = CourseRoute.flat(distanceM: d) {
            out.route = route; out.flat = true
        } else { out.problem = .noDistance; return out }
        guard let route = out.route else { return out }
        if !out.flat { out.climbs = CourseSections.climbs(route, sport: sport) }

        out.weather = weather(s, setup)
        // A level stand-in points nowhere, so the wind has no direction on it.
        if out.flat, let n = out.weather?.hours.count { for i in 0..<n { out.weather?.hours[i].windFromDeg = nil } }
        out.sun = sun(s, setup)

        guard let ability = EnduranceRace.ability(s.goal, profile: s.profile, weightKg: s.weightKg, gradient: s.gradient) else {
            out.problem = sport != .cycling ? .noSpeed : (s.profile.criticalPower == nil ? .noPower : .noWeight)
            return out
        }
        let input = input(s, sport: sport, route: route, ability: ability, weather: out.weather, sun: out.sun)
        do {
            let plan = try EnduranceRace.plan(input)
            out.plan = plan
            out.demand = EnduranceRace.demand(plan, route: route)
            out.ifToday = out.weather == nil ? nil : EnduranceRace.ifToday(input)
            if let day = s.goal.dueDay { out.recovery = plan.recovery.phase(on: s.today, raceDay: day) }
        } catch EnduranceRaceError.stopped { out.problem = .stopped
        } catch EnduranceRaceError.noElevation { out.problem = .noHeights
        } catch { out.problem = sport == .cycling ? .noPower : .noSpeed }
        return out
    }

    private static func weather(_ s: RaceSources, _ setup: RaceSetup) -> RaceWeather? {
        s.weather.flatMap { $0.wish == wish(s.goal) ? $0.race(startMinute: setup.startMinute) : nil }
    }

    private static func sun(_ s: RaceSources, _ setup: RaceSetup) -> Daylight.Sun? {
        guard let day = s.goal.dueDay, let lat = setup.lat, let lon = setup.lon else { return nil }
        // Weather of another place or day says nothing about this one, the zone neither.
        let zone = s.weather.flatMap { $0.wish == wish(s.goal) ? $0.answers.first?.timeZoneId : nil }
            .flatMap { TimeZone(identifier: $0) }
        let offset = Daylight.utcOffset(day: day, lon: lon, zone: zone)
        return Daylight.sun(lat: lat, lon: lon, day: day, utcOffsetSeconds: offset)
    }

    /// A race of several sports: no course, one plan over its parts (`MultisportRace`). What it still lacks stands in
    /// that plan, so the page can show the parts it knows.
    private static func multisport(_ s: RaceSources, into out: inout RaceSnapshot) {
        let setup = out.setup
        out.weather = weather(s, setup)
        out.sun = sun(s, setup)
        let fuel = s.weightKg.map { habits(s, setup, sport: .cycling, kg: $0) }
        guard var x = MultisportRaceInput(goal: s.goal, profile: s.profile, weightKg: s.weightKg, fuel: fuel,
                                          weather: out.weather, safety: s.safety) else { return }
        out.multisport = MultisportRace.plan(x)
        guard let plan = out.multisport, plan.finish != nil else { return }
        if x.weather != nil { x.weather = nil; out.ifToday = MultisportRace.plan(x)?.finish }
        if let day = s.goal.dueDay { out.recovery = plan.recovery.phase(on: s.today, raceDay: day) }
    }

    /// Weight and habits as the food model takes them.
    private static func habits(_ s: RaceSources, _ setup: RaceSetup, sport: CourseSport, kg: Double) -> FuelInput {
        FuelInput(seconds: 0, sport: sport, weightKg: kg, heightCm: s.heightCm, trainedCarbsPerHour: setup.trainedCarbs,
                  sweatLitresPerHour: s.sweat?.litresPerHour, usedToCaffeine: setup.usedToCaffeine)
    }

    // MARK: Reading

    /// The stored half of `RaceSources`: course, weather, sweat test and shoes.
    /// The hills are read by the caller (`ownGradient`), who keeps them for the day.
    public static func load(_ s: RaceSources, store: WhoopStore, runs: [ShoeRun], now: Int) async -> RaceSources {
        var s = s
        s.course = await RaceLibrary.course(s.goal.race?.courseId, store: store)
        s.weatherConsent = await RaceWeatherKeeper.consent(store)
        if s.weatherConsent == true { s.weather = await RaceWeatherKeeper.saved(s.goal.id, store: store) }
        s.sweat = await RaceLibrary.sweatTests(store).first.flatMap { try? $0.test.result() }
        s.shoes = await RaceLibrary.shoes(store)
        s.shoeMetres = RaceLibrary.mileage(s.shoes, uses: await RaceLibrary.shoeUses(store), runs: runs)
        return s
    }

    /// The finishing times of a plan's races for its forecast, so it repeats the race page's number.
    public static func times(_ all: [RaceSources]) -> [String: TimeRange] {
        var out: [String: TimeRange] = [:]
        for s in all { out[s.goal.id] = snapshot(s).basics?.finish }
        return out
    }

    /// Newest runs with height the wearer's own hills are read from (assumption; more adds little and costs reading).
    static let gradientRuns = 25

    /// How the wearer's pace changes on hills, from recorded runs with speed and height of the last half year.
    public static func ownGradient(_ store: WhoopStore, now: Int) async -> PersonalGradient {
        let info = (try? await store.sessionSeriesInfo(from: now - 182 * 86_400, to: now)) ?? []
        let high = Set(info.filter { $0.kind == .altitude && $0.measuredSeconds >= 900 }.map(\.key))
        let both = Set(info.filter { $0.kind == .speed && high.contains($0.key) }.map(\.key))
            .filter { AthleteModelPass.family(sport: $0.sport, kind: .other) == .running }
            .sorted { $0.startTs > $1.startTs }.prefix(gradientRuns)
        var seen: [PersonalGradient.Observation] = []
        for key in both {
            let series = (try? await store.sessionSeries(for: key, kinds: [.speed, .altitude])) ?? []
            guard let speed = series.first(where: { $0.kind == .speed })?.grid,
                  let height = series.first(where: { $0.kind == .altitude })?.grid else { continue }
            var d: [Double] = [], e: [Double] = [], t: [Double] = [], metres = 0.0
            for ts in max(speed.firstTs, height.firstTs)..<max(max(speed.firstTs, height.firstTs), min(speed.endTs, height.endTs)) {
                metres += speed.value(at: ts) ?? 0
                guard let h = height.value(at: ts) else { continue }
                d.append(metres); e.append(h); t.append(Double(ts))
            }
            seen += PersonalGradient.observations(distancesM: d, elevationsM: e, secondsS: t)
        }
        return seen.isEmpty ? .everyday : PersonalGradient.learn(seen)
    }
}
