import Foundation

// MARK: - What the wearer said about a race (race page, S1.9)
//
// The answers of the race setup, kept with the goal inside the plan. The course's own points are too many for a plan
// that travels as JSON with every edit: they are stored once in the app's database under `courseId`
// (`StoredCourse`), and the plan only names them.
//
// Analysis migration required: no. The wearer's input.

public struct RaceSetup: Codable, Equatable, Hashable, Sendable {
    /// The stored course, nil for a flat race over the goal's distance.
    public var courseId: String?
    /// Where the race starts, one decimal of a degree (about 10 km), for weather and daylight. nil when unknown.
    public var lat: Double?
    public var lon: Double?
    /// Minutes after local midnight.
    public var startMinute: Int?
    /// Off the road: gradients and ground count, and a course can carry terrain marks.
    public var trail: Bool
    public var strategy: PaceStrategy
    public var shape: SplitShape
    public var stations: [AidStation]
    public var terrain: [TerrainMark]
    /// A result the wearer names; it goes before the speed read from training.
    public var known: RunReference?
    /// Cycling.
    public var position: RidePosition
    public var surface: RideSurface
    public var gearKg: Double
    public var livesAtM: Double
    public var usedToHeat: Bool
    /// Grams of carbohydrate an hour long sessions have been done with, nil when never tried.
    public var trainedCarbs: Double?
    public var usedToCaffeine: Bool
    public var travelMinutes: Int
    public var shoeId: String?
    /// Triathlon and duathlon: seconds in the changing area after the first and the second part, nil for the usual time.
    public var firstChangeS: Int?
    public var secondChangeS: Int?
    /// The swim is in a pool instead of open water.
    public var poolSwim = false
    public var wetsuit = false
    /// Seconds per 100 m the wearer can swim for about half an hour, for the time before a pool session has shown it.
    public var swimPace100S: Int?

    public init(courseId: String? = nil, lat: Double? = nil, lon: Double? = nil, startMinute: Int? = nil,
                trail: Bool = false, strategy: PaceStrategy = .steady, shape: SplitShape = .even,
                stations: [AidStation] = [], terrain: [TerrainMark] = [], known: RunReference? = nil,
                position: RidePosition = .hoods, surface: RideSurface = .roughAsphalt, gearKg: Double = 10,
                livesAtM: Double = 0, usedToHeat: Bool = false, trainedCarbs: Double? = nil,
                usedToCaffeine: Bool = false, travelMinutes: Int = 0, shoeId: String? = nil) {
        self.courseId = courseId; self.lat = lat; self.lon = lon; self.startMinute = startMinute
        self.trail = trail; self.strategy = strategy; self.shape = shape
        self.stations = stations; self.terrain = terrain; self.known = known
        self.position = position; self.surface = surface; self.gearKg = gearKg; self.livesAtM = livesAtM
        self.usedToHeat = usedToHeat; self.trainedCarbs = trainedCarbs; self.usedToCaffeine = usedToCaffeine
        self.travelMinutes = travelMinutes; self.shoeId = shoeId
    }

    /// A field a later version adds, or one that cannot be read, falls back to its default: a plan is never lost
    /// because of a race answer.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = RaceSetup()
        func read<T: Decodable>(_ key: CodingKeys, _ type: T.Type = T.self) -> T? {
            ((try? c.decodeIfPresent(type, forKey: key)) ?? nil)
        }
        self.init(courseId: read(.courseId), lat: read(.lat), lon: read(.lon), startMinute: read(.startMinute),
                  trail: read(.trail) ?? d.trail, strategy: read(.strategy) ?? d.strategy, shape: read(.shape) ?? d.shape,
                  stations: read(.stations) ?? [], terrain: read(.terrain) ?? [], known: read(.known),
                  position: read(.position) ?? d.position, surface: read(.surface) ?? d.surface,
                  gearKg: read(.gearKg) ?? d.gearKg, livesAtM: read(.livesAtM) ?? 0,
                  usedToHeat: read(.usedToHeat) ?? false, trainedCarbs: read(.trainedCarbs),
                  usedToCaffeine: read(.usedToCaffeine) ?? false, travelMinutes: read(.travelMinutes) ?? 0,
                  shoeId: read(.shoeId))
        firstChangeS = read(.firstChangeS); secondChangeS = read(.secondChangeS)
        poolSwim = read(.poolSwim) ?? false; wetsuit = read(.wetsuit) ?? false
        swimPace100S = read(.swimPace100S)
    }

    /// The sport the course model reads for a race of this family; nil for a sport it has no model of.
    public func sport(_ family: PlannedDay.Family?) -> CourseSport? {
        switch family ?? .running {
        case .running: return trail ? .trail : .running
        case .cycling: return .cycling
        default: return nil
        }
    }

    /// The sport of a goal's race. A race of several sports has none of its own: read as a run it would get a run's time.
    public func sport(of goal: StudioGoal) -> CourseSport? { goal.multisport == nil ? sport(goal.family) : nil }

    /// Sets the start from a position as it may leave the phone: rounded before it is even stored.
    public mutating func setPlace(lat: Double?, lon: Double?) {
        guard let lat, let lon, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else {
            self.lat = nil; self.lon = nil; return
        }
        self.lat = OpenMeteo.rounded(lat); self.lon = OpenMeteo.rounded(lon)
    }
}

