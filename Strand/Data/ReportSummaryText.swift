import Foundation

/// The words of the morning and the workout summary (`ReportSummary` decides when they go out), as Android's own
/// notifier words them. Shared with the core through `NoopCoreJNI` (`Shared/`), so Android can read them from here.
enum ReportSummaryText {
    /// The words, nil without a score: a missing one is left out, never shown as 0. The scores carry the names the
    /// wearer chose for them, which the caller knows.
    static func morning(charge: Double?, chargeName: String, rest: Double?,
                        restName: String) -> (title: String, body: String)? {
        var parts: [String] = []
        if let charge { parts.append("\(chargeName) \(Int(charge.rounded()))") }
        if let rest { parts.append("\(restName) \(Int(rest.rounded()))") }
        guard !parts.isEmpty else { return nil }
        return (String(localized: "Good morning: last night's recap"), parts.joined(separator: " · "))
    }

    /// The words. `effort` is the figure on the wearer's own scale ("9.4/21"), nil without a scored Effort.
    static func workout(sport: String, effort: String?, effortName: String, seconds: Double,
                        avgHr: Int?) -> (title: String, body: String) {
        var parts: [String] = []
        if let effort { parts.append("\(effortName) \(effort)") }
        parts.append(duration(minutes: Int((seconds / 60).rounded())))
        if let avgHr { parts.append(String(localized: "avg \(avgHr) bpm")) }
        return (String(localized: "Workout logged: \(sport)"), parts.joined(separator: " · "))
    }

    /// "42 min", "1 h", "1 h 8 min"; a session with no length to speak of never reads "0 min".
    static func duration(minutes: Int) -> String {
        if minutes <= 0 { return String(localized: "under a minute") }
        if minutes < 60 { return String(localized: "\(minutes) min") }
        if minutes % 60 == 0 { return String(localized: "\(minutes / 60) h") }
        return String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }
}
