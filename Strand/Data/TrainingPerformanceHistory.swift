import Foundation
import StrandAnalytics
import StrandTraining
import WhoopStore

/// Earlier performances of one NOOP exercise across every detailed source, used for "last time",
/// prefills and progression. Native sessions match by `ExerciseIdentity.historyKey`, so a lift logged under NOOP's own id and
/// under the ExerciseDB id of the same exercise is one history. Imported sessions come from
/// `resolvedStrengthHistory` and match only through the same reviewed anatomy id, so an unmapped or
/// differently mapped import never lends its numbers to another lift. A native session that the
/// resolved history also lists is read from the native log only, so nothing counts twice.
struct TrainingPerformanceHistory: Sendable {
    struct PerformedSet: Equatable, Sendable {
        var isWarmup: Bool
        var weightKg: Double?
        var reps: Int?
        var leftReps: Int?
        var rightReps: Int?
        var durationS: Int?
        var distanceM: Double?
        var effort: TrainingEffortRating?
        /// A drop or rest-pause segment of the set before it. It has no set number of its own, so the
        /// previous column skips it when it lines last session's sets up with this one's.
        var isSegment: Bool = false

        var completedReps: Int? {
            if let reps { return reps }
            if let leftReps, let rightReps { return min(leftReps, rightReps) }
            return leftReps ?? rightReps
        }
    }

    struct Entry: Equatable, Sendable {
        let startTs: Int
        let isNative: Bool
        let sets: [PerformedSet]

        var workingSets: [PerformedSet] { sets.filter { !$0.isWarmup } }

        /// The working set that took a given number (`NativeWorkoutEngine.workingSetNumber`), or nil.
        func workingSet(number: Int) -> PerformedSet? {
            let numbered = sets.filter { !$0.isWarmup && !$0.isSegment }
            return numbered.indices.contains(number - 1) ? numbered[number - 1] : nil
        }
    }

    static let empty = TrainingPerformanceHistory(
        native: [], resolved: .init(sessions: [], workouts: [], templates: [:]), exercises: [])

    private let nativeByIdentity: [String: [Entry]]
    private let importedByAnatomy: [String: [Entry]]
    private let anatomyByExercise: [String: String]
    private let identityByExercise: [String: String]

    init(native: [NativeWorkout], resolved: ResolvedStrengthHistory, exercises: [TrainingExercise]) {
        var identity: [String: String] = [:]
        for exercise in exercises { identity[exercise.id] = ExerciseIdentity.historyKey(exercise) }
        var nativeEntries: [String: [Entry]] = [:]
        for workout in native {
            for exercise in workout.exercises {
                let sets = exercise.sets.filter(\.isCompleted).map(PerformedSet.init)
                guard !sets.isEmpty else { continue }
                nativeEntries[identity[exercise.exerciseId] ?? exercise.exerciseId, default: []]
                    .append(.init(startTs: workout.startedAt, isNative: true, sets: sets))
            }
        }
        var imported: [String: [Entry]] = [:]
        for session in resolved.sessions where session.workout.source != .noopNative {
            for exercise in session.exercises {
                guard let anatomyId = exercise.anatomy?.id else { continue }
                let sets = exercise.source.sets.map(PerformedSet.init)
                guard !sets.isEmpty else { continue }
                imported[anatomyId, default: []]
                    .append(.init(startTs: session.startTs, isNative: false, sets: sets))
            }
        }
        var anatomy: [String: String] = [:]
        for exercise in exercises {
            if let id = TrainingMuscleProjection.anatomy(for: exercise)?.id { anatomy[exercise.id] = id }
        }
        nativeByIdentity = nativeEntries
        identityByExercise = identity
        importedByAnatomy = imported
        anatomyByExercise = anatomy
    }

    /// Every earlier performance of the exercise, oldest first.
    func entries(for exerciseId: String) -> [Entry] {
        let native = nativeByIdentity[identityByExercise[exerciseId] ?? exerciseId] ?? []
        let imported = anatomyByExercise[exerciseId].flatMap { importedByAnatomy[$0] } ?? []
        return (native + imported).sorted { $0.startTs < $1.startTs }
    }

    /// Start of the newest strength session before `ts`, whichever exercise it held; nil when there is none.
    func lastStart(before ts: Int) -> Int? {
        (nativeByIdentity.values.joined().lazy.map(\.startTs) + importedByAnatomy.values.joined().lazy.map(\.startTs))
            .filter { $0 < ts }.max()
    }

    /// Whether an earlier session, logged here or imported, holds a working set of the exercise.
    func wasDone(_ exerciseId: String) -> Bool {
        entries(for: exerciseId).contains { !$0.workingSets.isEmpty }
    }

