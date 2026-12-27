import XCTest
@testable import StrandTraining

/// A strength goal is covered by how often a lift comes up in the week and by the hard sets it gets, so two sessions of
/// one set each no longer count as a full week (the quick start planned exactly that for "3 days, 45 minutes").
final class StudioStrengthCoverageTests: XCTestCase {
    private let squat = "noop:back-squat"

    private func session(_ id: String, _ day: TrainingWeekday, sets: Int) -> StudioSession {
        StudioSession(id: id, family: .strength, effort: .hard, title: "Lift", weekday: day, minutes: 40,
                      content: .strength(StudioStrength(exercises: [
                          StudioExercise(id: "\(id)-0", exerciseId: squat,
                                         sets: (0..<sets).map { _ in StudioSet(repsMin: 5, rir: 2) }),
                      ])))
    }

    private func coverage(_ goal: StudioGoal, _ week: [StudioSession]) -> Double {
        let plan = StudioPlan(id: "p", title: "T", goals: StudioGoalStack([goal]),
                              availability: StudioAvailability(days: [.init(weekday: .monday, minutes: 60),
                                                                      .init(weekday: .thursday, minutes: 60)]),
                              setup: StudioSetup(), startDay: "2026-12-14",
                              phases: [StudioPhase(id: "ph", kind: .base, weeks: 1, template: week)], createdAt: 0)
        let audit = PlanAudit.audit(plan, context: ValidationContext(catalogue: TrainingStarterCatalog.exercises,
                                                                    today: "2026-12-14"))
        return audit.goalCoverage[goal.id] ?? -1
    }

    func testOneSetTwiceAWeekIsThreeQuartersOfALift() {
        let goal = StudioGoal(id: "g", kind: .strength, lifts: [.init(exerciseId: squat)])
        // Frequency 2 of 2, sets 2 of 4.
        XCTAssertEqual(coverage(goal, [session("a", .monday, sets: 1), session("b", .thursday, sets: 1)]), 0.75,
                       accuracy: 0.001)
    }

    func testThreeSetsTwiceAWeekCoversTheLift() {
        let goal = StudioGoal(id: "g", kind: .strength, lifts: [.init(exerciseId: squat)])
        XCTAssertEqual(coverage(goal, [session("a", .monday, sets: 3), session("b", .thursday, sets: 3)]), 1,
                       accuracy: 0.001)
    }

    func testAnOnceAWeekLiftWithManySetsIsHalfCovered() {
        let goal = StudioGoal(id: "g", kind: .strength, lifts: [.init(exerciseId: squat)])
        XCTAssertEqual(coverage(goal, [session("a", .monday, sets: 6)]), 0.75, accuracy: 0.001,
                       "frequency 1 of 2, sets 6 of 4: capped at the whole")
    }

    func testWithoutNamedLiftsTheSetsAreJudgedOverTheFourPatterns() {
        let goal = StudioGoal(id: "g", kind: .strength)
        // 2 sessions (frequency full), 2 hard sets of the 16 the four patterns ask for.
        XCTAssertEqual(coverage(goal, [session("a", .monday, sets: 1), session("b", .thursday, sets: 1)]),
                       (1 + 2.0 / 16) / 2, accuracy: 0.001)
    }

    /// The quick start's week ("3 days, 45 minutes", a beginner, two chosen lifts) is no longer the 40-minute minimum.
    func testTheRecommendedWayForThreeDaysUsesTheTime() throws {
        let library = PlanSolverTests.library
        let ids = ["noop:back-squat", "noop:barbell-bench-press"].filter { id in library.contains { $0.id == id } }
        XCTAssertEqual(ids.count, 2, "both lifts are in the catalogue")
        var request = PlanSolverTests.request(
            [StudioGoal(id: "g", kind: .strength, lifts: ids.map { .init(exerciseId: $0) })],
            availability: .quick(days: 3, minutes: 45, profile: AthleteProfile(computedFor: "2026-12-21")),
            experience: .beginner)
        request.setup.wanted = ids
        let candidates = PlanSolver.solve(request, catalog: library)
        let kind = try XCTUnwrap(PlanSolver.recommended(candidates, goals: request.goals))
        let plan = try XCTUnwrap(candidates.first { $0.strategy == kind }).plan
        XCTAssertGreaterThanOrEqual(plan.week(0).count, 3, "\(kind)")
        XCTAssertGreaterThanOrEqual(plan.week(0).map(\.minutes).max() ?? 0, 35, "\(kind)")
    }

    /// The quick start offers up to two hours: no session runs past the time given, and a running plan uses it. Strength
    /// sessions stay near fifty minutes however long the day is; their sets, not the clock, end them.
    func testLongerDaysAreKeptToAndUsed() throws {
        func longest(_ goal: StudioGoal, _ minutes: Int) throws -> Int {
            let request = PlanSolverTests.request(
                [goal], availability: .quick(days: 3, minutes: minutes, profile: AthleteProfile(computedFor: "2026-12-21")),
                experience: .advanced)
            let candidates = PlanSolver.solve(request, catalog: PlanSolverTests.library)
            let kind = try XCTUnwrap(PlanSolver.recommended(candidates, goals: request.goals))
            let plan = try XCTUnwrap(candidates.first { $0.strategy == kind }).plan
            return (0..<12).flatMap { plan.week($0).map(\.minutes) }.max() ?? 0
        }
        for goal in [StudioGoal(id: "g", kind: .strength), StudioGoal(id: "g", kind: .endurance, family: .running)] {
            for minutes in [60, 90, 120] { XCTAssertLessThanOrEqual(try longest(goal, minutes), minutes) }
        }
        let run = StudioGoal(id: "g", kind: .endurance, family: .running)
        XCTAssertGreaterThan(try longest(run, 120), try longest(run, 60))
    }
}
