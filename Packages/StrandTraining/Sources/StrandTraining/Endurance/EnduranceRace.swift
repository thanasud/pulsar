import Foundation

// MARK: - One race, worked out (S1.4 to S1.7, S1.10)
//
// The door the planner, the race page and the coach use. `EnduranceRace.plan` takes everything known about a race and
// gives back everything the page shows; `demand` says in a few numbers what the course asks for, so the planner can
// choose its key sessions without knowing about gradients or wattage. All of it is codes and numbers; the app words it
// and converts units.
//
// Analysis migration required: no

/// What the athlete brings.
public enum RaceAbility: Codable, Equatable, Sendable {
    case running(RunReference, second: RunReference?, gradient: PersonalGradient)
    case cycling(Rider, RidePower)
}

public struct EnduranceRaceInput: Codable, Equatable, Sendable {
    public var sport: CourseSport
    public var route: CourseRoute
    public var ability: RaceAbility
    public var strategy: PaceStrategy
    public var setting: RaceSetting
    public var terrain: [TerrainMark]
    /// Weight and habits for eating and drinking. `seconds`, `sport`, `heat`, `startMinute` and `safety` are filled in.
    public var fuel: FuelInput?
    public var safety: EnduranceSafety
    public var travelMinutes: Int

    public init(sport: CourseSport, route: CourseRoute, ability: RaceAbility, strategy: PaceStrategy = .steady,
                setting: RaceSetting = RaceSetting(), terrain: [TerrainMark] = [], fuel: FuelInput? = nil,
                safety: EnduranceSafety = EnduranceSafety(), travelMinutes: Int = 0) {
        self.sport = sport; self.route = route; self.ability = ability; self.strategy = strategy
        self.setting = setting; self.terrain = terrain; self.fuel = fuel; self.safety = safety
        self.travelMinutes = travelMinutes
    }
}

public struct EnduranceRacePlan: Codable, Equatable, Sendable {
    public var course: CoursePlan
    public var stations: [StationPlan]
    public var fuel: FuelPlan?
    public var legs: [FuelLeg]
    public var week: [RaceWeekItem]
    /// Empty without a starting time.
    public var day: [RaceDayItem]
    public var recovery: RaceRecovery
    /// The hottest hour of the race. nil without weather.
    public var heat: HeatClass?
    /// The strategies that may be offered.
    public var strategies: [PaceStrategy]
}

/// What the page shows about every race, whether it is one sport or several.
public struct RaceBasics: Equatable, Sendable {
    public var finish: TimeRange
    public var fuel: FuelPlan?
    /// From one aid station to the next; empty for a race of several sports.
    public var legs: [FuelLeg]
    public var week: [RaceWeekItem]
    public var day: [RaceDayItem]
    public var recovery: RaceRecovery
    public var heat: HeatClass?
}

extension EnduranceRacePlan {
    public var basics: RaceBasics {
        RaceBasics(finish: course.finish, fuel: fuel, legs: legs, week: week, day: day, recovery: recovery, heat: heat)
    }
}

extension MultisportRacePlan {
    /// nil while a part has no time.
    public var basics: RaceBasics? {
        finish.map { RaceBasics(finish: $0, fuel: fuel, legs: [], week: week, day: day, recovery: recovery, heat: heat) }
    }
}

/// Why there is no plan.
public enum EnduranceRaceError: String, Error, Codable, CaseIterable, Sendable {
    /// Open warning signs. Only the advice to see a doctor belongs on the page.
    case stopped
    /// Cycling needs a course with height.
    case noElevation
    /// No believable race time, critical speed or critical power, or the wrong kind for the sport.
    case noAbility
}

public enum EnduranceRace {

    /// Works out the race. A strategy the safety layer does not allow is replaced by the hardest one it does.
    public static func plan(_ x: EnduranceRaceInput) throws -> EnduranceRacePlan {
        let allowed = x.safety.strategies
        guard let strongest = allowed.last else { throw EnduranceRaceError.stopped }
        let strategy = allowed.contains(x.strategy) ? x.strategy : strongest
        let course: CoursePlan?
        switch (x.ability, x.sport) {
        case let (.running(ref, second, gradient), .running), let (.running(ref, second, gradient), .trail):
            course = CoursePacing.run(x.route, sport: x.sport, reference: ref, second: second, gradient: gradient,
                                      terrain: x.terrain, strategy: strategy, setting: x.setting)
        case let (.cycling(rider, power), .cycling):
            guard x.route.hasElevation else { throw EnduranceRaceError.noElevation }
            course = CoursePacing.ride(x.route, rider: rider, power: power, strategy: strategy, setting: x.setting)
        default: course = nil
        }
        guard let course else { throw EnduranceRaceError.noAbility }

        let hours = x.setting.weather.map { $0.hours.prefix(Int(course.finish.valueS / 3_600) + 1) } ?? []
        let heat = hours.max { $0.heatLoad < $1.heatLoad }.map(HeatClass.of)
        let fuel = x.fuel.flatMap { f -> FuelPlan? in
            var f = f
            f.seconds = course.finish.valueS; f.sport = x.sport; f.safety = x.safety
            f.startMinute = x.setting.startMinute
            f.heat = heat ?? f.heat
            return RaceFuel.plan(f)
        }
        let night = course.sections.contains { $0.dark == true }
        return EnduranceRacePlan(
            course: course, stations: RaceStations.plan(course, route: x.route, setting: x.setting), fuel: fuel,
            legs: fuel.map { RaceFuel.legs($0, course: course, route: x.route, stations: x.setting.stations) } ?? [],
            week: RaceCalendar.week(sport: x.sport, seconds: course.finish.valueS, fuel: fuel, night: night),
            day: x.setting.startMinute.map { RaceCalendar.day(startMinute: $0, sport: x.sport, finish: course.finish,
                                                              fuel: fuel, travelMinutes: x.travelMinutes) } ?? [],
            recovery: .after(sport: x.sport, seconds: course.finish.valueS), heat: heat,
            strategies: allowed)
    }

