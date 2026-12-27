import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrandCore

/// Sign in with ChatGPT in the engine's terms: what the settings show, and what happens after a sign-in and a
/// sign-out. The sign-in itself runs in `ChatGPTLoginController` (Apple) or `ChatGPTLogin.kt` (Android).
extension AICoachEngine {
    /// "Signed in as …", or nil when this installation holds no ChatGPT sign-in.
    var chatGPTAccountLabel: String? { ChatGPTAccount.stored?.accountLabel }

    /// After a successful sign-in: the coach runs on the plan from now on, with the plan's own model list.
    func chatGPTSignedIn() async {
        provider = .chatGPT
        resetCatalogue(connected: true)
        explicitlyDisconnected = false
        await refreshModels(.signIn)
        objectWillChange.send()
    }

    /// Revokes the sign-in at OpenAI and forgets it here. The conversation history stays, as with any provider.
    func signOutOfChatGPT() async {
        await ChatGPTAccount.signOut(session: .shared)
        if provider == .chatGPT { resetCatalogue(); disconnect() }
        objectWillChange.send()
    }
}
