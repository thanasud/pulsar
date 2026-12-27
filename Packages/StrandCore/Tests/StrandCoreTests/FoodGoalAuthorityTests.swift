import XCTest
@testable import StrandCore

/// Which goal settings act under a diet plan, and what the plan leaves behind when it ends (`FoodGoalAuthority`).
final class FoodGoalAuthorityTests: XCTestCase {
    private func plan(_ goal: DietPlan.Goal, pace: Double = 0.5, weight: Double = 100) -> DietPlan {
        DietPlan(goal: goal, pacePercent: pace, startDay: "2026-12-01", startWeightKg: weight)
    }

    private func goal(_ kcal: Double, _ macros: FoodTargets.Macros?) -> FoodTargets.DayGoal {
        FoodTargets.DayGoal(calories: FoodTargets.Calories(kcal: kcal, burnKcal: 2_600, planDeltaKcal: 0, basis: .plan,
                                                           activeBonusKcal: nil),
                            macros: macros)
    }

    func testAStoredPlanSetsTheGoalsAndNoPlanLeavesThemToTheWearer() {
        XCTAssertTrue(FoodGoalAuthority.planSetsGoals(planRaw: plan(.lose).encoded()))
        XCTAssertFalse(FoodGoalAuthority.planSetsGoals(planRaw: nil))
        XCTAssertFalse(FoodGoalAuthority.planSetsGoals(planRaw: ""))
        XCTAssertFalse(FoodGoalAuthority.planSetsGoals(planRaw: "not a plan"), "a plan that does not decode sets nothing")
    }

    /// The same order `FoodTargets.dayGoal` resolves in: with a plan, the fixed goal changes nothing.
    func testTheFixedGoalHasNoEffectWhileThePlanAnswers() {
        let withPlan = FoodTargets.dayGoal(planDay: goal(2_100, nil), planResolved: nil, fixedKcal: 1_800, energyPlan: nil)
        XCTAssertEqual(withPlan?.calories.kcal, 2_100)
    }

    private func person(_ kg: Double, age: Int? = 40) -> DietPerson {
        DietPerson(weightKg: kg, heightCm: 180, age: age, male: true)
    }

    /// The pace the plan resolves, not the percent times the start weight: today's weight, the cap and the holds.
    func testThePlansPaceIsTheResolvedOne() {
        // Today's weight: 0.75 % of 110 kg, not of the 120 kg the plan started at.
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(plan(.lose, pace: 0.75, weight: 120), person: person(110)),
                       -0.825, accuracy: 1e-9)
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(plan(.gain, pace: 0.25, weight: 80), person: person(80)),
                       0.2, accuracy: 1e-9)
        // The same figure the plan page reads.
        let lose = plan(.lose, pace: 0.75, weight: 120)
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(lose, person: person(110)),
                       DietTargets.resolve(lose, person: person(110), burnKcal: 2_900).paceKgPerWeek, accuracy: 1e-9)
        // Capped at the limit.
        let fast = plan(.lose, pace: 5, weight: 100)
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(fast, person: person(100)),
                       -DietPlan.paceLimit(goal: .lose, mode: fast.mode), accuracy: 1e-9)
        // Holding: maintaining, recomposition, and a deficit refused for someone under 18.
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(plan(.maintain), person: person(100)), 0)
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(plan(.recomp), person: person(100)), 0)
        XCTAssertEqual(FoodGoalAuthority.planKgPerWeek(plan(.lose), person: person(100, age: 16)), 0)
    }

    func testTakeoverKeepsThePlansAverageDayNotOneDay() throws {
        let p = plan(.lose, pace: 0.5, weight: 100)
        let result = DietTargets.resolve(p, person: person(100), burnKcal: 2_800)
        let kept = try XCTUnwrap(FoodGoalAuthority.takeover(result))
        XCTAssertEqual(kept.kcal, (result.averageKcal / 10).rounded() * 10)
        XCTAssertEqual(kept.proteinPercent + kept.carbsPercent + kept.fatPercent, 100)
    }

    func testTakeoverKeepsTheCaloriesAndASplitOfWholePercentThatMakes100() throws {
        // 180 g protein (720 kcal), 200 g carbohydrate (800 kcal), 64 g fat (576 kcal): 2 096 kcal of macros.
        let kept = try XCTUnwrap(FoodGoalAuthority.takeover(kcal: 2_093, proteinG: 180, carbsG: 200, fatG: 64))
        XCTAssertEqual(kept.kcal, 2_090)
        XCTAssertEqual(kept.proteinPercent + kept.carbsPercent + kept.fatPercent, 100)
        XCTAssertEqual(kept.proteinPercent, 34)
        XCTAssertEqual(kept.carbsPercent, 39)
        XCTAssertEqual(kept.fatPercent, 27)
    }

    func testRoundingLeftoverGoesToTheLargestShare() throws {
        // Three equal thirds round to 33 each; the leftover point goes to one of them, so the total stays 100.
        let kept = try XCTUnwrap(FoodGoalAuthority.takeover(kcal: 1_800, proteinG: 150, carbsG: 150, fatG: 600.0 / 9))
        XCTAssertEqual(kept.proteinPercent + kept.carbsPercent + kept.fatPercent, 100)
    }

    func testWithoutMacrosTheUsualSplitStandsAndWithoutCaloriesNothingIsKept() throws {
        let kept = try XCTUnwrap(FoodGoalAuthority.takeover(kcal: 2_000, proteinG: nil, carbsG: nil, fatG: nil))
        XCTAssertEqual([kept.proteinPercent, kept.carbsPercent, kept.fatPercent], [25, 45, 30])
        let partial = try XCTUnwrap(FoodGoalAuthority.takeover(kcal: 2_000, proteinG: 120, carbsG: nil, fatG: nil))
        XCTAssertEqual(partial.proteinPercent, 25, "macros count only when all three are given")
        XCTAssertNil(FoodGoalAuthority.takeover(kcal: 0, proteinG: nil, carbsG: nil, fatG: nil))
        XCTAssertNil(FoodGoalAuthority.takeover(kcal: .nan, proteinG: nil, carbsG: nil, fatG: nil))
    }
}
