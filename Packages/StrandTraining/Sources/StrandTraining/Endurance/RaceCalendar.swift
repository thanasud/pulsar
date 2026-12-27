import Foundation

// MARK: - Race week, race day, splits and the time after (S1.10, science.md topic 21)
//
// What to do when, as codes the app words. The training itself in these days is the planner's; the entries here are
// what surrounds it. Times are practice (assumptions) unless a source is named.
//
// Analysis migration required: no

public struct RaceWeekItem: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// The last session with race pace: volume falls in a taper, intensity stays (Bosquet 2007, topic 4).
        case lastRacePace
        case easyOnly
        case restDay
        /// Fifteen to twenty easy minutes with a few short pick-ups.
        case looseningUp
        case checkForecast
        case checkKit
        case testLamp
        case readRules
        case familiarFoodOnly
        case loadCarbs
        case packBag
        /// Two good nights before, because the last one is often short.
        case sleepWell
        /// Triathlon and duathlon: both changes once with everything that will be worn.
        case practiseChanges
    }

    /// 7 ... 1; the race day has its own timetable.
    public var daysBefore: Int
    public var kind: Kind
}

public struct RaceDayItem: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case wake, breakfast, drinkBefore, leave, caffeine, toiletAndBag, warmUp, lineUp, start, finish
        /// Triathlon and duathlon: bicycle, shoes and helmet to one's place in the changing area.
        case setUpPlace
    }

    public var kind: Kind
    /// Minutes from the start, negative before it.
    public var offset: Int
    /// Minutes after local midnight of the race day; negative on the evening before, above 1440 on the next day.
    public var minute: Int
}

public enum RaceCalendar {

    /// The week before. `fuel` decides about loading, `night` about the lamp.
    public static func week(sport: CourseSport, seconds: Double, fuel: FuelPlan?, night: Bool) -> [RaceWeekItem] {
        var out: [(Int, RaceWeekItem.Kind)] = [(7, .readRules), (6, .checkKit), (5, .lastRacePace), (4, .easyOnly),
                                               (3, .easyOnly), (3, .checkForecast), (2, .restDay), (2, .sleepWell),
                                               (1, .looseningUp), (1, .checkForecast), (1, .packBag)]
        if night { out.append((6, .testLamp)) }
        // A short race needs no rest day two days before but gains from the sharpening staying close.
        if seconds < 3_600 { out.removeAll { $0.1 == .lastRacePace }; out.append((4, .lastRacePace))
            out.removeAll { $0.0 == 4 && $0.1 == .easyOnly } }
        if let days = fuel?.loading?.days { for d in 1...days { out.append((d, .loadCarbs)) } }
        if seconds > 3_600 { out.append((2, .familiarFoodOnly)) }
        return out.sorted { ($0.0, order($1.1)) > ($1.0, order($0.1)) }.map { RaceWeekItem(daysBefore: $0.0, kind: $0.1) }
    }

    /// The week before a race of several sports: that of a run of its length, and both changes practised once four days
    /// before (assumption).
    static func week(multisportSeconds s: Double, fuel: FuelPlan?) -> [RaceWeekItem] {
        let base = week(sport: .running, seconds: s, fuel: fuel, night: false)
        let at = base.firstIndex { $0.daysBefore < 4 } ?? base.count
        return Array(base[..<at]) + [RaceWeekItem(daysBefore: 4, kind: .practiseChanges)] + Array(base[at...])
    }

    /// The morning of a race of several sports: there an hour and a half before, because the bicycle and everything
    /// for both changes has to stand in its place before the area closes (assumption).
    static func day(startMinute: Int, multisportFinish f: TimeRange, fuel: FuelPlan?, travelMinutes: Int) -> [RaceDayItem] {
        var out = day(startMinute: startMinute, sport: .running, finish: f, fuel: fuel, travelMinutes: travelMinutes, ahead: 90)
        out.append(RaceDayItem(kind: .setUpPlace, offset: -80, minute: startMinute - 80))
        return out.sorted { $0.offset < $1.offset }
    }

    private static func order(_ k: RaceWeekItem.Kind) -> Int { RaceWeekItem.Kind.allCases.firstIndex(of: k) ?? 0 }

