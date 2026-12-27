import XCTest
@testable import WhoopStore

/// The fasting timer's rows (v126): a running fast has no end and is found as running, ended fasts are read by their
/// end, a row is replaced by its id and a delete says whether it removed anything.
final class FastingWindowStoreTests: XCTestCase {
    func testRunningAndEndedFastsAreToldApart() async throws {
        let store = try await WhoopStore.inMemory()
        let ended = FastingWindow(id: "a", startTs: 1_000, endTs: 60_000, targetMinutes: 960, createdTs: 1_000)
        let running = FastingWindow(id: "b", startTs: 70_000, createdTs: 70_000)
        try await store.saveFastingWindow(ended)
        try await store.saveFastingWindow(running)

        let now = try await store.runningFast()
        XCTAssertEqual(now, running)
        let done = try await store.endedFasts(from: 0, to: 100_000)
        XCTAssertEqual(done, [ended])
        let none = try await store.endedFasts(from: 60_001, to: 100_000)
        XCTAssertEqual(none, [])
        let latest = try await store.latestFast()
        XCTAssertEqual(latest?.id, "b")
    }

    func testSavingAgainReplacesAndDeleteSaysWhetherItRemoved() async throws {
        let store = try await WhoopStore.inMemory()
        var fast = FastingWindow(id: "x", startTs: 10, createdTs: 10)
        try await store.saveFastingWindow(fast)
        fast.mealAt = 500
        fast.endAsked = true
        fast.endTs = 600
        try await store.saveFastingWindow(fast)
        let back = try await store.fastingWindow(id: "x")
        XCTAssertEqual(back, fast)
        let running = try await store.runningFast()
        XCTAssertNil(running)

        let removed = try await store.deleteFastingWindow(id: "x")
        let removedAgain = try await store.deleteFastingWindow(id: "x")
        let gone = try await store.fastingWindow(id: "x")
        XCTAssertTrue(removed)
        XCTAssertFalse(removedAgain)
        XCTAssertNil(gone)
    }
}
