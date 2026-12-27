import Foundation

// Circuits for time (plan S5.6): a group of exercises done one after the other, round after round, against a clock.
// The stations are the exercises of one superset group, so a circuit adds a clock and a round count to something the
// logger already draws, and every station of every round is stored as an ordinary set. Volume, records and muscle
// load read those sets and never need to know that a circuit existed.
//
// Analysis migration required: no. A prescription and what was logged against it, nothing derived is stored.

/// What a circuit asks for.
public struct CircuitPlan: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// `rounds` rounds as fast as they stay clean; the result is the time.
        case roundsForTime = "rounds_for_time"
        /// As many rounds as fit into `capSeconds`; the result is the rounds and the repetitions of the last one.
        case roundsInTime = "rounds_in_time"
        /// One round at the start of every `intervalSeconds`, `rounds` times; what is left of it is the rest.
        case onTheMinute = "on_the_minute"
        /// `workSeconds` of work and `restSeconds` of rest, one station each time, until every station had `rounds`.
        case intervals
    }

    public let id: UUID
    /// The superset group whose exercises are the stations, in their order.
    public var groupId: UUID
    public var kind: Kind
    public var rounds: Int
    /// The time limit; `roundsInTime` always has one, `roundsForTime` may.
    public var capSeconds: Int?
    public var intervalSeconds: Int
    public var workSeconds: Int
    public var restSeconds: Int

    public init(id: UUID = UUID(), groupId: UUID, kind: Kind, rounds: Int = 3, capSeconds: Int? = nil,
                intervalSeconds: Int = 60, workSeconds: Int = 20, restSeconds: Int = 10) {
        self.id = id
        self.groupId = groupId
        self.kind = kind
        self.rounds = min(99, max(1, rounds))
        self.capSeconds = kind == .roundsInTime ? min(7_200, max(30, capSeconds ?? 600))
            : capSeconds.map { min(7_200, max(30, $0)) }
        self.intervalSeconds = min(900, max(10, intervalSeconds))
        self.workSeconds = min(900, max(5, workSeconds))
        self.restSeconds = min(900, max(0, restSeconds))
    }

    /// Through the limits above, whoever wrote the JSON: an interval of zero seconds would have no length to count.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
                  groupId: try c.decode(UUID.self, forKey: .groupId), kind: try c.decode(Kind.self, forKey: .kind),
                  rounds: try c.decodeIfPresent(Int.self, forKey: .rounds) ?? 3,
                  capSeconds: try c.decodeIfPresent(Int.self, forKey: .capSeconds),
                  intervalSeconds: try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 60,
                  workSeconds: try c.decodeIfPresent(Int.self, forKey: .workSeconds) ?? 20,
                  restSeconds: try c.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 10)
    }

    /// The same circuit for another superset group, for a copied routine.
    public func moved(to group: UUID) -> CircuitPlan {
        CircuitPlan(groupId: group, kind: kind, rounds: rounds, capSeconds: capSeconds,
                    intervalSeconds: intervalSeconds, workSeconds: workSeconds, restSeconds: restSeconds)
    }

    /// How long the circuit lasts when its clock decides, nil when the wearer's pace does.
    public func plannedSeconds(stations: Int) -> Int? {
        switch kind {
        case .roundsForTime: return capSeconds
        case .roundsInTime: return capSeconds
        case .onTheMinute: return rounds * intervalSeconds
        case .intervals: return rounds * max(1, stations) * (workSeconds + restSeconds) - restSeconds
        }
    }
}

/// A circuit inside a session: its plan, its clock and the rounds done.
public struct CircuitRun: Codable, Equatable, Sendable {
    public var plan: CircuitPlan
    public var startedAtTs: Int?
    public var endedAtTs: Int?
    /// Rounds with every station logged.
    public var roundsDone: Int
    /// Repetitions of the round the clock cut short, over all stations; the wearer enters them.
    public var extraReps: Int?
    /// Seconds the session was paused while the circuit ran, fixed when it ends.
    public var pausedSeconds: Int?

    public init(plan: CircuitPlan, startedAtTs: Int? = nil, endedAtTs: Int? = nil, roundsDone: Int = 0,
                extraReps: Int? = nil, pausedSeconds: Int? = nil) {
        self.plan = plan
        self.startedAtTs = startedAtTs
        self.endedAtTs = endedAtTs
        self.roundsDone = max(0, roundsDone)
        self.extraReps = extraReps.map { max(0, $0) }
        self.pausedSeconds = pausedSeconds
    }

    public var isRunning: Bool { startedAtTs != nil && endedAtTs == nil }