    /// The morning up to the start, and the finish. `travelMinutes` is the way there; the athlete is at the start
    /// `ahead` minutes before.
    public static func day(startMinute: Int, sport: CourseSport, finish: TimeRange, fuel: FuelPlan?,
                           travelMinutes: Int = 0, ahead: Int = 60) -> [RaceDayItem] {
        let travel = min(600, max(0, travelMinutes))
        // The last meal three hours before (Thomas 2016 allows one to four), earlier only when the way is long.
        let meal = max(180, ahead + travel + 15)
        var out: [(RaceDayItem.Kind, Int)] = [(.wake, -(meal + 20)), (.toiletAndBag, -45), (.lineUp, -10), (.start, 0),
                                              (.finish, Int((finish.valueS / 60).rounded()))]
        if fuel?.breakfastGrams != nil { out.append((.breakfast, -meal)) }
        out.append((.drinkBefore, -150))
        if travel > 0 { out.append((.leave, -(ahead + travel))) }
        if let c = fuel?.caffeine.first(where: { $0.atS < 0 }) { out.append((.caffeine, Int(c.atS / 60))) }
        // The shorter the race, the longer the warm-up; a marathon or a long ride starts slowly enough by itself.
        let warm = finish.valueS < 3_600 ? 25 : (finish.valueS < 2 * 3_600 ? 15 : 0)
        if warm > 0 { out.append((.warmUp, -(warm + 10))) }
        return out.sorted { $0.1 < $1.1 }.map { RaceDayItem(kind: $0.0, offset: $0.1, minute: startMinute + $0.1) }
    }
}

// MARK: - Splits

public struct RaceSplit: Codable, Equatable, Hashable, Sendable {
    public var distanceM: Double
    /// Time for this stretch.
    public var seconds: Double
    /// Race clock at its end.
    public var clockS: Double
}

public enum SplitShape: String, Codable, CaseIterable, Sendable {
    /// Even effort: even pace on the flat, slower uphill on a course.
    case even
    /// The first half one percent slower than the average, the second one percent faster (assumption). What to choose
    /// after having started too fast before.
    case secondHalfFaster
}

public enum RaceSplits {

    /// Splits for a flat race against a time.
    public static func flat(distanceM: Double, targetS: Double, everyM: Double, shape: SplitShape = .even) -> [RaceSplit] {
        split(distanceM: distanceM, everyM: everyM) { x in weighted(x, shape: shape) * targetS }
    }

    /// Splits on a course. With a target time the plan's own distribution is stretched to it, so a hill keeps its share.
    public static func course(_ plan: CoursePlan, route: CourseRoute, everyM: Double, targetS: Double? = nil,
                              shape: SplitShape = .even) -> [RaceSplit] {
        let total = plan.finish.valueS
        guard total > 0 else { return [] }
        let f = targetS.map { $0 > 0 ? $0 / total : 1 } ?? 1
        return split(distanceM: route.lengthM, everyM: everyM) { x in
            plan.arrival(at: x * route.lengthM, on: route).valueS * f + (weighted(x, shape: shape) - x) * total * f
        }
    }

    /// Share of the time gone at a share of the distance: the time per metre falls evenly along the way.
    static func weighted(_ x: Double, shape: SplitShape) -> Double {
        shape == .even ? x : x + 0.02 * x * (1 - x)
    }

    private static func split(distanceM: Double, everyM: Double, clock: (Double) -> Double) -> [RaceSplit] {
        guard distanceM.isFinite, everyM.isFinite, distanceM > 0, everyM >= 100, distanceM / everyM < 2_000
        else { return [] }
        var out: [RaceSplit] = [], before = 0.0, i = 1.0
        while true {
            // A leftover under 1 percent of a split is measuring error, not a split.
            let d = i * everyM >= distanceM - everyM * 0.01 ? distanceM : i * everyM
            let t = clock(d / distanceM)
            out.append(RaceSplit(distanceM: d, seconds: t - before, clockS: t))
            if d >= distanceM { return out }
            before = t; i += 1
        }
    }
}

// MARK: - After the race

/// The days after a race: rest, then easy only, then a return to normal without hard sessions in full.
public struct RaceRecovery: Codable, Equatable, Hashable, Sendable {
    public enum Phase: String, Codable, CaseIterable, Sendable { case rest, easy, returning, done }

