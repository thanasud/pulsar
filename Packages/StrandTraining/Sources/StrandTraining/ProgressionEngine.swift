import Foundation

public struct ProgressionSession: Codable, Equatable, Sendable {
    public let weightKg: Double?
    public let completedReps: [Int]
    public let targetReps: [Int]
    public let durationS: Int?
    public let targetDurationS: Int?
    public let workSetCount: Int
    /// Used only when a routine explicitly requests an effort target.
    public let efforts: [TrainingEffortRating]

    public init(weightKg: Double?, completedReps: [Int], targetReps: [Int],
                durationS: Int? = nil, targetDurationS: Int? = nil,
                workSetCount: Int? = nil, efforts: [TrainingEffortRating] = []) {
        self.weightKg = weightKg
        self.completedReps = completedReps
        self.targetReps = targetReps
        self.durationS = durationS
        self.targetDurationS = targetDurationS
        self.workSetCount = workSetCount ?? completedReps.count
        self.efforts = efforts
    }

    public var succeeded: Bool {
        if let durationS, let targetDurationS { return durationS >= targetDurationS }
        guard !targetReps.isEmpty, completedReps.count >= targetReps.count else { return false }
        return zip(completedReps, targetReps).allSatisfy(>=)
    }
}

public enum ProgressionReason: String, Codable, CaseIterable, Sendable {
    case disabled
    case firstSession = "first_session"
    case repeatTarget = "repeat_target"
    case successfulSession = "successful_session"
    case topOfRepRange = "top_of_rep_range"
    case exceptionalAMRAP = "exceptional_amrap"
    case stalledDeload = "stalled_deload"
    case addRepetition = "add_repetition"
    case addSet = "add_set"
    case addLoadOrVariation = "add_load_or_variation"
    case addTime = "add_time"
    /// The safety layer holds progression (Training Load plan Q67): the last session's target, never more.
    case heldBySafety = "held_by_safety"
    /// The light week after a break (Q28, Q73): fewer sets at the last weight.
    case lightWeek = "light_week"
    /// A date that matters (Q61): the last session was clearly easy, so the weight goes up two steps instead of one.
    case importantDate = "important_date"
    /// The week of a training-max wave: the weights are shares of the training max.
    case trainingMaxWeek = "training_max_week"
    /// The first week of a wave after the training max went up.
    case trainingMaxRaised = "training_max_raised"
    /// The first week of a wave after two waves fell short and the training max went down.
    case trainingMaxLowered = "training_max_lowered"
    /// A lighter week for this muscle in a plan whose sets rise (`VolumeRamp`).
    case lighterWeek = "lighter_week"
    /// The wearer took a lighter spell for this exercise (`ExerciseStall`).
    case exerciseEased = "exercise_eased"
    /// The wearer took an easier day (`StrengthDayOffer`).
    case easierDay = "easier_day"
}

public struct ProgressionPrescription: Codable, Equatable, Sendable {
    public let weightKg: Double?
    public let reps: Int?
    public let setCount: Int?
    public let durationS: Int?
    public let reason: ProgressionReason

    public init(weightKg: Double? = nil, reps: Int? = nil, setCount: Int? = nil,
                durationS: Int? = nil, reason: ProgressionReason) {
        self.weightKg = weightKg
        self.reps = reps
        self.setCount = setCount
        self.durationS = durationS
        self.reason = reason
    }
}

public enum TrainingProgressionEngine {
    /// The sets a triple progression adds before the weight goes up, unless the exercise says otherwise.
    public static let defaultExtraSets = 1

