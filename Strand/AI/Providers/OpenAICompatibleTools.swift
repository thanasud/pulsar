import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenRouter uses the Chat Completions tool format.
extension OpenRouterClient: ToolCallingClient {
    static var maxToolRounds: Int { 5 }   // mirrors AnthropicTools.maxToolRounds

    func sendWithTools(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        session: URLSession
    ) async throws -> CoachToolReply {
        var wire: [[String: Any]] = [systemMessage(systemPrompt, model: model)]
        for m in messages { wire.append(["role": m.role.rawValue, "content": m.content]) }
        let toolSpecs = tools.map { $0.openAIFunctionSpec }
        // Decided at most once per conversation, not per round: if round 1 needs the modern param shape,
        // every later round will too (same model, same server).
        var modernParams = false
        // The evidence chain (P6): every tool name actually called, in call order, across every round.
        var calledTools: [String] = []

        for _ in 0..<Self.maxToolRounds {
            let message = try await roundOrRetry(key: key, model: model, wire: wire, tools: toolSpecs,
                                                 modernParams: &modernParams, session: session)

            let calls = Self.toolCalls(in: message)
            if !calls.isEmpty {
                // Echo the assistant's tool-call turn EXACTLY as the model produced it — the API requires
                // this turn to precede the matching tool-result turns.
                wire.append(message)
                for call in calls {
                    guard let parsed = Self.parseToolCall(call) else { continue }
                    let output = await runTool(parsed.name, parsed.input)
                    calledTools.append(parsed.name)
                    wire.append(["role": "tool", "tool_call_id": parsed.id, "content": output])
                }
                continue
            }
            return CoachToolReply(text: (message["content"] as? String) ?? "", toolsUsed: calledTools)
        }

        // Exhausted the round cap without a final answer: one last call WITHOUT tools forces text, with
        // the gathered tool data folded into the closing turn (B1's fix, same shape here).
        let closing = try await roundOrRetry(key: key, model: model, wire: ChatCompletions.closingWire(from: wire),
                                             tools: [], modernParams: &modernParams, session: session)
        return CoachToolReply(text: (closing["content"] as? String) ?? "", toolsUsed: calledTools)
    }

    /// One request, transparently retried once with the modern param shape (`max_completion_tokens`, no
    /// `temperature`) on a parameter error — reasoning models
    /// reject the classic shape. `modernParams` is `inout` so a retry on round 1 sticks for every later
    /// round instead of re-discovering it each time.
    private func roundOrRetry(
        key: String, model: String, wire: [[String: Any]], tools: [[String: Any]],
        modernParams: inout Bool, session: URLSession
    ) async throws -> [String: Any] {
        do {
            return try await chatRound(key: key, model: model, wire: wire, tools: tools,
                                       modernParams: modernParams, session: session)
        } catch let AICoachError.server(code, detail) where code == 400 && !modernParams {
            let d = detail.lowercased()
            guard d.contains("max_completion_tokens") || d.contains("max_tokens")
                || d.contains("temperature") || d.contains("unsupported") else {
                throw AICoachError.server(code, detail)
            }
            modernParams = true
            return try await chatRound(key: key, model: model, wire: wire, tools: tools,
                                       modernParams: modernParams, session: session)
        }
    }

    private func chatRound(
        key: String, model: String, wire: [[String: Any]], tools: [[String: Any]],
        modernParams: Bool, session: URLSession
    ) async throws -> [String: Any] {
        var body: [String: Any] = ["model": model, "messages": wire]
        if !tools.isEmpty { body["tools"] = tools }
        if modernParams {
            body["max_completion_tokens"] = CoachOutputBudget.maxTokens
        } else {
            body["temperature"] = 0.6
            body["max_tokens"] = CoachOutputBudget.maxTokens
        }

        var req = URLRequest(url: AIProvider.openRouter.endpoint)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await performRequest(req, session: session)
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AICoachError.decode
        }
        return message
    }

    // MARK: - Pure (no network — unit-tested)

    /// The tool_calls array on an assistant message, or empty when this round is a final answer.
    static func toolCalls(in message: [String: Any]) -> [[String: Any]] {
        (message["tool_calls"] as? [[String: Any]]) ?? []
    }

    /// Parse one `tool_calls` entry into (id, name, decoded arguments). Malformed entries are skipped
    /// rather than thrown — one bad call shouldn't abort a round that may contain good ones alongside it.
    static func parseToolCall(_ call: [String: Any]) -> (id: String, name: String, input: [String: Any])? {
        guard let id = call["id"] as? String,
              let fn = call["function"] as? [String: Any],
              let name = fn["name"] as? String else { return nil }
        let argsString = fn["arguments"] as? String ?? "{}"
        let input = (try? JSONSerialization.jsonObject(with: Data(argsString.utf8))) as? [String: Any] ?? [:]
        return (id, name, input)
    }
}

enum ChatCompletions {
    /// Token counts from an OpenAI-shaped `usage` object. `prompt_tokens` INCLUDES cached tokens, so the
    /// cached part is subtracted out to match Anthropic's split, where `input_tokens` excludes them —
    /// otherwise the same turn would report a different total depending on the provider.
    static func parseOpenAIUsage(_ usage: [String: Any]) -> CoachUsageLog.Round {
        let prompt = usage["prompt_tokens"] as? Int ?? 0
        let cached = ((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int) ?? 0
        return CoachUsageLog.Round(
            inputTokens: max(0, prompt - cached),
            cacheReadTokens: cached,
            cacheWriteTokens: 0,   // no OpenAI-shaped provider reports a separate cache-WRITE count
            outputTokens: usage["completion_tokens"] as? Int ?? 0
        )
    }

    /// Reduce the accumulated tool-call transcript to a tool-less request body, folding gathered `tool`
    /// results into a closing user turn instead of discarding them — the OpenAI-format twin of B1's fix
    /// to `AnthropicTools.messagesForFinal` (that fix exists because the closing instruction below says
    /// "using the data gathered above": dropping the tool turns must not make that a lie).
    static func closingWire(from wire: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var gathered: [String] = []
        for turn in wire {
            guard let role = turn["role"] as? String else { continue }
            if role == "tool" {
                if let c = turn["content"] as? String, !c.isEmpty { gathered.append(c) }
                continue
            }
            // An assistant turn whose content is nil (pure tool_calls, no accompanying text) contributes
            // nothing readable here and is dropped; its tool_calls have no matching endpoint anymore.
            if let s = turn["content"] as? String, !s.isEmpty {
                out.append(["role": role, "content": s])
            }
        }
        var closing = "Answer now using the data gathered above. Do not request more tools."
        if !gathered.isEmpty {
            closing = "Data gathered by the tools so far:\n\n" + gathered.joined(separator: "\n\n")
                + "\n\n" + closing
        }
        out.append(["role": "user", "content": closing])
        return out
    }
}
