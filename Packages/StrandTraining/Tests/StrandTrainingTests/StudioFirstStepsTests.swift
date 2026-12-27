import XCTest
@testable import StrandTraining

final class StudioFirstStepsTests: XCTestCase {
    /// A Thursday.
    private let today = "2026-12-24"

    private func solved(_ steps: StudioFirstSteps, _ availability: StudioAvailability,
                        experience: TrainingExperience = .beginner) throws -> StudioPlan {
        let start = StudioFirstSteps.weeksStart(today: today, days: Set(availability.days.map(\.weekday)), weekStart: .monday)
        let request = StudioRequest(goals: steps.wish.goals, availability: availability, setup: steps.setup(experience: experience),
                                    profile: AthleteProfile(computedFor: today), limits: PlanLimits(), startDay: start, today: today,
                                    openEndedWeeks: StudioFirstSteps.weeks)
        let candidates = PlanSolver.solve(request, catalog: PlanSolverTests.library)
        let kind = try XCTUnwrap(PlanSolver.recommended(candidates, goals: request.goals))
        return try XCTUnwrap(candidates.first { $0.strategy == kind }).plan
    }

    func testEveryAnswerGivesOneWorkoutForTodayThatFitsTheTime() throws {
        for wish in StudioFirstSteps.Wish.allCases {
            for minutes in StudioFirstSteps.minuteOptions {
                for place in wish.asksPlace ? [PlanIntent.Place.gym, .home, .outside] : [.outside] {
                    let steps = StudioFirstSteps(wish: wish, minutes: minutes, place: place, startedOn: today)
                    let label = "\(wish) \(minutes) \(place)"
                    let plan = try XCTUnwrap(steps.workoutPlan(from: try solved(steps, steps.probe(today: today)), today: today,
                                                               weekStart: .monday, now: 0), label)
                    let session = try XCTUnwrap(plan.sessions(on: today).first, label)
                    XCTAssertEqual(plan.totalWeeks, 1)
                    XCTAssertEqual(plan.week(0).count, 1, label)
                    XCTAssertLessThanOrEqual(session.minutes, minutes + 1, label)
                    XCTAssertEqual(session.family.isStrength, wish.asksPlace, label)
                    XCTAssertTrue(StudioFirstSteps.gentle(session), label)
                }
            }
        }
    }

    /// Whatever experience the profile holds, nobody's first workout here is a heavy triple.
    func testLiftsAreDoneForEightToTwelveRepetitions() throws {
        for experience in TrainingExperience.allCases {
            for minutes in StudioFirstSteps.minuteOptions {
                let steps = StudioFirstSteps(wish: .strength, minutes: minutes, place: .gym, startedOn: today)
                let label = "\(experience) \(minutes)"
                let workout = try XCTUnwrap(steps.workoutPlan(from: try solved(steps, steps.probe(today: today), experience: experience),
                                                              today: today, weekStart: .monday, now: 0))
                let weeks = steps.weeksPlan(from: try solved(steps, steps.probe(today: today), experience: experience),
                                            startDay: "2026-12-28", today: today, now: 0)
                for session in workout.week(0) + (0..<4).flatMap(weeks.week) {
                    guard case .strength(let strength) = session.content else { continue }
                    XCTAssertLessThanOrEqual(session.minutes, minutes + 1, label)
                    for set in strength.exercises.flatMap(\.sets) where set.kind != .warmup {
                        XCTAssertGreaterThanOrEqual(set.repsMin ?? 8, 8, label)
                    }
                }
            }
        }
    }

