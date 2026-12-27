import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandAnalytics

struct AnthropicClient: AIProviderClient {
    var readsImages: Bool { true }

    /// The picture as a base64 image block before the question (the Messages API vision shape).
    func sendWithImage(key: String, model: String, systemPrompt: String, text: String, imageBase64: String,
                       mimeType: String, session: URLSession) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "max_tokens": CoachOutputBudget.maxTokens,
            "system": systemPrompt,
            "messages": [["role": "user", "content": [
                ["type": "image", "source": ["type": "base64", "media_type": mimeType, "data": imageBase64]],
                ["type": "text", "text": text],
            ]]],
        ]
        var req = URLRequest(url: AIProvider.anthropic.endpoint)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await performRequest(req, session: session)
        guard let content = json["content"] as? [[String: Any]],
              let text = content.compactMap({ $0["text"] as? String }).joined()
                  .trimmingCharacters(in: .whitespacesAndNewlines) as String?, !text.isEmpty else {
            throw emptyReplyError(json)
        }
        return CoachOutputBudget.marked(
            text, stoppedAtLimit: SseDeltas.anthropicStoppedAtLimit(stopReason: json["stop_reason"] as? String))
    }

    func send(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        session: URLSession
    ) async throws -> String {
        var wire: [[String: Any]] = []
        for m in messages { wire.append(["role": m.role.rawValue, "content": m.content]) }

        // Anthropic: system prompt is a top-level field, not a message role.
        // Same output ceiling as the OpenAI-shape path: a 900-token cap starves reasoning models,
        // which spend it on thinking before any visible text (the 8e23c355 failure).
        let body: [String: Any] = [
            "model": model,
            "max_tokens": CoachOutputBudget.maxTokens,
            "system": systemPrompt,
            "messages": wire
        ]

        var req = URLRequest(url: AIProvider.anthropic.endpoint)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await performRequest(req, session: session)
        guard let content = json["content"] as? [[String: Any]],
              let first = content.first,
              let text = (first["text"] as? String)?
                  .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw emptyReplyError(json)   // #1074: surface the provider's real error if the 200 body has one
        }
        return CoachOutputBudget.marked(
            text, stoppedAtLimit: SseDeltas.anthropicStoppedAtLimit(stopReason: json["stop_reason"] as? String))
    }

    /// K1: Stream via `stream: true`. Anthropic SSE uses typed events; we extract `content_block_delta`
    /// with `text_delta` via `SseDeltas.anthropicDelta`. Byte-parity pin in
    /// `SseDeltasTests.anthropicReassembleMatchesFullReply`.
    func stream(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        session: URLSession,
        onDelta: (String) -> Void
    ) async throws {
        var wire: [[String: Any]] = []
        for m in messages { wire.append(["role": m.role.rawValue, "content": m.content]) }

        let body: [String: Any] = [
            "model": model,
            "max_tokens": CoachOutputBudget.maxTokens,
            "system": systemPrompt,
            "messages": wire,
            "stream": true
        ]

        var req = URLRequest(url: AIProvider.anthropic.endpoint)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        var stoppedAtLimit = false
        try await performStreamingRequest(req, session: session) { payload in
            if let delta = SseDeltas.anthropicDelta(payload) {
                onDelta(delta)
            }
            if SseDeltas.anthropicStoppedAtLimit(stopReason: SseDeltas.anthropicStopReason(payload: payload)) {
                stoppedAtLimit = true
            }
        }
        if stoppedAtLimit { onDelta(CoachOutputBudget.cutoffNote) }
    }

    func fetchModels(key: String, session: URLSession) async throws -> ModelListing {
        let url = AIProvider.anthropic.modelsEndpoint.appending(queryItems: [URLQueryItem(name: "limit", value: "1000")])
        var req = URLRequest(url: url)
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        return parseListing(try await ModelPages.anthropic.fetch(req, session: session))
    }

    /// Anthropic lists newest first. Deprecated models remain callable, but never become a recommendation.
    func parseListing(_ rows: [[String: Any]]) -> ModelListing {
        var pick: String?
        let ids = rows.compactMap { row -> String? in
            guard let id = row["id"] as? String, !id.isEmpty, row["lifecycle"] as? String != "retired" else { return nil }
            if pick == nil, row["line"] as? String == "sonnet", row["lifecycle"] as? String == "active" {
                pick = id
            }
            return id
        }
        return ModelListing(ids: ids, recommended: pick)
    }
}
