import XCTest
import StrandTraining
@testable import StrandCore

/// Coaching in the gym (W2-1): the next weight, the ready cue and the lighter day, all rules of thumb.
final class GymCoachTests: XCTestCase {
    typealias G = GymCoach

    func set(_ kg: Double?, _ reps: Int?, done: Bool = false, rpe: Double? = nil, phase: TrainingSetPhase = .work)
        -> NativeWorkoutSet {
        NativeWorkoutSet(index: 0, phase: phase, weightKg: kg, reps: reps,
                         effort: rpe.flatMap { TrainingEffortRating(scale: .rpe, value: $0) }, isCompleted: done)
    }

    func past(_ ts: Int, _ sets: [(Double, Int)], rpe: Double? = nil) -> G.PastSession {
        G.PastSession(startTs: ts, sets: sets.map {
            G.PastSet(weightKg: $0.0, reps: $0.1, effort: rpe.flatMap { TrainingEffortRating(scale: .rpe, value: $0) })
        })
    }

    // MARK: Next weight

    func testNoHistorySaysNothing() {
        let sets = [set(60, 8, done: true), set(60, 8)]
        XCTAssertNil(G.nextWeight(history: [], sets: sets, completed: 0, stepKg: 2.5))
    }

    func testEveryRepReachedAtLastTimesWeightStepsUpOnce() {
        let history = [past(2, [(60, 8), (60, 8), (60, 8)]), past(1, [(60, 8), (60, 8), (60, 8)]),
                       past(0, [(57.5, 8), (57.5, 8)])]
        let sets = [set(20, 10, done: true, phase: .warmup), set(60, 8, done: true), set(60, 8), set(60, 8)]
        let hint = G.nextWeight(history: history, sets: sets, completed: 1, stepKg: 2.5)
        XCTAssertEqual(hint?.move, .up)
        XCTAssertEqual(hint?.reason, .reachedLastTime)
        XCTAssertEqual(hint?.setIndex, 2)
        XCTAssertEqual(hint?.weightKg ?? 0, 62.5, accuracy: 1e-9)
        XCTAssertEqual(hint?.referenceKg, 60)
        XCTAssertEqual(hint?.targetReps, 8)
        // Two sessions in a row at 60 kg reached every set; the one at 57.5 kg is not counted.
        XCTAssertEqual(hint?.pastSessions, 2)
    }

    func testAMissedSetLastTimeOrAtTheLimitKeepsTheWeight() {
        let missed = [past(1, [(60, 8), (60, 7), (60, 6)])]
        let sets = [set(60, 8, done: true), set(60, 8)]
        XCTAssertNil(G.nextWeight(history: missed, sets: sets, completed: 0, stepKg: 2.5))
        // Last time every set reached, but at RPE 10: nothing left, so no step.
        let limit = [past(1, [(60, 8), (60, 8)], rpe: 10)]
        XCTAssertNil(G.nextWeight(history: limit, sets: sets, completed: 0, stepKg: 2.5))
        // This set at the limit: no step either.
        let today = [set(60, 8, done: true, rpe: 10), set(60, 8)]
        XCTAssertNil(G.nextWeight(history: [past(1, [(60, 8)])], sets: today, completed: 0, stepKg: 2.5))
    }

    func testADifferentWeightThanLastTimeIsTheWearersOwnChoice() {
        let history = [past(1, [(60, 8), (60, 8)])]
        XCTAssertNil(G.nextWeight(history: history, sets: [set(62.5, 8, done: true), set(62.5, 8)], completed: 0, stepKg: 2.5))
        // Already planned heavier than the step: nothing to add.
        XCTAssertNil(G.nextWeight(history: history, sets: [set(60, 8, done: true), set(62.5, 8)], completed: 0, stepKg: 2.5))
    }

    func testClearlyTooHardGoesBackToLastTimesWeightOrOneStepDown() {
        let lighterLastTime = [past(1, [(60, 8), (60, 8)])]
        let back = G.nextWeight(history: lighterLastTime, sets: [set(65, 5, done: true), set(65, 8)], completed: 0, stepKg: 2.5)
        XCTAssertEqual(back?.move, .down)
        XCTAssertEqual(back?.reason, .backToLastTime)
        XCTAssertEqual(back?.weightKg, 60)
        XCTAssertEqual(back?.pastSessions, 1)
        let sameLastTime = [past(1, [(60, 8), (60, 8)])]
        let down = G.nextWeight(history: sameLastTime, sets: [set(60, 6, done: true), set(60, 8)], completed: 0, stepKg: 2.5)
        XCTAssertEqual(down?.reason, .wellShortToday)
        XCTAssertEqual(down?.weightKg ?? 0, 57.5, accuracy: 1e-9)
        // One short at the limit counts as clearly too hard.
        let limit = G.nextWeight(history: sameLastTime, sets: [set(60, 7, done: true, rpe: 10), set(60, 8)],
                                 completed: 0, stepKg: 2.5)
        XCTAssertEqual(limit?.move, .down)
    }

