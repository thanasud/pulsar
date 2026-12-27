import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

@MainActor
final class CoreCoachModelsTests: CoachModelTestCase {
    private func refresh(_ provider: String, reader: StoreReader) async throws -> [String: Any] {
        let json = await CoreCoach.run("coach.models", args: ["provider": provider, "action": "refresh", "key": ""],
                                       reader: reader)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testUnknownProviderAndMissingKeyReturnErrors() async throws {
        let (reader, _) = try await makeCoreCoach()
        for provider in ["unknown", "openAI"] {
            let result = try await refresh(provider, reader: reader)
            XCTAssertNotNil(result["error"] as? String)
        }
    }

    func testFollowingMovesToTheNewestOfTheSameFamilyOnly() async throws {
        let (reader, coach) = try await makeCoreCoach()
        defer { AIKeyStore.clear(owner: "openAI") }
        coach.provider = .openAI
        coach.resetCatalogue()
        coach.fetchModelsOverride = { _, _ in .gpt(["gpt-6.1-terra", "gpt-6.2-terra", "gpt-6.3-astra"]) }
        func apply(_ action: String, model: String) async -> String {
            await CoreCoach.run("coach.models", args: ["provider": "openAI", "action": action,
                "key": "fixture", "model": model, "value": true], reader: reader)
        }
        _ = await apply("daily", model: "gpt-6.1-terra")
        XCTAssertEqual(coach.model, "gpt-6.1-terra", "checking alone changes nothing")
        _ = await apply("follow", model: "gpt-6.1-terra")
        XCTAssertEqual(coach.model, "gpt-6.2-terra", "the newest Terra, never Astra")
        _ = await apply("select", model: "gpt-6.3-astra")
        XCTAssertTrue(coach.followRecommended, "the newest of a family names the family to follow")
        _ = await apply("refresh", model: "gpt-6.3-astra")
        XCTAssertEqual(coach.model, "gpt-6.3-astra", "already the newest Astra")
        _ = await apply("select", model: "gpt-6.1-terra")
        XCTAssertFalse(coach.followRecommended, "an older version picked on purpose is kept exactly")
        _ = await apply("refresh", model: "gpt-6.1-terra")
        XCTAssertEqual(coach.model, "gpt-6.1-terra", "the next check does not move it back")
    }

    func testOlderModelsAndTheirCatalogueSurviveTheUpdate() async throws {
        var cache = CoachCatalogue()
        cache.update(["gpt-4o", "gpt-6.3-astra"], recommended: "gpt-6.3-astra")
        cache.save("openAI")
        let defaults = UserDefaults.standard
        defaults.set("openAI", forKey: "ai.provider")
        defaults.set("gpt-5-mini", forKey: "ai.model")
        defaults.set("gpt-4o-mini", forKey: "ai.memoryModel")
        let (_, coach) = try await makeCoreCoach()
        XCTAssertEqual(coach.model, "gpt-5-mini")
        XCTAssertEqual(coach.model(for: .summary), "gpt-4o-mini")
        XCTAssertEqual(defaults.string(forKey: "ai.memoryModel"), "gpt-4o-mini")
        XCTAssertEqual(CoachCatalogue.load("openAI").models, ["gpt-4o", "gpt-6.3-astra"])
        XCTAssertFalse(coach.followRecommended, "an install that already chose a model keeps exactly that")
    }

    func testAnOlderModelCanBeTypedAndAndroidGetsNoExclusions() async throws {
        let (reader, coach) = try await makeCoreCoach()
        let response = await CoreCoach.run("coach.models", args: ["provider": "openAI", "action": "check",
            "key": "", "model": "gpt-5-mini"], reader: reader)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
        XCTAssertNil(json["excludedModelPattern"])
        XCTAssertEqual(json["selected"] as? String, "gpt-5-mini")
        coach.setCustomModel("GPT-5.4")
        XCTAssertEqual(coach.model, "GPT-5.4")
    }

    func testAFollowedOlderModelMovesWithinItsOwnLine() async throws {
        let defaults = UserDefaults.standard
        defaults.set("openAI", forKey: "ai.provider")
        defaults.set("gpt-5-mini", forKey: "ai.model")
        let (_, coach) = try await makeCoreCoach()
        XCTAssertTrue(AIKeyStore.save("fixture", owner: "openAI"))
        defer { AIKeyStore.clear(owner: "openAI") }
        coach.followRecommended = true
        coach.fetchModelsOverride = { _, _ in .gpt(["gpt-6.3-astra"]) }
        await coach.refreshModels()
        XCTAssertEqual(coach.model, "gpt-5-mini", "no newer mini listed, and never another line")
        coach.fetchModelsOverride = { _, _ in .gpt(["gpt-6.3-astra", "gpt-5.4-mini"]) }
        await coach.refreshModels()
        XCTAssertEqual(coach.model, "gpt-5.4-mini")
    }

    func testSavingAKeyStartsANewConnectionThatFollows() async throws {
        let (_, coach) = try await makeCoreCoach()
        coach.provider = .anthropic
        coach.setKey("fixture")
        defer { coach.clearKey() }
        XCTAssertTrue(coach.checkDaily)
        XCTAssertTrue(coach.followRecommended)
        coach.clearKey()
        XCTAssertFalse(coach.followRecommended, "a cleared credential leaves an empty catalogue")
    }

    func testDismissDoesNotReconfigureOrClearTheCredential() async throws {
        let (reader, coach) = try await makeCoreCoach()
        coach.provider = .openAI
        coach.setKey("fixture")
        defer { coach.clearKey() }
        coach.model = "pinned"
        _ = await CoreCoach.run("coach.models", args: ["provider": "openAI", "action": "dismiss",
                                                      "model": "stale", "key": ""], reader: reader)
        XCTAssertEqual(coach.model, "pinned")
        XCTAssertTrue(coach.hasKey)
    }

    func testSignInReplacesAnUnavailableModelAndKeepsAPinnedOne() async throws {
        let (_, coach) = try await makeCoreCoach()
        coach.provider = .chatGPT
        coach.setKey("fixture")
        defer { coach.clearKey() }
        coach.fetchModelsOverride = { _, _ in .gpt(["gpt-5", "gpt-6.3-astra", "gpt-6-luna"]) }
        coach.model = "unavailable"
        await coach.chatGPTSignedIn()
        XCTAssertEqual(coach.model, "gpt-6.3-astra")
        XCTAssertEqual(coach.model(for: .summary), "gpt-6-luna")
        coach.setCustomModel("gpt-5")
        await coach.chatGPTSignedIn()
        XCTAssertEqual(coach.model, "gpt-5")
    }

    func testKeylessCustomUsesFirstModelAndRetainsCatalogueOnEmptyRefresh() async throws {
        let (reader, coach) = try await makeCoreCoach()
        coach.provider = .custom
        coach.model = ""
        coach.fetchModelsOverride = { _, _ in ModelListing(ids: ["local"]) }
        let result = try await refresh("custom", reader: reader)
        XCTAssertEqual(result["selected"] as? String, "local")
        XCTAssertEqual(result["models"] as? [String], ["local"])
        coach.fetchModelsOverride = { _, _ in ModelListing(ids: []) }
        let empty = try await refresh("custom", reader: reader)
        XCTAssertNotNil(empty["error"] as? String)
        XCTAssertEqual(coach.catalogue.models, ["local"])
    }
}
