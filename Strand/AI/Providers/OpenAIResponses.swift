import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandCore
import StrandAnalytics

/// The Responses API always streams. Non-streaming callers collect the same events.
extension OpenAIClient {
    var readsImages: Bool { true }
    static var maxToolRounds: Int { 5 }   // mirrors AnthropicTools.maxToolRounds

    // MARK: AIProviderClient

    func send(key: String, model: String, systemPrompt: String,
              messages: [(role: ChatMessage.Role, content: String)], session: URLSession) async throws -> String {
        let round = try await streamRound(key: key, model: model, instructions: systemPrompt, input: Self.input(messages),
                                          tools: [], session: session, onDelta: { _ in })
        return round.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func stream(key: String, model: String, systemPrompt: String,
                messages: [(role: ChatMessage.Role, content: String)], session: URLSession,
                onDelta: (String) -> Void) async throws {
        _ = try await streamRound(key: key, model: model, instructions: systemPrompt, input: Self.input(messages), tools: [],
                                  session: session, onDelta: { onDelta($0) })
    }

    func sendWithImage(key: String, model: String, systemPrompt: String, text: String, imageBase64: String,
                       mimeType: String, session: URLSession) async throws -> String {
        let input: [ChatGPTResponses.InputItem] = [
            .userWithImage(text: text, imageDataURL: "data:\(mimeType);base64,\(imageBase64)"),
        ]
        let round = try await streamRound(key: key, model: model, instructions: systemPrompt, input: input, tools: [],
                                          session: session, onDelta: { _ in })
        return round.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Tools

    func sendWithTools(key: String, model: String, systemPrompt: String,
                       messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
                       runTool: (String, [String: Any]) async -> String, session: URLSession) async throws
        -> CoachToolReply {
        try await toolLoop(key: key, model: model, systemPrompt: systemPrompt, messages: messages, tools: tools,
                           runTool: runTool, session: session, onDelta: { _ in })
    }

    func streamWithTools(key: String, model: String, systemPrompt: String,
                         messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
                         runTool: (String, [String: Any]) async -> String, onDelta: @MainActor (String) -> Void,
                         session: URLSession) async throws -> CoachToolReply {
        try await toolLoop(key: key, model: model, systemPrompt: systemPrompt, messages: messages, tools: tools,
                           runTool: runTool, session: session, onDelta: { await onDelta($0) })
    }

    private func toolLoop(key: String, model: String, systemPrompt: String, messages: [(role: ChatMessage.Role, content: String)],
                          tools: [CoachTool], runTool: (String, [String: Any]) async -> String,
                          session: URLSession, onDelta: (String) async -> Void) async throws -> CoachToolReply {
        var input = Self.input(messages)
        let specs = tools.map { ChatGPTResponses.Tool(name: $0.rawValue, description: $0.description,
                                                      parameters: $0.inputSchema) }
        var fullText = ""
        var calledTools: [String] = []
        for _ in 0..<Self.maxToolRounds {
            let round = try await streamRound(key: key, model: model, instructions: systemPrompt, input: input, tools: specs,
                                              session: session) { delta in
                fullText += delta
                await onDelta(delta)
            }
            guard round.hasCalls else {
                if fullText.isEmpty, round.sawReasoning {
                    let note = CoachOutputBudget.reasoningWithoutAnswerNote
                    fullText += note
                    await onDelta(note)
                }
                return CoachToolReply(text: fullText, toolsUsed: calledTools)
            }
            input += round.output
            for case let .functionCall(callID, name, arguments) in round.output {
                let output: String
                if tools.contains(where: { $0.rawValue == name }),
                   let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] {
                    output = await runTool(name, args)
                    calledTools.append(name)
                } else {
                    output = "Tool unavailable or invalid arguments. Check the tool definition."
                }
                input.append(.functionOutput(callID: callID, output: output))
            }
        }
        // Round cap reached mid-tool-use: one last round without tools, with the gathered results folded into a
        // closing turn, the same reduction the other providers use (`ChatCompletions.closingWire`).
        _ = try await streamRound(key: key, model: model, instructions: systemPrompt, input: Self.closingInput(input),
                                  tools: [], session: session) { delta in
            fullText += delta
            await onDelta(delta)
        }
        return CoachToolReply(text: fullText, toolsUsed: calledTools)
    }

    // MARK: One streamed round

    struct Round {
        var text = ""
        var output: [ChatGPTResponses.InputItem] = []
        var sawReasoning = false

        var hasCalls: Bool {
            for case .functionCall in output { return true }
            return false
        }
    }

    func requestBody(model: String, instructions: String, input: [ChatGPTResponses.InputItem],
                     tools: [ChatGPTResponses.Tool]) -> Data {
        ChatGPTResponses.requestBody(model: model, instructions: instructions, input: input, tools: tools,
                                     maxOutputTokens: access == .apiKey ? CoachOutputBudget.maxTokens : nil)
    }

    private func streamRound(key: String, model: String, instructions: String, input: [ChatGPTResponses.InputItem],
                             tools: [ChatGPTResponses.Tool], session: URLSession,
                             onDelta: (String) async -> Void) async throws -> Round {
        guard !model.trimmingCharacters(in: .whitespaces).isEmpty else { throw AICoachError.noModel }
        var req = URLRequest(url: provider.endpoint)
        req.httpMethod = "POST"
        req.setValue("Bearer \(try await bearer(key, session: session))",
                     forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = requestBody(model: model, instructions: instructions, input: input, tools: tools)

        let bytes: CoachByteStream
        let response: URLResponse
        do { (bytes, response) = try await session.coachBytes(for: req) } catch { throw coachTransportError(error) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var raw = ""
            for try await line in bytes.lines { raw += line }
            try check(response, body: Data(raw.utf8))
        }

        var round = Round()
        for try await line in bytes.lines {
            guard let payload = SseDeltas.dataPayload(fromLine: line), payload != "[DONE]" else { continue }
            switch ChatGPTResponses.event(fromPayload: payload) {
            case .textDelta(let delta):
                guard !delta.isEmpty else { continue }
                round.text += delta
                await onDelta(delta)
            case .functionCall(let callID, let name, let arguments):
                round.output.append(.functionCall(callID: callID, name: name, arguments: arguments))
            case .encryptedReasoning(let content):
                round.output.append(.reasoning(content))
                round.sawReasoning = true
            case .reasoning:
                round.sawReasoning = true
            case .completed(let usage):
                if let usage {
                    await CoachUsageLog.recordFromProvider(CoachUsageLog.Round(
                        inputTokens: usage.inputTokens, cacheReadTokens: usage.cachedTokens, cacheWriteTokens: 0,
                        outputTokens: usage.outputTokens))
                }
                return round
            case .failed(let code, let message):
                if access == .chatGPT, let code, let refusal = ChatGPTSignIn.PlanRefusal(rawValue: code) {
                    throw AICoachError.chatGPTPlan(refusal)
                }
                throw AICoachError.server(500, message.isEmpty ? (code ?? "") : message)
            case .incomplete(let reason):
                round.output.removeAll()
                // What streamed so far stays visible; say why it stopped rather than pass it off as complete.
                let note = "\n\n*" + String(localized: "The reply stopped early") + (reason.map { " (\($0))" } ?? "") + ".*"
                round.text += note
                await onDelta(note)
                return round
            case .other:
                continue
            }
        }
        // The stream ended without `response.completed`: the connection was cut mid-reply.
        throw AICoachError.network("The reply was cut off mid-stream — what streamed so far may be incomplete.")
    }

    // MARK: Pure (no network, unit-tested)

    /// The engine's transcript as Responses input. The system prompt goes to `instructions`, never into `input`.
    static func input(_ messages: [(role: ChatMessage.Role, content: String)]) -> [ChatGPTResponses.InputItem] {
        messages.compactMap { m in
            switch m.role.rawValue {
            case "assistant": return .assistant(m.content)
            case "user": return .user(m.content)
            default: return nil
            }
        }
    }

    /// The tool-free closing input: the plain turns, then one user turn carrying what the tools returned.
    static func closingInput(_ input: [ChatGPTResponses.InputItem]) -> [ChatGPTResponses.InputItem] {
        var out: [ChatGPTResponses.InputItem] = []
        var gathered: [String] = []
        for item in input {
            switch item {
            case .functionOutput(_, let output): if !output.isEmpty { gathered.append(output) }
            case .functionCall, .reasoning: continue
            default: out.append(item)
            }
        }
        var closing = "Answer now using the data gathered above. Do not request more tools."
        if !gathered.isEmpty {
            closing = "Data gathered by the tools so far:\n\n" + gathered.joined(separator: "\n\n") + "\n\n" + closing
        }
        out.append(.user(closing))
        return out
    }
}
