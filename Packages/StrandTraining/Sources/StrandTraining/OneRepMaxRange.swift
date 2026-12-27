import Foundation

/// An estimated one-rep max as a range instead of one false-precise number (plan S2.5, K3).
///
/// The middle is Epley, the one estimate the rest of the app shows, so no second number appears beside it. The ends
/// are the lowest and the highest of six common equations (Epley, Brzycki, Lombardi, Mayhew et al., O'Conner et al.,
/// Wathen) for the same set. They agree closely for few repetitions and drift apart after about ten, which is exactly
/// when an estimate means little; LeSuer et al. 1997 (doi 10.1519/00124278-199711000-00001) compared such equations
/// with tested maxima in the bench press, squat and deadlift. The spread is how far the equations differ, not a confidence interval, and no screen may call it one.
///
/// Analysis migration required: no. Computed for display from a logged set.
public struct OneRepMaxRange: Codable, Equatable, Sendable {
    public let lowKg: Double
    public let middleKg: Double
    public let highKg: Double
    /// The set had more repetitions than the equations are good for: show the range as rough.
    public let isRough: Bool

    /// Above this many repetitions the estimate is rough.
    public static let roughAbove = 10
    /// Above this many repetitions nothing is estimated, the same limit as the app's one estimate.
    public static let maximumReps = 12

    /// The range for one set, nil without a weight or outside 1 to `maximumReps`. One repetition is its own maximum.
    public init?(weightKg: Double, reps: Int) {
        guard weightKg.isFinite, weightKg > 0, (1...Self.maximumReps).contains(reps) else { return nil }
        guard reps > 1 else {
            lowKg = weightKg; middleKg = weightKg; highKg = weightKg; isRough = false
            return
        }
        let r = Double(reps)
        let all = [
            weightKg * (1 + r / 30),
            weightKg * 36 / (37 - r),
            weightKg * pow(r, 0.10),
            weightKg / (0.522 + 0.419 * exp(-0.055 * r)),
            weightKg * (1 + 0.025 * r),
            weightKg / (0.4880 + 0.538 * exp(-0.075 * r)),
        ]
        middleKg = all[0]
        lowKg = Swift.max(weightKg, all.min()!)
        highKg = all.max()!
        isRough = reps > Self.roughAbove
    }

    /// The range of a session's best set: the one with the highest middle, the fewer repetitions on a tie because
    /// that estimate is the tighter one.
    public static func best(of sets: [(weightKg: Double, reps: Int)]) -> OneRepMaxRange? {
        sets.sorted { $0.reps < $1.reps }.compactMap { OneRepMaxRange(weightKg: $0.weightKg, reps: $0.reps) }
            .reduce(nil) { best, next in
                guard let best else { return next }
                return next.middleKg > best.middleKg ? next : best
            }
    }
}
