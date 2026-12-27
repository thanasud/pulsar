import XCTest
import StrandTraining
import WhoopStore
@testable import StrandCore

/// The active Training Studio plan's coming weeks in the one plan and in the logger.
final class StudioPlanSyncTests: XCTestCase {
    private let today = "2026-12-09"    // Wednesday of the plan's first week

    private func lift(_ title: String = "Lower body", id: String = "s1") -> StudioSession {
        StudioSession(id: id, family: .strength, effort: .steady, title: title, weekday: .friday, minutes: 50,
                      content: .strength(StudioStrength(exercises: [
                          StudioExercise(id: "sq", exerciseId: "noop:squat",
                                         sets: [StudioSet(repsMin: 5, rir: 2, weightKg: 100, tempo: "3-1-1-0")]),
                      ])))
    }

    private func run(_ title: String = "Easy run") -> StudioSession {
        StudioSession(id: "r1", family: .running, effort: .easy, title: title, weekday: .wednesday, minutes: 40,
                      content: .endurance(StudioEndurance(steps: [StudioStep(id: "m", role: .steady, length: .seconds(2400))])))
    }

    private func plan(_ id: String = "P", template: [StudioSession]? = nil) -> StudioPlan {
        StudioPlan(id: id, title: "Spring", goals: StudioGoalStack([]),
                   availability: StudioAvailability(days: [.init(weekday: .monday, minutes: 60)]),
                   setup: StudioSetup(), startDay: "2026-12-07",
                   phases: [StudioPhase(id: "base", kind: .base, weeks: 6, template: template ?? [run(), lift()])],
                   createdAt: 1)
    }

    func testActivatingTakesThePlanUpAndLeavesTheOtherPlansRunning() async throws {
        let store = try await WhoopStore.inMemory()
        // A strength program being followed, a walking plan with its coming days, and another Studio plan.
        // Only the other Studio plan rests: the programme and the walking plan carry on (owner 2026-12-21).
        let strength = TrainingProgram(title: "Push pull legs", isActive: true)
        try await store.upsertTrainingPlan(strength, routines: [TrainingRoutine(title: "Push", programId: strength.id)])
        let walk = LadderPlan(kind: .walk, weekdays: [.monday, .thursday], startedOn: "2026-12-01")
        _ = await LadderPlanSync.sync(store: store, plan: walk, today: today, holdProgression: false, lightWeek: false)
        try await store.saveStudioPlan(plan("Q"), status: .active)
        _ = try await StudioPlanSync.refresh(store: store, today: today, now: 5)
        try await store.saveStudioPlan(plan())

        let result = try await StudioPlanSync.activate(store: store, planId: "P", today: today, now: 10)
        let activation = try XCTUnwrap(result)
        XCTAssertEqual(activation.rested, ["Q"])
        XCTAssertEqual(activation.refresh?.written, 8, "two sessions a week, four weeks")
        XCTAssertEqual(activation.refresh?.routinesWritten, 4)

        let active = try await store.activeStudioPlan()
        XCTAssertEqual(active?.id, "P")
        let rested = try await store.studioPlan(id: "Q")
        XCTAssertEqual(rested?.status, .resting)
        let programs = try await store.trainingPrograms()
        XCTAssertTrue(try XCTUnwrap(programs.first { $0.id == strength.id }).isActive, "the followed programme carries on")
        let carrier = try XCTUnwrap(programs.first { $0.id == StudioMaterialize.programId(planId: "P") })
        XCTAssertFalse(carrier.isActive, "the routines' holder never places them by weekday")
        XCTAssertTrue(StudioPlanSync.isCarrier(carrier))
        XCTAssertFalse(StudioPlanSync.isCarrier(strength))

        let walks = try await store.plannedDays(from: today, to: "2026-12-31", source: .walkPlan)
        XCTAssertFalse(walks.isEmpty, "the walking plan keeps its coming days")
        let studio = try await store.plannedDays(from: "2026-12-01", to: "2026-12-31", source: .studio)
        XCTAssertEqual(studio.map(\.id), ["studio:P:0:r1", "studio:P:0:s1", "studio:P:1:r1", "studio:P:1:s1",
                                          "studio:P:2:r1", "studio:P:2:s1", "studio:P:3:r1"],
                       "only the active plan's days (the fourth week's lift falls in January)")
        let routines = try await store.trainingRoutines(programId: carrier.id)
        let allStudio = try await store.plannedDays(from: "2026-12-01", to: "2027-01-31", source: .studio)
        XCTAssertEqual(Set(routines.map(\.id)), Set(allStudio.compactMap(\.routineId)))
        XCTAssertEqual(routines.first?.exercises.first?.sets.first?.targetWeightKg, 100)

        let week = try await store.trainingPlan(today: today)
        XCTAssertTrue(week.routines.allSatisfy { $0.programId == strength.id },
                      "the followed programme still places its own routines, never the Studio's")
    }