    func testOneShortKeepsTheWeightOnlyWhereTheNextSetWasPlannedHeavier() {
        let history = [past(1, [(60, 8)])]
        XCTAssertNil(G.nextWeight(history: history, sets: [set(60, 7, done: true), set(60, 8)], completed: 0, stepKg: 2.5))
        let keep = G.nextWeight(history: history, sets: [set(60, 7, done: true), set(65, 8)], completed: 0, stepKg: 2.5)
        XCTAssertEqual(keep?.move, .keep)
        XCTAssertEqual(keep?.weightKg, 60)
        XCTAssertEqual(keep?.pastSessions, 0)
    }

    func testAPoundStepStaysOnThePoundGrid() {
        let lb = 0.45359237
        let history = [past(1, [(135 * lb, 5), (135 * lb, 5)])]
        let hint = G.nextWeight(history: history, sets: [set(135 * lb, 5, done: true), set(135 * lb, 5)],
                                completed: 0, stepKg: 5 * lb)
        XCTAssertEqual((hint?.weightKg ?? 0) / lb, 140, accuracy: 1e-6)
    }

    func testNoOpenSetOrAnUnloggedSetSaysNothing() {
        let history = [past(1, [(60, 8)])]
        XCTAssertNil(G.nextWeight(history: history, sets: [set(60, 8, done: true)], completed: 0, stepKg: 2.5))
        XCTAssertNil(G.nextWeight(history: history, sets: [set(60, 8), set(60, 8)], completed: 0, stepKg: 2.5))
        XCTAssertNil(G.nextWeight(history: history, sets: [set(nil, 8, done: true), set(60, 8)], completed: 0, stepKg: 2.5))
    }

    func testAcceptingMovesTheSetsThatRodeAlong() {
        var draft = WorkoutDraft(title: "t", startedAt: 0, plannedDay: "2026-12-18", exercises: [
            NativeWorkoutExercise(exerciseId: "bench", sets: [set(60, 8, done: true), set(60, 8), set(60, 8), set(70, 3)]),
        ])
        let hint = G.WeightHint(setIndex: 1, weightKg: 62.5, move: .up, reason: .reachedLastTime, referenceKg: 60,
                                targetReps: 8, pastSessions: 1)
        G.accept(hint, exerciseIndex: 0, in: &draft)
        XCTAssertEqual(draft.exercises[0].sets.map(\.weightKg), [60, 62.5, 62.5, 70])
    }

    // MARK: The one offer (W3-C)

    func rir(_ kg: Double?, _ reps: Int?, rir: Double) -> NativeWorkoutSet {
        NativeWorkoutSet(index: 0, weightKg: kg, reps: reps, effort: TrainingEffortRating(scale: .rir, value: rir),
                         isCompleted: true)
    }

    func testALoggedReserveOffersTheLoadItImplies() {
        // Five in the tank against a target of two: more than the reporting error, and over twelve reps to failure, so
        // the fixed +2.5 % step, rounded down to the plate step.
        let easy = G.nextSet(history: nil, sets: [rir(60, 8, rir: 5), set(60, 8)], completed: 0, stepKg: 1.25)
        XCTAssertEqual(easy, G.NextSet(setIndex: 1, weightKg: 61.25, move: .up, source: .reserve))
        XCTAssertNil(easy?.hint)
        // Nothing left (RPE 10): today's estimate at the target reserve, 76 kg × 0.75 = 57 kg, down to 55 kg.
        let hard = G.nextSet(history: nil, sets: [set(60, 8, done: true, rpe: 10), set(60, 8)], completed: 0, stepKg: 2.5)
        XCTAssertEqual(hard, G.NextSet(setIndex: 1, weightKg: 55, move: .down, source: .reserve))
    }

    func testTheReserveComesBeforeTheHistory() {
        // Six reps at RPE 10 where eight were planned: the history would go back to last time's 57.5 kg, the logged
        // reserve says 52.5 kg. The reserve speaks.
        let history = [past(1, [(57.5, 8), (57.5, 8)])]
        let sets = [set(60, 6, done: true, rpe: 10), set(60, 8)]
        XCTAssertEqual(G.nextWeight(history: history, sets: sets, completed: 0, stepKg: 2.5)?.weightKg, 57.5)
        XCTAssertEqual(G.nextSet(history: history, sets: sets, completed: 0, stepKg: 2.5),
                       G.NextSet(setIndex: 1, weightKg: 52.5, move: .down, source: .reserve))
    }