    /// The finishing time if the race were today: the same course and ability in neutral weather, the same stops.
    /// The race day's own time differs from it by the forecast alone; training still to come is never added, because
    /// nothing here can promise its effect (science.md topic 8).
    public static func ifToday(_ x: EnduranceRaceInput) -> TimeRange? {
        var x = x
        x.setting.weather = nil
        return try? plan(x).course.finish
    }

    // MARK: For the planner

    /// What the course asks for, in numbers a planner can turn into sessions.
    public struct Demand: Codable, Equatable, Hashable, Sendable {
        public var seconds: Double
        /// Metres of climbing per km.
        public var climbingPerKm: Double
        /// Time on the longest climb, seconds; 0 without one.
        public var longestClimbS: Double
        /// Share of the moving time spent climbing.
        public var climbingShare: Double
        /// Metres of descent on slopes of at least 3 percent.
        public var descentM: Double
        /// Watts to hold on the longest climb, cycling only.
        public var climbWatts: Int?
        /// Things to practise in long sessions.
        public var practise: [Practice]
    }

    public enum Practice: String, Codable, CaseIterable, Sendable {
        case longClimbs, downhill, steepWalking, roughGround, inTheDark, heat, eatingAndDrinking
    }

    public static func demand(_ plan: EnduranceRacePlan, route: CourseRoute) -> Demand {
        let sec = plan.course.sections, climbs = sec.filter { $0.section.kind == .climb }
        let moving = max(1, sec.reduce(0) { $0 + $1.movingS })
        let longest = climbs.max { $0.movingS < $1.movingS }
        let down = sec.filter { $0.section.kind == .descent }.reduce(0) { $0 + $1.section.descentM }
        var practise: [Practice] = []
        // Thresholds are assumptions.
        if (longest?.movingS ?? 0) >= 600 { practise.append(.longClimbs) }
        if plan.course.sport != .cycling, down >= 300 { practise.append(.downhill) }
        if sec.contains(where: \.walk) { practise.append(.steepWalking) }
        if sec.contains(where: { ($0.section.terrain?.timeSurcharge ?? 0) >= 0.15 }) { practise.append(.roughGround) }
        if sec.contains(where: { $0.dark == true }) { practise.append(.inTheDark) }
        if plan.course.finish.valueS > 5_400 { practise.append(.eatingAndDrinking) }
        if plan.heat == .hot || plan.heat == .extreme { practise.append(.heat) }
        return Demand(seconds: plan.course.finish.valueS, climbingPerKm: route.ascentM / max(0.1, route.lengthM / 1_000),
                      longestClimbS: longest?.movingS ?? 0,
                      climbingShare: climbs.reduce(0) { $0 + $1.movingS } / moving, descentM: down,
                      climbWatts: longest?.watts.map { ($0.lowerBound + $0.upperBound) / 2 }, practise: practise)
    }
}

// MARK: - Form on race day

/// How rested the plan leaves the athlete, read from the forecast that exists (`StudioForecast`, the Banister model of
/// topic 8). It describes load against what is usual for this person. It is not a prediction of the result.
public struct RaceDayForm: Codable, Equatable, Hashable, Sendable {
    public enum Freshness: String, Codable, CaseIterable, Sendable { case tired, usual, fresh, veryFresh }
    public enum Direction: String, Codable, CaseIterable, Sendable { case lower, same, higher }

    public var freshness: Freshness
    /// Fitness on race day against today, by more than 5 percent.
    public var fitness: Direction

    /// The last days before the race, taper or hard week, are what is judged and so never part of "usual".
    static let judgedDays = 14

    /// "Usual" is the middle half of the form values of the days before the last two weeks to the race, recorded and
    /// planned (assumption); "very fresh" is above all of them. Tired also takes more fatigue than fitness and fresh
    /// more fitness than fatigue: someone who trained little for weeks is rested every day, and one rested day below
    /// the others is not a tired start.
    ///
    /// nil when the forecast does not reach the race, with under two weeks to compare with, and with fewer than one
    /// training day a week in them: next to a record of nothing, every planned run would read as tiring.
    public static func read(_ f: StudioForecast, raceDay: String, today: String) -> RaceDayForm? {
        guard let race = f.days.first(where: { $0.day == raceDay }) else { return nil }
        let first = StudioDay.add(raceDay, -judgedDays)
        let usual = (f.past + f.days.filter { $0.day < first }).filter { $0.form.isFinite }
        guard usual.count >= 14, race.form.isFinite, usual.filter({ $0.load > 0 }).count * 7 >= usual.count else { return nil }
        let others = usual.map(\.form).sorted()
        let q1 = others[others.count / 4], q3 = others[others.count * 3 / 4]
        let freshness: Freshness = race.form > 0 && race.form > others[others.count - 1] ? .veryFresh
            : (race.form > max(q3, 0) ? .fresh : (race.form < min(q1, 0) ? .tired : .usual))
        let now = (f.days.first { $0.day == today } ?? f.past.last { $0.day <= today } ?? f.days.first)?.fitness ?? 0
        let direction: Direction = now > 0 && race.fitness > now * 1.05 ? .higher
            : (race.fitness < now * 0.95 ? .lower : .same)
        return RaceDayForm(freshness: freshness, fitness: direction)
    }
}
