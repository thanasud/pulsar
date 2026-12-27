import Foundation
import StrandCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandAnalytics

// MARK: - Provider enum

enum AIProvider: String, CaseIterable, Identifiable {
    case openAI
    /// The wearer's own ChatGPT plan through Sign in with ChatGPT (`Providers/OpenAIResponses.swift`). No key to paste:
    /// the slot holds the stored sign-in, which `ChatGPTTokenBroker` keeps fresh.
    case chatGPT
    case anthropic
    case gemini
    case openRouter
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAI:     return "OpenAI"
        case .chatGPT:    return "ChatGPT"
        case .anthropic:  return "Anthropic"
        case .gemini:     return "Google Gemini"
        case .openRouter: return "OpenRouter"
        case .custom:     return "Custom (OpenAI-compatible)"
        }
    }

    /// Empty when a provider requires a selection or supplies models after sign-in.
    var defaultModel: String {
        switch self {
        case .openAI:     return ""   // Selecting a paid model requires an explicit choice.
        case .chatGPT:    return ""   // Supplied by the signed-in plan.
        case .anthropic:  return "claude-sonnet-4-6"
        case .gemini:     return "gemini-pro-latest"   // stable alias → current Pro, no version churn (#400)
        case .openRouter: return "anthropic/claude-sonnet-4.6"
        case .custom:     return ""   // the user picks the model their server serves
        }
    }

    var requiresModelChoice: Bool { self == .openAI }

    /// A saved or typed model id as the coach uses it: any non-empty id, older models included. The wearer may keep
    /// a model OpenAI still serves (owner decision 2026-12-21); a model it stopped serving is answered by its own
    /// error when the coach asks, not by this app guessing ahead.
    func restoredModel(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return id
    }

    func chatDefault(in catalogue: CoachCatalogue) -> String {
        self == .chatGPT ? catalogue.recommended ?? catalogue.models.first ?? "" : defaultModel
    }

    /// A cheap, fast model for BACKGROUND work — summarising chats into memory, and short one-off card
    /// analyses — that shouldn't burn the pricier coaching model. This is the default for the `.summary`
    /// and `.cardAnalysis` roles (see `CoachModelRole`). Empty for Custom (falls back to the user's model).
    var cheapModel: String {
        switch self {
        case .openAI:     return "gpt-6-luna"
        case .chatGPT:    return ""   // Supplied by the signed-in plan.
        case .anthropic:  return "claude-haiku-4-5-20251001"
        case .gemini:     return "gemini-flash-lite-latest"
        case .openRouter: return "openai/gpt-4o-mini"
        case .custom:     return ""
        }
    }

    /// The built-in default model for a given ROLE. `.chat` gets the strong `defaultModel`; the cheaper
    /// background roles (`.summary`, `.cardAnalysis`) share `cheapModel`. The engine's `model(for:)`
    /// resolver layers the user's own per-role override (and a chat-model fallback) on top of this.
    func defaultModel(for role: CoachModelRole) -> String {
        switch role {
        case .chat:                     return defaultModel
        case .summary, .cardAnalysis:   return cheapModel
        // No built-in default ON PURPOSE. Every other role can be defaulted because the app knows what
        // it wants — strong for chat, cheap for background work. "Deeper" has no such answer: which
        // model is worth its price is the user's call, and picking one for them would silently move a
        // question onto a model they never chose. Empty ⇒ `hasDeepAnalysisModel` is false ⇒ the UI
        // never offers it.
        case .deepAnalysis:             return ""
        }
    }

    /// Only the connected account can tell us what is available. Bundled IDs are an offline fallback.
    var supportsDiscovery: Bool { self != .custom && self != .openRouter }

    /// Fallback only. Refreshes replace these IDs with the connected account's catalogue.
    var modelOptions: [String] {
        switch self {
        case .openAI:
            return ["gpt-6.3-astra", "gpt-6.1-terra", cheapModel]
        case .chatGPT: return []
        case .anthropic:
            return [defaultModel, "claude-opus-4-8", cheapModel]
        case .gemini:
            // Rolling aliases remain available even if the catalogue lists only concrete versions.
            return [
                "gemini-pro-latest",
                "gemini-flash-latest",
                "gemini-flash-lite-latest"
            ]
        case .openRouter:
            // A small, currently-valid starting handful (verified against the live catalogue, not
            // guessed) — a `vendor/slug` id per vendor. `refreshModels()` pulls the other 300+ from the
            // real catalogue; this list will drift over time exactly like the three above already do.
            return [
                "anthropic/claude-sonnet-4.6",
                "openai/gpt-4o-mini",
                "google/gemini-2.5-flash",
                "deepseek/deepseek-chat",
                "meta-llama/llama-3.3-70b-instruct"
            ]
        case .custom:
            return []   // populated from the server's /models (refreshModels) or typed in
        }
    }

    /// Debug builds only: `--coach-openai-base http://127.0.0.1:<port>/v1` sends the OpenAI provider to a local
    /// stand-in, so the tool path (which the Custom provider never takes) can be tested in the simulator without a
    /// real key or account. Loopback addresses only; a release build has no override at all.
    static var debugOpenAIBase: URL? {
        #if DEBUG
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--coach-openai-base"), i + 1 < args.count,
              let url = URL(string: args[i + 1]), let host = url.host,
              ["127.0.0.1", "localhost", "::1"].contains(host) else { return nil }
        return url
        #else
        return nil
        #endif
    }

    var endpoint: URL {
        switch self {
        case .openAI:     return Self.debugOpenAIBase?.appendingPathComponent("responses") ?? ChatGPTSignIn.responsesEndpoint
        case .chatGPT:    return ChatGPTSignIn.responsesEndpoint
        case .anthropic:  return URL(string: "https://api.anthropic.com/v1/messages")!
        case .gemini:     return URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!
        case .openRouter: return URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        case .custom:     return AIProvider.customURL(path: "/chat/completions")
        }
    }

    var modelsEndpoint: URL {
        switch self {
        case .openAI:     return Self.debugOpenAIBase?.appendingPathComponent("models")
                                 ?? URL(string: "https://api.openai.com/v1/models")!
        case .chatGPT:    return ChatGPTSignIn.modelsEndpoint
        case .anthropic:  return URL(string: "https://api.anthropic.com/v1/models")!
        case .gemini:     return URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!
        case .openRouter: return URL(string: "https://openrouter.ai/api/v1/models")!
        case .custom:     return AIProvider.customURL(path: "/models")
        }
    }

    var client: any AIProviderClient {
        switch self {
        case .openAI:     return OpenAIClient()
        case .chatGPT:    return OpenAIClient(access: .chatGPT)
        case .anthropic:  return AnthropicClient()
        case .gemini:     return GeminiClient()
        case .openRouter: return OpenRouterClient()
        case .custom:     return CustomClient()
        }
    }

    // MARK: - Custom (OpenAI-compatible) base URL

    /// UserDefaults key for the Custom provider's base URL (e.g. a local LLM server such as Ollama /
    /// LM Studio / llama.cpp: `http://localhost:11434/v1`). `AICoachEngine` exposes it for editing.
    static let customBaseURLKey = "ai.customBaseURL"
    static let customAuthHeaderKey = "ai.customAuthHeader"

    /// The user-set Custom base URL, normalised. Byte-parity with Android `AiCoach.normalizeCustomBaseUrl`.
    static var customBaseURL: String {
        normalizeCustomBaseURL(UserDefaults.standard.string(forKey: customBaseURLKey) ?? "")
    }

    /// #1074: normalise the Custom base URL so the derived `/chat/completions` and `/models` endpoints
    /// are always well-formed. The user may paste the base (`http://…:11434/v1`) OR the whole chat URL
    /// (`…/v1/chat/completions`) — the latter otherwise made the model scan hit `…/chat/completions/models`
    /// and silently return nothing. Trim, drop trailing slashes, strip one trailing OpenAI-style chat
    /// path, drop trailing slashes again. Pure — unit-tested. Byte-identical to Android normalizeCustomBaseUrl.
    static func normalizeCustomBaseURL(_ url: String) -> String {
        var base = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        for suffix in ["/chat/completions", "/completions"] {
            if base.lowercased().hasSuffix(suffix) {
                base.removeLast(suffix.count)
                while base.hasSuffix("/") { base.removeLast() }
                break
            }
        }
        return base
    }

    static var customAuthHeader: CustomAIAuthHeader {
        let raw = UserDefaults.standard.string(forKey: customAuthHeaderKey)
        return CustomAIAuthHeader(rawValue: raw ?? "") ?? .bearer
    }

    static func applyCustomAuthHeader(_ key: String, to request: inout URLRequest) {
        guard !key.isEmpty else { return }
        switch customAuthHeader {
        case .bearer:
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .xAPIKey:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        }
    }

    /// Build a Custom endpoint by appending `path` to the user's base URL (trailing slashes tolerated).
    /// Falls back to a loopback placeholder when unset — the request then fails with a clear network
    /// error until the user sets a URL.
    static func customURL(path: String) -> URL {
        var base = customBaseURL
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + path) ?? URL(string: "http://localhost" + path)!
    }

    /// #321 gatekeeper for the Custom (local LLM) provider — the byte-parity twin of Android
    /// `AiCoach.guardCustomUrl` (#187), which Swift was previously missing. `https://` is always fine;
    /// plain `http://` is allowed ONLY to a private-network host (loopback / RFC-1918 / link-local /
    /// `*.local`), so a public cleartext endpoint can never egress. Throws `AICoachError.badCustomURL`
    /// with an actionable message on rejection. Called by `CustomClient.send` + `fetchModels`, i.e. on
    /// BOTH Custom network paths (mirrors Kotlin `customChatUrl` / `customModelsUrl`).
    static func guardCustomBaseURL() throws {
        let base = customBaseURL   // already trimmed / trailing-slash-stripped by the accessor
        guard let comps = URLComponents(string: base),
              let host = comps.host, !host.isEmpty,
              let scheme = comps.scheme?.lowercased(), !scheme.isEmpty else {
            throw AICoachError.badCustomURL(
                "That server URL isn't valid. Use http://<host>:<port> for a local server, or https://… for a remote one.")
        }
        if scheme == "https" { return }
        guard scheme == "http" else {
            throw AICoachError.badCustomURL(
                "Unsupported URL scheme \"\(scheme)\". Use http:// for a local server or https:// for a remote one.")
        }
        guard isPrivateLANOrLoopback(host) else {
            throw AICoachError.badCustomURL(
                "Plain http:// is only allowed to a local-network server (localhost, 10.x, 172.16-31.x, "
                + "192.168.x, 169.254.x, or a .local name). Use https:// to reach \"\(host)\".")
        }
    }

    /// True when `host` is on the device's own machine or its private LAN, so plain `http://` to it never
    /// crosses the public internet: loopback (localhost / 127.0.0.0/8 / ::1), RFC-1918 (10/8, 172.16/12,
    /// 192.168/16), link-local (169.254/16 / fe80::/10), fc00::/7 ULA, and any `*.local` mDNS name.
    /// Byte-identical decisions to Android `AiCoach.isPrivateLanOrLoopback`.
    static func isPrivateLANOrLoopback(_ host: String) -> Bool {
        let raw = host.trimmingCharacters(in: .whitespacesAndNewlines)   // match Kotlin String.trim()
        let h = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if h.isEmpty { return false }
        // Only apply the fc/fd/fe80 classification to a real IPv6 LITERAL (bracketed, or contains a colon),
        // so a public NAME like "fclient.evil.com" can't be mistaken for a ULA and allowed cleartext.
        let isIPv6Literal = raw.hasPrefix("[") || h.contains(":")
        if isIPv6Literal {
            if h == "::1" { return true }
            if h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80:") { return true }
            return false
        }
        if h == "localhost" || h.hasSuffix(".localhost") { return true }
        if h.hasSuffix(".local") && h.count > ".local".count { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count != 4 { return false }
        let octets = parts.map { Int($0) ?? -1 }
        if octets.contains(where: { $0 < 0 || $0 > 255 }) { return false }
        let a = octets[0], b = octets[1]
        switch true {
        case a == 127: return true                       // 127.0.0.0/8 loopback
        case a == 10: return true                        // 10.0.0.0/8
        case a == 172 && (16...31).contains(b): return true  // 172.16.0.0/12
        case a == 192 && b == 168: return true           // 192.168.0.0/16
        case a == 169 && b == 254: return true           // 169.254.0.0/16 link-local
        default: return false
        }
    }
}

