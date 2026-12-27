#if os(iOS)
import AppIntents
import Foundation

/// The Control Center controls (iOS 18, `NOOPControlWidgets`) reach the app through this bridge, as the Live Activity
/// workout buttons do (`WorkoutActivityActions`). The intent types compile into the widget extension, where the
/// controls live, but a `LiveActivityIntent` always RUNS in the app's process, launching it in the background when
/// needed; the app installs the handlers at launch (`ControlCenterBridge`), so in the widget process they stay nil.
@MainActor
enum StrapControlActions {
    /// Starts the same strap sync the Sync Strap shortcut and the app's sync button start.
    static var syncStrap: (() async -> Void)?
    /// Turns the control's hold on the live heart rate stream on or off.
    static var setLiveHeartRate: ((Bool) async -> Void)?
}

/// What the live heart rate control shows, kept in the App Group by the app (`ControlCenterBridge`): whether the
/// control's own hold on the stream is on. A hold dies with the app's process, so the app writes false at launch.
enum ControlCenterState {
    static let liveHeartRateKey = "noop.control.liveHeartRate"
    static let syncKind = "noop.control.syncStrap"
    static let liveHeartRateKind = "noop.control.liveHeartRate"

    static var liveHeartRateOn: Bool {
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.bool(forKey: liveHeartRateKey) ?? false
    }

    static func setLiveHeartRateOn(_ on: Bool) {
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(on, forKey: liveHeartRateKey)
    }
}

/// "Sync strap" in Control Center: pulls the strap's stored history now, without opening NOOP.
struct SyncStrapControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Sync strap"
    static let description = IntentDescription("Pull your strap's stored history into NOOP now.")
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await StrapControlActions.syncStrap?()
        return .result()
    }
}

/// "Live heart rate" in Control Center: turns the strap's live heart rate on or off, as the app's own switch does.
struct LiveHeartRateControlIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Live heart rate"
    static let description = IntentDescription("Turn your strap's live heart rate on or off.")
    static let isDiscoverable = false

    @Parameter(title: "On")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        await StrapControlActions.setLiveHeartRate?(value)
        return .result()
    }
}
#endif
