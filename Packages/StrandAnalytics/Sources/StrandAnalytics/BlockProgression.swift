import Foundation
import WhoopStore

// BlockProgression.swift — progression for lifters past linear gains (Training Load plan §9.3 Paket 2, Q20, Q75;
// release B). Beginners keep `TrainingProgressionEngine` (a step each session, double progression after two
// missed sessions).
//
//   - Advanced: double progression with a reps-in-reserve target that falls across the block, from 3 in its first
//     week to 1 in its last (NOOP's own spread of the usual 3-to-0 range, stopping short of failure).
//   - Expert: the load comes from the estimated one-rep max for the target reps at the target reps in reserve.
//     The estimate is Epley's (`LiftMetrics.estimatedOneRepMaxKg`) over the reps the set could have done
//     (reps + reps in reserve), within its 12-rep ceiling, so the app keeps one formula.
//   - A lighter week only when needed (Q20, Q75), never a pause: performance below the lifter's own noise over at
//     least three sessions, or two weeks of an effort one point higher at the same weight. A drop in a calorie
//     deficit is not a reason on its own, since losing weight costs some strength expectedly (Training Load plan
//     §8); there only the effort creep counts. The lighter week keeps 55 % of the sets (40 to 50 % fewer, Q20).

public enum BlockProgression {

    // MARK: Reps in reserve across a block

    public static let firstWeekRIR = 3
    public static let lastWeekRIR = 1

    /// The reps-in-reserve target for `week` (1-based) of a block of `blockWeeks`.
    public static func targetRIR(week: Int, blockWeeks: Int) -> Int {
        guard blockWeeks > 1 else { return lastWeekRIR }
        let w = min(max(week, 1), blockWeeks)
        let share = Double(w - 1) / Double(blockWeeks - 1)
        return Int((Double(firstWeekRIR) - share * Double(firstWeekRIR - lastWeekRIR)).rounded())
    }

    // MARK: Load from the estimated maximum

    /// The estimated one-rep max of a set, counting the reps it had in reserve. Nil past the formula's ceiling.
    public static func estimatedMax(weightKg: Double, reps: Int, rir: Int) -> Double? {
        LiftMetrics.estimatedOneRepMaxKg(weightKg: weightKg, reps: reps + max(0, rir))
    }

    /// The load for `reps` at `rir` from an estimated maximum, snapped down to the plate step.
    public static func load(estimatedMaxKg: Double, reps: Int, rir: Int, stepKg: Double) -> Double? {
        let total = reps + max(0, rir)
        guard estimatedMaxKg > 0, total > 0, total <= LiftMetrics.oneRepMaxRepCeiling, stepKg > 0 else { return nil }
        let raw = total == 1 ? estimatedMaxKg : estimatedMaxKg / (1 + Double(total) / 30)
        return (raw / stepKg).rounded(.down) * stepKg
    }

    // MARK: A lighter week only when needed

    /// One session of a main lift: its best estimated maximum, its effort (RPE) and its working weight.
    public struct Session: Equatable, Sendable {
        public let day: String
        public let estimatedMaxKg: Double
        public let rpe: Double?
        public let weightKg: Double

        public init(day: String, estimatedMaxKg: Double, rpe: Double?, weightKg: Double) {
            self.day = day; self.estimatedMaxKg = estimatedMaxKg; self.rpe = rpe; self.weightKg = weightKg
        }
    }

    public enum DeloadReason: String, Codable, Equatable, Sendable {
        /// Below the lifter's own noise for three sessions in a row.
        case performanceDrop
        /// Two weeks with the effort a point higher at the same weight.
        case effortCreep
    }

    public static let dropSessions = 3
    public static let deloadSetShare = 0.55

    /// The lifter's own session-to-session noise: the median absolute change between consecutive estimates.
    public static func noise(_ sessions: [Session]) -> Double {
        let steps = zip(sessions, sessions.dropFirst()).map { abs($1.estimatedMaxKg - $0.estimatedMaxKg) }.sorted()
        guard !steps.isEmpty else { return 0 }
        let mid = steps.count / 2
        return steps.count % 2 == 0 ? (steps[mid - 1] + steps[mid]) / 2 : steps[mid]
    }

    /// Whether the lift needs a lighter week now, and why (sessions oldest first).
    public static func deload(_ sessions: [Session], inDeficit: Bool) -> DeloadReason? {
        if !inDeficit, sessions.count >= dropSessions + 3 {
            let recent = sessions.suffix(dropSessions)
            let before = sessions.dropLast(dropSessions)
            let best = before.suffix(4).map(\.estimatedMaxKg).max() ?? 0
            let n = noise(Array(before))
            if n > 0, recent.allSatisfy({ $0.estimatedMaxKg < best - n }) { return .performanceDrop }
        }
        // Effort creep: at the newest weight, the sessions of the last two weeks all rate a point above the
        // first rating at that weight, the first and last of them at least a week apart.
        guard let last = sessions.last, let lastNumber = dayNumber(last.day) else { return nil }
        let same = sessions.filter { abs($0.weightKg - last.weightKg) < 0.01 && $0.rpe != nil }
        guard let first = same.first, let firstRPE = first.rpe else { return nil }
        let window = same.filter { s in dayNumber(s.day).map { lastNumber - $0 <= 14 } ?? false }
            .filter { $0 != first }
        guard window.count >= 2, let start = dayNumber(window.first!.day), lastNumber - start >= 7,
              window.allSatisfy({ ($0.rpe ?? 0) >= firstRPE + 1 }) else { return nil }
        return .effortCreep
    }

    /// The lighter week's sets: 55 % of them, at least one.
    public static func deloadSets(_ sets: Int) -> Int { max(1, Int((Double(sets) * deloadSetShare).rounded())) }

    private static func dayNumber(_ day: String) -> Int? {
        let p = DayKeyNumbers.of(day)
        guard p.count == 3 else { return nil }
        var c = DateComponents(); c.year = p[0]; c.month = p[1]; c.day = p[2]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c).map { Int($0.timeIntervalSince1970 / 86_400) }
    }
}
