import XCTest
@testable import NoopCore
import StrandTraining

/// The exercises a wearer asks for by hand while setting up a plan (`StudioSetup.wanted`).
final class CoreStudioBuilderWantedTests: XCTestCase {
    func testAnExerciseIsAskedForOnceAndTakenBack() {
        var b = StudioBuilderState()
        b.want("bench-press", true)
        b.want("bench-press", true)
        b.want("squat", true)
        XCTAssertEqual(b.setup.wanted, ["bench-press", "squat"])
        b.want("bench-press", false)
        XCTAssertEqual(b.setup.wanted, ["squat"])
        b.want("never-asked", false)
        XCTAssertEqual(b.setup.wanted, ["squat"])
    }

    /// A race of several sports asks for the usual week of each of them, and its distances stay a swim's for a swim.
    func testARaceOfSeveralSportsAsksForEachSport() {
        var b = StudioBuilderState()
        b.goals = StudioGoalStack([StudioGoal(id: "tri", kind: .race, multisport: StudioMultisport(format: .triOlympic))])
        XCTAssertEqual(Set(b.weeklySports), [.swimming, .cycling, .running])
        let swim = StudioGoal(id: "swim", kind: .race, family: .swimming, distanceM: 1_500)
        XCTAssertEqual(StudioGoalDetailLogic.distances(with: swim).map(\.1), StudioGoalDetailLogic.swimDistances)
    }

    /// A usual week is asked for per endurance sport of the goals and filled in from the recorded weeks.
    func testAUsualWeekIsAskedPerSport() {
        var b = StudioBuilderState()
        b.goals = StudioGoalStack([StudioGoal(id: "ride", kind: .race, family: .cycling), StudioGoal(id: "lift", kind: .strength),
                                   StudioGoal(id: "run", kind: .endurance, family: .running)])
        let profile = AthleteProfile(computedFor: "2026-12-23", recentMinutesPerWeek: [.cycling: 143])
        XCTAssertEqual(b.weeklySports, [.cycling, .running])
        XCTAssertEqual(b.weeklyAmount(.cycling, profile: profile), 143)
        XCTAssertTrue(b.weeklyOptions(.cycling, profile: profile).contains(143))
        XCTAssertNil(b.weeklyAmount(.running, profile: profile))

        b.stateWeekly(.cycling, 240, profile: profile, today: "2026-12-23")
        b.stateWeekly(.running, 60, profile: profile, today: "2026-12-23")
        XCTAssertEqual(b.weeklyAmount(.cycling, profile: profile), 240)
        XCTAssertEqual(b.setup.effectiveProfile(profile).weeklyMinutes(.cycling), 240)
        XCTAssertEqual(b.setup.effectiveProfile(profile).weeklyMinutes(.running), 60)

        b.stateWeekly(.cycling, 143, profile: profile, today: "2026-12-23")
        b.stateWeekly(.running, nil, profile: profile, today: "2026-12-23")
        XCTAssertNil(b.setup.statedWeeklyMinutes, "the recorded amount and none are no answer of their own")
        XCTAssertNil(b.setup.statedWeeklyOn)
    }

    /// What the wearer said matters at setup is where the quick start opens; the full path and a system stay as they are.
    func testTheQuickStartOpensOnTheSetupsPriorities() {
        func kinds(quick: Bool, _ priorities: [OnboardingPackage]) -> [StudioGoal.Kind] {
            var b = StudioBuilderState(quick: quick)
            b.open(experience: .beginner, motivationTags: [], today: "2026-12-24", priorities: priorities)
            return b.goals.goals.map(\.kind)
        }
        XCTAssertEqual(kinds(quick: true, [.strength, .sleep, .endurance]), [.strength, .endurance])
        XCTAssertEqual(kinds(quick: true, [.healthyAging]), [.health])
        XCTAssertEqual(kinds(quick: true, [.sleep, .justMeasure]), [])
        XCTAssertEqual(kinds(quick: false, [.strength]), [])
        var b = StudioBuilderState(quick: true)
        b.open(experience: .beginner, motivationTags: [], today: "2026-12-24", priorities: [.endurance])
        XCTAssertEqual(b.nextHint != nil, !b.canAdvance(candidates: []))
        XCTAssertNotEqual(StudioBuilderState(quick: true).title, StudioBuilderState().title)
    }

    /// A plan made on a Thursday can begin that day. A session taken out on the review is gone from both starts, so
    /// switching between them loses nothing.
    func testAPlanCanBeginToday() throws {
        let today = "2026-12-24"
        var b = StudioBuilderState(quick: true)
        b.goals = StudioGoalStack([StudioGoal(id: "strength", kind: .strength)])
        b.availability = StudioAvailability(days: [.init(weekday: .monday, minutes: 60), .init(weekday: .wednesday, minutes: 60),
                                                   .init(weekday: .saturday, minutes: 60)])
        let library = TrainingStarterCatalog.exercises
        let request = b.request(profile: AthleteProfile(computedFor: today), limits: PlanLimits(), today: today, age: nil,
                                preferred: [], equipmentProfiles: nil, painReports: nil)
        let ways = PlanSolver.solve(request, catalog: library)
        _ = b.solved(ways)
        let same: StudioBeginLogic.Validate = { ($0, []) }
        b.review(ways, today: today, catalogue: library, validate: same)
        XCTAssertTrue(b.offersToday)
        XCTAssertEqual(b.finishedPlan?.startDay, "2026-12-28", "the week start stays the first choice")
        XCTAssertNil(b.finishedPlan.flatMap(StudioBeginLogic.line))
        b.begins = .today
        let begun = try XCTUnwrap(b.finishedPlan)
        XCTAssertEqual(begun.sessions(on: today).count, 1)
        XCTAssertEqual(StudioBeginLogic.days(begun, today: today).map(\.day), ["2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27"])
        XCTAssertNotNil(StudioBeginLogic.line(begun))
        let id = try XCTUnwrap(begun.sessions(on: today).first).id
        b.removeReviewedSession(sessionId: id, now: 1, validate: same)
        XCTAssertFalse(try XCTUnwrap(b.reviews[.today]).plan.week(0).contains { $0.id == id })
        XCTAssertFalse(try XCTUnwrap(b.reviews[.week]).plan.week(0).contains { $0.id == id })
        // Taken out of the short week, it stays in the full week behind it.
        XCTAssertTrue(try XCTUnwrap(b.reviews[.today]).plan.week(1).contains { $0.id == id })
    }

