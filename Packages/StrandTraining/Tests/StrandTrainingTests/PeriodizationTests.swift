import XCTest
@testable import StrandTraining

/// The model choice and the season's shape (`Periodization`).
final class PeriodizationTests: XCTestCase {

    static let start = "2027-01-04"   // a Monday

    static func request(_ goals: [StudioGoal], experience: TrainingExperience = .intermediate,
                        profile: AthleteProfile? = nil, weeks: Int = 12) -> StudioRequest {
        StudioRequest(goals: StudioGoalStack(goals),
                      availability: StudioAvailability(days: [.monday, .wednesday, .friday, .sunday]
                        .map { StudioAvailability.Day(weekday: $0, minutes: 60) }),
                      setup: StudioSetup(experience: experience),
                      profile: profile ?? AthleteProfile(experience: experience, computedFor: start),
                      startDay: start, today: start, openEndedWeeks: weeks)
    }

    /// A race on the Sunday of week `weeks` (1-based) of the plan.
    static func race(_ distance: Double, weeks: Int, id: String = "race") -> StudioGoal {
        StudioGoal(id: id, kind: .race, dueDay: StudioDay.add(start, (weeks - 1) * 7 + 6), family: .running,
                   distanceM: distance)
    }

    func testTheModelFollowsTheGoalAndExperience() {
        let strength = StudioGoalStack([StudioGoal(id: "s", kind: .strength)])
        XCTAssertEqual(Periodization.choose(goals: strength, experience: .beginner), .linear)
        XCTAssertEqual(Periodization.choose(goals: strength, experience: .intermediate), .undulating)
        XCTAssertEqual(Periodization.choose(goals: strength, experience: .advanced), .block)
        let race = StudioGoalStack([Self.race(21_097, weeks: 14)])
        XCTAssertEqual(Periodization.choose(goals: race, experience: .intermediate, weeklyEnduranceMinutes: 150),
                       .pyramidal)
        XCTAssertEqual(Periodization.choose(goals: race, experience: .advanced, weeklyEnduranceMinutes: 420),
                       .polarized)
        XCTAssertEqual(Periodization.choose(goals: race, experience: .beginner, weeklyEnduranceMinutes: 420),
                       .pyramidal, "polarised only for experienced athletes at high volume")
        for kind in [StudioGoal.Kind.health, .maintain, .weightLoss, .mobility] {
            XCTAssertEqual(Periodization.choose(goals: StudioGoalStack([StudioGoal(id: "g", kind: kind)]),
                                                experience: .advanced), .linear)
        }
    }

    func testAHalfMarathonSeasonRunsBackFromTheRace() {
        let shapes = Periodization.season(request: Self.request([Self.race(21_097, weeks: 14)]))
        XCTAssertEqual(shapes.map(\.kind), [.base, .build, .peak, .taper, .race])
        XCTAssertEqual(shapes.map(\.weeks), [3, 6, 3, 1, 1])
        XCTAssertEqual(shapes.reduce(0) { $0 + $1.weeks }, 14)
        XCTAssertEqual(shapes.first?.weeksToEvent, 13)
        XCTAssertEqual(shapes.last?.weeksToEvent, 0)
        XCTAssertEqual(shapes.first?.lighterEvery, StudioConstants.lighterEveryWeeks(.intermediate))
        XCTAssertEqual(shapes.first(where: { $0.kind == .peak })?.lighterEvery, 0)
    }

    func testTheTaperFollowsHowLongTheRaceTakes() {
        let profile = AthleteProfile(computedFor: Self.start)
        func weeks(_ m: Double, _ family: PlannedDay.Family = .running) -> Int {
            Periodization.taperWeeks(StudioGoal(id: "r", kind: .race, family: family, distanceM: m), profile: profile)
        }
        XCTAssertEqual(weeks(10_000), 1)
        XCTAssertEqual(weeks(21_097), 1)
        XCTAssertEqual(weeks(42_195), 2)
        // A hundred kilometres on the bike take about as long as a marathon run in 3:20, not as long as a run of
        // that distance: at most two weeks, where the running table read three.
        XCTAssertEqual(weeks(100_000, .cycling), 1)
        XCTAssertEqual(StudioConstants.taperDays(raceMinutes: 200, family: .cycling), 10...14)
        XCTAssertEqual(StudioConstants.taperDays(raceMinutes: 60, family: .cycling), 7...10)
        XCTAssertEqual(StudioConstants.taperDays(raceMinutes: 30, family: .swimming), 7...10)
        XCTAssertEqual(StudioConstants.taperDays(raceMinutes: nil), 7...7)
        // The target time decides when there is one.
        let slow = StudioGoal(id: "r", kind: .race, family: .running, distanceM: 21_097, targetTimeS: 170 * 60)
        XCTAssertEqual(Periodization.taperWeeks(slow, profile: profile), 2)
        let marathon = Periodization.season(request: Self.request([Self.race(42_195, weeks: 18)]))
        XCTAssertEqual(marathon.first { $0.kind == .taper }?.weeks, 2)
        // Taper plus race week reach the race's taper days.
        let days = (marathon.first { $0.kind == .taper }!.weeks + 1) * 7
        XCTAssertTrue(StudioConstants.taperDays(raceMinutes: 295).contains(days))
    }

