import Foundation

// Volume that rises inside a block (plan S2.2, K9).
//
// Switched on per plan. Every week a muscle that coped gets one hard set more, up to the upper bound for the wearer's
// experience (`VolumeTargets`). After a week at that bound, or after two bad signals, the next week is a lighter one
// for that muscle: about half the sets at the same weights. Then it starts again from the plan's own sets. When at
// least half of the plan's muscles are due, the whole plan takes the lighter week together.
//
// What is known and what is not: adding sets every two weeks brought more strength than a constant number in trained
// men and women, while more growth stayed unclear (Enes et al. 2023, doi 10.1249/MSS.0000000000003317; Enes et al.
// 2025, doi 10.1080/02640414.2025.2459003). A lighter week taken without a reason did not help growth and cost a
// little strength (Coleman et al. 2024, doi 10.7717/peerj.16777), which is why it waits for the bound or for signals
// here instead of coming by the calendar. One set a week, the two signals and the half are this app's rules of thumb.
//
// Nothing is stored about the position: the weeks are read again from the block's start and the logged sessions, so a
// workout added or corrected later corrects the dose. The stored routine never changes.
//
// Analysis migration required: no. A prescription computed from logged sets and answers.

/// The setting on a plan's block. Its absence is the behaviour every block had before.
public struct VolumeRampPlan: Codable, Equatable, Sendable {
    public var experience: TrainingExperience
    public init(experience: TrainingExperience) { self.experience = experience }
}

public enum VolumeRamp {
    public enum Reason: String, Codable, Equatable, Sendable {
        /// The plan's own sets: the first week, or the first after a lighter one.
        case start
        case rising
        /// The last week gave no reason to add.
        case held
        /// One bad signal: a set less.
        case reduced
        case lighterAtUpperBound = "lighter_at_upper_bound"
        case lighterAfterSignals = "lighter_after_signals"
        /// The muscle rests with the others, or the block has a lighter week here anyway.
        case lighterWithPlan = "lighter_with_plan"

        public var isLighter: Bool {
            self == .lighterAtUpperBound || self == .lighterAfterSignals || self == .lighterWithPlan
        }
    }

    public struct Dose: Codable, Equatable, Sendable {
        public let muscleId: String
        /// Weekly hard sets of the plan and of this week.
        public let baseSets: Int
        public let sets: Int
        public let reason: Reason
        public var isLighter: Bool { reason.isLighter }
    }

    public struct Week: Codable, Equatable, Sendable {
        public let week: Int
        public let doses: [Dose]
        /// The whole plan takes the lighter week.
        public let isLighter: Bool

        public func dose(_ muscleId: String) -> Dose? { doses.first { $0.muscleId == muscleId } }
    }

    /// Bad signals that end a rise: this many in one week, or one in each of two weeks running.
    public static let badSignals = 2
    /// A lighter week keeps this share of a muscle's sets.
    public static let lighterShare = StudioConstants.deloadSetShare

