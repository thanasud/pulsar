import XCTest
@testable import StrandTraining

/// Timed sets, held repetitions, circuits, supersets formed during a session and the rest timer's rules (S2.7, S5.6).
final class StrengthSessionTests: XCTestCase {
    private func set(_ i: Int, _ kg: Double? = nil, _ reps: Int? = nil, target: Int? = nil, hold: Int? = nil) -> NativeWorkoutSet {
        NativeWorkoutSet(index: i, weightKg: kg, reps: reps, targetDurationS: target, holdPerRepS: hold)
    }
    private func draft(_ entries: [(String, [NativeWorkoutSet])]) -> WorkoutDraft {
        WorkoutDraft(title: "", startedAt: 0, plannedDay: "2026-12-22",
                     exercises: entries.map { NativeWorkoutExercise(exerciseId: $0.0, sets: $0.1, restSeconds: 90) })
    }

    // MARK: Timed sets

    func testATimedSetWritesTheTimeItWasHeld() throws {
        var d = draft([("plank", [set(0, target: 60)])])
        let e = d.exercises[0].id, s = d.exercises[0].sets[0].id
        XCTAssertTrue(try NativeWorkoutEngine.startTimedSet(s, ofExercise: e, in: &d, now: 1_000))
        XCTAssertEqual(d.timer?.kind, .timedSet)
        XCTAssertEqual(d.timer?.endsAtTs, 1_060)
        let place = NativeWorkoutEngine.finishTimedSet(in: &d, now: 1_045)
        XCTAssertEqual(place?.exercise, 0)
        XCTAssertEqual(d.exercises[0].sets[0].durationS, 45)
        XCTAssertNil(d.timer)
        XCTAssertFalse(d.exercises[0].sets[0].isCompleted, "completing stays with the caller, which also starts the rest")
        XCTAssertNil(NativeWorkoutEngine.finishTimedSet(in: &d, now: 1_050))
    }

    func testAPauseInsideATimedSetIsNotHeldTime() throws {
        var d = draft([("plank", [set(0, target: 60)])])
        _ = try NativeWorkoutEngine.startTimedSet(d.exercises[0].sets[0].id, ofExercise: d.exercises[0].id, in: &d, now: 1_000)
        NativeWorkoutEngine.pauseWorkout(&d, now: 1_020)
        NativeWorkoutEngine.resumeWorkout(&d, now: 1_500)
        _ = NativeWorkoutEngine.finishTimedSet(in: &d, now: 1_510)
        XCTAssertEqual(d.exercises[0].sets[0].durationS, 30)
    }

    func testATimedSetNeedsATimeAndARunningSession() throws {
        var d = draft([("bench", [set(0, 80, 8)])])
        XCTAssertFalse(try NativeWorkoutEngine.startTimedSet(d.exercises[0].sets[0].id, ofExercise: d.exercises[0].id, in: &d, now: 0))
        XCTAssertThrowsError(try NativeWorkoutEngine.startTimedSet(UUID(), ofExercise: d.exercises[0].id, in: &d, now: 0))
    }

    func testHeldRepetitionsAreCountedAndKeepTheirRepetitions() throws {
        let hold = RepetitionHold(reps: 3, holdS: 10)
        XCTAssertEqual(hold.totalSeconds, 34)
        XCTAssertEqual(hold.moment(elapsed: 0), .init(rep: 1, isHolding: true, remaining: 10, isDone: false))
        XCTAssertEqual(hold.moment(elapsed: 11), .init(rep: 2, isHolding: false, remaining: 1, isDone: false))
        XCTAssertEqual(hold.moment(elapsed: 12), .init(rep: 2, isHolding: true, remaining: 10, isDone: false))
        XCTAssertTrue(hold.moment(elapsed: 34).isDone)
        var d = draft([("calf", [set(0, 40, 3, hold: 10)])])
        XCTAssertTrue(try NativeWorkoutEngine.startTimedSet(d.exercises[0].sets[0].id, ofExercise: d.exercises[0].id, in: &d, now: 0))
        XCTAssertEqual(d.timer?.endsAtTs, 34)
        _ = NativeWorkoutEngine.finishTimedSet(in: &d, now: 34)
        XCTAssertEqual(d.exercises[0].sets[0].reps, 3)
        XCTAssertNil(d.exercises[0].sets[0].durationS)
    }

    // MARK: Supersets

