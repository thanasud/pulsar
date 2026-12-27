import Foundation
import StrandCore

/// The words for "Bluetooth is off", "NOOP may not use Bluetooth" and "no Bluetooth here", one text for setup, Today's
/// strap warning and the Live page on every device: the iPhone and the Mac read it here, Android through the core op
/// `strap.radioText` (`CoreStrap`). It says only what the system reported (`StrapRadioState`) and the step that helps;
/// a state without a named cause has no words.
///
/// Analysis migration required: no. Presentation only.
enum StrapRadioText {
    /// Where the page is shown, since every system keeps the switch somewhere else. `androidLocation` is an Android
    /// before 12, which ties finding Bluetooth devices to the location permission.
    enum Host: String {
        case iPhone, mac, android, androidLocation

        static var current: Host {
            #if os(macOS)
            return .mac
            #elseif os(Android)
            return .android
            #else
            return .iPhone
            #endif
        }
    }

    struct Words: Equatable, Encodable {
        let title: String
        let detail: String
        /// The label of the one step that helps; nil when nothing on this device does.
        let button: String?

        /// Both in one text, for a page that has a single place for it.
        var line: String { "\(title)\n\(detail)" }
    }

    static func words(_ radio: StrapRadioState, host: Host = .current) -> Words? {
        switch radio {
        case .ready, .unknown:
            return nil
        case .off:
            return Words(title: String(localized: "Bluetooth is off"), detail: offDetail(host),
                         button: opensSettings(host) ? String(localized: "Open Settings")
                                                     : String(localized: "Turn on Bluetooth"))
        case .notAllowed:
            return Words(title: String(localized: "NOOP may not use Bluetooth"), detail: notAllowedDetail(host),
                         button: opensSettings(host) ? String(localized: "Open Settings")
                                                     : String(localized: "Allow"))
        case .unsupported:
            return Words(title: String(localized: "This device has no Bluetooth for your strap"),
                         detail: String(localized: "NOOP needs a phone or Mac with Bluetooth near your strap. You can still import data here."),
                         button: nil)
        }
    }

    private static func opensSettings(_ host: Host) -> Bool { host == .iPhone || host == .mac }

    private static func offDetail(_ host: Host) -> String {
        switch host {
        case .iPhone:
            return String(localized: "NOOP reaches your strap over Bluetooth. Turn it on in Control Center or in Settings under Bluetooth.")
        case .mac:
            return String(localized: "NOOP reaches your strap over Bluetooth. Turn it on in System Settings under Bluetooth.")
        case .android, .androidLocation:
            return String(localized: "NOOP reaches your strap over Bluetooth. Turn it on to connect.")
        }
    }

    private static func notAllowedDetail(_ host: Host) -> String {
        switch host {
        case .iPhone:
            return String(localized: "NOOP can't find your strap without it. Allow Bluetooth for NOOP in Settings. If it is already on there, switch it off and on again, then quit and reopen NOOP.")
        case .mac:
            return String(localized: "NOOP can't find your strap without it. Allow NOOP in System Settings under Privacy & Security, Bluetooth. If it is already on there, switch it off and on again, then quit and reopen NOOP.")
        case .android:
            return String(localized: "NOOP can't find your strap without it. Allow NOOP to find devices nearby.")
        case .androidLocation:
            return String(localized: "This Android version lets NOOP find Bluetooth devices only when location is allowed. Allow location for NOOP.")
        }
    }
}
