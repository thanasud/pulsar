import XCTest
#if NOOP_CORE_TESTS
@testable import NoopCore
#else
@testable import Strand
#endif

/// A blank custom model must never become a selectable row. Connect adopts the first real ID,
/// while a manually entered model survives a server that does not list it.
@MainActor
final class AICoachEmptyModelMergeTests: CoachModelTestCase {

    /// The premise, checked against the provider itself rather than a mutated engine: Custom really does
    /// ship with no model and no options, so `model == ""` is a legitimate state and not a bug upstream.
    func testCustomProviderHasNoDefaultModelOrOptions() {
        XCTAssertEqual(AIProvider.custom.defaultModel, "",
                       "the whole scenario rests on Custom having no default model")
        XCTAssertTrue(AIProvider.custom.modelOptions.isEmpty)
    }

    /// The regression: refreshing while nothing is selected must not seed the list with "".
    func testRefreshWithNoModelSelectedDoesNotInsertAnEmptyEntry() async throws {
        let engine = try await makeEngine()
        engine.fetchModelsOverride = { _, _ in
            ModelListing(ids: ["openai/gpt-4o", "anthropic/claude-opus-4.1"])
        }

        await engine.refreshModels()

        XCTAssertFalse(engine.availableModels.contains(""),
                       "an empty model id must never become a selectable entry")
        XCTAssertEqual(engine.availableModels.count, 2)
    }

    func testFirstCustomModelIsSelectedWhenThereIsNoChoiceYet() async throws {
        let engine = try await makeEngine()
        engine.fetchModelsOverride = { _, _ in
            ModelListing(ids: ["openai/gpt-4o", "anthropic/claude-opus-4.1"])
        }

        await engine.refreshModels()

        XCTAssertEqual(engine.model, "openai/gpt-4o")
    }

    /// Whitespace is empty too: a model of " " is no more sendable than "".
    func testWhitespaceOnlyModelIsNotPreservedEither() async throws {
        let engine = try await makeEngine()
        engine.model = "   "
        engine.fetchModelsOverride = { _, _ in ModelListing(ids: ["openai/gpt-4o"]) }

        await engine.refreshModels()

        XCTAssertEqual(engine.availableModels, ["openai/gpt-4o"],
                       "a whitespace-only model must not be carried into the list")
    }

    /// Second line of defence: a model can still end up unset (a failed fetch, a server with an empty
    /// catalogue). Sending then must name the cause instead of forwarding the provider's opaque 400.
    func testSendingWithNoModelAsksTheUserToPickOneInsteadOfCallingTheProvider() async throws {
        let engine = try await makeEngine()
        XCTAssertEqual(engine.model, "", "precondition: no model selected")
        // `send` refuses at egress while the Coach master switch is off (#2269), so turn it on here.
        let defaults = UserDefaults.standard
        let savedSwitch = defaults.object(forKey: CoachFeaturePrefs.enabledKey)
        defaults.set(true, forKey: CoachFeaturePrefs.enabledKey)
        defer {
            if let savedSwitch { defaults.set(savedSwitch, forKey: CoachFeaturePrefs.enabledKey) }
            else { defaults.removeObject(forKey: CoachFeaturePrefs.enabledKey) }
        }

        // No fetch override and no base URL are needed: Custom's resolvedKey is "" (non-nil), so send()
        // clears the key gate and must stop at the model gate — before any network call is built.
        await engine.send("How did I sleep?")

        let error = try? XCTUnwrap(engine.errorText)
        XCTAssertEqual(error, AICoachError.noModel.errorDescription)
        XCTAssertFalse((error ?? "").contains("400"),
                       "the user should be told to pick a model, not shown the server's status code")
    }

    /// The merge's real purpose, which must survive the fix: an id the user typed by hand stays in the
    /// list even when the server's own catalogue doesn't mention it.
    func testHandTypedModelIsStillPreservedWhenTheServerDoesNotListIt() async throws {
        let engine = try await makeEngine()
        engine.setCustomModel("my-local-llama")
        engine.fetchModelsOverride = { _, _ in ModelListing(ids: ["openai/gpt-4o"]) }

        await engine.refreshModels()

        XCTAssertTrue(engine.availableModels.contains("my-local-llama"),
                      "a hand-typed model must not be dropped by a refresh")
        XCTAssertEqual(engine.model, "my-local-llama",
                       "refreshing the list must not change the user's selection")
    }
}
