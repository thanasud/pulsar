import Foundation
import StrandCore

/// What the strap warning (`StrapSyncHealth`) says, for Today's card and the Strap Health page: one text for one fact.
///
/// Analysis migration required: no. Presentation only.
enum StrapSyncWarningText {
    static func title(_ warning: StrapSyncWarning, host: StrapRadioText.Host = .current) -> String {
        if warning.cause == .locked { return String(localized: "Your strap is locked") }
        if warning.cause == .clockWrong { return SyncProblemText.clockWrongTitle }
        if warning.cause == .linkDrops { return linkDropsTitle }
        if let words = warning.radio.flatMap({ StrapRadioText.words($0, host: host) }) { return words.title }
        switch warning.kind {
        case .noHistory: return String(localized: "Your strap only sends live heart rate")
        case .outOfRange, .noBluetooth: return String(localized: "Your strap is out of reach")
        }
    }

    static var linkDropsTitle: String { String(localized: "Your strap keeps losing the connection") }
    static var linkDropsDetail: String {
        String(localized: "The connection breaks off before its history arrives. Keep your phone close to the strap for a while, charge the strap and close other apps that use it.")
    }

    static func detail(_ warning: StrapSyncWarning, host: StrapRadioText.Host = .current) -> String {
        let since = warning.since.map {
            $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
                .locale(AppLanguage.activeLocale))
        }
        var lines: [String] = []
        switch (warning.kind, warning.cause) {
        case (.noBluetooth, _):
            lines.append(warning.radio.flatMap { StrapRadioText.words($0, host: host) }?.detail ?? "")
        case (.outOfRange, _):
            lines.append(since.map { String(localized: "Last contact \($0). Bring your phone close to the strap and keep NOOP open for a moment.") }
                ?? String(localized: "Bring your phone close to the strap and keep NOOP open for a moment."))
        case (.noHistory, .locked):
            lines.append(StrapHistoryAccess.locked.detail ?? "")
            lines.append(String(localized: "Strap Lab (straplab.org) can unlock it."))
        case (.noHistory, .clockWrong):
            lines.append(SyncProblemText.clockWrongDetail)
        case (.noHistory, .linkDrops):
            lines.append(linkDropsDetail)
        case (.noHistory, .pairingRefused):
            lines.append(String(localized: "It refuses to pair, so sleep, steps and recovery stay on the strap. Close the WHOOP app, remove the strap from your phone's Bluetooth settings, tap it until it flashes blue, then connect it in Devices."))
        case (.noHistory, _):
            lines.append(since.map { String(localized: "Sleep, steps and recovery need its history, and none has arrived since \($0).") }
                ?? String(localized: "Sleep, steps and recovery need its history, and none has arrived yet."))
            lines.append(String(localized: "Reconnecting tries the handshake again."))
        }
        if warning.urgent, warning.kind != .outOfRange, warning.radio != .unsupported {
            lines.append(String(localized: "The strap keeps its data for a while, but not forever: reconnect soon."))
        }
        return lines.joined(separator: " ")
    }
}
