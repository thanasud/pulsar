import XCTest
@testable import StrandTraining

/// S1.2: the rules that count every sport together (leg load, hard sessions, the easy day after a hard one, the rest
/// day, races on the way), on single sessions and over many goal, sport and day combinations.
final class StudioTrainingRulesTests: XCTestCase {

    static let start = PlanSolverTests.start
    static let catalogue = StudioCatalogue(PlanSolverTests.library)

    private func endurance(_ family: PlannedDay.Family, _ minutes: Int, _ effort: StudioEffort,
                           _ day: TrainingWeekday = .monday, id: String = "e") -> StudioSession {
        StudioSession(id: id, family: family, effort: effort, title: "t", weekday: day, minutes: minutes,
                      isKey: effort.isHard,
                      content: .endurance(StudioEndurance(steps: [
                          StudioStep(id: "\(id)-s", role: .steady, length: .seconds(minutes * 60), target: .effort(effort)),
                      ])))
    }

    // MARK: One figure

    func testTheLegLoadComparesSports() {
        func points(_ s: StudioSession) -> Double {
            StudioLegLoad.points(s, catalogue: Self.catalogue, profile: nil)
        }
        XCTAssertEqual(points(endurance(.running, 60, .easy)), 60, accuracy: 0.01)
        XCTAssertEqual(points(endurance(.cycling, 60, .easy)), 36, accuracy: 0.01)
        XCTAssertEqual(points(endurance(.swimming, 60, .easy)), 6, accuracy: 0.01)
        XCTAssertGreaterThan(points(endurance(.running, 60, .hard)), points(endurance(.running, 60, .easy)) * 2)
        let mobility = StudioSession(id: "m", family: .mobility, effort: .recovery, title: "m", weekday: .monday,
                                     minutes: 20, content: .mobility([]))
        XCTAssertEqual(points(mobility), 0)
    }

    func testTheLegBudgetFollowsTheWeeksBefore() {
        let p = AthleteProfile(computedFor: Self.start, recentMinutesPerWeek: [.cycling: 600])
        XCTAssertEqual(StudioLegLoad.budget(previous: [], daysAhead: 40, profile: nil), 300)
        XCTAssertEqual(StudioLegLoad.budget(previous: [400, 500], daysAhead: 40, profile: p), 600, accuracy: 0.01)
        XCTAssertEqual(StudioLegLoad.budget(previous: [900, 100, 100, 100, 100], daysAhead: 40, profile: p), 300,
                       "only the last four weeks count")
        XCTAssertEqual(StudioLegLoad.budget(previous: [], daysAhead: 0, profile: p), 600 * 0.6 * 1.2 + 120, accuracy: 0.01)
    }

    func testRunsGrowAtMostThirtyPercentOverTwoWeeks() {
        let before = [[endurance(.running, 100, .easy)], [endurance(.running, 118, .easy)]]
        func week(_ f: PlannedDay.Family, _ previous: [[StudioSession]], engine: Int) -> Double {
            StudioGrowthCaps.limits(family: f, previous: previous, daysAhead: 60, profile: nil, engine: engine).week ?? 0
        }
        XCTAssertEqual(week(.running, before, engine: 4), 130, accuracy: 0.01)
        XCTAssertEqual(week(.running, before, engine: 3), 141.6, accuracy: 0.01, "an older plan keeps its own limit")
        let rides = before.map { $0.map { s in var s = s; s.family = .cycling; return s } }
        XCTAssertEqual(week(.cycling, rides, engine: 4), 141.6, accuracy: 0.01)
    }

    // MARK: Races on the way

    private func season(_ tier: StudioGoal.EventTier, day: TrainingWeekday = .sunday) throws -> (StudioPlan, StudioGoal) {
        var goals = [PeriodizationTests.race(42_195, weeks: 16)]
        let offset = 7 * 7 + SolverRules.forward(.monday, day)
        var race = StudioGoal(id: "way", kind: .race, dueDay: StudioDay.add(Self.start, offset), family: .running,
                              distanceM: 10_000)
        race.tier = tier
        goals.append(race)
        goals.append(StudioGoal(id: "strength", kind: .strength))
        let r = PlanSolverTests.request(goals, availability: PlanSolverTests.days(
            [.monday, .tuesday, .thursday, .friday, .sunday], minutes: 90))
        let plan = try XCTUnwrap(PlanSolver.solve(r, catalog: PlanSolverTests.library)
            .first { $0.strategy == .balanced }?.plan)
        return (plan, race)
    }

