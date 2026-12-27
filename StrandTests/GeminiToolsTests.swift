import XCTest
@testable import Strand

/// Gemini's tool-calling and streaming wire format. Gemini was the last provider on the pre-baked
/// context path — no `propose_plan`, no `remember_fact`, no `plot_metric`, and no visible reply until the
/// whole thing had arrived.
///
/// Tool declarations use the shared JSON Schema. Tool responses must carry an object, and the request
/// uses Gemini's `user` and `model` roles.
@MainActor
final class GeminiToolsTests: XCTestCase {

    private func json(_ raw: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
    }

    // MARK: - Roles

    func testAssistantBecomesModel() {
        let contents = GeminiClient.contents(from: [(role: .user, content: "hi"),
                                                    (role: .assistant, content: "hello")])
        XCTAssertEqual(contents[0]["role"] as? String, "user")
        XCTAssertEqual(contents[1]["role"] as? String, "model",
                       "Gemini has no 'assistant' role and rejects it")
    }

    // MARK: - Parsing a response / chunk

    func testTextPartsAreJoined() {
        let parsed = GeminiClient.parseCandidate(json("""
        {"candidates":[{"content":{"parts":[{"text":"Teil 1 "},{"text":"Teil 2"}]}}]}
        """))
        XCTAssertEqual(parsed.text, "Teil 1 Teil 2", "a thinking model emits more than one text part")
        XCTAssertTrue(parsed.calls.isEmpty)
    }

    func testFunctionCallIsParsedWithDecodedArgs() {
        let parsed = GeminiClient.parseCandidate(json("""
        {"candidates":[{"content":{"parts":[
          {"functionCall":{"name":"get_range_report","args":{"days":30}}}
        ]}}]}
        """))
        XCTAssertEqual(parsed.calls.count, 1)
        XCTAssertEqual(parsed.calls.first?.name, "get_range_report")
        XCTAssertEqual(parsed.calls.first?.args["days"] as? Int, 30,
                       "args arrive decoded — unlike OpenAI there is no JSON string to reassemble")
    }

    func testThoughtSignatureIsParsedAndEchoedBackInModelTurn() {
        let parsed = GeminiClient.parseCandidate(json("""
        {"candidates":[{"content":{"parts":[
          {"functionCall":{"name":"get_readiness","args":{"days":7}},"thoughtSignature":"sig-123"}
        ]}}]}
        """))
        XCTAssertEqual(parsed.calls.count, 1)
        let turn = GeminiClient.modelTurn(for: parsed.calls)
        let part = (turn["parts"] as? [[String: Any]])?.first
        XCTAssertEqual(part?["thoughtSignature"] as? String, "sig-123",
                       "Gemini requires the original thought signature in the same functionCall part")
    }

    func testThoughtSignatureSnakeCaseIsPreservedWhenItIsWhatTheProviderReturns() {
        let parsed = GeminiClient.parseCandidate(json("""
        {"candidates":[{"content":{"parts":[
          {"functionCall":{"name":"get_readiness","args":{"days":7}},"thought_signature":"sig-legacy"}
        ]}}]}
        """))
        let turn = GeminiClient.modelTurn(for: parsed.calls)
        let part = (turn["parts"] as? [[String: Any]])?.first
        XCTAssertEqual(part?["thought_signature"] as? String, "sig-legacy")
    }

    func testThoughtSignatureInsideFunctionCallIsLiftedToPartLevel() {
        let parsed = GeminiClient.parseCandidate(json("""
        {"candidates":[{"content":{"parts":[
          {"functionCall":{"name":"get_readiness","args":{"days":7},"thought_signature":"sig-nested"}}
        ]}}]}
        """))
        let turn = GeminiClient.modelTurn(for: parsed.calls)
        let part = (turn["parts"] as? [[String: Any]])?.first
        XCTAssertEqual(part?["thought_signature"] as? String, "sig-nested")
    }

