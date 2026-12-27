import XCTest
#if NOOP_CORE_TESTS
@testable import NoopCore
#else
@testable import Strand
#endif

/// Pins each provider client's pure model-list parser. Each provider returns a differently-shaped
/// "list models" body; the parser unwraps the right envelope, strips Gemini's "models/" id prefix,
/// and applies the per-provider relevance filter (chat-capable gemini-* only). Pure logic — no
/// network — so the wire-shape contracts stay covered without hitting a live API.
final class AIProviderModelListTests: XCTestCase {

    func testGeminiKeepsChatModelsWithOrWithoutAPrefix() {
        let rows = [
            ["name": "models/gemini-2.5-pro"], ["name": "gemini-2.0-flash"],
            ["name": "models/gemini-embedding-001"], ["name": "models/aqa"],
            ["name": "models/imagen-3.0-generate-002"], ["name": ""], ["id": "gemini-2.5-flash"]
        ]
        XCTAssertEqual(GeminiClient().parseModels(rows), ["gemini-2.5-pro", "gemini-2.0-flash"])
    }

    func testGPTRecommendationIsFirstAndOnlyListedOnce() {
        let listing = ModelListing.gpt(["gpt-5", "gpt-6.3-astra", "gpt-6.3-astra"])
        XCTAssertEqual(listing.recommended, "gpt-6.3-astra")
        XCTAssertEqual(listing.ids, ["gpt-6.3-astra", "gpt-5"])
        XCTAssertNil(ModelListing.gpt(["gpt-7-preview"]).recommended)
    }

    func testProviderPaginationFollowsCursors() async throws {
        OuraURLProtocolStub.reset()
        defer { OuraURLProtocolStub.reset() }
        let session = OuraURLProtocolStub.session()
        OuraURLProtocolStub.queue = [
            #"{"data":[{"id":"one"}],"has_more":true,"last_id":"one"}"#,
            #"{"data":[{"id":"two"}],"has_more":false}"#,
            #"{"models":[{"name":"models/gemini-a"}],"nextPageToken":"abc&def"}"#,
            #"{"models":[{"name":"models/gemini-b"}]}"#
        ].map { .init(status: 200, body: Data($0.utf8)) }
        let claude = try await AnthropicClient().fetchModels(key: "test", session: session)
        let gemini = try await GeminiClient().fetchModels(key: "test", session: session)
        XCTAssertEqual(claude.ids, ["one", "two"])
        XCTAssertEqual(gemini.recommended, AIProvider.gemini.defaultModel)
        XCTAssertEqual(gemini.ids, AIProvider.gemini.modelOptions + ["gemini-a", "gemini-b"])
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.compactMap(\.query), ["limit=1000", "limit=1000&after_id=one", "pageToken=abc%26def"])
    }

    func testMissingLastIDRejectsPartialList() async {
        await assertInvalidPages([#"{"data":[{"id":"one"}],"has_more":true}"#])
    }

    func testRepeatedCursorStopsPagination() async {
        let page = #"{"data":[],"has_more":true,"last_id":"one"}"#
        await assertInvalidPages([page, page])
    }

    private func assertInvalidPages(_ pages: [String]) async {
        OuraURLProtocolStub.reset()
        defer { OuraURLProtocolStub.reset() }
        OuraURLProtocolStub.queue = pages.map { .init(status: 200, body: Data($0.utf8)) }
        do {
            _ = try await AnthropicClient().fetchModels(key: "test", session: OuraURLProtocolStub.session())
            XCTFail("Partial catalogue accepted")
        } catch { XCTAssertEqual(error as? AICoachError, .decode) }
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.count, pages.count)
    }

    func testOpenAIFiltersWholeTokens() throws {
        let ids = ["gpt-progress", "gpt-image-1", "gpt-realtime", "gpt-codex", "omni-moderation-latest"]
        let data = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
        XCTAssertEqual(OpenAIClient().parseModels(data), ["gpt-progress"])
    }

    func testAnthropicOffersDeprecatedModelsButRecommendsActiveSonnetByLine() {
        let result = AnthropicClient().parseListing([
            ["id": "old", "lifecycle": "retired"],
            ["id": "legacy", "line": "sonnet", "lifecycle": "deprecated"],
            ["id": "claude-sonnet-other", "line": "opus", "lifecycle": "active"],
            ["id": "current", "line": "sonnet", "lifecycle": "active"]
        ])
        XCTAssertEqual(result.ids, ["legacy", "claude-sonnet-other", "current"])
        XCTAssertEqual(result.recommended, "current")
    }

    func testGeminiSkipsNonChatModels() {
        let gemini: [[String: Any]] = [
            ["name": "models/gemini-preview", "supportedGenerationMethods": ["embedContent"]],
            ["name": "models/gemini-flash", "supportedGenerationMethods": ["generateContent"]]
        ]
        XCTAssertEqual(GeminiClient().parseModels(gemini), ["gemini-flash"])
    }

    /// Older generations stay offered: a wearer may keep the model they chose (owner decision 2026-12-21).
    func testOpenAIKeepsOlderGenerationsAndAcceptsFutureVersions() throws {
        let body: [String: Any] = [
            "data": [
                ["id": "gpt-4o"],
                ["id": "o3-mini"],
                ["id": "gpt-5.4-mini"],
                ["id": "gpt-6.3-astra"],
                ["id": "gpt-10"],
                ["id": "text-embedding-3-large"], // not gpt/o — drop
                ["id": ""]                         // empty — drop
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        XCTAssertEqual(OpenAIClient().parseModels(data), ["gpt-4o", "o3-mini", "gpt-5.4-mini", "gpt-6.3-astra", "gpt-10"])
        XCTAssertTrue(OpenAIClient(access: .chatGPT).parseModels(data).contains("gpt-4o"))
    }

    func testAnthropicKeepsAllNonEmptyIds() {
        let rows = [
            ["id": "claude-sonnet-4-6"],
            ["id": "claude-opus-4-8"],
            ["id": ""] // empty — drop
        ]
        XCTAssertEqual(AnthropicClient().parseListing(rows).ids, ["claude-sonnet-4-6", "claude-opus-4-8"])
    }

    // MARK: - Custom (OpenAI-compatible / local LLM)

    func testCustomKeepsAllNonEmptyIdsUnfiltered() {
        // A local server (Ollama / LM Studio) names models freely — none start with gpt/o, so unlike
        // OpenAI the Custom parser must keep them all (dropping only empties).
        let body: [String: Any] = [
            "data": [
                ["id": "llama3.1:8b"],
                ["id": "qwen2.5-coder"],
                ["id": "phi4"],
                ["id": ""] // empty — drop
            ]
        ]
        XCTAssertEqual(CustomClient().parseModels(body),
                       ["llama3.1:8b", "qwen2.5-coder", "phi4"])
    }

    func testCustomWrongEnvelopeKeyYieldsEmpty() {
        // Custom reads the OpenAI "data" envelope — a Gemini-shaped body parses to nothing.
        let body: [String: Any] = ["models": [["name": "models/llama3.1"]]]
        XCTAssertTrue(CustomClient().parseModels(body).isEmpty)
    }

    func testCustomKeepsGatewayCatalogModels() {
        let body: [String: Any] = [
            "service": "Gateway",
            "catalog": [
                ["tool": "OpenAI", "models": ["gpt-5", "gpt-5.5"]],
                ["tool": "Other", "models": ["claude-sonnet-4-6@default", "gpt-5"]]
            ]
        ]
        XCTAssertEqual(CustomClient().parseModels(body),
                       ["gpt-5", "gpt-5.5", "claude-sonnet-4-6@default"])
    }
}
