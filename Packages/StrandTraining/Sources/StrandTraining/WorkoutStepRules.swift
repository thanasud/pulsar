import Foundation

// The rules a running strength session follows between two sets: what a set is called, whether a step
// that cannot see the row may complete it, when a rest starts and how long it is, how a pause treats the
// rest timer, and how a unilateral exercise lays out its repetitions. They lived in the phone's session
// model; the Watch runs sessions on its own now, so they are here, pure, and both surfaces call the same
// rules rather than two copies that could drift.

/// What a logger calls one set row. The surface turns it into words in its own language; the numbering
/// is decided here once, so the phone's set column, its Lock Screen and the Watch never disagree.
public enum WorkoutSetLabel: Equatable, Sendable {
    case warmup
    case dropSet
    case restPause
    /// A working set and its number, counted past the warm-ups; segments take no number.
    case working(Int)

    public static func of(_ setIndex: Int, in sets: [NativeWorkoutSet]) -> WorkoutSetLabel {
        guard sets.indices.contains(setIndex) else { return .working(setIndex + 1) }
        let set = sets[setIndex]
        if set.phase == .warmup { return .warmup }
        if set.parentSetId != nil { return set.intensifier == .restPause ? .restPause : .dropSet }
        return .working(NativeWorkoutEngine.workingSetNumber(of: setIndex, in: sets) ?? 1)
    }
}

extension NativeWorkoutEngine {
    /// The rest adjustments a surface that cannot see the timer may send: 15 s less, skip, 15 s more.
    public static let unseenRestAdjustments: Set<Int> = [-15, 0, 15]

    /// The set a step that names one set (a Lock Screen button, the Watch) may complete: only while the
    /// session is running, only when it is still the next open set, and only when it holds the numbers
    /// its exercise is logged with. A delayed tap after the wearer moved on completes nothing.
    public static func setToComplete(in draft: WorkoutDraft, sessionId: UUID, setId: UUID,
                                     modes: [String: TrainingMeasurementMode]) -> (exercise: Int, set: Int)? {
        guard draft.state == .active, draft.id == sessionId,
              let next = nextOpenSet(in: draft) else { return nil }
        let exercise = draft.exercises[next.exercise]
        let set = exercise.sets[next.set]
        guard set.id == setId, hasLoggableValues(set, mode: modes[exercise.exerciseId]) else { return nil }
        return next
    }

    /// Whether a rest adjustment from a surface that cannot see the timer still applies. The expected end
    /// protects a later timer from a control that arrived late.
    public static func canApplyRestAdjustment(to draft: WorkoutDraft, sessionId: UUID,
                                              expectedEnd: Int, seconds: Int) -> Bool {
        guard draft.state == .active, draft.id == sessionId,
              let timer = draft.timer, timer.kind != .timedSet,
              timer.pausedRemainingSeconds == nil, timer.endsAtTs == expectedEnd else { return false }
        return unseenRestAdjustments.contains(seconds)
    }