extension CourseRoute {
    /// A level course of a distance, for a race without a file. Its position means nothing: weather and daylight take
    /// the place the wearer named, and the wind has no direction on it.
    public static func flat(distanceM d: Double) -> CourseRoute? {
        guard d.isFinite, d >= minimumLengthM, d <= maximumLengthM else { return nil }
        let steps = min(maximumSamples - 1, max(1, Int((d / 100).rounded()))), step = d / Double(steps)
        // 111.2 km a degree on the sphere `CourseGeo.distanceM` uses, wrapped far below the pole.
        let samples = (0...steps).map { i -> Sample in
            let x = Double(i) * step
            return Sample(distanceM: i == steps ? d : x, lat: min(80, x / 111_195), lon: 0, elevationM: 10, gradient: 0,
                          bearingDeg: 0)
        }
        return CourseRoute(samples: samples, elevation: .complete, lengthM: d, ascentM: 0, descentM: 0, droppedPoints: 0)
    }
}

/// A course as it is stored: whole numbers in columns, about a tenth of the plain JSON.
public struct StoredCourse: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var addedAt: Int
    var elevation: CourseRoute.Elevation
    var lengthM: Double, ascentM: Double, descentM: Double
    var dropped: Int
    /// Decimetres, 1e-6 degrees, decimetres, 1e-4 and degrees.
    var d: [Int], lat: [Int], lon: [Int], e: [Int], g: [Int], b: [Int]

    public init(id: String, name: String, addedAt: Int, route r: CourseRoute) {
        self.id = id; self.name = name; self.addedAt = addedAt
        elevation = r.elevation; lengthM = r.lengthM; ascentM = r.ascentM; descentM = r.descentM; dropped = r.droppedPoints
        d = r.samples.map { Int(($0.distanceM * 10).rounded()) }
        lat = r.samples.map { Int(($0.lat * 1e6).rounded()) }
        lon = r.samples.map { Int(($0.lon * 1e6).rounded()) }
        e = r.samples.map { Int(($0.elevationM * 10).rounded()) }
        g = r.samples.map { Int(($0.gradient * 1e4).rounded()) }
        b = r.samples.map { Int($0.bearingDeg.rounded()) }
    }

    /// nil for a damaged row.
    public var route: CourseRoute? {
        let n = d.count
        guard n >= 2, [lat.count, lon.count, e.count, g.count, b.count].allSatisfy({ $0 == n }) else { return nil }
        return CourseRoute(samples: (0..<n).map { i in
            CourseRoute.Sample(distanceM: Double(d[i]) / 10, lat: Double(lat[i]) / 1e6, lon: Double(lon[i]) / 1e6,
                               elevationM: Double(e[i]) / 10, gradient: Double(g[i]) / 1e4, bearingDeg: Double(b[i]))
        }, elevation: elevation, lengthM: lengthM, ascentM: ascentM, descentM: descentM, droppedPoints: dropped)
    }
}

// MARK: - The one race time

