import SwiftUI
import StrandDesign
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Whether the system lets NOOP show notifications, and the way to its settings (2026-12-23). The system asks once;
/// after a refusal only its settings help, so every switch that needs the permission says so instead of staying on
/// without ever reaching anyone. Analysis migration required: no.
enum NotificationAccess {
    /// Asks the system, which shows its question only the first time, and answers with what is allowed now.
    static func request(_ answer: @escaping @MainActor (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in answer(granted) }
        }
    }

    /// Refused by the wearer. Not asked yet is not refused: the first switch asks then.
    static func isOff() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    @MainActor
    static func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }
}

/// One line with the way to the system settings, shown while notifications are off.
struct NotificationsOffRow: View {
    var body: some View {
        SettingsList {
            HStack(alignment: .center, spacing: NoopMetrics.space3) {
                Label {
                    Text("Notifications for NOOP are off in your system settings, so these alerts cannot appear.")
                        .settingsCaption()
                } icon: {
                    Image(systemName: "bell.slash.fill").foregroundStyle(StrandPalette.statusWarning)
                }
                Spacer(minLength: NoopMetrics.space2)
                Button("Open Settings") { NotificationAccess.openSettings() }
                    .buttonStyle(.bordered)
            }
        }
    }
}

extension View {
    /// Says why a switch went back off after the system refused, with the way to its settings.
    func notificationsOffAlert(isPresented: Binding<Bool>) -> some View {
        alert(String(localized: "Notifications are off"), isPresented: isPresented) {
            Button(String(localized: "Open Settings")) { NotificationAccess.openSettings() }
            Button(String(localized: "Not now"), role: .cancel) {}
        } message: {
            Text("Allow notifications for NOOP in the system settings, so this can reach you.")
        }
    }
}
