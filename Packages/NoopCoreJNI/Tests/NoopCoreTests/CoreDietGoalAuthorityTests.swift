import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

/// Android's two reads of `FoodGoalAuthority`: the plan's pace where the energy plan's rate is locked
/// (`food.planPace`), and the goal kept when a plan ends (`food.planTakeover`).
@MainActor
final class CoreDietGoalAuthorityTests: XCTestCase {
    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testPaceAndTakeoverAnswerAsTheCoreRuleDoes() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let plan = DietPlan(goal: .lose, pacePercent: 0.75, startDay: "2026-12-01", startWeightKg: 120)
        // Today's weight, 110 kg, as the plan resolves it: 0.75 % of 110 kg, not of the 120 kg it started at.
        let pace = try object(await CoreDietPlan.run("food.planPace",
                                                     args: ["plan": plan.encoded() ?? "", "weightKg": 110.0, "heightCm": 180.0,
                                                            "age": 40, "sex": "male"],
                                                     store: store, reader: reader))
        XCTAssertEqual(try XCTUnwrap(pace["kgPerWeek"] as? Double), -0.825, accuracy: 1e-9)
        let noPlan = await CoreDietPlan.run("food.planPace", args: [:], store: store, reader: reader)
        XCTAssertEqual(noPlan, "null")

        let kept = try object(await CoreDietPlan.run("food.planTakeover",
                                                     args: ["kcal": 2_093.0, "proteinG": 180.0, "carbsG": 200.0, "fatG": 64.0],
                                                     store: store, reader: reader))
        XCTAssertEqual(kept["kcal"] as? Double, 2_090)
        XCTAssertEqual(kept["proteinPercent"] as? Double, 34)
        XCTAssertEqual(kept["carbsPercent"] as? Double, 39)
        XCTAssertEqual(kept["fatPercent"] as? Double, 27)
        let nothing = await CoreDietPlan.run("food.planTakeover", args: ["kcal": 0.0], store: store, reader: reader)
        XCTAssertEqual(nothing, "null")
    }
}