extension MultisportRaceInput {
    /// A goal's race of several sports with everything the wearer answered; nil for every other goal. A value learned
    /// from training goes before a typed one, a race result named here before the speed from training.
    public init?(goal: StudioGoal, profile: AthleteProfile, weightKg: Double?, fuel: FuelInput? = nil,
                 weather: RaceWeather? = nil, safety: EnduranceSafety = EnduranceSafety()) {
        guard goal.kind == .race, let format = goal.multisport?.format else { return nil }
        let s = goal.race ?? RaceSetup()
        self.init(format: format,
                  swimThreshold: profile.criticalSwimSpeed ?? s.swimPace100S.flatMap(Self.stated),
                  rideThreshold: profile.criticalPower,
                  run: s.known.flatMap { $0.isUsable ? $0 : nil }
                    ?? profile.criticalSpeed.map(EnduranceRace.widened).flatMap(RunReference.criticalSpeed),
                  rider: weightKg.flatMap { $0 > 0 ? Rider(weightKg: $0, gearKg: s.gearKg, position: s.position, surface: s.surface) : nil },
                  fuel: fuel, safety: safety)
        self.weather = weather
        usedToHeat = s.usedToHeat; poolSwim = s.poolSwim; wetsuit = s.wetsuit
        changeS = [s.firstChangeS, s.secondChangeS]
        startMinute = s.startMinute; travelMinutes = s.travelMinutes
    }

    /// A pace a person names is good to about one twentieth (assumption).
    static func stated(_ secondsPer100: Int) -> StudioEstimate? {
        guard (50...300).contains(secondsPer100) else { return nil }
        let v = 100 / Double(secondsPer100)
        return StudioEstimate(value: v, low: v * 0.95, high: v * 1.05, basis: .personal)
    }
}

extension EnduranceRace {
    /// What is known about a runner or rider before a course is chosen.
    public static func ability(_ goal: StudioGoal, profile: AthleteProfile, weightKg: Double?,
                               gradient: PersonalGradient = .everyday) -> RaceAbility? {
        let setup = goal.race ?? RaceSetup()
        switch setup.sport(of: goal) {
        case .running, .trail:
            if let known = setup.known, known.isUsable { return .running(known, second: nil, gradient: gradient) }
            return profile.criticalSpeed.map(widened).flatMap(RunReference.criticalSpeed)
                .map { .running($0, second: nil, gradient: gradient) }
        case .cycling:
            guard let cp = profile.criticalPower, let kg = weightKg, kg > 0 else { return nil }
            let power = RidePower(critical: cp)
            guard power.isUsable else { return nil }
            return .cycling(Rider(weightKg: kg, gearKg: setup.gearKg, position: setup.position, surface: setup.surface),
                            power)
        case nil: return nil
        }
    }

    /// Relative standard error of critical speed from training data at the fewest efforts it is read from (up to 5.8
    /// percent, Karsten et al. 2015, Eur J Appl Physiol 115:197-204). It shrinks with the square root of the efforts;
    /// the estimate's own range stands where it is wider.
    static let trainingDataError = 0.058

    static func widened(_ e: StudioEstimate) -> StudioEstimate {
        let fewest = Double(StudioConstants.csMinEfforts), efforts = max(fewest, Double(e.observations))
        let error = e.value * trainingDataError * (fewest / efforts).squareRoot()
        return StudioEstimate(value: e.value, low: min(e.low, e.value - error), high: max(e.high, e.value + error),
                              basis: e.basis, observations: e.observations)
    }

    /// The finishing time of a running race before its course and weather are known: the course model on a level course
    /// of the goal's distance, with the wearer's own strategy. Every place that shows a race time without the race page
    /// reads this, so no second model answers the same question (the plan forecast used to be about 3 percent faster).
    /// nil for other sports: a ride depends on weight and hills.
    public static func levelTime(_ goal: StudioGoal, profile: AthleteProfile) -> TimeRange? {
        let setup = goal.race ?? RaceSetup()
        guard goal.kind == .race, let sport = setup.sport(of: goal), sport != .cycling, let d = goal.distanceM,
              let ability = ability(goal, profile: profile, weightKg: nil), let route = CourseRoute.flat(distanceM: d)
        else { return nil }
        return try? plan(EnduranceRaceInput(sport: sport, route: route, ability: ability, strategy: setup.strategy))
            .course.finish
    }
    /// A race time as the plan forecast carries it.
    public static func estimate(_ t: TimeRange, goal: StudioGoal, profile: AthleteProfile) -> StudioEstimate {
        let stated = goal.race?.known?.isUsable == true, source = profile.criticalSpeed
        return StudioEstimate(value: t.valueS, low: t.lowS, high: t.highS,
                              basis: stated ? .measured : (source?.basis ?? .population),
                              observations: stated ? 1 : (source?.observations ?? 0))
    }
}
