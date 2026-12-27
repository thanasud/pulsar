import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandCore

/// API keys and ChatGPT plans share the same stateless Responses conversation.
struct OpenAIClient: AIProviderClient, ToolCallingClient, StreamingToolClient {
    enum Access { case apiKey, chatGPT }
    var access: Access = .apiKey
    var provider: AIProvider { access == .apiKey ? .openAI : .chatGPT }

    func bearer(_ key: String, session: URLSession) async throws -> String {
        switch access {
        case .apiKey: return key
        case .chatGPT: return try await ChatGPTTokenBroker.shared.accessToken(session: session)
        }
    }

    func fetchModels(key: String, session: URLSession) async throws -> ModelListing {
        var req = URLRequest(url: provider.modelsEndpoint)
        req.setValue("Bearer \(try await bearer(key, session: session))", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: req) } catch { throw coachTransportError(error) }
        try check(response, body: data)
        return .gpt(parseModels(data))
    }

    /// The chat models of an API account: every GPT generation and the o-series reasoning models, older ones
    /// included so a wearer can keep the model they chose. Audio, image, search and similar models are left out.
    func parseModels(_ data: Data) -> [String] {
        let ids = ChatGPTSignIn.modelSlugs(fromModelsResponse: data)
        guard provider.requiresModelChoice else { return ids }
        let nonChat: Set<Substring> = ["audio", "transcribe", "tts", "realtime", "image", "codex", "search", "pro"]
        return ids.filter { id in
            (id.hasPrefix("gpt-") || id.range(of: #"^o[0-9]"#, options: .regularExpression) != nil) &&
                nonChat.isDisjoint(with: id.split(separator: "-")) && !id.hasSuffix("-deep-research")
        }
    }

    /// Maps a non-2xx answer: plan refusals first (they arrive as 400, 403, 429 or 503), then the usual statuses.
    func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw AICoachError.network("no HTTP response") }
        guard !(200...299).contains(http.statusCode) else { return }
        if access == .chatGPT {
            if let refusal = ChatGPTSignIn.planRefusal(in: body) { throw AICoachError.chatGPTPlan(refusal) }
            if http.statusCode == 401 { throw AICoachError.chatGPTSignInAgain }
        }
        switch http.statusCode {
        case 401: throw AICoachError.badKey
        case 429: throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
        default:
            let detail = providerErrorMessage(from: body)
            throw AICoachError.server(http.statusCode, detail.isEmpty ? (String(data: body, encoding: .utf8) ?? "") : detail)
        }
    }
}
