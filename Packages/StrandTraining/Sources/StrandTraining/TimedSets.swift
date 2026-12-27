import Foundation

// Sets that run by the clock (plan S2.7, S5.6): a set of so many seconds started and stopped in the session, and
// repetitions held at their hard point. Pure transitions on the draft, so the iPhone, the Watch and Android time a
// set the same way and `swift test` covers it.

extension NativeWorkoutEngine {
    /// Starts the clock of a timed set: its target, else the time it holds. False without a time to count down from or
    /// while the session is paused; a rest that was running ends, because the wearer has begun.
    @discardableResult
    public static func startTimedSet(_ setId: UUID, ofExercise exerciseId: UUID, in draft: inout WorkoutDraft,
                                     now: Int) throws -> Bool {
        let (e, s) = try position(setId, exerciseId, in: draft)
        let set = draft.exercises[e].sets[s]
        let hold = set.holdPerRepS.flatMap { hold in
            ProgressionReference.reps(of: set).map { RepetitionHold(reps: $0, holdS: hold).totalSeconds }
        }
        guard draft.state == .active, !set.isCompleted,
              let timer = WorkoutTimerCoordinator.start(kind: .timedSet,
                                                        seconds: set.targetDurationS ?? set.durationS ?? hold ?? 0,
                                                        exerciseId: exerciseId, setId: setId, now: now) else { return false }
        draft.timer = timer
        draft.timerPausedByWorkout = nil
        draft.updatedAt = max(draft.updatedAt + 1, now)
        return true
    }

    /// Stops the running timed set and writes the time it was held, pauses left out. The set to complete is returned:
    /// the caller completes it the way it completes any set, with its rest and its cursor. A set timed for held
    /// repetitions keeps its repetitions and takes no duration. Nil when no timed set runs.
    public static func finishTimedSet(in draft: inout WorkoutDraft, now: Int) -> (exercise: Int, set: Int)? {
        guard let timer = draft.timer, timer.kind == .timedSet else { return nil }
        draft.timer = nil
        draft.timerPausedByWorkout = nil
        guard let exerciseId = timer.exerciseId, let setId = timer.setId,
              let place = try? position(setId, exerciseId, in: draft) else { return nil }
        if draft.exercises[place.0].sets[place.1].holdPerRepS == nil {
            draft.exercises[place.0].sets[place.1].durationS = timedSeconds(timer, now: now)
        }
        draft.updatedAt = max(draft.updatedAt + 1, now)
        return (place.0, place.1)
    }

    /// The seconds a timer has counted, the stretches before a pause included (`WorkoutTimerState.carriedSeconds`):
    /// resuming restarts the timer's clock, so the time since `startedAtTs` alone lost everything before the pause.
    public static func timedSeconds(_ timer: WorkoutTimerState, now: Int) -> Int {
        (timer.carriedSeconds ?? 0) + (timer.pausedRemainingSeconds == nil ? max(0, now - timer.startedAtTs) : 0)
    }

    private static func position(_ setId: UUID, _ exerciseId: UUID, in draft: WorkoutDraft) throws -> (Int, Int) {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        guard let s = draft.exercises[e].sets.firstIndex(where: { $0.id == setId }) else {
            throw WorkoutMutationError.setNotFound
        }
        return (e, s)
    }
}

/// Repetitions held at their hard point, and what the counting aid says at any second.
public struct RepetitionHold: Codable, Equatable, Sendable {
    public let reps: Int
    public let holdS: Int
    /// Seconds to get out of one repetition and into the next. A round figure of the app, not a finding.
    public static let moveSeconds = 2

    public init(reps: Int, holdS: Int) {
        self.reps = max(1, reps)
        self.holdS = max(1, holdS)
    }

    /// The whole set: every hold and the movement between them.
    public var totalSeconds: Int { reps * holdS + (reps - 1) * Self.moveSeconds }

    public struct Moment: Codable, Equatable, Sendable {
        /// The repetition being held or moved to, from one.
        public let rep: Int
        public let isHolding: Bool
        /// Seconds left of this hold or movement.
        public let remaining: Int
        public let isDone: Bool
    }

    public func moment(elapsed: Int) -> Moment {
        let elapsed = max(0, elapsed), stretch = holdS + Self.moveSeconds
        guard elapsed < totalSeconds else { return Moment(rep: reps, isHolding: false, remaining: 0, isDone: true) }
        let index = elapsed / stretch, into = elapsed % stretch
        return into < holdS
            ? Moment(rep: index + 1, isHolding: true, remaining: holdS - into, isDone: false)
            : Moment(rep: index + 2, isHolding: false, remaining: stretch - into, isDone: false)
    }
}
