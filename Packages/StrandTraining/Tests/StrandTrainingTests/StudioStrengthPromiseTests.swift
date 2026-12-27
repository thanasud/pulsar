import XCTest
@testable import StrandTraining

/// "Add short strength sessions?" answered with yes: the plan holds them, whichever way the wearer picks.
final class StudioStrengthPromiseTests: XCTestCase {
    private func ways(_ goal: StudioGoal, days: Int, minutes: Int, adds: Bool, weekly: Int = 0) -> [StudioCandidate] {
        var setup = StudioSetup(experience: .beginner, addsStrength: adds)
        setup.place = .gym
        var profile = AthleteProfile(computedFor: "2026-12-25")
        if weekly > 0 { profile.recentMinutesPerWeek = [.running: weekly] }
        let request = StudioRequest(goals: StudioGoalStack([goal]), availability: .quick(days: days, minutes: minutes, profile: profile),
                                    setup: setup, profile: profile, limits: PlanLimits(), startDay: "2026-12-28",
                                    today: "2026-12-25", openEndedWeeks: 12)
        return PlanSolver.solve(request, catalog: PlanSolverTests.library)
    }

    func testAYesBringsStrengthAndKeepsTheGoalsSport() {
        for weekly in [0, 45, 150] {
            for days in 2...5 {
                for minutes in [30, 45, 60, 90] {
                    for goal in [StudioGoal(id: "g", kind: .endurance, family: .running),
                                 StudioGoal(id: "g", kind: .race, dueDay: "2027-03-21", family: .running, distanceM: 10_000)] {
                        let wanted = SolverDemands.promisedStrengthSessions(StudioGoalStack([goal]), trainingDays: days)
                        for way in ways(goal, days: days, minutes: minutes, adds: true, weekly: weekly) {
                            let label = "\(goal.kind) \(days)x\(minutes) from \(weekly) \(way.strategy)"
                            let week = way.plan.week(0)
                            XCTAssertEqual(week.filter { $0.family == .strength }.count, wanted, label)
                            XCTAssertTrue(week.filter { $0.family == .strength }.allSatisfy { $0.minutes >= 20 }, label)
                            XCTAssertGreaterThanOrEqual(week.filter { $0.family == .running }.count, min(2, days - 1), label)
                        }
                    }
                }
            }
        }
    }

    func testANoStaysANo() {
        for way in ways(StudioGoal(id: "g", kind: .endurance, family: .running), days: 4, minutes: 60, adds: false) {
            XCTAssertFalse(way.plan.week(0).contains { $0.family.isStrength })
        }
    }
}
