import XCTest
import StrandCore
@testable import Strand

/// Pins the network-free parts of the coach on a ChatGPT plan (`OpenAIClient`, `ChatGPTLoginController`,
/// `ChatGPTLoginFlow`): how the transcript becomes Responses input, how the tool-free closing round is folded,
/// how a refused request is mapped, and how the loopback listener reads its one request line.
@MainActor
final class OpenAIClientTests: XCTestCase {

    // MARK: - input

    func testInputKeepsTurnsInOrder() {
        let input = OpenAIClient.input([(role: .user, content: "Hi"), (role: .assistant, content: "Hello"),
                                         (role: .user, content: "How did I sleep?")])
        XCTAssertEqual(input, [.user("Hi"), .assistant("Hello"), .user("How did I sleep?")])
    }

    // MARK: - closingInput

    /// The closing round sends no tools, so a `function_call` item there would be refused: calls are dropped
    /// and their outputs folded into one closing user turn.
    func testClosingInputFoldsToolOutputsIntoOneUserTurn() {
        let input: [ChatGPTResponses.InputItem] = [
            .user("How was my week?"),
            .functionCall(callID: "c1", name: "get_readiness", arguments: "{}"),
            .functionOutput(callID: "c1", output: "recovery 71"),
            .functionCall(callID: "c2", name: "get_sleep", arguments: "{}"),
            .functionOutput(callID: "c2", output: ""),
        ]
        let closing = OpenAIClient.closingInput(input)
        XCTAssertEqual(closing.count, 2)
        XCTAssertEqual(closing.first, .user("How was my week?"))
        guard case .user(let text) = closing.last else { return XCTFail("closing turn is not a user turn") }
        XCTAssertTrue(text.contains("recovery 71"))
        XCTAssertTrue(text.hasSuffix("Do not request more tools."))
    }

    func testClosingInputWithoutOutputsStillAsksForAnAnswer() {
        let closing = OpenAIClient.closingInput([.user("Hi")])
        XCTAssertEqual(closing.last, .user("Answer now using the data gathered above. Do not request more tools."))
    }

    // MARK: - check

    private func response(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://api.openai.com/v1/responses")!, statusCode: status,
                        httpVersion: nil, headerFields: nil)!
    }

    func testCheckPassesSuccess() throws {
        XCTAssertNoThrow(try OpenAIClient(access: .chatGPT).check(response(200), body: Data()))
    }

    func testCheckMapsPlanRefusalBeforeStatus() {
        let body = Data(#"{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"x"}}"#.utf8)
        XCTAssertThrowsError(try OpenAIClient(access: .chatGPT).check(response(429), body: body)) { error in
            guard case AICoachError.chatGPTPlan(.usageLimit) = error else { return XCTFail("\(error)") }
        }
    }

    func testCheckMaps401ToSignInAgain() {
        XCTAssertThrowsError(try OpenAIClient(access: .chatGPT).check(response(401), body: Data("{}".utf8))) { error in
            guard case AICoachError.chatGPTSignInAgain = error else { return XCTFail("\(error)") }
        }
    }

    func testCheckMapsPlain429ToRateLimit() {
        XCTAssertThrowsError(try OpenAIClient(access: .chatGPT).check(response(429), body: Data("{}".utf8))) { error in
            guard case AICoachError.rateLimited = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: - Loopback listener

    func testRequestTargetReadsTheRequestLine() {
        XCTAssertEqual(ChatGPTLoginController.requestTarget("GET /auth/callback?code=a&state=b HTTP/1.1\r\nHost: x\r\n\r\n"),
                       "/auth/callback?code=a&state=b")
        XCTAssertNil(ChatGPTLoginController.requestTarget("POST /auth/callback HTTP/1.1\r\n\r\n"))
        XCTAssertNil(ChatGPTLoginController.requestTarget(""))
    }

    /// The request line can arrive over several reads: a piece without its line break is not a target yet, so the
    /// listener keeps reading instead of answering 404 to half a callback.
    func testATruncatedRequestLineIsNotATarget() {
        XCTAssertNil(ChatGPTLoginController.requestTarget("GET /auth/cal"))
        XCTAssertFalse(ChatGPTLoginController.hasRequestLine(Data("GET /auth/cal".utf8)))
        XCTAssertTrue(ChatGPTLoginController.hasRequestLine(Data("GET /auth/callback?code=a HTTP/1.1\r\n".utf8)))
        XCTAssertEqual(ChatGPTLoginController.requestTarget("GET /auth/callback?code=a HTTP/1.1\n"),
                       "/auth/callback?code=a")
    }

    // MARK: - Revision (Android's copy follows it)

    private final class MemoryVault: SecretVault {
        var items: [String: Data] = [:]
        func read(service: String, account: String) -> Data? { items[service + "|" + account] }
        func write(_ data: Data, service: String, account: String) -> Bool {
            items[service + "|" + account] = data
            return true
        }
        func delete(service: String, account: String) { items[service + "|" + account] = nil }
    }

    /// Every change the coach makes to the sign-in moves the counter: a refresh that rotates the token, and the
    /// forget after OpenAI ended the sign-in. Android copies the credential only when it moved.
    func testSaveAndForgetMoveTheRevision() {
        let defaults = UserDefaults.standard
        let keptClient = defaults.object(forKey: ChatGPTAccount.issuedClientIDKey)
        let keptEmail = defaults.object(forKey: ChatGPTAccount.lastEmailKey)
        secretVaultOverride = MemoryVault()
        defer {
            secretVaultOverride = nil
            defaults.set(keptClient, forKey: ChatGPTAccount.issuedClientIDKey)
            defaults.set(keptEmail, forKey: ChatGPTAccount.lastEmailKey)
        }
        let start = ChatGPTAccount.revision
        let credential = ChatGPTSignIn.Credential(clientID: "oaiapp_x", accessToken: "a", refreshToken: "r",
                                                  idToken: "i", expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                  email: nil, name: nil)
        XCTAssertTrue(ChatGPTAccount.save(credential))
        XCTAssertEqual(ChatGPTAccount.revision, start + 1)
        XCTAssertEqual(ChatGPTAccount.stored, credential)
        ChatGPTAccount.forget()
        XCTAssertEqual(ChatGPTAccount.revision, start + 2)
        XCTAssertNil(ChatGPTAccount.stored)
    }

    func testOnlyTheCallbackPathIsACallback() {
        XCTAssertTrue(ChatGPTLoginFlow.isCallback("/auth/callback?code=a&state=b"))
        XCTAssertFalse(ChatGPTLoginFlow.isCallback("/favicon.ico"))
    }

    /// The page is shown in the browser and its text may carry a server message: it must not be able to inject
    /// markup, and it must hand back to the app.
    func testCallbackPageEscapesAndRedirectsToTheApp() {
        let page = ChatGPTLoginFlow.callbackPage(.failed("<script>x</script> & more"))
        XCTAssertFalse(page.contains("<script>"))
        XCTAssertTrue(page.contains("&lt;script>"))
        XCTAssertTrue(page.contains("url=noop://chatgpt-signed-in"))
    }

    func testFinishWithoutAnAttemptFails() async {
        ChatGPTLoginFlow.cancel()
        let outcome = await ChatGPTLoginFlow.finish(requestTarget: "/auth/callback?code=a&state=b", session: .shared)
        guard case .failed = outcome else { return XCTFail("\(outcome)") }
    }
}