    /// Whether completing this set starts a rest. In a superset the rest waits until every member has
    /// done the same round, so the lifter alternates without a timer between the members.
    public static func shouldRest(after set: NativeWorkoutSet, exerciseIndex: Int, in draft: WorkoutDraft) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex) else { return false }
        guard let group = draft.exercises[exerciseIndex].supersetId else { return true }
        let ordinal = draft.exercises[exerciseIndex].sets.filter { $0.phase == .work && $0.index <= set.index }.count
        let groupExercises = draft.exercises.filter { $0.supersetId == group }
        return groupExercises.allSatisfy { exercise in
            exercise.sets.filter { $0.phase == .work }.prefix(ordinal).allSatisfy(\.isCompleted)
        }
    }

    /// The rest a just-completed set starts, or nil when none is due (a superset round still open, or a
    /// rest of zero). A rest-pause segment rests `restPauseSeconds`; everything else the exercise's rest. Between two
    /// members of a superset the wearer's `rules` may ask for a short one, and a running circuit has its own clock.
    public static func restTimer(afterSet setIndex: Int, ofExercise exerciseIndex: Int, in draft: WorkoutDraft,
                                 restPauseSeconds: Int, rules: RestTimerRules = RestTimerRules(),
                                 now: Int) -> WorkoutTimerState? {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return nil }
        let exercise = draft.exercises[exerciseIndex]
        let set = exercise.sets[setIndex]
        guard !isInRunningCircuit(exerciseIndex, in: draft) else { return nil }
        guard shouldRest(after: set, exerciseIndex: exerciseIndex, in: draft) else {
            return WorkoutTimerCoordinator.start(kind: .rest, seconds: rules.betweenSupersetMembersS,
                                                 exerciseId: exercise.id, setId: set.id, now: now)
        }
        let seconds = set.intensifier == .restPause ? restPauseSeconds : restSeconds(after: set, in: exercise)
        return WorkoutTimerCoordinator.start(kind: set.intensifier == .restPause ? .restPause : .rest,
                                             seconds: seconds, exerciseId: exercise.id, setId: set.id, now: now)
    }

    /// Pauses a running session: records the pause interval and pauses a running timer with it, noting
    /// that the workout did so, so resuming does not resume a timer the wearer had paused by hand.
    /// Returns true when a running timer was paused.
    @discardableResult
    public static func pauseWorkout(_ draft: inout WorkoutDraft, now: Int) -> Bool {
        guard draft.state == .active else { return false }
        draft.state = .paused
        draft.interruptionReason = .userPaused
        var pausedTimer = false
        if let timer = draft.timer, timer.pausedRemainingSeconds == nil {
            draft.timer = WorkoutTimerCoordinator.pause(timer, now: now)
            draft.timerPausedByWorkout = true
            pausedTimer = true
        } else {
            draft.timerPausedByWorkout = false
        }
        var intervals = draft.pauseIntervals ?? []
        intervals.append(.init(startedAtTs: now))
        draft.pauseIntervals = intervals
        return pausedTimer
    }

    /// Resumes a paused or interrupted session, closing its open pause interval and resuming the timer
    /// only if the pause had paused it. Returns true when a timer was resumed.
    @discardableResult
    public static func resumeWorkout(_ draft: inout WorkoutDraft, now: Int) -> Bool {
        guard draft.state == .paused || draft.state == .interrupted else { return false }
        draft.state = .active
        draft.interruptionReason = nil
        var resumedTimer = false
        if draft.timerPausedByWorkout == true, let timer = draft.timer {
            draft.timer = WorkoutTimerCoordinator.resume(timer, now: now)
            resumedTimer = true
        }
        draft.timerPausedByWorkout = nil
        if var intervals = draft.pauseIntervals, let last = intervals.indices.last,
           intervals[last].endedAtTs == nil {
            intervals[last].endedAtTs = now
            draft.pauseIntervals = intervals
        }
        return resumedTimer
    }

    /// A unilateral exercise logs left and right repetitions: a shared count from the plan or history
    /// becomes both sides, and the shared field is cleared so one set is not counted twice.
    public static func normalizeUnilateralSets(in draft: inout WorkoutDraft,
                                               definitions: [String: TrainingExercise]) {
        for exerciseIndex in draft.exercises.indices {
            guard definitions[draft.exercises[exerciseIndex].exerciseId]?.isUnilateral == true else { continue }
            for setIndex in draft.exercises[exerciseIndex].sets.indices {
                let shared = draft.exercises[exerciseIndex].sets[setIndex].reps
                if draft.exercises[exerciseIndex].sets[setIndex].leftReps == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].leftReps = shared
                }
                if draft.exercises[exerciseIndex].sets[setIndex].rightReps == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].rightReps = shared
                }
                draft.exercises[exerciseIndex].sets[setIndex].reps = nil
            }
        }
    }
}

/// Training weights are stored in kilograms; only what is shown and dialled in is converted. One
/// constant in both directions, so a value dialled in pounds reads back as the same pounds. The value is
/// the phone's `UnitFormatter.poundsPerKilogram`.
public enum TrainingWeightDisplay {
    public static let poundsPerKilogram = 2.20462

    /// "lb" or "kg" as the phone's training settings name the unit; anything else is kilograms.
    public static func isPounds(_ unit: String) -> Bool { unit.lowercased() == "lb" || unit.lowercased() == "pounds" }

    public static func display(fromKilograms kg: Double, pounds: Bool) -> Double {
        pounds ? kg * poundsPerKilogram : kg
    }

    public static func kilograms(fromDisplay value: Double, pounds: Bool) -> Double {
        pounds ? value / poundsPerKilogram : value
    }

    /// The step a dial moves by: 2.5 kg, or 5 lb.
    public static func dialStep(pounds: Bool) -> Double { pounds ? 5 : 2.5 }

    /// A displayed weight snapped to the dial's step, so a converted value lands on a plate the lifter
    /// can actually load (100 kg reads 220 lb on a 5 lb dial, not 220.46).
    public static func snapped(_ display: Double, step: Double) -> Double {
        guard step > 0 else { return display }
        return (display / step).rounded() * step
    }

    /// Up to two decimals and no trailing zeros, always with ".": 60 -> "60", 62.5 -> "62.5".
    public static func trim(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() && abs(rounded) < 1e9 { return String(Int(rounded.rounded())) }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
