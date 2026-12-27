import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandCore

// Sign in with ChatGPT, the stateful half: where the sign-in is kept, how its access token stays fresh, and the
// one attempt in flight. The pure rules (URLs, bodies, checks) are `ChatGPTSignIn` in StrandCore; the loopback
// listener and the system browser are each platform's (`ChatGPTLoginController` on Apple, `ChatGPTLogin.kt` on
// Android). Both platforms run this file through the shared coach.

/// The stored sign-in of this installation.
///
/// The credential (tokens and account) is a secret and sits in the coach's key slot for `.chatGPT`
/// (`AIKeyStore`), so `hasKey`, `isConfigured` and "Forget saved key" treat it like any provider's key. The host
/// id and the issued client id are not secrets and live in defaults, where they survive a sign-out: OpenAI asks
/// for the same host id on every sign-in from this installation, and for the issued client id on every sign-in
/// after the first, so signing out and in again never registers a second client.
enum ChatGPTAccount {
    static var owner: String { AIProvider.chatGPT.rawValue }
    static let hostIDKey = "ai.chatgpt.hostID"
    static let issuedClientIDKey = "ai.chatgpt.clientID"
    /// The account's email, kept beside the client id as the `login_hint` of the next sign-in.
    static let lastEmailKey = "ai.chatgpt.lastEmail"

    /// Counts every save and forget this process made, a refresh and a sign-out included. Android keeps its own
    /// encrypted copy of the sign-in (`AiKeyStore`) and reads this after each coach call, so a rotated refresh
    /// token or a sign-in OpenAI ended reaches that copy even when no screen asked for the state.
    private static let revisionLock = NSLock()
    nonisolated(unsafe) private static var _revision = 0
    static var revision: Int { revisionLock.lock(); defer { revisionLock.unlock() }; return _revision }
    private static func bumpRevision() { revisionLock.lock(); _revision += 1; revisionLock.unlock() }