    /// The rows and routines carry the plan's id: what was done under one plan must not count for the next.
    func testEveryPlanGivenOutHasAnIdOfItsOwn() throws {
        let steps = StudioFirstSteps(wish: .strength, minutes: 30, place: .gym, startedOn: today)
        let engine = try solved(steps, steps.probe(today: today))
        let first = try XCTUnwrap(steps.workoutPlan(from: engine, today: today, weekStart: .monday, now: 100))
        let second = try XCTUnwrap(steps.workoutPlan(from: engine, today: today, weekStart: .monday, now: 200))
        let weeks = steps.weeksPlan(from: engine, startDay: "2026-12-21", today: today, now: 200)
        XCTAssertEqual(Set([engine.id, first.id, second.id, weeks.id]).count, 4)
        XCTAssertEqual(StudioFirstSteps.movedToToday(first, today: "2026-12-25", now: 300)?.id, first.id)
    }

    func testOnlySomeoneWhoHardlyTrainsIsInvited() {
        XCTAssertEqual([0, 2, 3, 40].map(StudioFirstSteps.invites), [true, true, false, false])
    }

    func testTheFourWeeksKeepTheDaysAndStayGentle() throws {
        for wish in StudioFirstSteps.Wish.allCases {
            let steps = StudioFirstSteps(wish: wish, minutes: 45, place: .gym, startedOn: today)
            let days = Set(StudioFirstSteps.suggestedDays(today: today, count: 3))
            let start = StudioFirstSteps.weeksStart(today: today, days: days, weekStart: .monday)
            let plan = steps.weeksPlan(from: try solved(steps, steps.availability(days: days)), startDay: start, today: today, now: 0)
            XCTAssertEqual(plan.totalWeeks, 4)
            XCTAssertEqual(plan.firstSteps?.stage, .weeks)
            for week in 0..<4 {
                for (day, session) in plan.datedWeek(week) where !PlanAdaptation.isRest(session) {
                    XCTAssertGreaterThan(day, today, "\(wish)")
                    XCTAssertTrue(days.contains(session.weekday), "\(wish)")
                    XCTAssertTrue(StudioFirstSteps.gentle(session), "\(wish)")
                }
            }
            let first = plan.week(1).reduce(0) { $0 + $1.minutes }, last = plan.week(3).reduce(0) { $0 + $1.minutes }
            XCTAssertGreaterThan(first, 0)
            XCTAssertLessThanOrEqual(Double(last), Double(first) * 1.2, "\(wish)")
        }
    }

    func testTheWeeksStartNowWhileADayIsLeftElseNextWeek() {
        XCTAssertEqual(StudioFirstSteps.weeksStart(today: today, days: [.monday, .saturday], weekStart: .monday), "2026-12-21")
        XCTAssertEqual(StudioFirstSteps.weeksStart(today: today, days: [.monday, .thursday], weekStart: .monday), "2026-12-28")
        XCTAssertEqual(StudioFirstSteps.suggestedDays(today: today, count: 3), [.monday, .thursday, .saturday])
        XCTAssertEqual(StudioFirstSteps.suggestedDays(today: today, count: 2), [.thursday, .sunday])
    }

