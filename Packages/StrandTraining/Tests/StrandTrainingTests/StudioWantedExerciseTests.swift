import XCTest
@testable import StrandTraining

/// An exercise the wearer asks for while setting a plan up (`StudioSetup.wanted`) has to turn up in the plan, or the
/// builder has no business offering the choice.
final class StudioWantedExerciseTests: XCTestCase {
    private func request(wanted: [String], experience: TrainingExperience = .beginner) -> StudioRequest {
        var r = PlanSolverTests.request([StudioGoal(id: "m", kind: .muscle), StudioGoal(id: "h", kind: .health)],
                                        availability: PlanSolverTests.days([.monday, .wednesday, .friday], minutes: 45),
                                        experience: experience)
        r.setup.wanted = wanted
        return r
    }

    private func ids(_ plan: StudioPlan) -> Set<String> {
        var out = Set<String>()
        for week in 0..<plan.totalWeeks.clamped(to: 1...1) {
            for s in plan.week(week) {
                if case .strength(let st) = s.content { st.exercises.forEach { out.insert($0.exerciseId) } }
            }
        }
        return out
    }

    /// The exercises are of every kind a wearer might name: a main lift, a machine pull, an isolation the split has no
    /// slot for, and two the catalogue files under "other" movement.
    func testEveryWantedExerciseIsInEveryStrategysPlan() throws {
        let library = PlanSolverTests.library
        for title in ["Archer Pull Up", "Barbell Curl", "Dumbbell Lateral Raise", "Seated Cable Row", "Lat Pulldown",
                      "Leg Press", "Barbell Bench Press", "Pull-Up"] {
            let e = try XCTUnwrap(library.first { $0.title.lowercased() == title.lowercased() }, title)
            for candidate in PlanSolver.solve(request(wanted: [e.id]), catalog: library) {
                XCTAssertTrue(ids(candidate.plan).contains(e.id), "\(title) missing from \(candidate.strategy)")
            }
        }
    }

    func testAWantedExerciseDoesNotPushASessionPastItsTime() throws {
        let library = PlanSolverTests.library
        let e = try XCTUnwrap(library.first { $0.title == "Archer Pull Up" })
        let plain = PlanSolver.solve(request(wanted: []), catalog: library)
        let asked = PlanSolver.solve(request(wanted: [e.id]), catalog: library)
        for (a, b) in zip(plain, asked) {
            let longest = { (p: StudioPlan) in p.week(0).map(\.minutes).max() ?? 0 }
            XCTAssertLessThanOrEqual(longest(b.plan), longest(a.plan) + 10, "\(b.strategy)")
        }
    }

    func testTwoWantedExercisesOfOneMovementBothStay() throws {
        let library = PlanSolverTests.library
        let one = try XCTUnwrap(library.first { $0.title == "Archer Pull Up" })
        let two = try XCTUnwrap(library.first { $0.title == "Dumbbell Lateral Raise" })
        for candidate in PlanSolver.solve(request(wanted: [one.id, two.id]), catalog: library) {
            XCTAssertTrue(ids(candidate.plan).isSuperset(of: [one.id, two.id]), "\(candidate.strategy)")
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