    public var restDays: Int
    public var easyDays: Int
    public var returnDays: Int

    /// Blood markers of muscle damage were back to normal 6 to 8 days after a marathon (Bernat-Adell et al. 2021, topic
    /// 10), hence `StudioConstants.easyDaysAfterRace` = 7 days for it. Shorter and longer races are scaled from there,
    /// and cycling, which does little damage to muscle, gets about half (assumptions).
    public static func after(sport: CourseSport, seconds: Double) -> RaceRecovery {
        let hours = seconds.isFinite ? max(0, seconds) / 3_600 : 0, week = StudioConstants.easyDaysAfterRace
        if sport == .cycling {
            switch hours {
            case ..<2: return RaceRecovery(restDays: 0, easyDays: 2, returnDays: 0)
            case ..<5: return RaceRecovery(restDays: 1, easyDays: 2, returnDays: 2)
            default: return RaceRecovery(restDays: 1, easyDays: 4, returnDays: 4)
            }
        }
        switch hours {
        case ..<1: return RaceRecovery(restDays: 0, easyDays: 3, returnDays: 0)
        case ..<2.5: return RaceRecovery(restDays: 1, easyDays: 4, returnDays: 3)
        case ..<6: return RaceRecovery(restDays: 2, easyDays: week - 2, returnDays: week)
        default: return RaceRecovery(restDays: 3, easyDays: week, returnDays: 2 * week)
        }
    }

    /// After a race of several sports: the longer of what its running alone and its whole length as a ride would ask for
    /// (assumption).
    static func after(multisportSeconds s: Double, runSeconds: Double) -> RaceRecovery {
        let run = after(sport: .running, seconds: runSeconds), all = after(sport: .cycling, seconds: s)
        return RaceRecovery(restDays: max(run.restDays, all.restDays), easyDays: max(run.easyDays, all.easyDays),
                            returnDays: max(run.returnDays, all.returnDays))
    }

    /// First day hard sessions are allowed again, counted from the race day.
    public var firstHardDay: Int { restDays + easyDays + returnDays + 1 }

    /// The phase on a day, nil on or before the race day or for an unreadable day.
    public func phase(on day: String, raceDay: String) -> Phase? {
        guard let n = StudioDay.days(from: raceDay, to: day), n > 0 else { return nil }
        if n <= restDays { return .rest }
        if n <= restDays + easyDays { return .easy }
        return n < firstHardDay ? .returning : .done
    }
}

// MARK: - Shoes

/// How far a pair has gone. Says nothing about injuries: no study shows that a mileage limit prevents them.
public enum ShoeMileage {

    public enum Kind: String, Codable, CaseIterable, Sendable { case daily, trail, race }
    public enum State: String, Codable, CaseIterable, Sendable {
        /// Not yet worn in for a race.
        case new
        case good
        /// Worth a look at sole and cushioning.
        case ageing
        case worn
    }

    /// Shoes kept about 70 percent of their cushioning after 500 miles (800 km) on runners' feet; on a machine most of
    /// the loss came in the first 150 miles (Cook et al. 1985, Am J Sports Med 13:248-253, doi:10.1177/036354658501300406).
    /// The point to look and the shorter life of light race shoes are assumptions.
    public static func limitsM(_ kind: Kind) -> (look: Double, worn: Double) {
        kind == .race ? (250_000, 400_000) : (500_000, 800_000)
    }
    /// Worn at least this far before a race (assumption).
    public static let wornInM = 30_000.0

    public static func state(usedM: Double, kind: Kind) -> State {
        let m = usedM.isFinite ? max(0, usedM) : 0, limit = limitsM(kind)
        return m >= limit.worn ? .worn : (m >= limit.look ? .ageing : (m < wornInM ? .new : .good))
    }

    /// Distance left until the pair counts as worn, on the race day itself with the race added.
    public static func readyForRace(usedM: Double, plannedBeforeM: Double, raceM: Double, kind: Kind) -> Bool {
        let before = max(0, usedM) + max(0, plannedBeforeM)
        return before >= wornInM && before + max(0, raceM) <= limitsM(kind).worn
    }
}
