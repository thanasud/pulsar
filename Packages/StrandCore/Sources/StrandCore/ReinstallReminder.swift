import Foundation

// Analysis migration required: no. Decides whether a reminder shows; no stored or derived value changes.

/// The quiet reminder to back up before a sideloaded build is signed and installed again (package E, decision 4 of
/// 2026-12-17). A build signed with a free account runs out after seven days; installing it again can start NOOP
/// empty, and a backup is what brings the data back. The days come from the build's own provisioning profile, which
/// only the Apple app reads; the rule is here so it has one answer and a test.
public enum ReinstallReminder {
    /// How many days ahead the reminder starts.
    public static let leadDays = 3

    /// The days left to show the reminder with, or nil when it should not show: not a sideloaded build, no expiry
    /// known, more than `leadDays` left, or already expired (an expired build does not start, so it cannot show it).
    public static func daysToShow(isSideloaded: Bool, daysRemaining: Int?) -> Int? {
        guard isSideloaded, let days = daysRemaining, (0...leadDays).contains(days) else { return nil }
        return days
    }
}