    func testARaceOnTheWayTakesItsDayAndTheDaysAroundItAreEasy() throws {
        for tier in [StudioGoal.EventTier.b, .c] {
            let (plan, race) = try season(tier)
            let week = plan.week(7)
            let day = try XCTUnwrap(week.first { $0.isRace })
            XCTAssertEqual(day.weekday, .sunday)
            XCTAssertEqual(day.serves, [race.id])
            XCTAssertEqual(week.filter { $0.weekday == .sunday && $0.family != .mobility }.count, 1)
            for s in week where !s.isRace && (1...2).contains(SolverRules.forward(s.weekday, .sunday)) {
                XCTAssertFalse(s.isHardEndurance, "\(tier) \(s.title) \(s.weekday)")
                XCTAssertFalse(StudioLegLoad.isHeavy(s, catalogue: Self.catalogue), "\(tier) \(s.title)")
            }
            // The day after is easy even though it lies in the next week.
            for s in plan.week(8) where s.weekday == .monday {
                XCTAssertFalse(s.isHardEndurance, "\(tier) \(s.title)")
                XCTAssertFalse(StudioLegLoad.isHeavy(s, catalogue: Self.catalogue), "\(tier) \(s.title)")
            }
            XCTAssertEqual(plan.totalWeeks, 16)
        }
    }

    func testOnlyABRaceShortensTheDaysBeforeIt() throws {
        let b = try season(.b).0, c = try season(.c).0
        func thursday(_ p: StudioPlan) -> Double {
            p.week(7).filter { $0.weekday == .thursday }.reduce(0) { if case .endurance = $1.content { return $0 + StudioDuration.minutes($1, profile: nil) }; return $0 }
        }
        XCTAssertLessThanOrEqual(thursday(b), thursday(c))
        XCTAssertEqual(StudioConstants.smallTaperDays(raceMinutes: 50, family: .running, tier: .b), 4)
        XCTAssertEqual(StudioConstants.smallTaperDays(raceMinutes: 120, family: .running, tier: .b), 5)
        XCTAssertEqual(StudioConstants.smallTaperDays(raceMinutes: 240, family: .running, tier: .b), 7)
        XCTAssertEqual(StudioConstants.smallTaperDays(raceMinutes: 240, family: .running, tier: .c), 0)
    }

    // MARK: Many combinations

    static func goals(_ name: String) -> [StudioGoal] {
        let strength = StudioGoal(id: "strength", kind: .strength), muscle = StudioGoal(id: "muscle", kind: .muscle)
        let run = StudioGoal(id: "run", kind: .endurance, family: .running)
        let ride = StudioGoal(id: "ride", kind: .endurance, family: .cycling)
        func race(_ id: String, _ family: PlannedDay.Family, _ metres: Double, week: Int,
                  _ tier: StudioGoal.EventTier) -> StudioGoal {
            var g = StudioGoal(id: id, kind: .race, dueDay: StudioDay.add(start, (week - 1) * 7 + 5), family: family,
                               distanceM: metres)
            g.tier = tier
            return g
        }
        switch name {
        case "strength+run": return [strength, run]
        case "marathon+strength": return [race("m", .running, 42_195, week: 14, .a), strength]
        case "ride race+muscle": return [race("r", .cycling, 120_000, week: 12, .a), muscle]
        case "ride+run+strength": return [ride, run, strength]
        case "races on the way": return [race("a", .running, 21_097, week: 12, .a), race("b", .running, 10_000, week: 7, .b),
                                         race("c", .cycling, 60_000, week: 4, .c), strength]
        case "ride": return [ride]
        case "run": return [run]
        case "health": return [StudioGoal(id: "health", kind: .health)]
        default: return [StudioGoal(id: "swim", kind: .endurance, family: .swimming), run]
        }
    }

    static let stacks = ["strength+run", "marathon+strength", "ride race+muscle", "ride+run+strength",
                         "races on the way", "ride", "run", "health", "swim+run"]
    static let weekdays: [[TrainingWeekday]] = [
        [.tuesday, .saturday], [.monday, .wednesday, .friday], [.tuesday, .thursday, .saturday, .sunday],
        [.monday, .tuesday, .thursday, .friday, .sunday], TrainingWeekday.allCases.filter { $0 != .friday },
        TrainingWeekday.allCases,
    ]