// MARK: - Model roles

/// Which job a model does for the coach. The coach isn't one model — it's a few, matched to the work:
///
///  - `.chat` — the actual coaching conversation. Wants the strongest model (see `defaultModel`).
///  - `.summary` — distilling a finished chat into a short memory the coach can recall later. Runs in
///    the background, needs far less model quality than a live conversation, so it defaults to a cheap
///    one. (This is the role the pre-existing "memory model" setting configures.)
///  - `.cardAnalysis` — a short, cautious read of ONE health card (opened from that card). Also a small,
///    bounded job, so it too defaults to the cheap model. (Consumed by the card-AI feature.)
///
/// Splitting these lets a user spend on the conversation while keeping the background/quick work cheap —
/// a concrete cost lever, not a preference. The engine's `model(for:)` resolves each role to the user's
/// own override if set, else the provider's per-role default, else the chat model (so a role is never
/// left pointing at nothing).
enum CoachModelRole: String, CaseIterable, Identifiable {
    case chat
    case summary
    case cardAnalysis
    /// A deliberately heavier model for one question the user wants gone into properly — a training
    /// plan, a months-long trend, a plan rework.
    ///
    /// Depth is expressed as a MODEL, not as a "thinking" flag, and that is the whole design. With free
    /// model choice (OpenRouter fronts 300+), a reasoning parameter is silently ignored by roughly half
    /// of them, so the same switch would deepen one model and do nothing at all for the next — behaviour
    /// nobody can explain to a user. A second model always differs, on every provider, including ones
    /// with no reasoning support whatsoever. It also keeps the cost honest: the user picked the
    /// expensive model themselves and asked for it per question, so nothing silently multiplies a price
    /// they chose. Unset ⇒ the affordance doesn't appear at all.
    case deepAnalysis

