import Foundation
import os

/// Speed, measured where it is felt (W2-7, 2026-12-18): a few named signpost intervals on one signposter, read in
/// Instruments' "Points of Interest" track on a real phone. How to record and read them, and the first numbers once
/// someone has measured, are in `docs/fork/performance.md`. Android writes the same names as trace sections
/// (`NoopTrace`), so one table compares the two phones.
///
/// Every interval is begun and ended on the main actor, so the open ones are plain stored state. An end without a
/// begin, or a second begin before the end, is ignored rather than guessed: an interval in the trace is one the app
/// actually measured. Signposts cost next to nothing while no tool records them.
@MainActor
enum NoopSignposts {
    /// The subsystem and the Points of Interest category, so Instruments shows the intervals without any setup.
    static let signposter = OSSignposter(subsystem: "NOOP", category: .pointsOfInterest)

    private static var launch: OSSignpostIntervalState?
    private static var launchEnded = false
    private static var firstSnapshot: OSSignpostIntervalState?
    private static var firstSnapshotEnded = false
    private static var tabSwitch: (tab: Int, state: OSSignpostIntervalState)?
    private static var plusSheet: OSSignpostIntervalState?

    // MARK: Cold start to Today's values

    /// The app's first line of code ran (`StrandiOSApp.init`). Begins "Launch to Today".
    static func launchBegan() {
        guard launch == nil, !launchEnded else { return }
        launch = signposter.beginInterval("Launch to Today")
    }

    /// Today drew its first frame: an event inside the launch interval, so the trace shows how much of the
    /// launch was the first frame and how much the reads behind it.
    static func todayAppeared() {
        guard launch != nil else { return }
        signposter.emitEvent("Today first frame")
    }

    /// Today's first full read is on screen: rings, tiles' day and timeline. Ends "Launch to Today", once.
    static func todayValuesShown() {
        guard let state = launch else { return }
        signposter.endInterval("Launch to Today", state)
        launch = nil
        launchEnded = true
    }

    // MARK: The core's first snapshot

    /// The repository's first refresh started: opening the store and reading the dashboard's days.
    static func firstSnapshotBegan() {
        guard firstSnapshot == nil, !firstSnapshotEnded else { return }
        firstSnapshot = signposter.beginInterval("Core first snapshot")
    }

    /// The repository published its first snapshot (`Repository.loaded` turned true).
    static func firstSnapshotLoaded() {
        guard let state = firstSnapshot else { return }
        signposter.endInterval("Core first snapshot", state)
        firstSnapshot = nil
        firstSnapshotEnded = true
    }

    // MARK: Tab switch

    /// A tap or swipe chose another tab. A switch still open is replaced: only the last one is measured.
    static func tabSwitchBegan(to tab: Int) {
        if let open = tabSwitch { signposter.endInterval("Tab switch", open.state, "replaced") }
        tabSwitch = (tab, signposter.beginInterval("Tab switch", id: signposter.makeSignpostID(), "to \(tab)"))
    }

    /// A tab's root appeared. Ends the open switch when it is the tab that was chosen.
    static func tabAppeared(_ tab: Int) {
        guard let open = tabSwitch, open.tab == tab else { return }
        signposter.endInterval("Tab switch", open.state)
        tabSwitch = nil
    }

    // MARK: The Plus sheet

    /// The Plus (Log) sheet was asked for.
    static func plusSheetBegan() {
        guard plusSheet == nil else { return }
        plusSheet = signposter.beginInterval("Plus sheet")
    }

    /// The Plus sheet's content appeared.
    static func plusSheetShown() {
        guard let state = plusSheet else { return }
        signposter.endInterval("Plus sheet", state)
        plusSheet = nil
    }
}
