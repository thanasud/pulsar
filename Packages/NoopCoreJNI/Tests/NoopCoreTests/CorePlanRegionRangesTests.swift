import XCTest
@testable import NoopCore
import StrandTraining
import WhoopStore

/// The plan board's preview carries one weekly band per body region, so Android draws the same bars the iPhone does.
final class CorePlanRegionRangesTests: XCTestCase {
    func testThePreviewCarriesABandForEveryRegionAndLegsFitTheirs() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertTrainingExercises(TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises,
                                                nowTs: 1)
        let args: [String: Any] = ["daysPerWeek": 4, "experience": "beginner", "emphasis": "strength", "minutes": 60,
                                   "goal": "stronger"]
        let built = await CorePlans.build(store: store, args: args, today: "2026-12-22")
        let preview = try XCTUnwrap(built)
        let ranges = try XCTUnwrap(preview.regionRanges)
        XCTAssertEqual(ranges["chest"], [6, 10])
        XCTAssertEqual(ranges["legs"], [18, 30])
        XCTAssertEqual(Set(ranges.keys), Set(TrainingBodyRegion.allCases.map(\.rawValue)))
        let legs = try XCTUnwrap(preview.review.setsByRegion["legs"])
        XCTAssertTrue((18...30).contains(Int(legs)), "\(legs) leg sets against 18 to 30; it was 42 when counted by muscle")
    }
}