    func testAReserveOnTargetLeavesItToTheHistory() {
        let history = [past(1, [(60, 8), (60, 8)])]
        let sets = [rir(60, 8, rir: 3), set(60, 8)]
        let next = G.nextSet(history: history, sets: sets, completed: 0, stepKg: 2.5)
        XCTAssertEqual(next?.weightKg ?? 0, 62.5, accuracy: 1e-9)
        XCTAssertEqual(next?.move, .up)
        XCTAssertEqual(next?.hint?.reason, .reachedLastTime)
        XCTAssertEqual(next?.hint?.pastSessions, 1)
        // The dial keeps the gym coach quiet (no history passed): nothing.
        XCTAssertNil(G.nextSet(history: nil, sets: sets, completed: 0, stepKg: 2.5))
    }

    /// Pins the iPhone's behaviour before the rule moved here: the reserve offer first, with "heavier" read against the
    /// next set's weight (or the logged one), and the history hint only without it. Swept over weights, repetitions,
    /// reserves, steps and histories, the one function gives exactly that.
    func testTheOneOfferMatchesThePhonesFormerOrder() {
        func former(_ history: [G.PastSession]?, _ sets: [NativeWorkoutSet], _ step: Double) -> G.NextSet? {
            if let offer = SessionRegulation.nextSetOffer(sets: sets, completed: 0, weightStepKg: step) {
                let current = sets[offer.setIndex].weightKg ?? sets[0].weightKg ?? 0
                return G.NextSet(setIndex: offer.setIndex, weightKg: offer.weightKg, move: offer.weightKg > current ? .up : .down,
                                 source: .reserve)
            }
            guard let history, let hint = G.nextWeight(history: history, sets: sets, completed: 0, stepKg: step) else { return nil }
            return G.NextSet(setIndex: hint.setIndex, weightKg: hint.weightKg, move: hint.move, source: .history(hint))
        }
        let histories: [[G.PastSession]?] = [nil, [], [past(1, [(60, 8), (60, 8)])], [past(1, [(57.5, 8)])],
                                             [past(1, [(60, 8), (60, 6)])]]
        var offers = 0
        for weight in [40.0, 57.5, 60, 62.5] {
            for reps in [1, 5, 6, 7, 8, 10, 12] {
                for effort: TrainingEffortRating? in [nil, .init(scale: .rir, value: 0), .init(scale: .rir, value: 2),
                                                      .init(scale: .rir, value: 4), .init(scale: .rir, value: 6),
                                                      .init(scale: .rpe, value: 7), .init(scale: .rpe, value: 10)] {
                    for nextWeight: Double? in [nil, 60, 65] {
                        for step in [1.25, 2.5, 5] {
                            let sets = [NativeWorkoutSet(index: 0, weightKg: weight, reps: reps, effort: effort, isCompleted: true),
                                        NativeWorkoutSet(index: 1, weightKg: nextWeight, reps: 8)]
                            for history in histories {
                                let now = G.nextSet(history: history, sets: sets, completed: 0, stepKg: step)
                                XCTAssertEqual(now, former(history, sets, step))
                                if now != nil { offers += 1 }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(offers, 100)
    }

    func testTakingTheReserveOfferChangesThatSetOnly() {
        var draft = WorkoutDraft(title: "t", startedAt: 0, plannedDay: "2026-12-18", exercises: [
            NativeWorkoutExercise(exerciseId: "bench", sets: [set(60, 8, done: true), set(60, 8), set(60, 8)]),
        ])
        G.accept(G.NextSet(setIndex: 1, weightKg: 55, move: .down, source: .reserve), exerciseIndex: 0, setIndex: 1,
                 in: &draft)
        XCTAssertEqual(draft.exercises[0].sets.map(\.weightKg), [60, 55, 60])
        // The history offer moves the sets that rode along; found at another index, only the set it was for.
        let hint = G.WeightHint(setIndex: 1, weightKg: 62.5, move: .up, reason: .reachedLastTime, referenceKg: 60,
                                targetReps: 8, pastSessions: 1)
        var other = WorkoutDraft(title: "t", startedAt: 0, plannedDay: "2026-12-18", exercises: [
            NativeWorkoutExercise(exerciseId: "bench", sets: [set(60, 8, done: true), set(60, 8), set(60, 8)]),
        ])
        let next = G.NextSet(setIndex: 1, weightKg: 62.5, move: .up, source: .history(hint))
        G.accept(next, exerciseIndex: 0, setIndex: 1, in: &other)
        XCTAssertEqual(other.exercises[0].sets.map(\.weightKg), [60, 62.5, 62.5])
        var moved = WorkoutDraft(title: "t", startedAt: 0, plannedDay: "2026-12-18", exercises: [
            NativeWorkoutExercise(exerciseId: "bench", sets: [set(60, 8, done: true), set(60, 8), set(60, 8)]),
        ])
        G.accept(next, exerciseIndex: 0, setIndex: 2, in: &moved)
        XCTAssertEqual(moved.exercises[0].sets.map(\.weightKg), [60, 60, 62.5])
    }

    // MARK: Ready

    func samples(_ values: [(Int, Int)]) -> [G.HeartSample] { values.map { G.HeartSample(ts: $0.0, bpm: $0.1) } }

    func testTheFloorIsTheSessionsLowLevelOnceThereAreEnoughReadings() {
        XCTAssertNil(G.sessionFloor(Array(repeating: 80, count: 59)))
        let readings = Array(repeating: 70, count: 10) + Array(repeating: 120, count: 90)
        XCTAssertEqual(G.sessionFloor(readings), 70)
    }

    func testReadyOnceMostOfTheRiseCameOffAfterHalfAMinute() {
        // Floor 80, peak 150: ready at 80 + 70 x 0.4 = 108.
        let start = 1_000
        var s = samples([(start - 20, 150), (start, 145)])
        XCTAssertEqual(G.restCue(samples: s, restStartedAt: start, now: start + 5, floor: 80).state, .settling)
        s += samples((40...44).map { (start + $0, 105) })
        let cue = G.restCue(samples: s, restStartedAt: start, now: start + 45, floor: 80)
        XCTAssertEqual(cue.state, .ready)
        XCTAssertEqual(cue.readyAt, 108)
        XCTAssertEqual(cue.peak, 150)
        // Low enough, but too early in the rest.
        let early = samples([(start - 5, 150)] + (10...14).map { (start + $0, 100) })
        XCTAssertEqual(G.restCue(samples: early, restStartedAt: start, now: start + 15, floor: 80).state, .settling)
    }

    func testOneLowReadingDoesNotCallIt() {
        let start = 1_000
        let s = samples([(start - 10, 150), (start + 40, 130), (start + 41, 131), (start + 42, 100), (start + 43, 129)])
        XCTAssertEqual(G.restCue(samples: s, restStartedAt: start, now: start + 43, floor: 80).state, .settling)
    }

    func testNoCueWithoutLiveHeartRateALevelOrAClearRise() {
        let start = 1_000
        let s = samples([(start - 10, 150), (start + 40, 100)])
        XCTAssertEqual(G.restCue(samples: s, restStartedAt: start, now: start + 60, floor: 80).state, .none, "stale")
        XCTAssertEqual(G.restCue(samples: s, restStartedAt: start, now: start + 41, floor: nil).state, .none, "no level")
        let flat = samples([(start - 10, 95), (start + 40, 90)])
        XCTAssertEqual(G.restCue(samples: flat, restStartedAt: start, now: start + 41, floor: 80).state, .none, "no rise")
        XCTAssertEqual(G.restCue(samples: [], restStartedAt: start, now: start + 41, floor: 80).state, .none)
    }

    // MARK: Lighter day

    func draft(sets: Int, reason: ProgressionReason? = nil) -> WorkoutDraft {
        WorkoutDraft(title: "t", startedAt: 0, plannedDay: "2026-12-18", exercises: [
            NativeWorkoutExercise(exerciseId: "squat", sets: [set(20, 10, phase: .warmup)] + (0..<sets).map { _ in set(100, 5) },
                                  progressionReason: reason),
            NativeWorkoutExercise(exerciseId: "row", sets: (0..<sets).map { _ in set(50, 10) }),
        ])
    }

    func testABreakFromTheseMusclesComesFirst() {
        let d = draft(sets: 3)
        let day = G.lighterDay(.init(daysSinceMuscles: 15, charge: 20, sleptMinutes: 300), draft: d)
        XCTAssertEqual(day?.reason, .muscleBreak)
        XCTAssertEqual(day?.daysSinceMuscles, 15)
        XCTAssertEqual(day?.setsNow, 6)
        XCTAssertEqual(day?.setsLighter, 4)
    }

    func testLowChargeThenAShortNight() {
        let d = draft(sets: 4)
        XCTAssertEqual(G.lighterDay(.init(daysSinceMuscles: 3, charge: 30, sleptMinutes: 300), draft: d)?.reason, .lowCharge)
        XCTAssertEqual(G.lighterDay(.init(daysSinceMuscles: 3, charge: 50, sleptMinutes: 330), draft: d)?.reason, .shortNight)
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: 3, charge: 50, sleptMinutes: 420), draft: d))
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: 3, charge: 34, sleptMinutes: nil), draft: d), "34 is not low")
    }