    /// The time the circuit took without pauses, nil while it runs or was never started.
    public var seconds: Int? {
        guard let startedAtTs, let endedAtTs else { return nil }
        return max(0, endedAtTs - startedAtTs - (pausedSeconds ?? 0))
    }

    func closed(at end: Int) -> CircuitRun {
        guard isRunning else { return self }
        var run = self
        run.endedAtTs = max(startedAtTs ?? end, end)
        return run
    }
}

/// What a circuit's clock shows at one moment, from one supplied time.
public struct CircuitMoment: Codable, Equatable, Sendable {
    /// Seconds since the start without pauses.
    public let elapsed: Int
    /// Seconds left of the whole circuit, nil when only the pace ends it.
    public let remaining: Int?
    /// The round being done, from one.
    public let round: Int
    /// The station whose turn it is by the clock (`intervals`), nil when the wearer moves on by themselves.
    public let station: Int?
    /// Seconds left of this work or rest stretch, nil without one.
    public let stretchRemaining: Int?
    public let isResting: Bool
    public let isOver: Bool
}

public enum CircuitClock {
    /// Seconds from `start` to `now` without the session's pauses.
    public static func elapsed(from start: Int, to now: Int, pauses: [WorkoutPauseInterval]) -> Int {
        let paused = pauses.reduce(0) { total, pause in
            total + max(0, min(now, pause.endedAtTs ?? now) - max(start, pause.startedAtTs))
        }
        return max(0, now - start - paused)
    }

    public static func moment(_ run: CircuitRun, stations: Int, pauses: [WorkoutPauseInterval], now: Int) -> CircuitMoment? {
        guard let start = run.startedAtTs else { return nil }
        let plan = run.plan
        let elapsed = run.seconds ?? elapsed(from: start, to: now, pauses: pauses)
        let total = plan.plannedSeconds(stations: stations)
        let remaining = total.map { max(0, $0 - elapsed) }
        let isOver = run.endedAtTs != nil || remaining == 0
            || (plan.kind == .roundsForTime && run.roundsDone >= plan.rounds)
        switch plan.kind {
        case .roundsForTime, .roundsInTime:
            let next = run.roundsDone + 1
            return CircuitMoment(elapsed: elapsed, remaining: remaining,
                                 round: plan.kind == .roundsForTime ? min(plan.rounds, next) : next,
                                 station: nil, stretchRemaining: nil, isResting: false, isOver: isOver)
        case .onTheMinute:
            let round = min(plan.rounds, elapsed / plan.intervalSeconds + 1)
            // The round of this interval is done: what is left of the interval is the rest.
            return CircuitMoment(elapsed: elapsed, remaining: remaining, round: round, station: nil,
                                 stretchRemaining: isOver ? 0 : plan.intervalSeconds - elapsed % plan.intervalSeconds,
                                 isResting: run.roundsDone >= round, isOver: isOver)
        case .intervals:
            let count = max(1, stations), stretch = plan.workSeconds + plan.restSeconds
            let index = min(plan.rounds * count - 1, elapsed / stretch), into = elapsed - index * stretch
            let resting = into >= plan.workSeconds
            return CircuitMoment(elapsed: elapsed, remaining: remaining, round: index / count + 1,
                                 station: index % count,
                                 stretchRemaining: isOver ? 0 : max(0, (resting ? stretch : plan.workSeconds) - into),
                                 isResting: resting && !isOver, isOver: isOver)
        }
    }
}

extension NativeWorkoutEngine {
    public static func circuit(of groupId: UUID, in draft: WorkoutDraft) -> CircuitRun? {
        draft.circuits?.first { $0.plan.groupId == groupId }
    }

