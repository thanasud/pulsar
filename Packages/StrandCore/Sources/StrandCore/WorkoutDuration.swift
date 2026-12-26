import Foundation

/// Single rounding rule for displayed workout lengths across summary, RPE, header and history.
/// Training-load arithmetic keeps exact floating-point seconds and minutes.
public enum WorkoutDuration {
    /// Whole minutes shown for a session's active duration: rounded to the nearest minute, at least 1.
    public static func displayedMinutes(seconds: Double) -> Int {
        max(1, Int((seconds / 60).rounded()))
    }
}
