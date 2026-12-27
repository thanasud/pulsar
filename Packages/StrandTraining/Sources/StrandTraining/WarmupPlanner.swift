import Foundation

/// One step of the wearer's own warm-up ramp: a share of the first working set and its repetitions.
public struct WarmupStep: Codable, Equatable, Sendable {
    /// 0.2 to 0.9 of the first working set's weight.
    public var share: Double
    public var reps: Int

    public init(share: Double, reps: Int) {
        self.share = share.isFinite ? min(0.9, max(0.2, share)) : 0.5
        self.reps = min(20, max(1, reps))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(share: try c.decode(Double.self, forKey: .share), reps: try c.decode(Int.self, forKey: .reps))
    }
}

/// The wearer's own warm-up ramp (plan S2.5, K6), one setting for every exercise that names no ramp itself.
public enum WarmupSteps {
    /// A JSON list of `WarmupStep`. Absent or empty: the app's own three steps (`standard`).
    public static let settingsKey = "training.warmupSteps"
    public static let maximumSteps = 6
    /// The ramp the app suggested before a wearer could set one: 35, 57.5 and 80 % for six repetitions each.
    public static let standard = [WarmupStep(share: 0.35, reps: 6), WarmupStep(share: 0.575, reps: 6),
                                  WarmupStep(share: 0.8, reps: 6)]

    public static func decode(_ raw: String?) -> [WarmupStep] {
        guard let raw, let data = raw.data(using: .utf8),
              let steps = try? JSONDecoder().decode([WarmupStep].self, from: data), !steps.isEmpty else { return standard }
        return tidied(steps)
    }

    public static func encode(_ steps: [WarmupStep]) -> String {
        (try? JSONEncoder().encode(tidied(steps))).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Lightest first and at most `maximumSteps`, so a ramp never steps down on its way to the working set.
    public static func tidied(_ steps: [WarmupStep]) -> [WarmupStep] {
        Array(steps.sorted { ($0.share, -$0.reps) < ($1.share, -$1.reps) }.prefix(maximumSteps))
    }
}

/// Builds conservative, editable warm-up ramps from a known first work-set load.
/// The result is a suggestion only: warm-ups never become inferred history or working volume.
public enum WarmupPlanner {
    public static func suggestedSets(firstWorkSetKg: Double?, mode: TrainingMeasurementMode,
                                     incrementKg: Double, count: Int = 3,
                                     reps: Int = 6) -> [RoutineSetPlan] {
        let requested = min(5, max(1, count))
        // The last ramp is deliberately below the work set. A warm-up must never turn into an
        // unplanned top set merely because a coarse equipment increment rounded it upward.
        let fractions: [Double] = requested == 1 ? [0.5]
            : (0..<requested).map { 0.35 + Double($0) * 0.45 / Double(requested - 1) }
        return ramp(firstWorkSetKg: firstWorkSetKg, mode: mode, incrementKg: incrementKg,
                    steps: fractions.map { ($0, max(1, reps)) }, loads: nil)
    }

    /// The ramp by the wearer's own steps. `loads` are the weights they own (`OwnedWeights`): each step takes the
    /// heaviest one that is not above its share. Steps that land on the same weight, which small working weights do,
    /// become one.
    public static func suggestedSets(firstWorkSetKg: Double?, mode: TrainingMeasurementMode, incrementKg: Double,
                                     steps: [WarmupStep], loads: [Double]? = nil) -> [RoutineSetPlan] {
        let sets = ramp(firstWorkSetKg: firstWorkSetKg, mode: mode, incrementKg: incrementKg,
                        steps: WarmupSteps.tidied(steps).map { ($0.share, $0.reps) }, loads: loads)
        return sets.enumerated().filter { index, set in
            index == 0 || sets[index - 1].targetWeightKg != set.targetWeightKg
        }.map(\.element)
    }

    private static func ramp(firstWorkSetKg: Double?, mode: TrainingMeasurementMode, incrementKg: Double,
                             steps: [(share: Double, reps: Int)], loads: [Double]?) -> [RoutineSetPlan] {
        // On an assisted movement the number is the help, and less of it is harder: a share of it would warm up with
        // sets heavier than the work.
        guard mode == .weightReps || mode == .weightedBodyweight,
              let work = firstWorkSetKg, work > 0 else { return [] }
        let step = max(0.1, incrementKg)
        return steps.compactMap { entry in
            let weight: Double
            if let loads {
                guard let owned = loads.filter({ $0 > 0 && $0 < work && $0 <= work * entry.share + 0.01 }).max()
                    ?? loads.filter({ $0 > 0 && $0 < work }).min() else { return nil }
                weight = owned
            } else {
                let rounded = floor(max(step, work * entry.share) / step) * step
                weight = min(rounded, max(0, work - step))
            }
            return RoutineSetPlan(phase: .warmup, targetWeightKg: weight, repsMin: entry.reps, repsMax: entry.reps)
        }
    }
}