    /// The rules S1.2 adds, for every week of a plan; returns the broken ones.
    static func broken(_ plan: StudioPlan, profile: AthleteProfile) -> [String] {
        var out: [String] = []
        let weeks = PlanSolverTests.allWeeks(plan)
        let legs = weeks.map { StudioLegLoad.week($0, catalogue: catalogue, profile: profile) }
        for (i, week) in weeks.enumerated() {
            out += PlanSolverTests.violations(week, availability: plan.availability, profile: profile)
                .map { "week \(i): \($0)" }
            let used = Set(week.filter { $0.minutes > 0 }.map(\.weekday))
            if used.count > 6 { out.append("week \(i): no rest day") }
            let days = Set(week.filter(\.countsTowardDayLimit).map(\.weekday)).count
            let hard = week.filter { StudioLegLoad.countsAsHard($0, catalogue: catalogue) }.count
            if hard > StudioConstants.maxHardSessions(trainingDays: days) {
                out.append("week \(i): \(hard) hard sessions on \(days) days")
            }
            let ahead = StudioDay.days(from: start, to: plan.weekStart(i)) ?? 0
            let budget = StudioLegLoad.budget(previous: Array(legs[max(0, i - 4)..<i]), daysAhead: ahead, profile: profile)
            if legs[i] > budget + 0.5 { out.append("week \(i): legs \(Int(legs[i])) > \(Int(budget))") }
            let all = StudioTimeline.events(plan, weeks: [i - 1, i])
            for me in all where me.week == i && StudioLegLoad.isHeavy(me.session, catalogue: catalogue) {
                if let e = all.first(where: { PlanAudit.dayAfterHard(me, hard: $0) }) {
                    out.append("week \(i): \(me.session.title) the day after \(e.session.title)")
                }
            }
        }
        return out
    }