    /// The prescription once the safety layer and the light week after a break have had their say (Q28, Q67, Q73).
    /// Neither ever raises anything: the weight, the repetitions and the time stay at most where they were (a
    /// deload the engine chose still goes down); the light week also offers about 60 % of the sets, at least one.
    /// Without either the prescription is returned unchanged.
    public static func limited(_ p: ProgressionPrescription, hold: Bool, lightWeek: Bool,
                               currentWeightKg: Double?, currentReps: Int?, currentSets: Int?,
                               currentDurationS: Int?, reentrySetShare: Double = 0.6) -> ProgressionPrescription {
        guard hold || lightWeek else { return p }
        func atMost<T: Comparable>(_ next: T?, _ current: T?) -> T? {
            guard let current else { return next }
            guard let next else { return current }
            return min(next, current)
        }
        var sets = atMost(p.setCount, currentSets)
        if lightWeek, let current = currentSets {
            sets = max(1, Int((Double(current) * reentrySetShare).rounded(.up)))
        }
        return ProgressionPrescription(weightKg: atMost(p.weightKg, currentWeightKg),
                                       reps: atMost(p.reps, currentReps), setCount: sets,
                                       durationS: atMost(p.durationS, currentDurationS),
                                       reason: lightWeek ? .lightWeek : .heldBySafety)
    }

    /// Q61: a plan whose goal has a date that matters may move faster, but only where it is plainly safe to: when the
    /// engine already steps the weight up and every working set of the last session went at least two repetitions
    /// past its target, the step is doubled. Never on a hold, a light week or a deload (`limited` runs after this
    /// and still caps everything), never for time or repetition steps, never more than two increments.
    public static func accelerated(_ p: ProgressionPrescription, last: ProgressionSession?,
                                   configuration c: ProgressionConfiguration,
                                   currentWeightKg: Double?) -> ProgressionPrescription {
        guard [.successfulSession, .topOfRepRange].contains(p.reason),
              let weight = p.weightKg, let current = currentWeightKg, weight > current,
              let last, !last.targetReps.isEmpty, last.completedReps.count >= last.targetReps.count,
              // "Easy" is measured against the top of the rep range: in a double progression reaching the top is
              // the ordinary step up, so only two past the top (or past a higher target) counts as clearly easy.
              zip(last.completedReps, last.targetReps).allSatisfy({ $0 >= max($1, c.repsMax) + 2 }) else { return p }
        return ProgressionPrescription(weightKg: weight + c.weightIncrementKg, reps: p.reps, setCount: p.setCount,
                                       durationS: p.durationS, reason: .importantDate)
    }