    func testARideIsPlannedInItsOwnMinutes() {
        let profile = AthleteProfile(computedFor: Self.start)
        let ride = StudioGoal(id: "r", kind: .race, family: .cycling, distanceM: 120_000)
        XCTAssertEqual(SolverContent.raceMinutes(goal: ride, profile: profile), 240)
        XCTAssertEqual(Periodization.longSessionGoalMinutes(ride, profile: profile), 192)
        XCTAssertEqual(Periodization.peakWeekGoalMinutes(ride, profile: profile), 480)
        let run = Self.race(21_097, weeks: 14)
        XCTAssertEqual(Periodization.longSessionGoalMinutes(run, profile: profile), 110)
        XCTAssertEqual(Periodization.peakWeekGoalMinutes(run, profile: profile), 260)
    }

    func testAStrengthPrimaryPlanWithoutADateRunsBlocks() {
        let shapes = Periodization.season(request: Self.request([StudioGoal(id: "s", kind: .strength)], weeks: 12))
        XCTAssertEqual(shapes.map(\.kind), [.accumulation, .intensification, .realization])
        XCTAssertEqual(shapes.map(\.weeks), [4, 4, 4])
    }

    func testABeginnersPlanHasALighterWeekEveryThird() {
        let request = Self.request([StudioGoal(id: "h", kind: .health)], experience: .beginner, weeks: 12)
        XCTAssertEqual(Periodization.resolved(request), .linear)
        let shapes = Periodization.season(request: request)
        XCTAssertEqual(shapes.map(\.kind), [.base, .build])
        XCTAssertTrue(shapes.allSatisfy { $0.lighterEvery == 3 })
        XCTAssertTrue(shapes[0].isLighter(2))
        XCTAssertFalse(shapes[0].isLighter(1))
    }

    func testFieldTestsComeEverySixToEightWeeksAndNeverInTheTaper() {
        let shapes = Periodization.season(request: Self.request([Self.race(42_195, weeks: 26)]))
        var weeks: [Int] = []
        var start = 0
        for s in shapes {
            if s.kind == .taper || s.kind == .race { XCTAssertTrue(s.testWeeks.isEmpty) }
            weeks += s.testWeeks.map { start + $0 }
            start += s.weeks
        }
        XCTAssertFalse(weeks.isEmpty)
        var last = -1
        for w in weeks {
            XCTAssertTrue(StudioConstants.testEveryWeeks.contains(w - last), "test gap \(w - last)")
            last = w
        }
    }

    /// Today is Wednesday, the race this Saturday, the plan starts on Monday: no plan can prepare for it, and the race
    /// after it is the one the season is built for.
    func testARaceBeforeThePlanStartsSaysSoAndTheNextOneLeads() {
        var soon = Self.race(10_000, weeks: 1, id: "soon")
        soon.dueDay = StudioDay.add(Self.start, -2)
        var request = Self.request([soon, Self.race(21_097, weeks: 14, id: "later")],
                                   profile: AthleteProfile(experience: .intermediate, longestRecentMinutes: [.running: 60],
                                                           computedFor: Self.start))
        request.today = StudioDay.add(Self.start, -5)
        XCTAssertEqual(Periodization.dateConflicts(request: request), [.init(code: .dateTooClose, goalIds: ["soon"])])
        XCTAssertEqual(Periodization.anchorWeek(request)?.goal.id, "later")
        XCTAssertEqual(Periodization.season(request: request).last?.kind, .race)
    }

    func testARaceTooCloseForABuildSaysSo() {
        var profile = AthleteProfile(experience: .intermediate, longestRecentMinutes: [.running: 30],
                                     computedFor: Self.start)
        let near = Self.request([Self.race(21_097, weeks: 4)], profile: profile)
        XCTAssertEqual(Periodization.dateConflicts(request: near).map(\.code), [.dateTooClose])
        profile.longestRecentMinutes = [.running: 60]
        let far = Self.request([Self.race(21_097, weeks: 14)], profile: profile)
        XCTAssertTrue(Periodization.dateConflicts(request: far).isEmpty)
    }

    func testMaintenanceDosesComeFromTheConstants() {
        let dose = Periodization.maintenanceDose(age: nil)
        XCTAssertEqual(dose.enduranceSessions, StudioConstants.maintainEnduranceSessions)
        XCTAssertEqual(dose.strengthSessions, 1)
        XCTAssertEqual(dose.setsPerExercise, 1)
        XCTAssertEqual(Periodization.maintenanceDose(age: 65).strengthSessions, 2)
    }
}
