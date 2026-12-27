import XCTest
#if NOOP_CORE_TESTS
@testable import NoopCore
#else
@testable import Strand
#endif

/// Switching providers invalidates the live request even when the old provider replies last (#873).
@MainActor
final class AICoachRefreshModelsRaceTests: CoachModelTestCase {

    /// A one-shot gate: the override parks on `wait()`, the test calls `open()` once it has switched
    /// the provider, so the fetch resumes into a world where `provider` no longer matches the snapshot.
    private actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var opened = false
        func wait() async {
            if opened { return }
            await withCheckedContinuation { self.continuation = $0 }
        }
        func open() {
            opened = true
            continuation?.resume()
            continuation = nil
        }
    }

    /// A switch mid-fetch must leave `availableModels` equal to the NEW provider's options ONLY, with
    /// none of the OLD provider's freshly-fetched ids leaking in.
    func testProviderSwitchMidFetchDropsStaleOldProviderIds() async throws {
        let engine = try await makeEngine()
        let gate = Gate()
        let staleIds = ["stale-old-provider-model-a", "stale-old-provider-model-b"]
        let fetchReachedAwait = expectation(description: "fetch entered (await hit)")

        engine.fetchModelsOverride = { _, _ in
            fetchReachedAwait.fulfill()
            await gate.wait()
            return ModelListing(ids: staleIds)
        }

        // Kick off the refresh for the CUSTOM (old) provider, then wait until it is parked on the await.
        let refresh = Task { await engine.refreshModels() }
        await fulfillment(of: [fetchReachedAwait], timeout: 2)

        // User switches to a DIFFERENT provider mid-flight. Its didSet resets availableModels to the
        // new provider's built-in options.
        engine.provider = .anthropic
        XCTAssertEqual(engine.availableModels, AIProvider.anthropic.modelOptions)

        // Now let the old-provider fetch resume; its ids must be discarded by the snapshot guard.
        await gate.open()
        await refresh.value

        XCTAssertEqual(engine.availableModels, AIProvider.anthropic.modelOptions,
                       "availableModels must be the NEW provider's options only, no stale old-provider ids")
        for stale in staleIds {
            XCTAssertFalse(engine.availableModels.contains(stale),
                           "stale id \(stale) from the old provider leaked into the new provider's list")
        }
    }

    func testEditingThePickerDuringRefreshKeepsTheChoiceAndNewResults() async throws {
        let engine = try await makeEngine()
        engine.fetchModelsOverride = { _, _ in ModelListing(ids: ["a"]) }
        await engine.refreshModels()
        engine.fetchModelsOverride = { _, _ in ModelListing(ids: ["a", "b"]) }
        await engine.refreshModels()
        XCTAssertEqual(engine.catalogue.additions, ["b"])

        let gate = Gate()
        let started = expectation(description: "refresh started")
        engine.fetchModelsOverride = { _, _ in
            started.fulfill()
            await gate.wait()
            return ModelListing(ids: ["a", "b", "c"])
        }
        let refresh = Task { await engine.refreshModels() }
        await fulfillment(of: [started], timeout: 2)
        engine.dismissNewModels()
        engine.setCustomModel("manual")
        XCTAssertTrue(engine.checkingModels)
        await gate.open()
        await refresh.value
        XCTAssertEqual(engine.availableModels, ["a", "b", "c", "manual"])
        XCTAssertEqual(engine.model, "manual")
        XCTAssertEqual(engine.catalogue.additions, ["c"])
        XCTAssertFalse(engine.checkingModels)
    }

    func testRefreshWithoutSwitchKeepsTheLiveList() async throws {
        let engine = try await makeEngine()
        engine.model = ""
        let fetched = ["served-model-1", "served-model-2"]
        engine.fetchModelsOverride = { _, _ in ModelListing(ids: fetched) }

        await engine.refreshModels()

        XCTAssertEqual(engine.availableModels, fetched)
    }
}
