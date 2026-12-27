#if os(iOS)
import Foundation
import Security
import StrandPush

/// The iPhone's settings for the self-hosted push (`docs/AGENT_BRIDGE.md`, `docs/PUSH_PROTOCOL.md`), the same
/// choices Android's `SelfHostedPushSettings` keeps: off by default, one endpoint the core accepted, a bearer
/// token that lives only in the Keychain (this device only), Wi-Fi only by default, and the agent inbox as a
/// switch of its own that holds only while push is on. The protocol, cursors and cycle state are the core's
/// (`StrandPush`, in its own UserDefaults keys); this type keeps only what the screen shows.
enum SelfHostedPushSettingsStore {
    private static let defaults = UserDefaults.standard
    private static let prefix = "selfHostedPush."
    static let enabledKey = prefix + "enabled"
    static let endpointKey = prefix + "endpoint"
    static let wifiOnlyKey = prefix + "wifiOnly"
    static let inboxKey = prefix + "inboxEnabled"
    private static let sourceIdKey = prefix + "sourceId"
    private static let lastSuccessKey = prefix + "lastSuccessAt"
    private static let lastErrorKey = prefix + "lastError"
    private static let stateKey = prefix + "state"
    private static let acceptedRecordsKey = prefix + "acceptedRecords"
    private static let streamsKey = prefix + "streams"
    private static let streamsEndpointKey = prefix + "streamsEndpoint"
    private static let offeredKey = prefix + "offered"

    enum RunState: String { case idle, running, continuing, retrying, complete, failed }

    // MARK: Configuration

    static var endpointText: String { defaults.string(forKey: endpointKey) ?? "" }

    /// The saved endpoint as the core's rule accepts it today, or nil.
    static var endpoint: PushEndpointPolicy.ValidEndpoint? { PushEndpointPolicy.validate(endpointText).endpoint }

    /// Saves a different normalized URL; the screen shows the core's problem when it refuses one.
    @discardableResult
    static func saveEndpoint(_ raw: String) -> PushEndpointPolicy.Result {
        let result = PushEndpointPolicy.validate(raw)
        if let endpoint = result.endpoint {
            if endpoint.url != endpointText { clearCapabilities() }
            defaults.set(endpoint.url, forKey: endpointKey)
        }
        return result
    }

    static var wifiOnly: Bool {
        get { defaults.object(forKey: wifiOnlyKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: wifiOnlyKey) }
    }

    static var isEnabled: Bool { defaults.bool(forKey: enabledKey) }
    static var hasToken: Bool { token != nil }
    static var isReady: Bool { isEnabled && endpoint != nil && hasToken }

    /// Turning push on needs an endpoint and a token; false when one is missing.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        if enabled, endpoint == nil || !hasToken { return false }
        defaults.set(enabled, forKey: enabledKey)
        if !enabled {
            defaults.set(RunState.idle.rawValue, forKey: stateKey)
            defaults.removeObject(forKey: lastErrorKey)
        }
        return true
    }

    /// The inbox switch; it holds only while push is on.
    static var inboxEnabled: Bool { isEnabled && defaults.bool(forKey: inboxKey) }

    @discardableResult
    static func setInboxEnabled(_ enabled: Bool) -> Bool {
        if enabled, !isReady { return false }
        defaults.set(enabled, forKey: inboxKey)
        return true
    }

    /// Stable, non-secret id the receiver sees as `sourceId`.
    static func sourceId() -> String {
        if let existing = defaults.string(forKey: sourceIdKey), UUID(uuidString: existing) != nil {
            return existing.lowercased()
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: sourceIdKey)
        return generated
    }

    // MARK: Status

    static var state: RunState {
        guard isEnabled else { return .idle }
        return RunState(rawValue: defaults.string(forKey: stateKey) ?? "") ?? .idle
    }
    static var lastSuccessAt: Date? { defaults.object(forKey: lastSuccessKey) as? Date }
    static var lastErrorCode: String? { defaults.string(forKey: lastErrorKey) }
    static var acceptedRecords: Int { defaults.integer(forKey: acceptedRecordsKey) }

    /// What the receiver at the saved endpoint said it accepts, and how many the protocol offers.
    static var capabilities: (streams: [String], offered: Int)? {
        guard let endpoint, defaults.string(forKey: streamsEndpointKey) == endpoint.url,
              let streams = defaults.stringArray(forKey: streamsKey) else { return nil }
        return (streams, defaults.integer(forKey: offeredKey))
    }

    static func recordCapabilities(_ streams: [String], offered: Int, endpoint: PushEndpointPolicy.ValidEndpoint) {
        defaults.set(streams, forKey: streamsKey)
        defaults.set(offered, forKey: offeredKey)
        defaults.set(endpoint.url, forKey: streamsEndpointKey)
    }

    private static func clearCapabilities() {
        for key in [streamsKey, offeredKey, streamsEndpointKey] { defaults.removeObject(forKey: key) }
    }

    static func recordStarted() {
        guard isEnabled else { return }
        defaults.set(RunState.running.rawValue, forKey: stateKey)
    }

    /// Only a safe code is kept (`PushFailure.safeCode`), never a message, body or address.
    static func record(_ report: PushReport) {
        guard isEnabled else { return }
        defaults.set(acceptedRecords + report.acceptedRecords, forKey: acceptedRecordsKey)
        switch report.outcome {
        case .complete:
            defaults.set(Date(), forKey: lastSuccessKey)
            defaults.removeObject(forKey: lastErrorKey)
            defaults.set(RunState.complete.rawValue, forKey: stateKey)
        case .continuing:
            defaults.set(RunState.continuing.rawValue, forKey: stateKey)
        case .retry(let failure):
            defaults.set(failure.safeCode, forKey: lastErrorKey)
            defaults.set(RunState.retrying.rawValue, forKey: stateKey)
        case .terminal(let failure):
            defaults.set(failure.safeCode, forKey: lastErrorKey)
            defaults.set(RunState.failed.rawValue, forKey: stateKey)
        }
    }

    // MARK: Token (Keychain, this device only)

    private static var tokenQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.noop.selfhostedpush",
         kSecAttrAccount as String: "bearer-token"]
    }

    static var token: String? {
        var query = tokenQuery
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    /// Saves the token, or removes it (and turns push off) when blank. False when the Keychain refused.
    @discardableResult
    static func saveToken(_ raw: String) -> Bool {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(tokenQuery as CFDictionary)
        clearCapabilities()
        guard !token.isEmpty else {
            setEnabled(false)
            return true
        }
        var attributes = tokenQuery
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}
#endif
