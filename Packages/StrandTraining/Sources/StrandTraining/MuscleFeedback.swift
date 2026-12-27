import Foundation

// How a muscle took a session, and what that says about its sets (plan S2.1, decision G23).
//
// Three things steer the dose: how the muscle performed against its own last sessions, pain in the joint, and how
// hard the work felt. Pump and soreness are kept because lifters like to note them, and they are shown beside the
// rest, but no rule reads them: early on, muscle damage and the growth that follows are unrelated (Damas et al. 2016,
// doi 10.1113/JP272472), so a sore muscle is not a sign of a well-chosen dose.
//
// The thresholds and the size of a step are rules of thumb of this app, not findings.
//
// Analysis migration required: no. What the wearer answered, stored as they answered it; every figure is computed.

/// The wearer's answers about one muscle after one workout.
public struct MuscleSessionFeedback: Identifiable, Codable, Equatable, Sendable {
    public enum JointPain: String, Codable, CaseIterable, Sendable { case none, some, clear }
    public enum FeltLoad: String, Codable, CaseIterable, Sendable {
        case couldDoMore = "could_do_more"
        case right
        case hard
        case tooMuch = "too_much"
    }

    public let workoutId: UUID
    /// The training day, `yyyy-MM-dd`.
    public var day: String
    /// A group id of `MuscleFeedback.group(of:)`.
    public var muscleId: String
    /// The wearer's own word on the performance; nil leaves it to the logged sets.
    public var performance: MuscleFeedback.Performance?
    public var jointPain: JointPain?
    public var load: FeltLoad?
    /// 0 to 3, for the wearer's own notes only.
    public var pump: Int?
    public var soreness: Int?

    /// One answer per workout and muscle: answering again replaces it.
    public var id: String { "\(workoutId.uuidString)|\(muscleId)" }

    public init(workoutId: UUID, day: String, muscleId: String, performance: MuscleFeedback.Performance? = nil,
                jointPain: JointPain? = nil, load: FeltLoad? = nil, pump: Int? = nil, soreness: Int? = nil) {
        self.workoutId = workoutId
        self.day = day
        self.muscleId = muscleId
        self.performance = performance
        self.jointPain = jointPain
        self.load = load
        self.pump = pump.map { min(3, max(0, $0)) }
        self.soreness = soreness.map { min(3, max(0, $0)) }
    }

    public var isEmpty: Bool {
        performance == nil && jointPain == nil && load == nil && pump == nil && soreness == nil
    }
}

public enum MuscleFeedback {
    public enum Performance: String, Codable, CaseIterable, Sendable { case worse, same, better }

    /// What a session says about the muscle's dose.
    public enum Signal: String, Codable, Equatable, Sendable {
        /// Clear joint pain, or too much, or worse and hard at once.
        case tooMuch = "too_much"
        /// Not the moment for more.
        case hold
        /// Fine as it is.
        case fine
        /// The wearer had more in them.
        case room
    }

    /// The muscle whose sets are counted and asked about. The catalogue's finer parts (upper chest, outer quadriceps)
    /// belong to their muscle; anything unknown stays what it is.
    public static func group(of muscleId: String) -> String {
        switch muscleId {
        case "upper_chest", "lower_chest": return "chest"
        case "rhomboids", "lower_traps": return "upper_back"
        case "upper_traps": return "traps"
        case "upper_abs", "lower_abs", "obliques", "serratus": return "abdominals"
        case "inner_quadriceps", "outer_quadriceps": return "quadriceps"
        default: return muscleId
        }
    }

    /// The group an exercise is asked about: its main muscle only. Helpers get no question of their own.
    public static func group(of exercise: TrainingExercise?) -> String? {
        exercise?.primaryMuscleId.map(group(of:))
    }

    /// Joint pain and felt load outrank the bar: a personal best with a hurting shoulder is still a shoulder that
    /// needs less. Nothing answered and nothing measured is `fine`, never a reason to change anything.
    public static func signal(jointPain: MuscleSessionFeedback.JointPain?, load: MuscleSessionFeedback.FeltLoad?,
                              performance: Performance?) -> Signal {
        if jointPain == .clear || load == .tooMuch { return .tooMuch }
        if performance == .worse, load == .hard { return .tooMuch }
        if jointPain == .some || load == .hard || performance == .worse { return .hold }
        return load == .couldDoMore ? .room : .fine
    }

    /// The change in weekly sets one session's signal asks for, outside a rising block: at most one set, and never up
    /// without the wearer having said there was more in them.
    public static func step(for signal: Signal) -> Int {
        switch signal {
        case .tooMuch: return -1
        case .hold, .fine: return 0
        case .room: return 1
        }
    }

    // MARK: Performance from the log

    /// Within this share of the earlier sessions a lift counts as the same.
    public static let sameShare = 0.02
    /// How many earlier sessions of an exercise the newest one is read against.
    public static let comparedSessions = 3

