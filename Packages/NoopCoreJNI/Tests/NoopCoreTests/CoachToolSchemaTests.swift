import Foundation
import StrandCore
import XCTest
@testable import NoopCore

final class CoachToolSchemaTests: XCTestCase {
    func testEveryProviderDeclaresEachRequiredToolProperty() throws {
        let tools = CoachTool.allCases
        let chatGPTBody = ChatGPTResponses.requestBody(
            model: "test", instructions: "", input: [],
            tools: tools.map {
                .init(name: $0.rawValue, description: $0.description, parameters: $0.inputSchema)
            }
        )
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: chatGPTBody) as? [String: Any])
        let chatGPTTools = try XCTUnwrap(body["tools"] as? [[String: Any]])
        XCTAssertEqual(chatGPTTools.count, tools.count)

        let geminiBody = GeminiClient.requestBody(model: "test", systemPrompt: "", contents: [], tools: tools)
        let geminiToolGroups = try XCTUnwrap(geminiBody["tools"] as? [[String: Any]])
        let geminiTools = try XCTUnwrap(geminiToolGroups.first?["functionDeclarations"] as? [[String: Any]])
        XCTAssertEqual(geminiTools.count, tools.count)

        for (tool, (gemini, chatGPT)) in zip(tools, zip(geminiTools, chatGPTTools)) {
            XCTAssertNil(gemini["parameters"])
            let openAI = try XCTUnwrap(tool.openAIFunctionSpec["function"] as? [String: Any])
            let schemas: [(String, Any?)] = [
                ("Gemini", gemini["parametersJsonSchema"]),
                ("Anthropic", tool.anthropicSpec["input_schema"]),
                ("OpenAI-compatible", openAI["parameters"]),
                ("ChatGPT", chatGPT["parameters"]),
            ]
            for (provider, schema) in schemas {
                try assertRequiredProperties(try XCTUnwrap(schema as? [String: Any]),
                                             path: "\(provider).\(tool.rawValue)")
            }
        }
    }

    private func assertRequiredProperties(_ schema: [String: Any], path: String) throws {
        let properties = schema["properties"] as? [String: Any] ?? [:]
        for name in schema["required"] as? [String] ?? [] {
            XCTAssertNotNil(properties[name], "\(path): required property '\(name)' is missing")
        }
        for (name, value) in properties {
            try assertRequiredProperties(try XCTUnwrap(value as? [String: Any]), path: "\(path).\(name)")
        }
        if let items = schema["items"] as? [String: Any] {
            try assertRequiredProperties(items, path: "\(path)[]")
        }
    }
}
