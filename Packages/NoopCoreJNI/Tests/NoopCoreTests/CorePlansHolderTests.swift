import Foundation
import XCTest
import StrandCore
import StrandTraining
import WhoopStore
@testable import NoopCore

/// Every store is born with one unnamed strength plan to hold routines. Until something is in it, it is no plan: with it
/// counted, no newcomer ever saw the way in to a first workout.
@MainActor
final class CorePlansHolderTests: XCTestCase {
    func testAFreshStoreHoldsNoPlanTheWearerMade() async throws {
        let store = try await WhoopStore.inMemory()
        let fresh = await CorePlans.snapshot(store: store, today: "2026-12-25")
        XCTAssertEqual(fresh.plans.count, 1)
        XCTAssertTrue(try XCTUnwrap(fresh.plans.first).isUntouchedHolder)

        let holder = try await store.trainingPrograms()[0]
        XCTAssertFalse(holder.isUntouchedHolder(among: [TrainingRoutine(title: "Push", programId: holder.id)]))
        XCTAssertFalse(holder.isUntouchedHolder(among: [TrainingRoutine(title: "Loose")]))
        XCTAssertTrue(holder.isUntouchedHolder(among: [TrainingRoutine(title: "Elsewhere", programId: UUID())]))
        var named = holder
        named.title = "Mine"
        XCTAssertFalse(named.isUntouchedHolder(among: []))
    }
}