    public static func next(configuration c: ProgressionConfiguration,
                            history: [ProgressionSession], mode: TrainingMeasurementMode,
                            currentWeightKg: Double? = nil, currentReps: Int? = nil,
                            currentSets: Int? = nil, currentDurationS: Int? = nil) -> ProgressionPrescription {
        guard c.policy != .off else {
            return .init(weightKg: currentWeightKg, reps: currentReps, setCount: currentSets,
                         durationS: currentDurationS, reason: .disabled)
        }
        guard let last = history.last else {
            return .init(weightKg: currentWeightKg, reps: currentReps, setCount: currentSets,
                         durationS: currentDurationS, reason: .firstSession)
        }

        // A repetition progression must never manufacture repetitions for a timed or distance set.
        if !mode.recordsRepetitions {
            let duration = currentDurationS ?? last.durationS
            if c.policy == .time, mode != .distanceWeight, let duration = last.durationS ?? currentDurationS {
                let success = succeeded(last, configuration: c)
                return .init(weightKg: currentWeightKg ?? last.weightKg, setCount: currentSets,
                    durationS: success ? duration + c.durationIncrementS : duration,
                    reason: success ? .addTime : .repeatTarget)
            }
            return .init(weightKg: currentWeightKg ?? last.weightKg, setCount: currentSets,
                durationS: duration, reason: .repeatTarget)
        }

        // A training max moves by its own wave; `TrainingMaxPlan` writes its sets (`StrengthDraftBuilder`).
        if c.policy == .trainingMax {
            return .init(weightKg: currentWeightKg, reps: currentReps, setCount: currentSets,
                         reason: c.trainingMax == nil ? .disabled : .trainingMaxWeek)
        }

        let failures = history.reversed().prefix { !succeeded($0, configuration: c) }.count
        if failures >= c.failuresBeforeDeload, let weight = last.weightKg ?? currentWeightKg {
            return .init(weightKg: min(weight, snap(weight * c.deloadFactor, step: c.weightIncrementKg)),
                         reps: c.repsMin, setCount: currentSets, reason: .stalledDeload)
        }

        if mode == .bodyweightReps {
            let reps = last.completedReps.min() ?? currentReps ?? c.repsMin
            let sets = max(1, last.workSetCount)
            guard succeeded(last, configuration: c) else {
                return .init(reps: reps, setCount: sets, reason: .repeatTarget)
            }
            if reps < c.repsMax {
                return .init(reps: reps + 1, setCount: sets, reason: .addRepetition)
            }
            if sets < c.bodyweightMaxSets {
                return .init(reps: c.repsMin, setCount: sets + 1, reason: .addSet)
            }
            return .init(reps: reps, setCount: sets, reason: .addLoadOrVariation)
        }

        switch c.policy {
        case .off, .trainingMax:
            return .init(reason: .disabled)
        case .tripleProgression:
            let reps = last.completedReps.min() ?? currentReps ?? c.repsMin
            let weight = last.weightKg ?? currentWeightKg
            // The planned number of sets is the base; the sets earned so far are read from the last session.
            let base = max(1, currentSets ?? last.workSetCount)
            let ceiling = base + (c.extraSets ?? defaultExtraSets)
            let sets = min(ceiling, max(base, last.workSetCount))
            guard succeeded(last, configuration: c), last.workSetCount >= base else {
                return .init(weightKg: weight, reps: max(c.repsMin, reps), setCount: sets, reason: .repeatTarget)
            }
            if reps < c.repsMax {
                return .init(weightKg: weight, reps: reps + 1, setCount: sets, reason: .addRepetition)
            }
            if sets < ceiling {
                return .init(weightKg: weight, reps: c.repsMin, setCount: sets + 1, reason: .addSet)
            }
            return .init(weightKg: weight.map { addingIncrement($0, increment: c.weightIncrementKg) },
                         reps: c.repsMin, setCount: base, reason: .topOfRepRange)
        case .time:
            let duration = last.durationS ?? currentDurationS ?? 0
            return succeeded(last, configuration: c)
                ? .init(durationS: duration + c.durationIncrementS, reason: .addTime)
                : .init(durationS: duration, reason: .repeatTarget)
        case .linear:
            let weight = last.weightKg ?? currentWeightKg
            return succeeded(last, configuration: c)
                ? .init(weightKg: weight.map { addingIncrement($0, increment: c.weightIncrementKg) },
                        reps: currentReps, setCount: currentSets, reason: .successfulSession)
                : .init(weightKg: weight, reps: currentReps, setCount: currentSets, reason: .repeatTarget)
        case .doubleProgression:
            let reps = last.completedReps.min() ?? currentReps ?? c.repsMin
            let weight = last.weightKg ?? currentWeightKg
            guard succeeded(last, configuration: c) else {
                return .init(weightKg: weight, reps: max(c.repsMin, reps), setCount: currentSets,
                             reason: .repeatTarget)
            }
            if reps >= c.repsMax {
                return .init(weightKg: weight.map { addingIncrement($0, increment: c.weightIncrementKg) },
                             reps: c.repsMin, setCount: currentSets, reason: .topOfRepRange)
            }
            return .init(weightKg: weight, reps: reps + 1, setCount: currentSets,
                         reason: .addRepetition)
        case .greyskullLP:
            let weight = last.weightKg ?? currentWeightKg
            guard succeeded(last, configuration: c) else {
                return .init(weightKg: weight, reps: currentReps, setCount: currentSets,
                             reason: .repeatTarget)
            }
            let amrap = last.completedReps.last ?? 0
            let target = last.targetReps.last ?? c.repsMin
            let multiplier = amrap >= target + 5 ? 2.0 : 1.0
            return .init(weightKg: weight.map {
                addingIncrement($0, increment: c.weightIncrementKg * multiplier)
            }, reps: currentReps, setCount: currentSets,
                         reason: multiplier > 1 ? .exceptionalAMRAP : .successfulSession)
        }
    }