    func testASupersetFormedDuringASessionMovesItsMembersTogether() throws {
        var d = draft([("a", [set(0, 1, 1)]), ("b", [set(0, 1, 1)]), ("c", [set(0, 1, 1)]), ("d", [set(0, 1, 1)])])
        try NativeWorkoutEngine.formSuperset([d.exercises[0].id, d.exercises[1].id], in: &d)
        try NativeWorkoutEngine.formSuperset([d.exercises[3].id, d.exercises[1].id], in: &d)
        XCTAssertEqual(d.exercises.map(\.exerciseId), ["a", "b", "d", "c"])
        XCTAssertNil(d.exercises[0].supersetId, "a group of one is none")
        XCTAssertEqual(d.exercises[1].supersetId, d.exercises[2].supersetId)
        XCTAssertNotNil(d.exercises[1].supersetId)
    }

    // MARK: Rest rules

    func testTheRestRulesDefaultToWhatTheTimerAlwaysDid() throws {
        var d = draft([("a", [set(0, 1, 1)]), ("b", [set(0, 1, 1)])])
        try NativeWorkoutEngine.formSuperset(d.exercises.map(\.id), in: &d)
        d.exercises[0].sets[0].isCompleted = true
        XCTAssertNil(NativeWorkoutEngine.restTimer(afterSet: 0, ofExercise: 0, in: d, restPauseSeconds: 20, now: 0))
        let walk = RestTimerRules(betweenSupersetMembersS: 15)
        XCTAssertEqual(NativeWorkoutEngine.restTimer(afterSet: 0, ofExercise: 0, in: d, restPauseSeconds: 20, rules: walk, now: 0)?.endsAtTs, 15)
        d.exercises[1].sets[0].isCompleted = true
        XCTAssertEqual(NativeWorkoutEngine.restTimer(afterSet: 0, ofExercise: 1, in: d, restPauseSeconds: 20, rules: walk, now: 0)?.endsAtTs, 90)
        XCTAssertEqual(RestTimerRules.decode(nil), RestTimerRules())
        XCTAssertEqual(RestTimerRules.decode(#"{"sound":"gone","countPastZero":true}"#), RestTimerRules(countPastZero: true))
        XCTAssertEqual(RestTimerRules.decode(walk.encode()), walk)
    }

    func testTheRestCountsPastZeroOnlyWhenAsked() throws {
        let timer = try XCTUnwrap(WorkoutTimerCoordinator.start(kind: .rest, seconds: 60, now: 0))
        XCTAssertEqual(RestTimerRules().reading(timer, now: 75).over, 0)
        XCTAssertEqual(RestTimerRules(countPastZero: true).reading(timer, now: 75).over, 15)
        XCTAssertEqual(RestTimerRules(countPastZero: true).reading(timer, now: 45).remaining, 15)
    }

    // MARK: Circuits

    private func circuit(_ kind: CircuitPlan.Kind, rounds: Int = 2, cap: Int? = nil, sets: Int = 2) throws -> (WorkoutDraft, UUID) {
        var d = draft([("swing", (0..<sets).map { set($0, 24, 10) }), ("pushup", (0..<sets).map { set($0, nil, 12) })])
        try NativeWorkoutEngine.formSuperset(d.exercises.map(\.id), in: &d)
        let group = try XCTUnwrap(d.exercises[0].supersetId)
        try NativeWorkoutEngine.setCircuit(CircuitPlan(groupId: group, kind: kind, rounds: rounds, capSeconds: cap), in: &d)
        try NativeWorkoutEngine.startCircuit(group, in: &d, now: 1_000)
        return (d, group)
    }

    func testRoundsForTimeStopTheirOwnClockAndStoreEveryStation() throws {
        var (d, group) = try circuit(.roundsForTime)
        XCTAssertNil(NativeWorkoutEngine.restTimer(afterSet: 0, ofExercise: 1, in: d, restPauseSeconds: 20, now: 0), "the circuit has the clock")
        try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: 1_050)
        XCTAssertEqual(d.exercises.map { $0.sets.filter(\.isCompleted).count }, [1, 1])
        d.pauseIntervals = [.init(startedAtTs: 1_060, endedAtTs: 1_080)]
        try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: 1_120)
        XCTAssertEqual(NativeWorkoutEngine.circuit(of: group, in: d)?.seconds, 100)
        try NativeWorkoutEngine.undoCircuitRound(group, in: &d)
        XCTAssertEqual(NativeWorkoutEngine.circuit(of: group, in: d)?.isRunning, true)
        XCTAssertEqual(d.exercises[0].sets.filter(\.isCompleted).count, 1)
        try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: 1_130)
        let done = try NativeWorkoutEngine.complete(draft: d, endTs: 1_200)
        XCTAssertEqual(done.circuits?.first?.roundsDone, 2)
        XCTAssertEqual(done.exercises.map(\.sets.count), [2, 2])
    }

    func testACircuitKeptAsARoutineFollowsItsNewGroup() throws {
        var (d, group) = try circuit(.roundsForTime)
        try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: 1_050)
        let done = try NativeWorkoutEngine.complete(draft: d, endTs: 1_200)
        let routine = try XCTUnwrap(RoutineFromWorkout.make(workout: done, title: ""))
        XCTAssertEqual(routine.circuits?.count, 1)
        XCTAssertEqual(routine.circuits?.first?.groupId, routine.exercises[0].supersetId)
        let copy = RoutineEditing.duplicate(routine, title: "", now: 1)
        XCTAssertEqual(copy.circuits?.count, 1)
        XCTAssertEqual(copy.circuits?.first?.groupId, copy.exercises[0].supersetId)
        XCTAssertNotEqual(copy.circuits?.first?.groupId, routine.circuits?.first?.groupId)
        XCTAssertEqual(NativeWorkoutEngine.draft(title: "", day: "", startTs: 0, routines: [copy]).circuits?.count, 1)
    }

    func testAsManyRoundsAsFitGrowSetsAndNeverCountPastTheLimit() throws {
        var (d, group) = try circuit(.roundsInTime, cap: 120, sets: 1)
        for now in [1_030, 1_060, 1_090] { try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: now) }
        XCTAssertEqual(d.exercises[0].sets.count, 3)
        XCTAssertEqual(d.exercises[0].sets.last?.weightKg, 24)
        try NativeWorkoutEngine.finishCircuit(group, extraReps: 7, in: &d, now: 1_300)
        let run = try XCTUnwrap(NativeWorkoutEngine.circuit(of: group, in: d))
        XCTAssertEqual(run.seconds, 120)
        XCTAssertEqual(run.extraReps, 7)
        XCTAssertThrowsError(try NativeWorkoutEngine.logCircuitRound(group, in: &d, now: 1_310))
    }

    func testTheClockOfIntervalsAndOfTheMinute() throws {
        let intervals = CircuitRun(plan: CircuitPlan(groupId: UUID(), kind: .intervals, rounds: 2, workSeconds: 20, restSeconds: 10), startedAtTs: 0)
        func at(_ t: Int) -> CircuitMoment? { CircuitClock.moment(intervals, stations: 2, pauses: [], now: t) }
        XCTAssertEqual(at(0)?.station, 0); XCTAssertEqual(at(0)?.stretchRemaining, 20)
        XCTAssertEqual(at(25)?.isResting, true); XCTAssertEqual(at(25)?.stretchRemaining, 5)
        XCTAssertEqual(at(30)?.station, 1); XCTAssertEqual(at(60)?.round, 2)
        XCTAssertEqual(at(110)?.isOver, true, "no rest after the last station")
        XCTAssertEqual(at(109)?.isOver, false)
        let minute = CircuitRun(plan: CircuitPlan(groupId: UUID(), kind: .onTheMinute, rounds: 3), startedAtTs: 0, roundsDone: 1)
        XCTAssertEqual(CircuitClock.moment(minute, stations: 1, pauses: [], now: 40)?.isResting, true)
        XCTAssertEqual(CircuitClock.moment(minute, stations: 1, pauses: [], now: 65)?.isResting, false)
        XCTAssertEqual(CircuitClock.moment(minute, stations: 1, pauses: [], now: 65)?.round, 2)
    }

    // MARK: Old data

    func testDraftsAndRoutinesWrittenBeforeStillDecode() throws {
        var d = draft([("a", [set(0, 60, 5)])])
        d.timer = WorkoutTimerCoordinator.start(kind: .rest, seconds: 30, now: 0)
        func stripped<T: Codable>(_ value: T, _ keys: Set<String>) throws -> T {
            func strip(_ any: Any) -> Any {
                if let object = any as? [String: Any] { return object.filter { !keys.contains($0.key) }.mapValues(strip) }
                if let list = any as? [Any] { return list.map(strip) }
                return any
            }
            let object = strip(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)))
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let new: Set<String> = ["circuits", "holdPerRepS", "carriedSeconds", "warmupSteps", "extraSets", "trainingMax", "volumeRamp"]
        XCTAssertEqual(try stripped(d, new), d)
        let routine = TrainingRoutine(title: "A", exercises: [RoutineExercise(exerciseId: "a", sets: [RoutineSetPlan(repsMin: 5)])])
        XCTAssertEqual(try stripped(routine, new), routine)
        var full = routine
        full.exercises[0].warmupSteps = WarmupSteps.standard
        full.exercises[0].sets[0].holdPerRepS = 5
        full.circuits = [CircuitPlan(groupId: UUID(), kind: .intervals)]
        XCTAssertEqual(try JSONDecoder().decode(TrainingRoutine.self, from: JSONEncoder().encode(full)), full)
        XCTAssertNil(try stripped(full, new).circuits)
    }
}
