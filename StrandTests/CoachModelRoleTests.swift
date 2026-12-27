import XCTest
#if NOOP_CORE_TESTS
@testable import NoopCore
#else
@testable import Strand
#endif

/// Pins the P5 model-role architecture: the coach resolves a model PER ROLE (chat / summary /
/// cardAnalysis) through one `model(for:)` point, so the chat conversation can run a strong model while
/// background summary/card work stays on a cheap one — a real cost lever, resolved consistently.
@MainActor
final class CoachModelRoleTests: CoachModelTestCase {

    func testAutomaticChatSummariesAreOptIn() {
        XCTAssertFalse(AICoachEngine.defaultAutoSummarize)
    }

    // MARK: - The role models follow the provider

    /// A switch corrected the chat model and left the role overrides pointing at the old provider's
    /// ids, which every background request was then refused for, silently: `cheapComplete` returns nil
    /// on any failure, so summaries, fact distillation and card reads just stopped happening.
    func testSwitchingProviderClearsRoleModelsThatBelongedToTheOldOne() async throws {
        let engine = try await makeEngine()
        engine.provider = .anthropic
        engine.memoryModel = "claude-haiku-4-5"
        engine.cardModel = "claude-haiku-4-5"
        engine.deepModel = "claude-opus-4-6"

        engine.provider = .openAI

        XCTAssertEqual(engine.memoryModel, "", "an Anthropic id is not a model OpenAI will answer for")
        XCTAssertEqual(engine.cardModel, "")
        XCTAssertEqual(engine.deepModel, "")
        // Cleared, not translated: the role then resolves to the new provider's own cheap model.
        engine.setCustomModel("gpt-6.1-terra")
        XCTAssertEqual(engine.model(for: .summary), AIProvider.openAI.cheapModel)
    }

    func testSwitchingBackRestoresRoleOutsideTheOfflineList() async throws {
        let engine = try await makeEngine()
        engine.provider = .anthropic
        engine.memoryModel = "private-sonnet"
        engine.provider = .openAI
        engine.provider = .anthropic
        XCTAssertEqual(engine.memoryModel, "private-sonnet")
    }

    /// A role model the new provider does offer is the wearer's own choice and stays.
    func testSwitchingProviderKeepsARoleModelTheNewProviderOffers() async throws {
        let engine = try await makeEngine()
        engine.provider = .anthropic
        engine.memoryModel = AIProvider.openAI.cheapModel

        engine.provider = .openAI

        XCTAssertEqual(engine.memoryModel, AIProvider.openAI.cheapModel)
    }

    // MARK: - 5.6: strong default coaching model, not a mini/flash one

    func testDefaultCoachingModelsAreStrongNotMini() {
        XCTAssertTrue(AIProvider.openAI.defaultModel.isEmpty)
        XCTAssertEqual(AIProvider.gemini.defaultModel, "gemini-pro-latest", "the coaching default must not be flash")
        XCTAssertEqual(AIProvider.anthropic.defaultModel, "claude-sonnet-4-6")
        // The cheap models stay cheap — that's the whole point of splitting the roles.
        XCTAssertEqual(AIProvider.openAI.cheapModel, "gpt-6-luna")
        XCTAssertNotEqual(AIProvider.openAI.defaultModel, AIProvider.openAI.cheapModel)
    }

    func testDefaultCoachingModelIsInTheProvidersPickerOptions() {
        // Otherwise the picker would open on a value it can't show as selected.
        for provider in AIProvider.allCases where provider != .custom {
            // ChatGPT's models come from the plan at sign-in. Before that its list is empty and so is its
            // default, which leaves the picker nothing to open on; once loaded the default is the list's first.
            if provider == .openAI { continue }
            if provider == .chatGPT && provider.modelOptions.isEmpty {
                XCTAssertEqual(provider.defaultModel, "", "ChatGPT has a default before its models are loaded")
                continue
            }
            XCTAssertTrue(provider.modelOptions.contains(provider.defaultModel),
                          "\(provider.rawValue)'s defaultModel isn't in its modelOptions")
        }
    }

    // MARK: - model(for:) resolution

    func testChatRoleUsesTheSelectedModelThenTheDefault() async throws {
        let engine = try await makeEngine()
        engine.provider = .anthropic
        engine.model = "claude-opus-4-8"
        XCTAssertEqual(engine.model(for: .chat), "claude-opus-4-8")

        engine.model = "   "   // blank selection falls back to the provider default
        XCTAssertEqual(engine.model(for: .chat), AIProvider.anthropic.defaultModel)
    }

    func testBackgroundRolesDefaultToTheCheapModelWhenNotOverridden() async throws {
        let engine = try await makeEngine()
        engine.provider = .openAI
        engine.memoryModel = ""
        engine.cardModel = ""
        engine.setCustomModel("gpt-6.1-terra")
        XCTAssertEqual(engine.model(for: .summary), AIProvider.openAI.cheapModel)
        XCTAssertEqual(engine.model(for: .cardAnalysis), AIProvider.openAI.cheapModel)
    }

    func testBackgroundRolesHonourAnExplicitOverride() async throws {
        let engine = try await makeEngine()
        engine.provider = .anthropic
        engine.memoryModel = "claude-3-5-haiku-latest"
        engine.cardModel = "claude-haiku-4-5-20251001"
        XCTAssertEqual(engine.model(for: .summary), "claude-3-5-haiku-latest")
        XCTAssertEqual(engine.model(for: .cardAnalysis), "claude-haiku-4-5-20251001")
    }

    /// The stale-provider bug the empty-default fix closes: an unset background role must resolve to the
    /// CURRENT provider's cheap model, not one baked in from whatever provider was selected at launch.
    func testUnsetBackgroundRoleTracksTheCurrentProvider() async throws {
        let engine = try await makeEngine()
        engine.memoryModel = ""
        engine.provider = .anthropic
        XCTAssertEqual(engine.model(for: .summary), AIProvider.anthropic.cheapModel)
        engine.provider = .openAI
        engine.setCustomModel("gpt-6.1-terra")
        XCTAssertEqual(engine.model(for: .summary), AIProvider.openAI.cheapModel,
                       "switching provider must move an unset role to the new provider's cheap model")
    }

    /// A background role never resolves to an empty string, even when the provider has no cheap model
    /// (Custom) — it falls through to the chat model.
    func testCustomProviderBackgroundRoleFallsThroughToTheChatModel() async throws {
        let engine = try await makeEngine()
        engine.provider = .custom
        engine.model = "my-local-model"
        engine.memoryModel = ""
        XCTAssertEqual(engine.model(for: .summary), "my-local-model")
    }
}
