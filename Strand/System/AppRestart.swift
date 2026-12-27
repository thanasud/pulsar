import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

// Analysis migration required: no. Starts the app again; no stored or derived value changes.

/// Starting NOOP again after its database was replaced (a restore, an undo, "Delete everything"), so the new store
/// is opened by a fresh process (`LiveStoreReplacement`). Reopening the store inside the running app would leave
/// every screen, the strap link and the background work holding the old one, so the app does not try.
///
/// The Mac starts a new copy of itself and quits. iOS cannot start an app, so NOOP closes and the wearer opens it
/// again from the Home Screen; the button that calls this says so.
enum AppRestart {
    /// True where NOOP can open itself again; false on iOS, where it can only close.
    static var reopensItself: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    @MainActor
    static func now() {
        #if os(macOS)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        #else
        exit(0)
        #endif
    }

    /// The button's words: "Restart NOOP" on the Mac, "Close NOOP" on iOS. A `Text` so an alert can carry it.
    static var buttonTitle: Text {
        reopensItself ? Text("Restart NOOP") : Text("Close NOOP")
    }

    /// What the restart is for, said once: NOOP shows the old data until it starts again.
    static var explanation: Text {
        reopensItself
            ? Text("NOOP has to start again to open your data. Until then it shows what it had before.")
            : Text("NOOP has to start again to open your data. Close it now and open it again from the Home Screen. Until then it shows what it had before.")
    }
}