    func testTheStandingFollowsWhatWasDone() throws {
        let steps = StudioFirstSteps(wish: .strength, minutes: 45, place: .gym, startedOn: today)
        let one = try XCTUnwrap(steps.workoutPlan(from: try solved(steps, steps.probe(today: today)), today: today,
                                                  weekStart: .monday, now: 0))
        func at(_ plan: StudioPlan, _ day: String, done: Set<String> = [], trained: Bool = false) -> StudioFirstSteps.Standing? {
            StudioFirstSteps.standing(plan: plan, today: day, done: done, trained: trained)
        }
        XCTAssertEqual(at(one, today), .workout)
        XCTAssertEqual(at(one, today, trained: true), .askDays)
        XCTAssertEqual(at(one, "2026-12-28"), .workout, "a day of grace: Sunday night's workout may end on Monday")
        XCTAssertEqual(at(one, "2026-12-29"), .lapsed)
        XCTAssertEqual(at(one, "2026-12-28", done: ["0:x"]), .askDays)

        // Not done on Thursday: on Friday the same workout stands on Friday, on the day of grace in the
        // next week, later not at all. Its id is new, once, so the row gone by does not answer for it.
        XCTAssertNil(StudioFirstSteps.movedToToday(one, today: today, now: 1))
        let friday = try XCTUnwrap(StudioFirstSteps.movedToToday(one, today: "2026-12-25", now: 1))
        XCTAssertEqual(friday.sessions(on: "2026-12-25").first?.content, one.sessions(on: today).first?.content)
        XCTAssertTrue(friday.sessions(on: today).isEmpty)
        let id = try XCTUnwrap(one.sessions(on: today).first?.id)
        XCTAssertEqual(friday.sessions(on: "2026-12-25").first?.id, "\(id)@2026-12-25")
        let saturday = try XCTUnwrap(StudioFirstSteps.movedToToday(friday, today: "2026-12-26", now: 1))
        XCTAssertEqual(saturday.sessions(on: "2026-12-26").first?.id, "\(id)@2026-12-26")
        let grace = try XCTUnwrap(StudioFirstSteps.movedToToday(one, today: "2026-12-28", now: 1))
        XCTAssertEqual(grace.sessions(on: "2026-12-28").count, 1)
        XCTAssertEqual(at(grace, "2026-12-28"), .workout)
        XCTAssertNil(StudioFirstSteps.movedToToday(one, today: "2026-12-29", now: 1))

        let four = steps.weeksPlan(from: try solved(steps, steps.availability(days: [.monday, .saturday])), startDay: "2026-12-21",
                                   today: today, now: 0)
        XCTAssertEqual(at(four, today), .week(1))
        XCTAssertEqual(at(four, "2027-01-12"), .week(4))
        let last = try XCTUnwrap(four.datedWeek(3).last)
        XCTAssertEqual(at(four, last.day, done: ["3:\(last.session.id)"]), .through)
        XCTAssertEqual(at(four, "2027-01-20"), .through)
        var plain = four
        plain.firstSteps = nil
        XCTAssertNil(at(plain, today))
    }

    func testTheLookBackSaysOnlyWhatWentUp() {
        let lifts: [StudioFirstSteps.Lift] = [
            .init(name: "Squat", day: "a", weightKg: 40, reps: 8), .init(name: "Squat", day: "b", weightKg: 50, reps: 6),
            .init(name: "Press", day: "a", weightKg: 20, reps: 8), .init(name: "Press", day: "b", weightKg: 20, reps: 11),
            .init(name: "Row", day: "a", weightKg: 40, reps: 8), .init(name: "Row", day: "b", weightKg: 35, reps: 8),
            .init(name: "Curl", day: "b", weightKg: 10, reps: 8),
        ]
        let walks: [StudioFirstSteps.Outing] = [.init(sport: "Walking", day: "a", minutes: 20), .init(sport: "Walking", day: "b", minutes: 32),
                                                .init(sport: "Running", day: "b", minutes: 40)]
        XCTAssertEqual(StudioFirstSteps.gains(trainedDays: ["a", "b"], lifts: lifts, outings: []),
                       [.days(2), .reps(name: "Press", from: 8, to: 11), .weight(name: "Squat", from: 40, to: 50), .exercises(3)])
        XCTAssertEqual(StudioFirstSteps.gains(trainedDays: ["a", "b"], lifts: lifts, outings: walks),
                       [.days(2), .reps(name: "Press", from: 8, to: 11), .longer(sport: "Walking", from: 20, to: 32), .exercises(3)])
        XCTAssertEqual(StudioFirstSteps.gains(trainedDays: [], lifts: [], outings: []), [])
    }

    func testAPlanWithoutFirstStepsReadsAsBefore() throws {
        let steps = StudioFirstSteps(wish: .walking, minutes: 30, place: .outside, startedOn: today)
        let plan = try solved(steps, steps.probe(today: today))
        let text = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        XCTAssertFalse(text.contains("firstSteps"))
        XCTAssertNil(try JSONDecoder().decode(StudioPlan.self, from: Data(text.utf8)).firstSteps)
    }
}