    public static func snap(_ value: Double, step: Double) -> Double {
        guard value.isFinite, step.isFinite, step > 0 else { return value }
        return max(0, (value / step).rounded() * step)
    }

    /// Preserve the actual offset of a machine or improvised load instead of rounding it to a grid the
    /// athlete did not use.
    public static func addingIncrement(_ weight: Double, increment: Double) -> Double {
        guard weight.isFinite, increment.isFinite, increment > 0 else { return weight }
        return max(0, weight + increment)
    }

    public static func succeeded(_ session: ProgressionSession,
                                 configuration: ProgressionConfiguration) -> Bool {
        guard session.succeeded else { return false }
        guard let target = configuration.targetEffort else { return true }
        let matching = session.efforts.filter { $0.scale == target.scale }
        guard !matching.isEmpty else { return true }
        switch target.scale {
        case .rpe: return matching.allSatisfy { $0.value <= target.value }
        case .rir: return matching.allSatisfy { $0.value >= target.value }
        }
    }
}

/// The one figure per measure the progression engine reasons about for an exercise: its heaviest working
/// set, its fewest repetitions and its longest duration. Starting a session reads it once, hands it to
/// `TrainingProgressionEngine.next` and then to `apply`, so both see the same reference.
public struct ProgressionReference: Equatable, Sendable {
    public let weightKg: Double?
    public let reps: Int?
    public let durationS: Int?

    public init(workingSets sets: [NativeWorkoutSet]) {
        let work = sets.filter { $0.phase == .work }
        weightKg = work.compactMap(\.weightKg).max()
        reps = work.compactMap(ProgressionReference.reps(of:)).min()
        durationS = work.compactMap(\.durationS).max()
    }

    /// Repetitions a set counts as: its own figure, else the weaker side of a unilateral set.
    public static func reps(of set: NativeWorkoutSet) -> Int? {
        if let reps = set.reps { return reps }
        if let left = set.leftReps, let right = set.rightReps { return min(left, right) }
        return set.leftReps ?? set.rightReps
    }
}

extension TrainingProgressionEngine {
    /// Writes a prescription into an exercise's working sets.
    ///
    /// The engine prescribes one figure per exercise, measured against `reference`. Each working set
    /// therefore MOVES by the step between the reference and the prescription instead of being set to it,
    /// so a pyramid (80, 95, 105 kg) or a back-off set keeps its shape and a prescription that changes
    /// nothing (progression off, a first session) leaves every set as planned. Writing the prescription
    /// into every set turned a planned pyramid into three sets at the heaviest weight. A set without a
    /// figure of its own takes the prescription as it is.
    public static func apply(_ prescription: ProgressionPrescription, reference: ProgressionReference,
                             to sets: inout [NativeWorkoutSet], unilateral: Bool) {
        for index in sets.indices where sets[index].phase == .work {
            if let weight = prescription.weightKg {
                sets[index].weightKg = shifted(sets[index].weightKg, from: reference.weightKg, to: weight)
            }
            if let reps = prescription.reps {
                if unilateral {
                    let shared = sets[index].reps
                    sets[index].leftReps = shifted(sets[index].leftReps ?? shared, from: reference.reps, to: reps)
                    sets[index].rightReps = shifted(sets[index].rightReps ?? shared, from: reference.reps, to: reps)
                    sets[index].reps = nil
                } else {
                    sets[index].reps = shifted(sets[index].reps, from: reference.reps, to: reps)
                }
            }
            if let duration = prescription.durationS {
                sets[index].durationS = shifted(sets[index].durationS, from: reference.durationS, to: duration)
            }
        }
    }

    private static func shifted(_ value: Double?, from reference: Double?, to target: Double) -> Double {
        guard let value, let reference else { return target }
        return max(0, value + (target - reference))
    }

    private static func shifted(_ value: Int?, from reference: Int?, to target: Int) -> Int {
        guard let value, let reference else { return target }
        return max(0, value + (target - reference))
    }
}