    var id: String { rawValue }

    /// UserDefaults key holding the user's override for this role, or nil for `.chat` (whose model is the
    /// primary `ai.model` selection, not a separate override). `.summary` reuses the pre-existing
    /// `ai.memoryModel` key so no user loses the memory model they already configured.
    var overrideDefaultsKey: String? {
        switch self {
        case .chat:         return nil
        case .summary:      return "ai.memoryModel"
        case .cardAnalysis: return "ai.cardModel"
        case .deepAnalysis: return "ai.deepModel"
        }
    }
}

enum CustomAIAuthHeader: String, CaseIterable, Identifiable {
    case bearer
    case xAPIKey

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bearer: return "Bearer"
        case .xAPIKey: return "x-api-key"
        }
    }
}

// MARK: - Provider protocol

struct ModelListing {
    let ids: [String]
    var recommended: String?
    var details: [OpenRouterModel]?

    static func gpt(_ ids: [String]) -> Self {
        guard let pick = ChatGPTSignIn.newestChatModel(in: ids) else { return Self(ids: ids) }
        return Self(ids: [pick] + ids.filter { $0 != pick }, recommended: pick)
    }
}

protocol AIProviderClient {
    /// Send a chat turn and return the assistant reply text.
    func send(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        session: URLSession
    ) async throws -> String