    func testStreamCallMergeTreatsIncomingSupersetAsSnapshotAndReplacesIt() {
        let existing = [GeminiFunctionCall(name: "get_readiness",
                                           args: ["days": 7],
                                           thoughtSignature: nil)]
        let incoming = [
            GeminiFunctionCall(name: "get_readiness",
                               args: ["days": 7],
                               thoughtSignature: "sig-a"),
            GeminiFunctionCall(name: "charge_drivers",
                               args: ["days": 7],
                               thoughtSignature: nil)
        ]
        let merged = GeminiClient.mergeStreamCalls(existing: existing, incoming: incoming)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].thoughtSignature, "sig-a")
        XCTAssertEqual(merged[1].name, "charge_drivers")
    }

    func testStreamCallMergeBackfillsSignatureOnIdentityMatch() {
        let existing = [GeminiFunctionCall(name: "get_readiness",
                                           args: ["days": 7],
                                           thoughtSignature: nil)]
        let incoming = [GeminiFunctionCall(name: "get_readiness",
                                           args: ["days": 7],
                                           thoughtSignature: "sig-b")]
        let merged = GeminiClient.mergeStreamCalls(existing: existing, incoming: incoming)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].thoughtSignature, "sig-b")
    }

    func testEmptyOrUnexpectedBodyParsesToNothingRatherThanThrowing() {
        XCTAssertEqual(GeminiClient.parseCandidate([:]).text, "")
        XCTAssertTrue(GeminiClient.parseCandidate(json("""
        {"promptFeedback":{"blockReason":"SAFETY"}}
        """)).calls.isEmpty, "a chunk with no candidates must not abort the stream")
    }

    // MARK: - The turns sent back

    func testFunctionResponseWrapsTextInAnObject() async {
        var called: [String] = []
        let turn = await GeminiClient.functionResponseTurn(
            for: [GeminiFunctionCall(name: "get_readiness", args: [:])],
            runTool: { _, _ in "READINESS (primed): good to go" },
            called: &called)

        XCTAssertEqual(turn["role"] as? String, "user", "there is no tool role in the REST shape")
        let parts = turn["parts"] as? [[String: Any]]
        let fr = parts?.first?["functionResponse"] as? [String: Any]
        let response = fr?["response"] as? [String: Any]

        XCTAssertEqual(response?["result"] as? String, "READINESS (primed): good to go",
                       "`response` must be an OBJECT — a bare string is rejected")
        XCTAssertEqual(called, ["get_readiness"], "the evidence chain records the call")
    }

    func testModelTurnEchoesTheCalls() {
        let turn = GeminiClient.modelTurn(for: [GeminiFunctionCall(name: "get_readiness", args: [:])])
        XCTAssertEqual(turn["role"] as? String, "model")
        let fc = (turn["parts"] as? [[String: Any]])?.first?["functionCall"] as? [String: Any]
        XCTAssertEqual(fc?["name"] as? String, "get_readiness")
    }

    // MARK: - Request body and URL

    func testToolsAreOfferedUnderFunctionDeclarations() {
        let body = GeminiClient.requestBody(model: "gemini-pro-latest", systemPrompt: "sys", contents: [],
                                            tools: [.readiness, .chargeDrivers])
        let tools = body["tools"] as? [[String: Any]]
        let declarations = tools?.first?["functionDeclarations"] as? [[String: Any]]
        XCTAssertEqual(declarations?.count, 2)
        XCTAssertNotNil(declarations?.first?["parametersJsonSchema"] as? [String: Any])
        XCTAssertNil(declarations?.first?["parameters"])
    }

    func testNoToolsKeyWhenThereAreNoTools() {
        let body = GeminiClient.requestBody(model: "gemini-pro-latest", systemPrompt: "sys", contents: [], tools: [])
        XCTAssertNil(body["tools"], "an empty tools array is not the same as omitting it")
    }

    func testOutputBudgetStaysAtTheSharedCeiling() {
        let config = GeminiClient.requestBody(model: "gemini-pro-latest", systemPrompt: "s", contents: [],
                                              tools: [])["generationConfig"] as? [String: Any]
        XCTAssertEqual(config?["maxOutputTokens"] as? Int, CoachOutputBudget.maxTokens,
                       "Gemini counts THINKING tokens against this cap; a smaller visible-reply budget "
                       + "starves a thinking model into an empty answer")
        XCTAssertNil(config?["thinkingConfig"], "only Gemini 2.5 ids take a numeric thinking budget")
    }

    func testGemini25GetsAThinkingBudgetBelowTheCeiling() {
        let config = GeminiClient.requestBody(model: "gemini-2.5-pro", systemPrompt: "s", contents: [],
                                              tools: [])["generationConfig"] as? [String: Any]
        let thinking = config?["thinkingConfig"] as? [String: Any]
        let budget = thinking?["thinkingBudget"] as? Int
        XCTAssertEqual(budget, CoachOutputBudget.geminiThinkingBudget)
        XCTAssertLessThan(budget ?? .max, CoachOutputBudget.maxTokens / 2,
                          "the reply keeps at least half of the ceiling")
    }

    func testStreamingUsesTheSSEEndpointWithAnUnescapedColon() {
        let req = GeminiClient.request(key: "k", model: "gemini-pro-latest", body: [:], streaming: true)
        let url = req.url?.absoluteString ?? ""

        XCTAssertTrue(url.hasSuffix(":streamGenerateContent?alt=sse"))
        XCTAssertFalse(url.contains("%3A"), "the API rejects a percent-encoded colon")
    }

    func testNonStreamingUsesGenerateContent() {
        let req = GeminiClient.request(key: "k", model: "gemini-pro-latest", body: [:], streaming: false)
        XCTAssertTrue((req.url?.absoluteString ?? "").hasSuffix(":generateContent"))
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "k")
    }

    // MARK: - The forcing close keeps the gathered data

    func testClosingContentsFoldToolResultsIntoTheFinalTurn() {
        var called: [String] = []
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": "Wie ist meine Readiness?"]]],
            GeminiClient.modelTurn(for: [GeminiFunctionCall(name: "get_readiness", args: [:])]),
            ["role": "user",
             "parts": [["functionResponse": ["name": "get_readiness",
                                             "response": ["result": "READINESS (primed)"]]]]]
        ]
        _ = called

        let closing = GeminiClient.closingContents(from: contents)
        let lastText = ((closing.last?["parts"] as? [[String: Any]])?.first?["text"] as? String) ?? ""

        XCTAssertTrue(lastText.contains("READINESS (primed)"),
                      "the closing instruction says 'using the data gathered above' — dropping the tool "
                      + "results would make that a lie")
        XCTAssertTrue(lastText.contains("Do not request more tools"))
        XCTAssertTrue(closing.allSatisfy { turn in
            let parts = turn["parts"] as? [[String: Any]] ?? []
            return parts.allSatisfy { $0["functionCall"] == nil && $0["functionResponse"] == nil }
        }, "the closing request carries no call/response parts — they have no endpoint anymore")
    }

    // MARK: - Wiring

    func testGeminiNowSpeaksBothProtocols() {
        XCTAssertTrue(AIProvider.gemini.client is ToolCallingClient)
        XCTAssertTrue(AIProvider.gemini.client is StreamingToolClient)
    }
}
