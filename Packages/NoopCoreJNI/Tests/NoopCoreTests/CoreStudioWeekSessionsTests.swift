import XCTest
@testable import NoopCore
import StrandCore
import StrandTraining
import WhoopStore

/// The followed Studio plan's sessions in the week lists ("This week's plan" on both platforms).
final class CoreStudioWeekSessionsTests: XCTestCase {
    func testTheOpenSessionsOfTheFollowedPlanStandInTheirDays() async throws {
        let store = try await WhoopStore.inMemory()
        let run = StudioSession(id: "r1", family: .running, effort: .easy, title: "Easy run", weekday: .wednesday,
                                minutes: 40, content: .endurance(StudioEndurance(
                                    steps: [StudioStep(id: "m", role: .steady, length: .seconds(2400))])))
        let lift = StudioSession(id: "s1", family: .strength, effort: .steady, title: "Full body A", weekday: .friday,
                                 minutes: 50, content: .strength(StudioStrength(exercises: [
                                     StudioExercise(id: "sq", exerciseId: "noop:squat",
                                                    sets: [StudioSet(repsMin: 5, rir: 2, weightKg: 100, tempo: "3-1-1-0")])])))
        let plan = StudioPlan(id: "P", title: "Spring", goals: StudioGoalStack([]),
                              availability: StudioAvailability(days: [.init(weekday: .monday, minutes: 60)]),
                              setup: StudioSetup(), startDay: "2026-12-07",
                              phases: [StudioPhase(id: "base", kind: .base, weeks: 6, template: [run, lift])], createdAt: 1)
        try await store.saveStudioPlan(plan)
        _ = try await StudioPlanSync.activate(store: store, planId: "P", today: "2026-12-09", now: 10)

        let week = await StudioWeekSessions.titles(store: store, from: "2026-12-07", to: "2026-12-13")
        XCTAssertEqual(week["2026-12-09"], ["Easy run"], "Wednesday's run")
        XCTAssertEqual(week["2026-12-11"], ["Full body A"], "Friday's lift")
        XCTAssertNil(week["2026-12-08"], "a day without a session has no entry")
        let none = await StudioWeekSessions.titles(store: store, from: "2026-12-14", to: "2026-12-13")
        XCTAssertTrue(none.isEmpty)
    }

    /// A walking or running plan's day keeps a step id for its title ("run-7"); the week list names it by plan and minutes.
    func testALadderDayIsNamedByItsPlanAndMinutesNotByItsStepId() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertPlannedDays([
            PlannedDay(id: "runPlan:2026-12-09", day: "2026-12-09", source: .runPlan, intent: .easy, family: .running,
                       title: "run-7", durationMin: 30, createdAt: 1, updatedAt: 1),
            PlannedDay(id: "walkPlan:2026-12-10", day: "2026-12-10", source: .walkPlan, intent: .easy, family: .walking,
                       title: "walk-3", durationMin: 25, createdAt: 1, updatedAt: 1),
            PlannedDay(id: "runPlan:2026-12-11", day: "2026-12-11", source: .runPlan, intent: .easy, family: .running,
                       title: "run-8", durationMin: 30, status: .done, createdAt: 1, updatedAt: 1)])
        let week = await StudioWeekSessions.titles(store: store, from: "2026-12-07", to: "2026-12-13")
        XCTAssertEqual(week["2026-12-09"]?.count, 1)
        XCTAssertEqual(week["2026-12-10"]?.count, 1)
        for title in week.values.flatMap({ $0 }) {
            XCTAssertFalse(title.contains("run-") || title.contains("walk-"), "no step id in a title: \(title)")
            XCTAssertTrue(title.contains("30") || title.contains("25"), "the minutes stand in it: \(title)")
        }
        XCTAssertNil(week["2026-12-11"], "a finished day is not an open session")
    }
}