    /// How a muscle's lifts went in `workout` against the same exercises' last sessions before it, by the best
    /// estimated one-rep max of each. The middle of the changes decides, so one odd exercise does not. Nil when no
    /// exercise of the muscle has an earlier session with weight and repetitions.
    public static func performance(of muscle: String, in workout: NativeWorkout, earlier: [NativeWorkout],
                                   exercises: [String: TrainingExercise]) -> Performance? {
        let before = earlier.filter { $0.startedAt < workout.startedAt && $0.id != workout.id }
            .sorted { $0.startedAt > $1.startedAt }
        let changes = workout.exercises.compactMap { entry -> Double? in
            guard group(of: exercises[entry.exerciseId]) == muscle, let now = best(entry.sets) else { return nil }
            let past = before.lazy.compactMap { $0.exercises.first { $0.exerciseId == entry.exerciseId } }
                .compactMap { best($0.sets) }.prefix(comparedSessions).sorted()
            guard !past.isEmpty else { return nil }
            return now / past[past.count / 2] - 1
        }.sorted()
        guard !changes.isEmpty else { return nil }
        let middle = changes[changes.count / 2]
        return middle > sameShare ? .better : middle < -sameShare ? .worse : .same
    }

    static func best(_ sets: [NativeWorkoutSet]) -> Double? {
        OneRepMaxRange.best(of: sets.filter { $0.isCompleted && $0.phase == .work && !$0.isClusterSegment }.compactMap {
            guard let weight = $0.weightKg, let reps = ProgressionReference.reps(of: $0) else { return nil }
            return (weight, reps)
        })?.middleKg
    }

    /// The muscles a finished workout is worth asking about, most sets first: at least two working sets for it.
    public static func toAsk(_ workout: NativeWorkout, exercises: [String: TrainingExercise]) -> [String] {
        var sets: [String: Int] = [:]
        for entry in workout.exercises {
            guard let muscle = group(of: exercises[entry.exerciseId]) else { continue }
            sets[muscle, default: 0] += entry.sets.filter { $0.isCompleted && $0.phase == .work && !$0.isClusterSegment }.count
        }
        return sets.filter { $0.value >= 2 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    /// One training day of a muscle as the rules read it: the logged performance with the wearer's answers over it.
    public struct Reading: Equatable, Sendable {
        public let day: String
        public let muscleId: String
        public let signal: Signal
        public init(day: String, muscleId: String, signal: Signal) {
            self.day = day; self.muscleId = muscleId; self.signal = signal
        }
    }

    /// Every muscle's readings from the logged workouts and the answers, oldest first. `day` turns a workout's start
    /// into its training day, given by the caller so the day is formed in one place.
    public static func readings(workouts: [NativeWorkout], answers: [MuscleSessionFeedback],
                                exercises: [String: TrainingExercise], since: String,
                                day: (NativeWorkout) -> String) -> [Reading] {
        let byId = Dictionary(answers.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let ordered = workouts.sorted { $0.startedAt < $1.startedAt }
        return ordered.flatMap { workout -> [Reading] in
            let key = day(workout)
            guard key >= since else { return [] }
            return toAsk(workout, exercises: exercises).map { muscle in
                let answer = byId["\(workout.id.uuidString)|\(muscle)"]
                let measured = performance(of: muscle, in: workout, earlier: ordered, exercises: exercises)
                return Reading(day: key, muscleId: muscle,
                               signal: signal(jointPain: answer?.jointPain, load: answer?.load,
                                              performance: answer?.performance ?? measured))
            }
        }
    }
}

/// One set more or less a week for a muscle, offered for a plan that does not run a rising block (plan S2.1).
public struct MuscleDoseOffer: Codable, Equatable, Sendable {
    public let id: String
    public let programId: UUID
    public let muscleId: String
    /// +1 or -1.
    public let sets: Int
    public let throughDay: String

    /// The newest reading speaks for less at once. More needs two sessions in a row that had room, because one good
    /// day is not a trend. Never past the range of `VolumeTargets`, never offered twice for the same session.
    public static func evaluate(programId: UUID, readings: [MuscleFeedback.Reading], weeklySets: [String: Int],
                                accepted: [String: Int], experience: TrainingExperience,
                                answered: Set<String>) -> [MuscleDoseOffer] {
        let range = VolumeTargets.range(experience)
        return Dictionary(grouping: readings, by: \.muscleId).sorted { $0.key < $1.key }.compactMap { muscle, all in
            guard let base = weeklySets[muscle], base > 0 else { return nil }
            let ordered = all.sorted { $0.day < $1.day }
            guard let last = ordered.last else { return nil }
            let step = MuscleFeedback.step(for: last.signal), now = base + (accepted[muscle] ?? 0)
            if step > 0 {
                guard ordered.count >= 2, ordered[ordered.count - 2].signal == .room, now < range.upperBound else { return nil }
            } else if step < 0 {
                guard now > 1 else { return nil }
            } else {
                return nil
            }
            let id = "dose:\(programId.uuidString):\(muscle):\(last.day)"
            guard !answered.contains(id) else { return nil }
            return MuscleDoseOffer(id: id, programId: programId, muscleId: muscle, sets: step, throughDay: last.day)
        }
    }
}
