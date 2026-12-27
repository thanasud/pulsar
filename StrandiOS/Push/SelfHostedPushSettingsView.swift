#if os(iOS)
import SwiftUI
import StrandDesign
import StrandPush

/// Settings › Data & Backup › Self-hosted push (Experimental, off by default; `docs/AGENT_BRIDGE.md`). The
/// iPhone's counterpart of Android's `SelfHostedPushScreen`: one-way export to an endpoint the wearer runs, and
/// the agent inbox that may only hand food blocks to the preview. NOOP runs no receiver and no server.
struct SelfHostedPushSettingsView: View {
    @State private var endpoint = SelfHostedPushSettingsStore.endpointText
    @State private var token = ""
    @State private var enabled = SelfHostedPushSettingsStore.isEnabled
    @State private var wifiOnly = SelfHostedPushSettingsStore.wifiOnly
    @State private var inbox = SelfHostedPushSettingsStore.inboxEnabled
    @State private var message: String?
    @State private var testing = false
    @State private var tick = 0

    var body: some View {
        ScreenScaffold(title: "Self-hosted push",
                       subtitle: "Experimental. Sends your data one way to a server you run yourself.") {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                destinationGroup
                switchesGroup
                statusGroup
            }
        }
        .pagePicture("arrow.up.forward.app.fill", accent: "lock.fill", tint: .gray)
        .task {
            // The run happens elsewhere (app open, strap sync, background refresh); refresh the status while open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                tick &+= 1
            }
        }
    }

    // MARK: Destination

    private var destinationGroup: some View {
        SettingsSubGroup(
            title: "Destination",
            footer: Text("Use an HTTPS address of your own receiver. Plain HTTP is accepted only for an address on your own network or in your Tailnet. The token is kept in the iPhone's keychain and never leaves this device except as the request's authorization.")
        ) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("This sends raw health data off your iPhone, to the address below only. NOOP never receives it.")
                    .settingsCaption()
                    .foregroundStyle(StrandPalette.statusWarningForeground)
                TextField("https://receiver.example/push", text: $endpoint)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(StrandFont.mono(13))
                SecureField(SelfHostedPushSettingsStore.hasToken ? String(localized: "Token saved (enter to replace)")
                                                                 : String(localized: "Bearer token"),
                            text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(StrandFont.mono(13))
                if let message {
                    Text(verbatim: message).settingsCaption()
                }
            }
            SettingsSubAction(title: "Save") { save() }
            SettingsSubAction(title: testing ? "Testing…" : "Test connection",
                              hint: Text("Asks the receiver what it accepts. Sends no health data.")) {
                Task { await test() }
            }
            if SelfHostedPushSettingsStore.hasToken {
                SettingsSubAction(title: "Remove token", role: .destructive) {
                    SelfHostedPushSettingsStore.saveToken("")
                    SelfHostedPushBackgroundScheduler.schedule()
                    enabled = false
                    inbox = false
                    message = String(localized: "Token removed. Push is off.")
                }
            }
        }
    }

    // MARK: Switches

    private var switchesGroup: some View {
        SettingsSubGroup(
            title: "Export",
            footer: Text("NOOP pushes when you open the app and after a strap sync. iOS may also give it a few seconds in the background now and then, but it promises no schedule, so a closed app catches up the next time you open it.")
        ) {
            SettingsSubToggle(title: "Push automatically", isOn: Binding(
                get: { enabled },
                set: { requested in
                    if SelfHostedPushSettingsStore.setEnabled(requested) {
                        enabled = requested
                        if !requested { inbox = false }
                        SelfHostedPushBackgroundScheduler.schedule()
                        if requested { Task { await SelfHostedPushRunner.shared.runIfReady() } }
                    } else {
                        message = String(localized: "Save an address and a token first.")
                    }
                }))
            SettingsSubToggle(title: "Wi-Fi only", hint: Text("Never on mobile data or a low-data network."),
                              isOn: Binding(get: { wifiOnly }, set: { wifiOnly = $0; SelfHostedPushSettingsStore.wifiOnly = $0 }))
            SettingsSubToggle(title: "Agent inbox (meal suggestions)",
                              hint: Text("Lets your own endpoint suggest meals. NOOP fetches only food blocks from it and shows them as a preview you confirm. Nothing is logged without you and everything else is discarded."),
                              isOn: Binding(
                                get: { inbox },
                                set: { requested in
                                    if SelfHostedPushSettingsStore.setInboxEnabled(requested) {
                                        inbox = requested
                                    } else {
                                        message = String(localized: "Set up and turn on the export first.")
                                    }
                                }))
            SettingsSubAction(title: "Push now") {
                Task { await SelfHostedPushRunner.shared.runIfReady() }
            }
        }
    }

    // MARK: Status

    private var statusGroup: some View {
        let _ = tick
        return SettingsSubGroup(title: "Status") {
            PushStatusRow(title: "State", value: stateText)
            PushStatusRow(title: "Records sent", value: SelfHostedPushSettingsStore.acceptedRecords.formatted())
            PushStatusRow(title: "Last complete push", value: SelfHostedPushSettingsStore.lastSuccessAt.map {
                $0.formatted(date: .abbreviated, time: .shortened)
            } ?? String(localized: "Never"))
            if let caps = SelfHostedPushSettingsStore.capabilities {
                PushStatusRow(title: "Receiver accepts",
                                    hint: caps.streams.isEmpty ? nil : Text(verbatim: caps.streams.joined(separator: " · ")),
                                    value: String(localized: "\(caps.streams.count) of \(caps.offered)"))
            }
            if let code = SelfHostedPushSettingsStore.lastErrorCode {
                Text(verbatim: Self.failureText(code)).settingsCaption().foregroundStyle(StrandPalette.statusWarningForeground)
            }
        }
    }

    private var stateText: String {
        switch SelfHostedPushSettingsStore.state {
        case .idle: return String(localized: "Off")
        case .running: return String(localized: "Sending")
        case .continuing: return String(localized: "Catching up")
        case .retrying: return String(localized: "Waiting to retry")
        case .complete: return String(localized: "Up to date")
        case .failed: return String(localized: "Stopped")
        }
    }

    // MARK: Actions

    private func save() {
        switch SelfHostedPushSettingsStore.saveEndpoint(endpoint) {
        case .invalid(let problem):
            message = Self.problemText(problem)
        case .valid(let valid):
            endpoint = valid.url
            if !token.isEmpty, !SelfHostedPushSettingsStore.saveToken(token) {
                message = String(localized: "The token could not be saved in the keychain.")
                return
            }
            token = ""
            SelfHostedPushBackgroundScheduler.schedule()
            message = String(localized: "Saved")
        }
    }

    private func test() async {
        guard let valid = PushEndpointPolicy.validate(endpoint).endpoint else {
            message = String(localized: "Enter a valid address first.")
            return
        }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bearer = typed.isEmpty ? SelfHostedPushSettingsStore.token : typed else {
            message = String(localized: "Enter a token first.")
            return
        }
        testing = true
        defer { testing = false }
        let http = URLSessionPushHTTP(wifiOnly: SelfHostedPushSettingsStore.wifiOnly)
        let answer = await http.get(valid.url, headers: PushRequests.capabilitiesHeaders(token: bearer))
        switch PushSession.parseCapabilities(answer) {
        case .success(let caps):
            if typed.isEmpty, valid.url == SelfHostedPushSettingsStore.endpoint?.url {
                SelfHostedPushSettingsStore.recordCapabilities(caps.wireNames, offered: caps.version.streams.count,
                                                               endpoint: valid)
            }
            message = String(localized: "Connected. The receiver accepts \(caps.wireNames.count) of \(caps.version.streams.count) data types.")
        case .failure(let failure):
            message = Self.failureText(failure.safeCode)
        }
    }

    // MARK: Wording

    static func problemText(_ problem: PushEndpointPolicy.Problem) -> String {
        switch problem {
        case .malformedURL, .missingScheme, .unsupportedScheme, .missingHost, .invalidHost, .invalidPort:
            return String(localized: "That is not a valid http or https address.")
        case .userInfoNotAllowed: return String(localized: "Put the token in the token field, not in the address.")
        case .fragmentNotAllowed: return String(localized: "The address must not contain a # part.")
        case .httpRequiresLocalAddress:
            return String(localized: "Plain HTTP is allowed only for your own network or Tailnet. Use HTTPS for anything else.")
        }
    }

    /// A stored safe code (`PushFailure.safeCode`) in words, the code itself in brackets for a report.
    static func failureText(_ safeCode: String) -> String {
        let name = safeCode.split(separator: ":").first.map { String($0).uppercased() } ?? ""
        let text: String
        switch PushFailureCode(rawValue: name) {
        case .dnsLookup, .tlsCertificate, .tlsHandshake, .networkTimeout, .connectionRefused, .networkUnreachable,
             .connectionReset, .networkIO:
            text = String(localized: "The receiver could not be reached.")
        case .httpAuth: text = String(localized: "The receiver refused the token.")
        case .httpNotFound: text = String(localized: "Nothing answers at that address on the receiver.")
        case .httpTimeout, .httpRateLimit, .httpServer:
            text = String(localized: "The receiver is busy or failed. NOOP tries again later.")
        case .localData, .localDatabase: text = String(localized: "NOOP could not read its own data for the push.")
        case .localDayTooLarge: text = String(localized: "One day holds more entries than a push can carry.")
        default: text = String(localized: "The receiver did not accept what NOOP sent.")
        }
        return "\(text) (\(safeCode))"
    }
}

/// A status line on the push page: a name and its value. It opens nothing, so it has no chevron.
private struct PushStatusRow: View {
    let title: LocalizedStringKey
    var hint: Text? = nil
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            SettingsRowLabel(title: Text(title), info: hint)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(.body))
                .monospacedDigit()
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: SettingsListMetrics.rowHeight - 16)
        .accessibilityElement(children: .combine)
    }
}
#endif