    func fetchModels(key: String, session: URLSession) async throws -> ModelListing

    /// Stream a chat turn, calling `onDelta` for each text chunk as it arrives. The concatenated
    /// deltas must equal the text that `send` would return for the same inputs (byte-parity with
    /// the non-streamed path). The default implementation falls back to `send` + a single delta,
    /// so providers without streaming still work. K1.
    func stream(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        session: URLSession,
        onDelta: (String) -> Void
    ) async throws

    /// K11: Stream a chat turn with an optional inline image (base64 PNG). Only Gemini implements
    /// this; the default implementation ignores the image and calls `stream`. This keeps the
    /// multimodal path opt-in without changing every provider's `stream` signature.
    func streamWithImage(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        inlineImage: String?,
        session: URLSession,
        onDelta: (String) -> Void
    ) async throws

    /// Whether `sendWithImage` really sends the picture (food photos, decision 2026-11-08).
    var readsImages: Bool { get }

    /// One question about one picture (base64 JPEG or PNG), answered in one reply. Gemini, OpenAI and
    /// Anthropic send the picture; the default sends only the text, and callers check `readsImages` first.
    func sendWithImage(
        key: String,
        model: String,
        systemPrompt: String,
        text: String,
        imageBase64: String,
        mimeType: String,
        session: URLSession
    ) async throws -> String
}