    /// This week's doses. `baseSets` are the plan's weekly working sets per muscle, `readings` every training day since
    /// the block started. Nil without a running block or without the setting.
    public static func week(block: TrainingProgramBlock?, today: String, baseSets: [String: Int],
                            readings: [MuscleFeedback.Reading]) -> Week? {
        guard let block, let ramp = block.volumeRamp, let start = block.startedOn,
              let state = TrainingBlockState.resolve(block: block, today: today), !state.isFinished else { return nil }
        let muscles = baseSets.filter { $0.value > 0 }.keys.sorted()
        guard !muscles.isEmpty else { return nil }
        let upper = VolumeTargets.range(ramp.experience).upperBound
        var byWeek: [Int: [String: [MuscleFeedback.Signal]]] = [:]
        for reading in readings {
            guard let gap = TrainingBlockState.dayDifference(from: start, to: reading.day), gap >= 0 else { continue }
            byWeek[gap / 7 + 1, default: [:]][reading.muscleId, default: []].append(reading.signal)
        }

        var added = Dictionary(uniqueKeysWithValues: muscles.map { ($0, 0) })
        var reasons = Dictionary(uniqueKeysWithValues: muscles.map { ($0, Reason.start) })
        var badLastWeek = Set<String>()
        var planLighter = false
        func applyBlockWeek(_ week: Int) {
            guard TrainingBlockState.isDeloadWeek(week, block: block) else { return }
            for muscle in muscles where !(reasons[muscle]!.isLighter) { reasons[muscle] = .lighterWithPlan }
            planLighter = true
        }
        applyBlockWeek(1)
        for week in 1..<max(1, state.week) {
            var next: [String: Reason] = [:]
            var badNow = Set<String>()
            for muscle in muscles {
                if reasons[muscle]!.isLighter { added[muscle] = 0; next[muscle] = .start; continue }
                let signals = byWeek[week]?[muscle] ?? []
                let bad = signals.filter { $0 == .tooMuch }.count
                if bad > 0 { badNow.insert(muscle) }
                let base = baseSets[muscle]!, now = base + added[muscle]!
                if bad >= badSignals || (bad > 0 && badLastWeek.contains(muscle)) {
                    next[muscle] = .lighterAfterSignals
                } else if bad > 0 {
                    if now > 1 { added[muscle]! -= 1 }
                    next[muscle] = .reduced
                } else if signals.isEmpty || signals.contains(.hold) {
                    next[muscle] = .held
                } else if now < upper {
                    added[muscle]! += 1
                    next[muscle] = .rising
                } else {
                    // At the bound. A muscle the plan already trains there has not risen to it, so it just stays.
                    next[muscle] = added[muscle]! > 0 ? .lighterAtUpperBound : .held
                }
            }
            // A muscle taken lighter clears its own record; the plan takes the week together when half are due.
            badLastWeek = badNow.filter { !(next[$0]!.isLighter) }
            planLighter = next.values.filter(\.isLighter).count * 2 >= muscles.count
            if planLighter { for muscle in muscles where !(next[muscle]!.isLighter) { next[muscle] = .lighterWithPlan } }
            reasons = next
            applyBlockWeek(week + 1)
        }
        let doses = muscles.map { muscle -> Dose in
            let base = baseSets[muscle]!, reason = reasons[muscle]!
            let sets = reason.isLighter ? lighter(base) : base + added[muscle]!
            return Dose(muscleId: muscle, baseSets: base, sets: sets, reason: reason)
        }
        return Week(week: state.week, doses: doses, isLighter: planLighter)
    }

    static func lighter(_ sets: Int) -> Int { max(1, Int((Double(sets) * lighterShare).rounded())) }

    // MARK: From weekly sets to a session

    /// One exercise of a plan's week: the routine line, its muscle, its working sets and how often the week holds it.
    public struct Slot: Equatable, Sendable {
        public let lineId: UUID
        public let muscleId: String
        public let sets: Int
        public let perWeek: Int
        public init(lineId: UUID, muscleId: String, sets: Int, perWeek: Int) {
            self.lineId = lineId; self.muscleId = muscleId; self.sets = sets; self.perWeek = perWeek
        }
    }

    /// Working sets an exercise is never raised above, so more volume means more exercises having a little more and
    /// not one endless one.
    public static let maximumSetsPerExercise = 6

    public static func slots(routines: [TrainingRoutine], schedule: [TrainingWeekday: [UUID]],
                             exercises: [String: TrainingExercise]) -> [Slot] {
        let times = schedule.values.flatMap { $0 }.reduce(into: [UUID: Int]()) { $0[$1, default: 0] += 1 }
        return TrainingProgramEditing.inWeekOrder(routines, schedule: schedule).flatMap { routine in
            routine.exercises.compactMap { line in
                let sets = line.sets.filter { $0.phase == .work }.count
                guard sets > 0, let muscle = MuscleFeedback.group(of: exercises[line.exerciseId]) else { return nil }
                return Slot(lineId: line.id, muscleId: muscle, sets: sets, perWeek: max(1, times[routine.id] ?? 1))
            }
        }
    }

    /// The plan's weekly working sets per muscle.
    public static func weeklySets(_ slots: [Slot]) -> [String: Int] {
        slots.reduce(into: [:]) { $0[$1.muscleId, default: 0] += $1.sets * $1.perWeek }
    }