    /// A change on the first full week is still there when the wearer then picks "Today": that week is the second one of
    /// the plan begun today. Also for a session whose day has gone by this week, which the short week does not hold.
    func testAChangeOnTheFullWeekSurvivesBeginningToday() throws {
        let today = "2026-12-24"
        let library = TrainingStarterCatalog.exercises
        let same: StudioBeginLogic.Validate = { ($0, []) }
        func reviewed() -> StudioBuilderState {
            var b = StudioBuilderState(quick: true)
            b.goals = StudioGoalStack([StudioGoal(id: "strength", kind: .strength)])
            b.availability = StudioAvailability(days: [TrainingWeekday.monday, .wednesday, .saturday].map { .init(weekday: $0, minutes: 60) })
            let request = b.request(profile: AthleteProfile(computedFor: today), limits: PlanLimits(), today: today, age: nil,
                                    preferred: [], equipmentProfiles: nil, painReports: nil)
            let ways = PlanSolver.solve(request, catalog: library)
            _ = b.solved(ways)
            b.review(ways, today: today, catalogue: library, validate: same)
            return b
        }
        let full = try XCTUnwrap(reviewed().reviews[.week]).plan.week(0)
        XCTAssertEqual(full.count, 3)
        for session in full {
            var b = reviewed()
            b.removeReviewedSession(sessionId: session.id, now: 1, validate: same)
            XCTAssertFalse(try XCTUnwrap(b.reviews[.today]).plan.week(1).contains { $0.id == session.id }, session.title)
            XCTAssertEqual(try XCTUnwrap(b.reviews[.today]).plan.week(2).count, 3, "later weeks stay")

            b = reviewed()
            var longer = session
            longer.minutes += 7
            b.saveReviewedSession(longer, sessionId: session.id, swaps: [], likes: [], catalogue: library, now: 1, validate: same)
            for begin in [StudioBegin.week, .today] {
                let plan = try XCTUnwrap(b.reviews[begin]).plan
                let own = try XCTUnwrap(plan.week(begin == .today ? 1 : 0).first { $0.id == session.id })
                XCTAssertEqual(own.minutes, session.minutes + 7, "\(begin) \(session.title)")
                XCTAssertEqual(own.weekday, session.weekday)
            }
        }
    }

    /// An exercise swapped for the whole plan, and never wanted again, is the only one ruled out.
    func testASwapOnTheFullWeekRulesOutOneExercise() throws {
        let today = "2026-12-24"
        let library = TrainingStarterCatalog.exercises
        let same: StudioBeginLogic.Validate = { ($0, []) }
        var b = StudioBuilderState(quick: true)
        b.goals = StudioGoalStack([StudioGoal(id: "strength", kind: .strength)])
        b.availability = StudioAvailability(days: [TrainingWeekday.monday, .saturday].map { .init(weekday: $0, minutes: 60) })
        let request = b.request(profile: AthleteProfile(computedFor: today), limits: PlanLimits(), today: today, age: nil,
                                preferred: [], equipmentProfiles: nil, painReports: nil)
        let ways = PlanSolver.solve(request, catalog: library)
        _ = b.solved(ways)
        b.review(ways, today: today, catalogue: library, validate: same)
        let plan = try XCTUnwrap(b.reviews[.week]).plan
        let short = Set(try XCTUnwrap(b.reviews[.today]).plan.week(0).map(\.id))
        let session = try XCTUnwrap(plan.week(0).first { short.contains($0.id) })
        guard case .strength(var content) = session.content, let entry = content.exercises.first else { return XCTFail("no strength") }
        let used = Set(content.exercises.map(\.exerciseId))
        let other = try XCTUnwrap(library.first { !used.contains($0.id) }).id
        content.exercises[0].exerciseId = other
        var edited = session
        edited.content = .strength(content)
        b.saveReviewedSession(edited, sessionId: session.id, swaps: [(entry.id, StudioSwapChoice(exerciseId: other, scope: .wholePlan, neverAgain: true))],
                              likes: [], catalogue: library, now: 1, validate: same)
        let week = try XCTUnwrap(b.reviews[.week]).plan, begun = try XCTUnwrap(b.reviews[.today]).plan
        XCTAssertEqual(begun.setup.avoided, week.setup.avoided)
        XCTAssertEqual(week.setup.avoided.count, 1)
        for index in 0...1 {
            guard case .strength(let own)? = begun.week(index).first(where: { $0.id == session.id })?.content else { return XCTFail("week \(index)") }
            XCTAssertEqual(own.exercises.first?.exerciseId, other, "week \(index)")
        }
    }
}
