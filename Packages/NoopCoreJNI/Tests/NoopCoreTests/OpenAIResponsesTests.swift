import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NoopCore

final class OpenAIResponsesTests: XCTestCase {
    override func tearDown() {
        OuraURLProtocolStub.reset()
        super.tearDown()
    }

    func testAstraUsesResponsesForBothToolRounds() async throws {
        let first = """
        data: {"type":"response.output_item.done","item":{"type":"reasoning","encrypted_content":"opaque"}}
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"get_data_catalog"}}
        data: {"type":"response.completed"}

        """
        let second = """
        data: {"type":"response.output_text.delta","delta":"ok"}
        data: {"type":"response.completed"}

        """
        OuraURLProtocolStub.queue = [first, second].map { .init(status: 200, body: Data($0.utf8)) }
        let client = try XCTUnwrap(AIProvider.openAI.client as? StreamingToolClient)
        let reply = try await client.streamWithTools(
            key: "fixture", model: "gpt-6.3-astra", systemPrompt: "test",
            messages: [(.user, "hello")], tools: [.dataCatalog], runTool: { _, _ in "fixture" },
            onDelta: { _ in }, session: OuraURLProtocolStub.session())
        XCTAssertEqual(reply.toolsUsed, ["get_data_catalog"])
        XCTAssertEqual(reply.text, "ok")
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.map(\.path), ["/v1/responses", "/v1/responses"])
        let requests = try OuraURLProtocolStub.requestBodies.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
        let firstRequest = try XCTUnwrap(requests.first)
        XCTAssertEqual(firstRequest["store"] as? Bool, false)
        XCTAssertNil(firstRequest["include"], "Stateless Responses returns encrypted reasoning by default")
        let input = try XCTUnwrap(requests.last?["input"] as? [[String: Any]])
        XCTAssertEqual(input.compactMap { $0["type"] as? String }, ["reasoning", "function_call", "function_call_output"])
        XCTAssertEqual(input.first { $0["type"] as? String == "reasoning" }?["encrypted_content"] as? String, "opaque")
        XCTAssertEqual(input.last?["call_id"] as? String, "c1")
        XCTAssertEqual(input.last?["output"] as? String, "fixture")
    }

    func testIncompleteResponseCannotRunTools() async throws {
        let events = """
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"get_data_catalog","arguments":"{}"}}
        data: {"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}

        """
        OuraURLProtocolStub.queue = [.init(status: 200, body: Data(events.utf8))]
        let reply = try await OpenAIClient().sendWithTools(
            key: "fixture", model: "gpt-6.3-astra", systemPrompt: "test",
            messages: [(.user, "hello")], tools: [.dataCatalog],
            runTool: { _, _ in XCTFail("Incomplete tool round"); return "" },
            session: OuraURLProtocolStub.session())
        XCTAssertTrue(reply.toolsUsed.isEmpty)
        XCTAssertTrue(reply.text.contains("max_output_tokens"))
    }

    func testOnlyAPIKeysSendAnOutputLimit() throws {
        for client in [OpenAIClient(), OpenAIClient(access: .chatGPT)] {
            let body = client.requestBody(model: "gpt-6.3-astra", instructions: "", input: [], tools: [])
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["max_output_tokens"] as? Int, client.access == .apiKey ? CoachOutputBudget.maxTokens : nil)
            XCTAssertNil(json["temperature"])
            XCTAssertEqual(json["store"] as? Bool, false)
        }
    }

    func testMalformedCallsDoNotRunOrAbortValidCalls() async throws {
        let first = """
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"","name":"get_data_catalog","arguments":"{}"}}
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"a","name":"unknown","arguments":"{}"}}
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"b","name":"get_data_catalog","arguments":"{"}}
        data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c","name":"get_data_catalog","arguments":"{}"}}
        data: {"type":"response.completed"}

        """
        let second = """
        data: {"type":"response.output_text.delta","delta":"ok"}
        data: {"type":"response.completed"}

        """
        OuraURLProtocolStub.queue = [first, second].map { .init(status: 200, body: Data($0.utf8)) }
        let reply = try await OpenAIClient().sendWithTools(
            key: "fixture", model: "gpt-6.3-astra", systemPrompt: "test",
            messages: [(.user, "hello")], tools: [.dataCatalog],
            runTool: { _, _ in "fixture" }, session: OuraURLProtocolStub.session())
        XCTAssertEqual(reply.toolsUsed, ["get_data_catalog"])
        XCTAssertEqual(reply.text, "ok")
    }

    func testModelAccessRefusalDoesNotInvalidateTheKey() async throws {
        OuraURLProtocolStub.queue = [.init(status: 403, body: Data(#"{"error":{"message":"No model access"}}"#.utf8))]
        do {
            _ = try await OpenAIClient().fetchModels(key: "fixture", session: OuraURLProtocolStub.session())
            XCTFail("Expected an access error")
        } catch {
            XCTAssertEqual(error as? AICoachError, .server(403, "No model access"))
        }
    }

    func testInvalidAPIKeyDoesNotAskForChatGPTSignIn() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: AIProvider.openAI.endpoint, statusCode: 401,
                                                     httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(try OpenAIClient().check(response, body: Data())) {
            XCTAssertEqual($0 as? AICoachError, .badKey)
        }
    }
}