    /// Whether this exercise is a station of a circuit whose clock runs. Its own clock decides the rest then.
    public static func isInRunningCircuit(_ exerciseIndex: Int, in draft: WorkoutDraft) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex),
              let group = draft.exercises[exerciseIndex].supersetId else { return false }
        return circuit(of: group, in: draft)?.isRunning == true
    }

    /// Turns a superset of the running session into a circuit, or changes its plan before it started.
    public static func setCircuit(_ plan: CircuitPlan, in draft: inout WorkoutDraft) throws {
        guard draft.exercises.contains(where: { $0.supersetId == plan.groupId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        var runs = draft.circuits ?? []
        if let index = runs.firstIndex(where: { $0.plan.groupId == plan.groupId }) {
            guard runs[index].startedAtTs == nil else { throw WorkoutMutationError.invalidPosition }
            runs[index] = CircuitRun(plan: plan)
        } else {
            runs.append(CircuitRun(plan: plan))
        }
        draft.circuits = runs
        stamp(&draft)
    }

    public static func removeCircuit(of groupId: UUID, in draft: inout WorkoutDraft) {
        draft.circuits?.removeAll { $0.plan.groupId == groupId }
        if draft.circuits?.isEmpty == true { draft.circuits = nil }
        stamp(&draft)
    }

    /// Starts the clock. A running rest ends: the circuit's clock is the one that counts now.
    public static func startCircuit(_ groupId: UUID, in draft: inout WorkoutDraft, now: Int) throws {
        guard let index = draft.circuits?.firstIndex(where: { $0.plan.groupId == groupId }),
              draft.circuits?[index].startedAtTs == nil else { throw WorkoutMutationError.invalidPosition }
        draft.circuits?[index].startedAtTs = now
        draft.timer = nil
        draft.timerPausedByWorkout = nil
        stamp(&draft)
    }

    /// Logs one whole round: the next open set of every station is done with the numbers it holds. A station that has
    /// none left (as many rounds as fit) gets a set like its last one. The last round of a circuit for a number of
    /// rounds stops the clock.
    public static func logCircuitRound(_ groupId: UUID, in draft: inout WorkoutDraft, now: Int) throws {
        guard let index = draft.circuits?.firstIndex(where: { $0.plan.groupId == groupId }),
              let run = draft.circuits?[index], run.isRunning else { throw WorkoutMutationError.invalidPosition }
        for e in draft.exercises.indices where draft.exercises[e].supersetId == groupId {
            if let open = draft.exercises[e].sets.firstIndex(where: { $0.phase == .work && !$0.isCompleted }) {
                draft.exercises[e].sets[open].isCompleted = true
            } else if var copy = draft.exercises[e].sets.last(where: { $0.phase == .work }) {
                copy = NativeWorkoutSet(index: draft.exercises[e].sets.count, weightKg: copy.weightKg, reps: copy.reps,
                                        leftReps: copy.leftReps, rightReps: copy.rightReps,
                                        targetDurationS: copy.targetDurationS, durationS: copy.durationS,
                                        distanceM: copy.distanceM, isCompleted: true, holdPerRepS: copy.holdPerRepS)
                draft.exercises[e].sets.append(copy)
            }
        }
        draft.circuits?[index].roundsDone += 1
        if run.plan.kind == .roundsForTime, run.roundsDone + 1 >= run.plan.rounds {
            try finishCircuit(groupId, in: &draft, now: now)
        }
        stamp(&draft)
    }

    /// Takes the last logged round back, for a tap too many. A clock the round had stopped runs on.
    public static func undoCircuitRound(_ groupId: UUID, in draft: inout WorkoutDraft) throws {
        guard let index = draft.circuits?.firstIndex(where: { $0.plan.groupId == groupId }),
              let run = draft.circuits?[index], run.roundsDone > 0 else { throw WorkoutMutationError.invalidPosition }
        for e in draft.exercises.indices where draft.exercises[e].supersetId == groupId {
            if let last = draft.exercises[e].sets.lastIndex(where: { $0.phase == .work && $0.isCompleted }) {
                draft.exercises[e].sets[last].isCompleted = false
            }
        }
        draft.circuits?[index].roundsDone -= 1
        if run.plan.kind == .roundsForTime, run.roundsDone >= run.plan.rounds {
            draft.circuits?[index].endedAtTs = nil
            draft.circuits?[index].pausedSeconds = nil
        }
        stamp(&draft)
    }

    /// Stops the clock. A circuit with a time limit never counts more than the limit, however late the tap comes.
    public static func finishCircuit(_ groupId: UUID, extraReps: Int? = nil, in draft: inout WorkoutDraft,
                                     now: Int) throws {
        guard let index = draft.circuits?.firstIndex(where: { $0.plan.groupId == groupId }),
              let run = draft.circuits?[index], let start = run.startedAtTs, run.endedAtTs == nil else {
            throw WorkoutMutationError.invalidPosition
        }
        let stations = draft.exercises.filter { $0.supersetId == groupId }.count
        let worked = CircuitClock.elapsed(from: start, to: now, pauses: draft.pauseIntervals ?? [])
        let paused = max(0, now - start - worked)
        let counted = min(worked, run.plan.plannedSeconds(stations: stations) ?? worked)
        draft.circuits?[index].pausedSeconds = paused
        draft.circuits?[index].endedAtTs = start + paused + counted
        draft.circuits?[index].extraReps = extraReps.map { max(0, $0) }
        stamp(&draft)
    }

    private static func stamp(_ draft: inout WorkoutDraft) {
        draft.updatedAt = max(draft.updatedAt + 1, Int(Date().timeIntervalSince1970))
    }
}
