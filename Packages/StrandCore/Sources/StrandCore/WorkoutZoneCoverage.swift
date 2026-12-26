import Foundation

/// Summarizes how much of a session's active time is covered by the five HR zone minutes.
/// Bar widths remain shares of the five zones only; uncovered time is reported honestly alongside.
public struct WorkoutZoneCoverage: Equatable, Sendable {
    /// Minutes spent in zones 1 through 5.
    public let inZoneMinutes: Double
    /// Session active duration in minutes.
    public let sessionMinutes: Double
    /// Uncovered minutes (`max(0, sessionMinutes - inZoneMinutes)`).
    public let uncoveredMinutes: Double
    /// Whole minutes shown for the measured portion, matching `WorkoutDuration`.
    public let measuredDisplayMinutes: Int
    /// Whole minutes shown for the session, matching `WorkoutDuration`.
    public let sessionDisplayMinutes: Int
    /// True when more than 2 minutes of the session are not covered by zones 1–5.
    public let hasUncoveredGap: Bool
    /// True when there was heart rate recorded and more than 2 minutes fall outside zones 1–5.
    public let showBelowZone1: Bool

    public static let gapThresholdMinutes: Double = 2.0

    public static func evaluate(
        zoneMinutes: [Double],
        sessionSeconds: Double,
        hasHeartRate: Bool
    ) -> WorkoutZoneCoverage? {
        guard zoneMinutes.count == 5 else { return nil }
        let inZones = zoneMinutes.reduce(0, +)
        guard inZones > 0 else { return nil }
        let sessionMin = max(0, sessionSeconds / 60.0)
        let uncovered = max(0, sessionMin - inZones)
        let hasGap = uncovered > gapThresholdMinutes
        return WorkoutZoneCoverage(
            inZoneMinutes: inZones,
            sessionMinutes: sessionMin,
            uncoveredMinutes: uncovered,
            measuredDisplayMinutes: WorkoutDuration.displayedMinutes(seconds: inZones * 60.0),
            sessionDisplayMinutes: WorkoutDuration.displayedMinutes(seconds: sessionSeconds),
            hasUncoveredGap: hasGap,
            showBelowZone1: hasHeartRate && hasGap
        )
    }

    /// Fraction of the five-zone total for each zone index (0..<5).
    /// Widths are always shares of the five zones only, never stretched to session length.
    public static func fiveZoneShares(_ zoneMinutes: [Double]) -> [Double] {
        guard zoneMinutes.count == 5 else { return [] }
        let total = zoneMinutes.reduce(0, +)
        guard total > 0 else { return Array(repeating: 0, count: 5) }
        return zoneMinutes.map { max(0, $0 / total) }
    }
}
