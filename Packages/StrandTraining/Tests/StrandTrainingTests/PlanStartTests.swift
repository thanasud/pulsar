import XCTest
@testable import StrandTraining

final class PlanStartTests: XCTestCase {
    private func solve(_ goals: [StudioGoal], days: [TrainingWeekday], today: String, start: String) throws -> StudioPlan {
        let request = StudioRequest(goals: StudioGoalStack(goals), availability: StudioAvailability(days: days.map { .init(weekday: $0, minutes: 60) }),
                                    setup: StudioSetup(), profile: AthleteProfile(computedFor: today), limits: PlanLimits(),
                                    startDay: start, today: today, openEndedWeeks: 8)
        let candidates = PlanSolver.solve(request, catalog: PlanSolverTests.library)
        let kind = try XCTUnwrap(PlanSolver.recommended(candidates, goals: request.goals))
        return validated(try XCTUnwrap(candidates.first { $0.strategy == kind }).plan, today: today)
    }

    private func validated(_ plan: StudioPlan, today: String) -> StudioPlan {
        PlanValidator.validate(plan, context: ValidationContext(catalogue: PlanSolverTests.library, limits: PlanLimits(),
                                                                spared: plan.setup.spare, equipment: plan.setup.usableEquipment,
                                                                profile: AthleteProfile(computedFor: today), today: today)).plan
    }

    private let library = Dictionary(PlanSolverTests.library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Whatever the weekday and the goal: a plan begun today has a session today, none before it, and every later week
    /// stays as it was, also after the validator read it.
    func testBegunTodayTrainsTodayAndLeavesTheLaterWeeksAlone() throws {
        let goals: [(String, [StudioGoal])] = [
            ("strength", [StudioGoal(id: "s", kind: .strength)]),
            ("run", [StudioGoal(id: "e", kind: .endurance, family: .running)]),
            ("health", [StudioGoal(id: "h", kind: .health)]),
            ("race", [StudioGoal(id: "r", kind: .race, dueDay: "2027-02-21", family: .running, distanceM: 10_000)]),
        ]
        for (name, stack) in goals {
            for days in [[TrainingWeekday.monday, .wednesday, .saturday], [.tuesday, .thursday]] {
                for offset in 0..<6 {
                    let today = StudioDay.add("2026-12-22", offset), label = "\(name) \(days.count) \(today)"
                    let plan = try solve(stack, days: days, today: today, start: "2026-12-28")
                    XCTAssertTrue(plan.sessions(on: today).isEmpty)
                    guard let raw = PlanStart.today(plan, today: today, library: library) else { XCTFail("not offered: \(label)"); continue }
                    let begun = validated(raw, today: today)
                    XCTAssertEqual(begun.sessions(on: today).count, 1, label)
                    XCTAssertEqual(begun.totalWeeks, plan.totalWeeks + 1, label)
                    XCTAssertTrue(begun.datedWeek(0).allSatisfy { $0.day >= today }, label)
                    for week in 0..<plan.totalWeeks {
                        XCTAssertEqual(begun.weekStart(week + 1), plan.weekStart(week), label)
                        XCTAssertEqual(begun.week(week + 1).map(\.minutes), plan.week(week).map(\.minutes), "\(label) week \(week)")
                        XCTAssertEqual(begun.week(week + 1).map(\.title), plan.week(week).map(\.title), "\(label) week \(week)")
                    }
                }
            }
        }
    }

    func testAWeekThatStartsTodayBringsItsFirstSessionForward() throws {
        let plan = try solve([StudioGoal(id: "s", kind: .strength)], days: [.wednesday, .saturday], today: "2026-12-28", start: "2026-12-28")
        let begun = try XCTUnwrap(PlanStart.today(plan, today: "2026-12-28", library: library))
        XCTAssertEqual(begun.startDay, plan.startDay)
        XCTAssertEqual(begun.sessions(on: "2026-12-28").count, 1)
        XCTAssertEqual(begun.week(0).count, plan.week(0).count)
        XCTAssertNil(PlanStart.today(begun, today: "2026-12-28", library: library), "it begins today already")
    }

    /// Begun on a Friday, a strength plan opens with strength and not with the week's walk; a running plan opens easy.
    func testTheFirstSessionFitsTheGoal() throws {
        for offset in 0..<7 {
            let today = StudioDay.add("2026-12-22", offset)
            let days: [TrainingWeekday] = [.tuesday, .thursday, .saturday]
            let strength = try solve([StudioGoal(id: "s", kind: .strength)], days: days, today: today, start: "2026-12-28")
            if let begun = PlanStart.today(strength, today: today, library: library) {
                XCTAssertEqual(begun.sessions(on: today).first?.family, .strength, today)
            } else { XCTFail("not offered \(today)") }
            let run = try solve([StudioGoal(id: "e", kind: .endurance, family: .running)], days: days, today: today, start: "2026-12-28")
            if let first = PlanStart.today(run, today: today, library: library)?.sessions(on: today).first {
                XCTAssertFalse(first.isKey || first.effort.isHard, today)
            }
        }
    }

    /// A plan whose own first week holds a race keeps it when its first session comes forward.
    func testARaceInTheFirstWeekStays() throws {
        var plan = try solve([StudioGoal(id: "s", kind: .strength)], days: [.wednesday, .friday], today: "2026-12-28", start: "2026-12-28")
        let race = StudioSession(id: "race", family: .running, effort: .easy, title: "Race", weekday: .sunday, minutes: 30,
                                 content: .fixed, reasons: [.raceDay])
        plan.overrides[0] = plan.week(0) + [race]
        let begun = try XCTUnwrap(PlanStart.today(plan, today: "2026-12-28", library: library))
        XCTAssertEqual(begun.datedWeek(0).filter(\.session.isRace).map(\.day), ["2027-01-03"])
        XCTAssertEqual(begun.sessions(on: "2026-12-28").count, 1)
    }

    func testAPlanForLaterIsNotPulledForward() throws {
        let plan = try solve([StudioGoal(id: "s", kind: .strength)], days: [.monday, .thursday], today: "2026-12-24", start: "2027-01-04")
        XCTAssertNil(PlanStart.today(plan, today: "2026-12-24", library: library))
    }
}
