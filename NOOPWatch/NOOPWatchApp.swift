import SwiftUI
import WatchKit
import StrandDesign

// MARK: - NOOPWatch — NOOP Forge on the wrist
//
// The iPhone is the brain: the watch shows the values the phone computed and never computes a score. It
// measures its own heart rate, runs workouts on its own sensors, and stores the wearer's entries until
// the phone confirms them (WatchLink), so everything works without the phone in reach.
//
// Long-lived objects, created once here and handed down through the environment:
//   - WatchLink           the connection to the phone (bundle, entries, training pack, media, workouts).
//   - WatchLiveHR         the watch's own heart rate.
//   - WatchWorkoutSession the on-wrist HKWorkoutSession, so a recording outlives any one page.
@main
struct NOOPWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @State private var link: WatchLink
    @State private var liveHR = WatchLiveHR()
    @State private var workout = WatchWorkoutSession.shared

    init() {
        // Demo data first, so the link loads it as if the phone had sent it.
        #if DEBUG
        WatchDemo.seedIfNeeded()
        #endif
        _link = State(initialValue: WatchLink.shared)
        // A scheduled wake-up does not survive a restart of the app: schedule the stored window again.
        WatchSmartAlarm.shared.schedule()
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(link)
                .environment(liveHR)
                .environment(workout)
                .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private var rootView: some View {
        #if DEBUG
        if let key = ProcessInfo.processInfo.environment["NOOP_DEMO_SCREEN"] {
            WatchDemo.view(for: key)
        } else {
            WatchRootView()
        }
        #else
        WatchRootView()
        #endif
    }
}