    func testARefreshWithNothingNewWritesNothing() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveStudioPlan(plan(), status: .active)
        let first = try await StudioPlanSync.refresh(store: store, today: today, now: 10)
        XCTAssertEqual(first?.written, 8)
        let again = try await StudioPlanSync.refresh(store: store, today: today, now: 11)
        XCTAssertEqual(again, StudioPlanSync.Result(planId: "P", written: 0, removed: 0, routinesWritten: 0,
                                                    routinesRemoved: 0))
    }

    func testAnEditFollowsFromTheNextOpenSessionAndKeepsTheHistory() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveStudioPlan(plan(), status: .active)
        _ = try await StudioPlanSync.refresh(store: store, today: today, now: 10)
        // Today's run is done; Friday's lift is still open.
        let fetched = try await store.plannedDay(id: "studio:P:0:r1")
        var done = try XCTUnwrap(fetched)
        done.status = .done
        try await store.upsertPlannedDays([done])

        // The wearer swaps the lift for another one and renames the run.
        var edited = plan(template: [run("Easy jog"), lift("Full body", id: "s2")])
        edited.updatedAt = 20
        try await store.saveStudioPlan(edited)
        let result = try await StudioPlanSync.refresh(store: store, today: today, now: 20)
        XCTAssertEqual(result?.removed, 4, "the old lift's open days")
        XCTAssertEqual(result?.routinesRemoved, 4, "and their routines")
        XCTAssertEqual(result?.routinesWritten, 4)

        let stored = try await store.plannedDays(from: "2026-12-01", to: "2026-12-31", source: .studio)
        let doneRun = try XCTUnwrap(stored.first { $0.id == "studio:P:0:r1" })
        XCTAssertEqual(doneRun.title, "Easy run", "the done run keeps what it was")
        XCTAssertEqual(doneRun.status, .done)
        XCTAssertEqual(stored.filter { $0.family == .running && $0.status == .planned }.map(\.title), ["Easy jog", "Easy jog", "Easy jog"])
        XCTAssertEqual(stored.filter { $0.family == .strength }.map(\.id), ["studio:P:0:s2", "studio:P:1:s2", "studio:P:2:s2"])
        let routines = try await store.trainingRoutines(programId: StudioMaterialize.programId(planId: "P"))
        XCTAssertEqual(routines.map(\.title), ["Full body", "Full body", "Full body", "Full body"])
    }

    func testTheWindowMovesWithTheWeeks() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveStudioPlan(plan(), status: .active)
        _ = try await StudioPlanSync.refresh(store: store, today: today, now: 10)
        let later = try await StudioPlanSync.refresh(store: store, today: "2026-12-16", now: 20)
        XCTAssertEqual(later?.written, 2, "week four comes into view")
        let open = try await store.plannedDays(from: "2026-12-28", to: "2026-12-31", source: .studio)
        XCTAssertEqual(open.map(\.id), ["studio:P:3:r1"])
    }

    func testStandingDownRemovesOpenDaysOnly() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.saveStudioPlan(plan(), status: .active)
        _ = try await StudioPlanSync.refresh(store: store, today: today, now: 10)
        let fetched = try await store.plannedDay(id: "studio:P:0:r1")
        var done = try XCTUnwrap(fetched)
        done.status = .done
        try await store.upsertPlannedDays([done])
        try await StudioPlanSync.standDown(store: store, planId: "P", today: today, now: 30)
        let left = try await store.plannedDays(source: .studio)
        XCTAssertEqual(left.map(\.id), ["studio:P:0:r1"])
        let status = try await store.studioPlan(id: "P")?.status
        XCTAssertEqual(status, .resting)
        let none = try await StudioPlanSync.refresh(store: store, today: today, now: 31)
        XCTAssertNil(none, "no plan is active")
    }

    /// The plans card's start for a strength session: the carrier rests, so the followed programme's routines never
    /// held the Studio's, and no Start showed (owner 2026-12-21).
    func testTodaysStrengthRoutineIsThereToStartUntilItIsAnswered() async throws {
        let store = try await WhoopStore.inMemory()
        let friday = "2026-12-11"
        try await store.saveStudioPlan(plan(), status: .active)
        _ = try await StudioPlanSync.refresh(store: store, today: friday, now: 10)
        let week = try await store.trainingPlan(today: friday)
        XCTAssertTrue(week.routines.isEmpty, "the one plan still never places them by weekday")

        let open = await StudioPlanSync.todayRoutines(store: store, today: friday, now: 10)
        XCTAssertEqual(open.map(\.id), [StudioMaterialize.routineId(planId: "P", week: 0, sessionId: "s1")])
        let found = StudioMaterialize.routine(of: lift(), planId: "P", week: 0, among: open)
        XCTAssertEqual(found?.title, "Lower body")
        let wednesday = await StudioPlanSync.todayRoutines(store: store, today: today, now: 10)
        XCTAssertTrue(wednesday.isEmpty, "the run day has no routine")

        let fetched = try await store.plannedDay(id: "studio:P:0:s1")
        var done = try XCTUnwrap(fetched)
        done.status = .done
        try await store.upsertPlannedDays([done])
        let after = await StudioPlanSync.todayRoutines(store: store, today: friday, now: 10)
        XCTAssertTrue(after.isEmpty, "an answered session starts no more")
    }
}
