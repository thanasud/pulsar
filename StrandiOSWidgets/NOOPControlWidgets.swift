import WidgetKit
import SwiftUI
import AppIntents

/// The two Control Center controls (iOS 18, Forge wave 2): "Sync strap" starts the same strap sync as the app's sync
/// button and the Sync Strap shortcut, "Live heart rate" turns the strap's live heart rate on and off as the app's own
/// switch does. Both run in NOOP's process through `StrapControlActions`; nothing here talks to the strap.
@available(iOS 18.0, *)
struct NOOPControlWidgets: WidgetBundle {
    var body: some Widget {
        SyncStrapControl()
        LiveHeartRateControl()
    }
}

@available(iOS 18.0, *)
struct SyncStrapControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlCenterState.syncKind) {
            ControlWidgetButton(action: SyncStrapControlIntent()) {
                Label("Sync strap", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Sync strap")
        .description("Pull your strap's stored history into NOOP now.")
    }
}

@available(iOS 18.0, *)
struct LiveHeartRateControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlCenterState.liveHeartRateKind, provider: LiveHeartRateControlValue()) { isOn in
            ControlWidgetToggle("Live heart rate", isOn: isOn, action: LiveHeartRateControlIntent()) { on in
                Label(on ? "On" : "Off", systemImage: on ? "heart.fill" : "heart")
            }
        }
        .displayName("Live heart rate")
        .description("Turn your strap's live heart rate on or off.")
    }
}

/// Whether the control's hold on the live heart rate is on, as the app last wrote it into the App Group.
@available(iOS 18.0, *)
struct LiveHeartRateControlValue: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool { ControlCenterState.liveHeartRateOn }
}