    func testTheRulesHoldOverManyGoalsSportsAndDays() {
        // What the plans hold altogether, so rules kept by empty plans would not pass.
        var hard = 0, legDays = 0, races = Set<String>(), titles = Set<String>()
        for name in Self.stacks {
            for days in Self.weekdays {
                // The middle level runs and nothing else: with little riding beside it, its week is planned around
                // threshold runs, not intervals.
                for (level, minutes) in [(TrainingExperience.beginner, 45), (.intermediate, 75), (.advanced, 120)]
                where level != .intermediate || name.contains("run") || name == "marathon+strength" {
                    let p = level == .beginner ? AthleteProfile(experience: level, computedFor: Self.start)
                        : level == .intermediate
                        ? AthleteProfile(experience: level, recentRunMinutesPerWeek: 150,
                                         longestRecentMinutes: [.running: 60], computedFor: Self.start)
                        : AthleteProfile(experience: level, recentRunMinutesPerWeek: 240,
                                         longestRecentMinutes: [.running: 90, .cycling: 180, .swimming: 45],
                                         computedFor: Self.start, recentMinutesPerWeek: [.cycling: 300, .swimming: 60])
                    let r = PlanSolverTests.request(Self.goals(name), availability: PlanSolverTests.days(days, minutes: minutes),
                                                    experience: level, profile: p)
                    let label = "\(name), \(days.count) days, \(level)"
                    let candidates = PlanSolver.solve(r, catalog: PlanSolverTests.library)
                    XCTAssertEqual(candidates.count, 3, label)
                    for c in candidates {
                        for week in PlanSolverTests.allWeeks(c.plan) {
                            if !week.contains(where: \.isRace) { XCTAssertGreaterThanOrEqual(week.count, min(2, days.count), label) }
                            hard += week.filter(\.isHardEndurance).count
                            legDays += week.filter { StudioLegLoad.isHeavy($0, catalogue: Self.catalogue) }.count
                            races.formUnion(week.filter(\.isRace).flatMap(\.serves))
                            titles.formUnion(week.map(\.title))
                        }
                        XCTAssertEqual(c.plan.engineVersion, StudioEngine.version)
                        let broken = Self.broken(c.plan, profile: p)
                            + PlanSolverTests.capViolations(c.plan, profile: p)
                        XCTAssertTrue(broken.isEmpty, "\(label), \(c.strategy): \(broken.prefix(4))")
                        // The validator has nothing left to repair, and the plan check finds none of these rules broken.
                        let context = ValidationContext(catalogue: PlanSolverTests.library, profile: p, today: Self.start)
                        let repaired = PlanValidator.validate(c.plan, context: context).findings
                            .filter { $0.severity == .repaired }
                        XCTAssertTrue(repaired.isEmpty, "\(label), \(c.strategy): \(repaired.map(\.code))")
                        let codes = Set(PlanAudit.audit(c.plan, context: context).findings.map(\.code))
                        XCTAssertTrue(codes.isDisjoint(with: [.legLoadSteep, .dayAfterHardNotEasy, .tooManyHardSessions,
                                                              .noRestDay]), "\(label), \(c.strategy): \(codes)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(hard, 1_000)
        XCTAssertGreaterThan(legDays, 1_000)
        XCTAssertEqual(races, ["m", "r", "a", "b", "c"])
        for title in ["Threshold ride", "Intervals", "Threshold run", "Easy ride with fast legs", "Hill run",
                      "Fartlek run", "Progression run"] {
            XCTAssertTrue(titles.contains(title), "\(title) never planned: \(titles.sorted())")
        }
    }

    /// Leg days that may not follow each other must not cost a lifter whole sessions: four days hold four, and beside
    /// running the second strength day stays, without its squats and hinges if need be.
    func testStrengthDaysStayWhenLegDaysMayNotFollowEachOther() {
        func strength(_ goals: [StudioGoal], _ days: [TrainingWeekday], _ kind: StudioStrategy.Kind) -> Int {
            let p = AthleteProfile(experience: .advanced, recentRunMinutesPerWeek: goals.count > 1 ? 180 : nil,
                                   longestRecentMinutes: [.running: 60], computedFor: Self.start)
            let r = PlanSolverTests.request(goals, availability: PlanSolverTests.days(days, minutes: 75),
                                            experience: .advanced, profile: p)
            let plan = PlanSolver.solve(r, catalog: PlanSolverTests.library).first { $0.strategy == kind }!.plan
            return plan.week(0).filter { if case .strength = $0.content { return true }; return false }.count
        }
        let four: [TrainingWeekday] = [.monday, .tuesday, .thursday, .friday]
        let both = [StudioGoal(id: "s", kind: .strength), StudioGoal(id: "m", kind: .muscle)]
        XCTAssertEqual(strength(both, four, .primaryFirst), 4)
        XCTAssertGreaterThanOrEqual(strength(both, four, .balanced), 3)
        XCTAssertGreaterThanOrEqual(strength([StudioGoal(id: "r", kind: .endurance, family: .running), both[0]],
                                             [.monday, .tuesday, .wednesday, .thursday, .saturday], .balanced), 2)
    }

    // MARK: The validator

    func testAHeavyLegDayAfterAHardRunMovesAway() throws {
        let squat = try XCTUnwrap(PlanSolverTests.library.first {
            PlanSolverTests.anatomy[$0.id] == .squat && $0.id.contains("squat")
        } ?? PlanSolverTests.library.first { PlanSolverTests.anatomy[$0.id] == .squat })
        let legs = StudioSession(id: "legs", family: .strength, effort: .hard, title: "Lower", weekday: .wednesday,
                                 minutes: 45, content: .strength(StudioStrength(exercises: [
                                     StudioExercise(exerciseId: squat.id,
                                                    sets: Array(repeating: StudioSet(repsMin: 5, rir: 2), count: 4)),
                                 ])))
        XCTAssertTrue(StudioLegLoad.isHeavy(legs, catalogue: Self.catalogue))
        func checked(engine: Int) -> (StudioPlan, [StudioFinding]) {
            var plan = StudioPlan(id: "p", title: "p", goals: StudioGoalStack([StudioGoal(id: "s", kind: .strength)]),
                                  availability: PlanSolverTests.days([.tuesday, .wednesday, .friday], minutes: 90),
                                  setup: StudioSetup(),
                                  startDay: Self.start,
                                  phases: [StudioPhase(id: "a", kind: .build, weeks: 1,
                                                       template: [endurance(.running, 40, .threshold, .tuesday, id: "run"), legs])], createdAt: 0)
            plan.engine = engine
            return PlanValidator.validate(plan, context: ValidationContext(catalogue: PlanSolverTests.library,
                                                                           profile: PlanSolverTests.runner(),
                                                                           today: Self.start))
        }
        let (new, findings) = checked(engine: 4)
        XCTAssertEqual(new.week(0).first { $0.id == "legs" }?.weekday, .friday)
        XCTAssertTrue(findings.contains { $0.code == .dayAfterHardNotEasy && $0.severity == .repaired })
        let (old, before) = checked(engine: 3)
        XCTAssertEqual(old.week(0).first { $0.id == "legs" }?.weekday, .wednesday, "an older plan keeps running as it was")
        XCTAssertFalse(before.contains { $0.code == .dayAfterHardNotEasy })
    }
}
