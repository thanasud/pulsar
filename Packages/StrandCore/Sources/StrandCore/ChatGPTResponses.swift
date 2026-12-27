import Foundation

/// The Responses API as plan usage accepts it: the request body and the streamed events.
///
/// Plan usage wants `store: false` and `stream: true` on every request, the system text in `instructions`
/// (explicit `system` items are refused), and none of `temperature`, `max_output_tokens`, `previous_response_id`
/// and the other fields its docs list as unsupported. Function tools work. A reply counts only once
/// `response.completed` arrives. Pure, so both platforms share it and it is tested without a network.
public enum ChatGPTResponses {

    /// One input turn. Tool rounds add the call the model made and the output the app computed for it.
    public enum InputItem: Equatable, Sendable {
        case reasoning(String)
        case user(String)
        case userWithImage(text: String, imageDataURL: String)
        case assistant(String)
        case functionCall(callID: String, name: String, arguments: String)
        case functionOutput(callID: String, output: String)

        var json: [String: Any] {
            switch self {
            case .reasoning(let content):
                return ["type": "reasoning", "encrypted_content": content, "summary": []]
            case .user(let text):
                return ["role": "user", "content": text]
            case .userWithImage(let text, let url):
                return ["role": "user", "content": [
                    ["type": "input_text", "text": text],
                    ["type": "input_image", "image_url": url],
                ]]
            case .assistant(let text):
                return ["role": "assistant", "content": text]
            case .functionCall(let callID, let name, let arguments):
                // No item id: with `store: false` there is nothing stored for an id to point at.
                return ["type": "function_call", "call_id": callID, "name": name, "arguments": arguments]
            case .functionOutput(let callID, let output):
                return ["type": "function_call_output", "call_id": callID, "output": output]
            }
        }
    }

    /// A function tool in the Responses shape: flat, unlike Chat Completions' nested `function` object.
    public struct Tool {
        public let name: String
        public let description: String
        public let parameters: [String: Any]
        public init(name: String, description: String, parameters: [String: Any]) {
            self.name = name; self.description = description; self.parameters = parameters
        }
        var json: [String: Any] {
            ["type": "function", "name": name, "description": description, "parameters": parameters, "strict": false]
        }
    }

    public static func requestBody(model: String, instructions: String, input: [InputItem], tools: [Tool],
                                   maxOutputTokens: Int? = nil) -> Data {
        var body: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": input.map(\.json),
            "store": false,
            "stream": true,
        ]
        if let maxOutputTokens { body["max_output_tokens"] = maxOutputTokens }
        if !tools.isEmpty {
            body["tools"] = tools.map(\.json)
            body["tool_choice"] = "auto"
        }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    // MARK: - Stream

    public struct Usage: Equatable, Sendable {
        public var inputTokens = 0
        public var cachedTokens = 0
        public var outputTokens = 0
        public init(inputTokens: Int = 0, cachedTokens: Int = 0, outputTokens: Int = 0) {
            self.inputTokens = inputTokens; self.cachedTokens = cachedTokens; self.outputTokens = outputTokens
        }
    }

    public enum Event: Equatable, Sendable {
        case textDelta(String)
        case functionCall(callID: String, name: String, arguments: String)
        case completed(Usage?)
        /// `response.failed` or a bare `error` event, with OpenAI's code when it gave one.
        case failed(code: String?, message: String)
        /// `response.incomplete`, with its reason (for instance `max_output_tokens`).
        case incomplete(reason: String?)
        /// Reasoning happened; tracked, never shown as the answer.
        case reasoning
        case encryptedReasoning(String)
        case other
    }

    /// One SSE `data:` payload as an event. Unknown types read as `.other`, so a new event never breaks a reply.
    public static func event(fromPayload payload: String) -> Event {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return .other }
        switch type {
        case "response.output_text.delta":
            return .textDelta(obj["delta"] as? String ?? "")
        case "response.output_item.done":
            guard let item = obj["item"] as? [String: Any] else { return .other }
            if item["type"] as? String == "reasoning", let content = item["encrypted_content"] as? String {
                return .encryptedReasoning(content)
            }
            guard item["type"] as? String == "function_call",
                  let name = item["name"] as? String,
                  let callID = item["call_id"] as? String, !callID.isEmpty else { return .other }
            return .functionCall(callID: callID, name: name, arguments: item["arguments"] as? String ?? "{}")
        case "response.completed":
            let response = obj["response"] as? [String: Any]
            return .completed((response?["usage"] as? [String: Any]).map(usage(from:)))
        case "response.failed":
            let response = obj["response"] as? [String: Any]
            let error = response?["error"] as? [String: Any]
            return .failed(code: error?["code"] as? String, message: error?["message"] as? String ?? "")
        case "error":
            let error = (obj["error"] as? [String: Any]) ?? obj
            return .failed(code: error["code"] as? String, message: error["message"] as? String ?? "")
        case "response.incomplete":
            let response = obj["response"] as? [String: Any]
            let details = response?["incomplete_details"] as? [String: Any]
            return .incomplete(reason: details?["reason"] as? String)
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            return .reasoning
        default:
            return .other
        }
    }

    /// Responses usage counts `input_tokens` with the cached part inside it, the way Chat Completions does.
    static func usage(from json: [String: Any]) -> Usage {
        let input = json["input_tokens"] as? Int ?? 0
        let cached = (json["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
        return Usage(inputTokens: max(0, input - cached), cachedTokens: cached,
                     outputTokens: json["output_tokens"] as? Int ?? 0)
    }
}