    static func migrateModels() {
        let key = "ai.chatgpt.models"
        guard let ids = UserDefaults.standard.stringArray(forKey: key) else { return }
        var catalogue = CoachCatalogue.load(owner)
        if catalogue.models.isEmpty, catalogue.update(ids, recommended: ChatGPTSignIn.newestChatModel(in: ids)) {
            catalogue.save(owner)
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// This installation's `ext_agent_host_id`, made once.
    static var hostID: String {
        if let existing = UserDefaults.standard.string(forKey: hostIDKey), !existing.isEmpty { return existing }
        let fresh = ChatGPTSignIn.newHostID()
        UserDefaults.standard.set(fresh, forKey: hostIDKey)
        return fresh
    }

    static var issuedClientID: String? {
        UserDefaults.standard.string(forKey: issuedClientIDKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    static var stored: ChatGPTSignIn.Credential? {
        AIKeyStore.read(owner: owner).flatMap(ChatGPTSignIn.Credential.from(json:))
    }

    @discardableResult
    static func save(_ credential: ChatGPTSignIn.Credential) -> Bool {
        UserDefaults.standard.set(credential.clientID, forKey: issuedClientIDKey)
        if let email = credential.email { UserDefaults.standard.set(email, forKey: lastEmailKey) }
        let saved = AIKeyStore.save(credential.json, owner: owner)
        bumpRevision()
        return saved
    }

    /// Forgets the tokens. The host id and the issued client id stay, as OpenAI asks.
    static func forget() {
        AIKeyStore.clear(owner: owner)
        bumpRevision()
    }

    /// Revokes the refresh token at OpenAI, then forgets it here. A failed revoke still forgets: the wearer asked
    /// to be signed out, and the token is useless without this device's storage anyway.
    static func signOut(session: URLSession) async {
        if let credential = stored {
            var req = URLRequest(url: ChatGPTSignIn.revokeEndpoint)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = ChatGPTSignIn.revokeBody(credential)
            _ = try? await session.data(for: req)
        }
        forget()
    }

    /// Posts a token request and reads the answer. A transport failure is the coach's usual offline/network error.
    static func tokenRequest(_ body: Data, clientID: String, nonce: String?, previous: ChatGPTSignIn.Credential?,
                             session: URLSession) async throws -> ChatGPTSignIn.Credential {
        var req = URLRequest(url: ChatGPTSignIn.tokenEndpoint)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: req) } catch { throw coachTransportError(error) }
        // The status is the server's own: a 5xx is its trouble and worth a retry, not a bad request of ours.
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 500 {
            let detail = providerErrorMessage(from: data)
            throw AICoachError.server(status, detail.isEmpty ? "The sign-in server is not answering right now." : detail)
        }
        let failedStatus = (200...299).contains(status) ? 400 : status
        switch ChatGPTSignIn.credential(fromTokenResponse: data, clientID: clientID, nonce: nonce,
                                        previous: previous, now: Date()) {
        case .success(let credential): return credential
        case .failure(.signInAgain): throw AICoachError.chatGPTSignInAgain
        case .failure(.planNotEnabled): throw AICoachError.chatGPTPlan(.notEligible)
        case .failure(let failure): throw AICoachError.server(failedStatus, ChatGPTSignInWording.text(for: failure))
        }
    }
}

/// Hands out a valid access token, refreshing it at most once at a time.
///
/// Refresh tokens rotate on every refresh and a reused one is refused, so two requests refreshing side by side
/// (a chat reply and a memory summary, say) would sign the wearer out. One actor, one refresh in flight, and the
/// rotated credential written back before anyone else reads it.
actor ChatGPTTokenBroker {
    static let shared = ChatGPTTokenBroker()
    private var refreshing: Task<ChatGPTSignIn.Credential, Error>?

    func accessToken(session: URLSession) async throws -> String {
        guard let credential = ChatGPTAccount.stored else { throw AICoachError.noKey }
        guard credential.needsRefresh(now: Date()) else { return credential.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { () throws -> ChatGPTSignIn.Credential in
            do {
                let fresh = try await ChatGPTAccount.tokenRequest(
                    ChatGPTSignIn.refreshBody(credential), clientID: credential.clientID, nonce: nil,
                    previous: credential, session: session)
                ChatGPTAccount.save(fresh)
                return fresh
            } catch AICoachError.chatGPTSignInAgain {
                ChatGPTAccount.forget()
                throw AICoachError.chatGPTSignInAgain
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.accessToken
    }
}

/// The one sign-in attempt in flight on this device. A platform starts it once its loopback listener has a port,
/// opens `url` in the system browser, and hands the callback's request target to `finish`.
@MainActor
enum ChatGPTLoginFlow {
    private static var pending: ChatGPTSignIn.Attempt?

    /// Starts an attempt on `port` and returns the URL for the system browser. A second start replaces the first.
    static func begin(port: Int) -> URL {
        let attempt = ChatGPTSignIn.newAttempt(port: port, issuedClientID: ChatGPTAccount.issuedClientID)
        pending = attempt
        return ChatGPTSignIn.authorizeURL(
            for: attempt, hostID: ChatGPTAccount.hostID,
            idTokenHint: attempt.isRegistration ? nil : ChatGPTAccount.stored?.idToken,
            loginHint: attempt.isRegistration ? nil : UserDefaults.standard.string(forKey: ChatGPTAccount.lastEmailKey))
    }

    enum Outcome: Equatable {
        case signedIn(String)
        case cancelled
        case failed(String)
    }

    /// Whether `target` (the loopback request's path and query) is this attempt's callback. Other requests the
    /// browser makes to the listener, a favicon say, are not.
    static func isCallback(_ target: String) -> Bool { ChatGPTSignIn.callbackQuery(fromRequestTarget: target) != nil }

    /// Checks the callback, exchanges the code, stores the sign-in. The attempt is used up either way.
    static func finish(requestTarget: String, session: URLSession) async -> Outcome {
        guard let attempt = pending else { return .failed(String(localized: "This sign-in was already used. Start again.")) }
        pending = nil
        guard let query = ChatGPTSignIn.callbackQuery(fromRequestTarget: requestTarget) else {
            return .failed(String(localized: "The sign-in answer could not be read."))
        }
        switch ChatGPTSignIn.callbackOutcome(query: query, attempt: attempt) {
        case .denied:
            return .cancelled
        case .failed(let why):
            return .failed(ChatGPTSignInWording.text(for: why))
        case .code(let code, let clientID):
            do {
                let credential = try await ChatGPTAccount.tokenRequest(
                    ChatGPTSignIn.codeExchangeBody(code: code, attempt: attempt, clientID: clientID),
                    clientID: clientID, nonce: attempt.nonce, previous: nil, session: session)
                guard ChatGPTAccount.save(credential) else {
                    return .failed(AICoachError.keySaveFailed.errorDescription ?? "")
                }
                return .signedIn(credential.accountLabel)
            } catch {
                return .failed((error as? AICoachError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    /// Forgets an attempt the wearer abandoned (closed the browser sheet).
    static func cancel() { pending = nil }

    /// The small page the browser shows once the callback has been read. It hands back to the app through
    /// `noop://chatgpt-signed-in`, which closes the browser sheet on Apple and brings the app forward on Android.
    static func callbackPage(_ outcome: Outcome) -> String {
        let line: String
        switch outcome {
        case .signedIn: line = String(localized: "You're signed in. You can go back to NOOP.")
        case .cancelled: line = String(localized: "Sign-in was cancelled. You can go back to NOOP.")
        case .failed(let why): line = why
        }
        let escaped = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <meta http-equiv="refresh" content="0;url=\(callbackScheme)://chatgpt-signed-in"><title>NOOP</title></head>
        <body style="font-family:-apple-system,system-ui,sans-serif;padding:2em">\(escaped)</body></html>
        """
    }

    /// The URL scheme both apps register (`project.yml`, the Android manifest).
    static let callbackScheme = "noop"
}

/// The words for a failed sign-in, in the wearer's language. The checks live in the core (`ChatGPTSignIn`), which
/// has no catalogue of its own, so it names the failure and this shared file, compiled into both apps, words it.
enum ChatGPTSignInWording {
    static func text(for failure: ChatGPTSignIn.CallbackFailure) -> String {
        switch failure {
        case .stateMismatch: return String(localized: "The sign-in answer did not match this attempt.")
        case .noCode: return String(localized: "The sign-in answer carried no code.")
        case .noClientID: return String(localized: "OpenAI did not return a client id for this app.")
        case .clientMismatch: return String(localized: "The sign-in answer named a different client.")
        case .provider(let text): return text
        }
    }

    static func text(for failure: ChatGPTSignIn.TokenFailure) -> String {
        switch failure {
        case .unreadable: return String(localized: "The token answer could not be read.")
        case .noAccessToken: return String(localized: "The token answer carried no access token.")
        case .noRefreshToken: return String(localized: "The token answer carried no refresh token.")
        case .other(let code): return code
        // Thrown as their own errors before this is asked; worded here too so the switch stays complete.
        case .signInAgain: return AICoachError.chatGPTSignInAgain.errorDescription ?? ""
        case .planNotEnabled: return AICoachError.chatGPTPlan(.notEligible).errorDescription ?? ""
        // The reason (issuer, audience, nonce) is for the log, not the screen.
        case .badIDToken: return String(localized: "The sign-in could not be confirmed. Sign in with ChatGPT again.")
        }
    }
}