extension AIProviderClient {
    var readsImages: Bool { false }

    func sendWithImage(key: String, model: String, systemPrompt: String, text: String, imageBase64: String,
                       mimeType: String, session: URLSession) async throws -> String {
        try await send(key: key, model: model, systemPrompt: systemPrompt, messages: [(role: .user, content: text)],
                       session: session)
    }

    /// K11: Default — ignore the image, delegate to `stream`. Providers without multimodal support
    /// (OpenAI, Anthropic, Custom) use this; only Gemini overrides it.
    func streamWithImage(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        inlineImage: String?,
        session: URLSession,
        onDelta: (String) -> Void
    ) async throws {
        try await stream(key: key, model: model, systemPrompt: systemPrompt,
                         messages: messages, session: session, onDelta: onDelta)
    }
}

extension AIProviderClient {
    /// Default: fall back to the non-streaming `send` and emit the full reply as one delta.
    func stream(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        session: URLSession,
        onDelta: (String) -> Void
    ) async throws {
        let reply = try await send(key: key, model: model, systemPrompt: systemPrompt,
                                    messages: messages, session: session)
        onDelta(reply)
    }
}

// MARK: - Shared HTTP helpers

/// Execute a request, map HTTP status codes to `AICoachError`, return the decoded JSON object.
/// One round's token counts from a provider's reply, or nil when the reply carries none.
///
/// Dispatched on the SHAPE of the usage object, never on which provider we believe we are talking to:
/// the gateways front several vendors behind one endpoint, and a guess by provider would either count
/// nothing or count the same tokens twice. Anthropic names its fields `input_tokens`, every
/// OpenAI-shaped body `prompt_tokens`, and Gemini wraps its own under `usageMetadata`.
///
/// A reply with no usage at all reports nothing rather than a zero round: "the provider told us nothing"
/// and "this cost nothing" are different answers, and only one of them is ours to make up. The model
/// catalogues and the key-info endpoint pass through here too and carry no usage, so they fall out here.
func coachUsageRound(from response: [String: Any]) -> CoachUsageLog.Round? {
    if let usage = response["usage"] as? [String: Any] {
        if usage["input_tokens"] != nil { return AnthropicClient.parseUsage(usage) }
        if usage["prompt_tokens"] != nil { return ChatCompletions.parseOpenAIUsage(usage) }
    }
    if let metadata = response["usageMetadata"] as? [String: Any] {
        return parseGeminiUsage(metadata)
    }
    return nil
}