    /// The working sets every exercise has this week. A change of `delta` weekly sets goes one set at a time to the
    /// exercise that is furthest from its limit. On a tie the week's first exercise gains and its last one gives, which
    /// spares the lift a session opens with; the same week always reads the same.
    /// A set on an exercise done twice a week counts twice; what does not divide stays out rather than overshoots.
    public static func sets(_ slots: [Slot], deltas: [String: Int]) -> [UUID: Int] {
        var result = Dictionary(slots.map { ($0.lineId, $0.sets) }, uniquingKeysWith: { first, _ in first })
        for (muscle, delta) in deltas where delta != 0 {
            let mine = slots.filter { $0.muscleId == muscle }
            var left = abs(delta)
            while left > 0 {
                let open = mine.filter { slot in
                    let now = result[slot.lineId]!
                    return slot.perWeek <= left && (delta > 0 ? now < maximumSetsPerExercise : now > 1)
                }
                let pick = delta > 0 ? open.min { result[$0.lineId]! < result[$1.lineId]! }
                    : open.reversed().max { result[$0.lineId]! < result[$1.lineId]! }
                guard let pick else { break }
                result[pick.lineId]! += delta > 0 ? 1 : -1
                left -= pick.perWeek
            }
        }
        return result
    }

    /// The working sets every exercise has in `week`: lighter muscles keep their share of each exercise.
    public static func sets(_ slots: [Slot], week: Week) -> [UUID: Int] {
        var result = sets(slots, deltas: Dictionary(uniqueKeysWithValues: week.doses.map {
            ($0.muscleId, $0.isLighter ? 0 : $0.sets - $0.baseSets)
        }))
        for slot in slots where week.dose(slot.muscleId)?.isLighter == true { result[slot.lineId] = lighter(slot.sets) }
        return result
    }
}

extension NativeWorkoutEngine {
    /// Takes `count` open working sets out of an exercise for an easier day: the lightest first, among equals the last,
    /// with the drop or rest-pause rows hanging off them. The heaviest set stays, because it is the one the progression
    /// reads: a wave of a training max would count as failed without it. Less help is harder on an assisted movement.
    public static func dropLightestSets(_ count: Int, ofExerciseAt e: Int, in draft: inout WorkoutDraft) {
        guard count > 0, draft.exercises.indices.contains(e) else { return }
        let sign = draft.exercises[e].equipmentSnapshot?.loadSemantics == .assistance ? -1.0 : 1.0
        let open = draft.exercises[e].sets.filter { $0.phase == .work && !$0.isCompleted && !$0.isClusterSegment }
        let dropped = Set(open.enumerated().map { (load: sign * ($0.element.weightKg ?? 0), at: $0.offset, id: $0.element.id) }
            .sorted { ($0.load, -$0.at) < ($1.load, -$1.at) }.prefix(count).map(\.id))
        draft.exercises[e].sets.removeAll { dropped.contains($0.id) || ($0.parentSetId.map(dropped.contains) ?? false) }
        for i in draft.exercises[e].sets.indices { draft.exercises[e].sets[i].index = i }
    }

    /// Gives an exercise `count` working sets: the last open ones go, with the drop or rest-pause rows hanging off
    /// them, or copies of the last working set are added. Completed sets are never removed, and one always stays.
    public static func setWorkSetCount(_ count: Int, ofExerciseAt e: Int, in draft: inout WorkoutDraft) {
        guard draft.exercises.indices.contains(e) else { return }
        let work = draft.exercises[e].sets.filter { $0.phase == .work && !$0.isClusterSegment }
        let wanted = max(1, count)
        if work.count > wanted {
            let dropped = Set(work.filter { !$0.isCompleted }.suffix(work.count - wanted).map(\.id))
            draft.exercises[e].sets.removeAll {
                dropped.contains($0.id) || ($0.parentSetId.map(dropped.contains) ?? false)
            }
        } else if let last = work.last {
            for _ in 0..<(wanted - work.count) {
                draft.exercises[e].sets.append(NativeWorkoutSet(
                    index: 0, intensifier: last.intensifier == .amrap ? .none : last.intensifier,
                    weightKg: last.weightKg, reps: last.reps, leftReps: last.leftReps, rightReps: last.rightReps,
                    targetDurationS: last.targetDurationS, durationS: last.durationS, distanceM: last.distanceM,
                    holdPerRepS: last.holdPerRepS))
            }
        }
        for i in draft.exercises[e].sets.indices { draft.exercises[e].sets[i].index = i }
    }
}