    /// The heaviest working set of the exercise's last session, what a swap to it opens on.
    func lastWeightKg(for exerciseId: String) -> Double? {
        entries(for: exerciseId).last { !$0.workingSets.isEmpty }?.workingSets.compactMap(\.weightKg).max()
    }

    func latest(for exerciseId: String) -> Entry? {
        entries(for: exerciseId).last
    }

    /// The planner board's "last time" (L4): the top working set of the newest performance, heaviest first, then
    /// most reps. Nil when the exercise was never done. The same line on both platforms.
    func lastTime(for exerciseId: String) -> PerformedSet? {
        latest(for: exerciseId)?.workingSets.filter { !$0.isSegment }.max { a, b in
            let (wa, wb) = (a.weightKg ?? 0, b.weightKg ?? 0)
            return wa != wb ? wa < wb : (a.completedReps ?? a.durationS ?? 0) < (b.completedReps ?? b.durationS ?? 0)
        }
    }

    /// What this exercise has produced so far. The estimate uses the same Epley formula and RIR
    /// correction as the Strength screen, and only for weight-and-repetition work.
    struct Records: Equatable, Sendable {
        let sessionCount: Int
        let bestEstimatedOneRepMaxKg: Double?
        let heaviestSetKg: Double?
        let lastPerformedTs: Int?
    }

    func records(for exerciseId: String, mode: TrainingMeasurementMode) -> Records {
        let sessions = entries(for: exerciseId)
        let working = sessions.flatMap(\.workingSets)
        let supportsWeight = mode == .weightReps || mode == .weightedBodyweight || mode == .weightDuration || mode == .distanceWeight
        return Records(
            sessionCount: sessions.count,
            bestEstimatedOneRepMaxKg: mode == .weightReps
                ? working.compactMap(Self.estimatedOneRepMax).max() : nil,
            heaviestSetKg: supportsWeight
                ? working.compactMap(\.weightKg).filter { $0 > 0 }.max() : nil,
            lastPerformedTs: sessions.last?.startTs)
    }

    private static func estimatedOneRepMax(_ set: PerformedSet) -> Double? {
        guard let weight = set.weightKg, weight > 0, let reps = set.completedReps else { return nil }
        guard let effort = set.effort else { return OneRepMax.epley(weightKg: weight, reps: reps) }
        let rir = effort.scale == .rir ? effort.value : 10 - effort.value
        return OneRepMax.epley(weightKg: weight, reps: reps, rir: rir)
            ?? OneRepMax.epley(weightKg: weight, reps: reps)
    }

    /// Fills blanks of exercises without native history from their newest imported performance, value
    /// by value and position by position. Explicit routine targets and native prefills always win.
    func prefillImported(_ draft: inout WorkoutDraft) {
        for exerciseIndex in draft.exercises.indices {
            let exerciseId = draft.exercises[exerciseIndex].exerciseId
            guard (nativeByIdentity[identityByExercise[exerciseId] ?? exerciseId] ?? []).isEmpty,
                  let previous = latest(for: exerciseId), !previous.isNative else { continue }
            for setIndex in draft.exercises[exerciseIndex].sets.indices
            where previous.sets.indices.contains(setIndex) {
                let prior = previous.sets[setIndex]
                var set = draft.exercises[exerciseIndex].sets[setIndex]
                if set.weightKg == nil { set.weightKg = prior.weightKg }
                if set.reps == nil, set.leftReps == nil, set.rightReps == nil { set.reps = prior.reps }
                if set.durationS == nil { set.durationS = prior.durationS }
                if set.distanceM == nil { set.distanceM = prior.distanceM }
                draft.exercises[exerciseIndex].sets[setIndex] = set
            }
        }
    }
}

extension TrainingPerformanceHistory.PerformedSet {
    init(_ set: NativeWorkoutSet) {
        self.init(isWarmup: set.phase == .warmup, weightKg: set.weightKg, reps: set.reps,
                  leftReps: set.leftReps, rightReps: set.rightReps, durationS: set.durationS,
                  distanceM: set.distanceM, effort: set.effort, isSegment: set.parentSetId != nil)
    }

    init(_ set: HevySet) {
        self.init(isWarmup: set.type == .warmup, weightKg: set.weightKg, reps: set.reps,
                  leftReps: nil, rightReps: nil, durationS: set.durationS.map { Int($0.rounded()) },
                  distanceM: set.distanceM,
                  effort: set.rpe.flatMap { TrainingEffortRating(scale: .rpe, value: $0) },
                  isSegment: set.type == .dropset)
    }
}