/// Token counts from Gemini's `usageMetadata`.
///
/// `promptTokenCount` INCLUDES whatever its implicit cache served, the way OpenAI's `prompt_tokens`
/// does, so the cached part is subtracted out and a `Round` keeps meaning the same thing whatever
/// produced it. There is no cache-WRITE count to report: Gemini bills implicit cache hits and the
/// explicit cache is a separate API this app does not use, so the field stays zero rather than guessed.
func parseGeminiUsage(_ metadata: [String: Any]) -> CoachUsageLog.Round {
    let prompt = metadata["promptTokenCount"] as? Int ?? 0
    let cached = metadata["cachedContentTokenCount"] as? Int ?? 0
    return CoachUsageLog.Round(
        inputTokens: max(0, prompt - cached),
        cacheReadTokens: cached,
        cacheWriteTokens: 0,
        outputTokens: metadata["candidatesTokenCount"] as? Int ?? 0
    )
}

/// Keep the authenticated endpoint fixed and reject incomplete or cyclic page sequences.
enum ModelPages {
    case anthropic, gemini

    func fetch(_ request: URLRequest, session: URLSession) async throws -> [[String: Any]] {
        guard let url = request.url else { throw AICoachError.decode }
        var page = request
        var rows = [[String: Any]]()
        var seen = Set<String>()
        while true {
            let json = try await performRequest(page, session: session)
            guard let batch = json[self == .anthropic ? "data" : "models"] as? [[String: Any]] else {
                throw AICoachError.decode
            }
            rows += batch
            let cursor: URLQueryItem
            switch self {
            case .anthropic:
                guard json["has_more"] as? Bool == true else { return rows }
                cursor = URLQueryItem(name: "after_id", value: json["last_id"] as? String)
            case .gemini:
                guard let token = json["nextPageToken"] as? String, !token.isEmpty else { return rows }
                cursor = URLQueryItem(name: "pageToken", value: token)
            }
            guard let token = cursor.value, !token.isEmpty, seen.insert(token).inserted else {
                throw AICoachError.decode
            }
            page.url = url.appending(queryItems: [cursor])
        }
    }
}

func performRequest(_ req: URLRequest, session: URLSession) async throws -> [String: Any] {
    let data: Data
    let response: URLResponse

    do {
        (data, response) = try await session.data(for: req)
    } catch {
        throw coachTransportError(error)
    }

    guard let http = response as? HTTPURLResponse else {
        throw AICoachError.network("no HTTP response")
    }

    switch http.statusCode {
    case 200...299:
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AICoachError.decode
        }

        // Every request without a stream passes through here, which is why the counting lives here and
        // not in each provider: it used to sit in the Anthropic tool loop and the OpenAI-shaped stream
        // only, so Gemini was free, and so were the brief, the check-in, the weekly review, every card
        // read and every call to the cheap model. Whose tokens these are is decided by
        // `CoachUsageAttribution`, not here.
        if let round = coachUsageRound(from: obj) {
            await CoachUsageLog.recordFromProvider(round)
        }

        return obj
    case 401, 403:
        throw AICoachError.badKey
    case 429:
        throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
    default:
        throw AICoachError.server(http.statusCode, providerErrorMessage(from: data))
    }
}

/// Classify a transport failure. Being offline is its own case: forwarding `localizedDescription`
/// showed the user CFNetwork prose ("The Internet connection appears to be offline.") wrapped in a
/// "Network problem:" prefix, when the honest answer is one sentence and a different next step —
/// retrying immediately cannot work. Cancellation is left as-is for callers to detect (a user Stop).
func coachTransportError(_ error: Error) -> AICoachError {
    guard let urlError = error as? URLError else {
        return AICoachError.network(error.localizedDescription)
    }
    switch urlError.code {
    case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
         .internationalRoamingOff, .cannotConnectToHost, .cannotFindHost:
        return .offline
    default:
        return .network(urlError.localizedDescription)
    }
}