    func testNoHistoryAStartedSessionOrAnAlreadyLighterOneSayNothing() {
        let d = draft(sets: 3)
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: nil, charge: 10, sleptMinutes: 200), draft: d))
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: 30, charge: nil, sleptMinutes: nil, started: true), draft: d))
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: 30, charge: nil, sleptMinutes: nil, alreadyLighter: true), draft: d))
        XCTAssertTrue(G.alreadyLighter(draft(sets: 3, reason: .lightWeek)))
        // Single sets cannot get fewer.
        XCTAssertNil(G.lighterDay(.init(daysSinceMuscles: 30, charge: nil, sleptMinutes: nil), draft: draft(sets: 1)))
    }

    func testTakingItDropsTheLastOpenWorkingSetsAndKeepsTheWeights() {
        var d = draft(sets: 5)
        G.applyLighterDay(to: &d)
        XCTAssertEqual(d.exercises[0].sets.filter { $0.phase == .work }.count, 3)
        XCTAssertEqual(d.exercises[0].sets.filter { $0.phase == .warmup }.count, 1)
        XCTAssertEqual(d.exercises[1].sets.count, 3)
        XCTAssertEqual(Set(d.exercises[0].sets.filter { $0.phase == .work }.compactMap(\.weightKg)), [100])
        XCTAssertEqual(d.exercises[0].sets.map(\.index), Array(0..<4))
        XCTAssertTrue(G.alreadyLighter(d), "taken once is enough")
    }

    func testALighterWeightKeepsTheSetsAndBothTakesBoth() {
        var d = draft(sets: 5)
        G.applyLighterDay(to: &d, choice: .lighterWeight, stepKg: { _ in 2.5 })
        XCTAssertEqual(d.exercises[0].sets.filter { $0.phase == .work }.compactMap(\.weightKg), Array(repeating: 90, count: 5))
        XCTAssertTrue(G.alreadyLighter(d))
        var both = draft(sets: 5)
        G.applyLighterDay(to: &both, choice: .both, stepKg: { _ in 2.5 })
        XCTAssertEqual(both.exercises[0].sets.filter { $0.phase == .work }.compactMap(\.weightKg), [90, 90, 90])
        var fewer = draft(sets: 5), plain = fewer
        G.applyLighterDay(to: &fewer, choice: .fewerSets, stepKg: { _ in 2.5 })
        G.applyLighterDay(to: &plain)
        XCTAssertEqual(fewer.exercises.map { $0.sets.count }, plain.exercises.map { $0.sets.count })
    }

    // MARK: Dial

    func testTheDialGovernsTheHints() {
        typealias P = ConversationLedger.Preferences
        XCTAssertTrue(G.mayCoach(P(), now: 0))
        XCTAssertTrue(G.mayCoach(P(level: .important), now: 0))
        XCTAssertFalse(G.mayCoach(P(level: .quiet), now: 0))
        XCTAssertFalse(G.mayCoach(P(pausedUntil: 100), now: 0))
        XCTAssertTrue(G.mayCoach(P(pausedUntil: 100), now: 200))
        XCTAssertFalse(G.mayCoach(P(voicesOff: [G.voiceKind]), now: 0))
        XCTAssertTrue(ConversationVoices.catalogue.contains { $0.kind == G.voiceKind && $0.switchable })
    }

    func testTheLighterDayCardIsALedgerTask() {
        let c = G.lighterDayCandidate(sessionStart: 42)
        XCTAssertEqual(c.id, "gymCoach.lighterDay.42")
        XCTAssertEqual(c.sort, .task)
        XCTAssertEqual(c.channel, .card)
        let p = ConversationLedger.Preferences(level: .important)
        XCTAssertTrue(ConversationLedger.admit(c, entries: [], preferences: p, today: "2026-12-18", now: 0).speaks)
        XCTAssertFalse(ConversationLedger.admit(c, entries: [], preferences: .init(level: .quiet),
                                                today: "2026-12-18", now: 0).speaks)
    }
}