/// Seconds from a 429's `Retry-After`. The header is either a delay in seconds or an HTTP date;
/// both are accepted, and a date in the past clamps to nil rather than a negative countdown.
func retryAfterSeconds(_ response: HTTPURLResponse) -> Int? {
    guard let raw = (response.value(forHTTPHeaderField: "Retry-After")
                        ?? response.value(forHTTPHeaderField: "retry-after"))?
        .trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
    if let seconds = Int(raw) { return seconds > 0 ? seconds : nil }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    guard let date = formatter.date(from: raw) else { return nil }
    let delta = Int(date.timeIntervalSinceNow.rounded())
    return delta > 0 ? delta : nil
}

/// Best-effort extraction of a human-readable message from a provider error body.
func providerErrorMessage(from data: Data) -> String {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }

    if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
    if let msg = obj["message"] as? String { return msg }

    return ""
}

/// #1074: the error to throw when a 200 response has no assistant content. Some OpenAI-compatible
/// servers (e.g. a hand-set model they don't offer) return the real error INSIDE the 200 body rather
/// than a 4xx; surface it instead of a blank decode error, so the cause is visible. Byte-parity with
/// Android `AiCoach.emptyReplyMessage`.
func emptyReplyError(_ json: [String: Any]) -> AICoachError {
    if let err = json["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
        return .emptyReply("The provider returned an error: \(msg)")
    }
    return .emptyReply("The provider returned an empty reply. If you set a custom model by hand, check "
        + "that the model name is one the provider actually offers.")
}

// MARK: - SSE streaming helper (K1)

/// Execute a streaming SSE request, map HTTP status codes to `AICoachError`, and call `onLine`
/// for each `data:` payload line (prefix stripped, blank/comment/non-data lines filtered). The
/// caller's `onLine` closure uses the pure `SseDeltas` functions to extract the per-provider text
/// delta. Throws on HTTP errors (same mapping as `performRequest`). K1.
func performStreamingRequest(
    _ req: URLRequest,
    session: URLSession,
    onLine: (String) -> Void
) async throws {
    let bytes: (CoachByteStream, URLResponse)
    do {
        bytes = try await session.coachBytes(for: req)
    } catch {
        throw AICoachError.network(error.localizedDescription)
    }

    guard let http = bytes.1 as? HTTPURLResponse else {
        throw AICoachError.network("no HTTP response")
    }

    switch http.statusCode {
    case 200...299:
        // Read line-by-line from the SSE byte stream. `URLSession.AsyncBytes` splits on \n.
        for try await line in bytes.0.lines {
            if let payload = SseDeltas.dataPayload(fromLine: line) {
                onLine(payload)
            }
        }
    case 401, 403:
        throw AICoachError.badKey
    case 429:
        // The fork's `rateLimited` carries the countdown, so the streaming path reads `Retry-After`
        // exactly like the non-streaming one rather than throwing a bare "rate limited".
        throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
    default:
        // For non-200, the body is a (non-streaming) error JSON — collect it and surface the message.
        var body = ""
        for try await line in bytes.0.lines { body += line }
        throw AICoachError.server(http.statusCode, providerErrorMessage(from: Data(body.utf8)))
    }
}

#if canImport(FoundationNetworking)
/// The streamed response body the providers read line by line: `StreamedBytes` where FoundationNetworking has no
/// `bytes(for:)` (the Android core), `URLSession.AsyncBytes` on Apple. Both are byte sequences with `lines`.
typealias CoachByteStream = StreamedBytes

extension URLSession {
    func coachBytes(for request: URLRequest) async throws -> (CoachByteStream, URLResponse) {
        try await streamedBytes(for: request)
    }
}
#else
/// The streamed response body the providers read line by line: `StreamedBytes` where FoundationNetworking has no
/// `bytes(for:)` (the Android core), `URLSession.AsyncBytes` on Apple. Both are byte sequences with `lines`.
typealias CoachByteStream = URLSession.AsyncBytes

extension URLSession {
    func coachBytes(for request: URLRequest) async throws -> (CoachByteStream, URLResponse) {
        try await bytes(for: request)
    }
}
#endif
