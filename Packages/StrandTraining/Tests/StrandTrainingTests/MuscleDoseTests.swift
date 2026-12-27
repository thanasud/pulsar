import XCTest
@testable import StrandTraining

/// Feedback per muscle, sets that rise inside a block, and what the wearer accepted on top (S2.1, S2.2, S2.3, S2.5).
final class MuscleDoseTests: XCTestCase {
    private let bench = TrainingExercise(id: "bench", title: "Bench", mode: .weightReps, primaryMuscleId: "chest",
                                         secondaryMuscleIds: ["triceps"], equipmentIds: ["barbell"])
    private let fly = TrainingExercise(id: "fly", title: "Fly", mode: .weightReps, primaryMuscleId: "upper_chest")
    private let squat = TrainingExercise(id: "squat", title: "Squat", mode: .weightReps, primaryMuscleId: "quadriceps")
    private var library: [String: TrainingExercise] { Dictionary(uniqueKeysWithValues: [bench, fly, squat].map { ($0.id, $0) }) }

    private func workout(_ day: String, _ entries: [(String, Double, Int, Int)], id: UUID = UUID()) -> NativeWorkout {
        let start = Int(TrainingBlockState.date(day)!.timeIntervalSince1970) + 36_000
        return NativeWorkout(id: id, title: "", startedAt: start, endedAt: start + 3_600, plannedDay: day, routineIds: [],
                             exercises: entries.map { id, kg, reps, sets in
            NativeWorkoutExercise(exerciseId: id, sets: (0..<sets).map {
                NativeWorkoutSet(index: $0, weightKg: kg, reps: reps, isCompleted: true)
            })
        }, tracker: nil)
    }

    // MARK: Signals

    func testPainAndLoadOutrankPerformance() {
        XCTAssertEqual(MuscleFeedback.signal(jointPain: .clear, load: .couldDoMore, performance: .better), .tooMuch)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: MuscleSessionFeedback.JointPain.none, load: .tooMuch, performance: .better), .tooMuch)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: nil, load: .hard, performance: .worse), .tooMuch)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: .some, load: .couldDoMore, performance: .better), .hold)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: nil, load: nil, performance: .worse), .hold)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: nil, load: .couldDoMore, performance: .same), .room)
        XCTAssertEqual(MuscleFeedback.signal(jointPain: nil, load: nil, performance: nil), .fine)
    }

    func testPumpAndSorenessNeverChangeAnything() {
        let id = UUID()
        let log = [workout("2026-12-01", [("bench", 100, 5, 3)], id: id)]
        func reading(_ pump: Int?, _ sore: Int?) -> [MuscleFeedback.Reading] {
            MuscleFeedback.readings(workouts: log, answers: [.init(workoutId: id, day: "2026-12-01", muscleId: "chest",
                                                                  load: .right, pump: pump, soreness: sore)],
                                    exercises: library, since: "2026-12-01", day: \.plannedDay)
        }
        XCTAssertEqual(reading(nil, nil), reading(0, 3))
        XCTAssertEqual(reading(nil, nil).map(\.signal), [.fine])
    }

    func testPerformanceReadsTheMusclesOwnLastSessions() {
        let past = [workout("2026-12-01", [("bench", 100, 5, 3)]), workout("2026-12-04", [("bench", 100, 5, 3)])]
        func now(_ kg: Double) -> MuscleFeedback.Performance? {
            MuscleFeedback.performance(of: "chest", in: workout("2026-12-08", [("bench", kg, 5, 3)]), earlier: past, exercises: library)
        }
        XCTAssertEqual(now(105), .better)
        XCTAssertEqual(now(101), .same)
        XCTAssertEqual(now(95), .worse)
        XCTAssertNil(MuscleFeedback.performance(of: "quadriceps", in: past[1], earlier: past, exercises: library))
    }

    func testPartsBelongToTheirMuscleAndOneSetIsNotAskedAbout() {
        XCTAssertEqual(MuscleFeedback.toAsk(workout("2026-12-01", [("fly", 10, 12, 2), ("bench", 80, 5, 1), ("squat", 80, 5, 1)]),
                                            exercises: library), ["chest"])
    }

    // MARK: Offers without a rising block

    private let program = UUID()
    private func offers(_ signals: [MuscleFeedback.Signal], sets: Int = 12, answered: Set<String> = [], from: Int = 10) -> [MuscleDoseOffer] {
        let readings = signals.enumerated().map {
            MuscleFeedback.Reading(day: "2026-12-\(from + $0.offset)", muscleId: "chest", signal: $0.element)
        }
        return MuscleDoseOffer.evaluate(programId: program, readings: readings, weeklySets: ["chest": sets], accepted: [:],
                                        experience: .intermediate, answered: answered)
    }

    func testLessIsOfferedAtOnceAndMoreOnlyAfterTwoSessionsWithRoom() {
        XCTAssertEqual(offers([.fine, .tooMuch]).map(\.sets), [-1])
        XCTAssertEqual(offers([.room]), [])
        XCTAssertEqual(offers([.room, .room]).map(\.sets), [1])
        XCTAssertEqual(offers([.room, .room], sets: 16), [], "never past the range")
        XCTAssertEqual(offers([.fine, .tooMuch], answered: Set(offers([.fine, .tooMuch]).map(\.id))), [])
    }

    // MARK: The rising block

    private func block(final: Bool = false) -> TrainingProgramBlock {
        TrainingProgramBlock(weeks: 12, deloadInFinalWeek: final, startedOn: "2026-10-05",
                             volumeRamp: VolumeRampPlan(experience: .beginner))
    }
    private func day(_ week: Int, _ offset: Int = 0) -> String { StudioDay.add("2026-10-05", (week - 1) * 7 + offset) }
    private func week(_ w: Int, _ base: [String: Int], _ signals: [(Int, String, MuscleFeedback.Signal)],
                      block: TrainingProgramBlock? = nil) -> VolumeRamp.Week? {
        var offsets: [Int: Int] = [:]
        return VolumeRamp.week(block: block ?? self.block(), today: day(w), baseSets: base, readings: signals.map { s in
            offsets[s.0, default: -1] += 1
            return .init(day: day(s.0, offsets[s.0]!), muscleId: s.1, signal: s.2)
        })
    }

    func testSetsRiseByOneAWeekOnlyForAMuscleThatWasTrained() {
        let base = ["chest": 6, "lats": 6, "calves": 6]
        let two = week(2, base, [(1, "chest", .fine), (1, "lats", .hold)])
        XCTAssertEqual(two?.dose("chest"), .init(muscleId: "chest", baseSets: 6, sets: 7, reason: .rising))
        XCTAssertEqual(two?.dose("lats")?.reason, .held)
        XCTAssertEqual(two?.dose("calves")?.sets, 6)
        XCTAssertEqual(week(1, base, [])?.dose("chest")?.reason, .start)
    }

    func testAWeekAtTheUpperBoundIsFollowedByALighterOneAndANewStart() {
        let base = ["chest": 8, "lats": 8, "calves": 8]
        let fine = (1...6).map { ($0, "chest", MuscleFeedback.Signal.fine) }
        XCTAssertEqual(week(3, base, fine)?.dose("chest")?.sets, 10)
        XCTAssertEqual(week(4, base, fine)?.dose("chest"), .init(muscleId: "chest", baseSets: 8, sets: 4, reason: .lighterAtUpperBound))
        XCTAssertEqual(week(4, base, fine)?.isLighter, false, "one of three muscles")
        XCTAssertEqual(week(5, base, fine)?.dose("chest")?.sets, 8)
        XCTAssertEqual(week(6, base, fine)?.dose("chest")?.sets, 9)
        XCTAssertEqual(week(6, ["chest": 14], fine)?.dose("chest")?.sets, 14, "a plan above the range neither rises nor rests for it")
    }

    func testOneBadSignalTakesASetAndTwoTakeTheWeek() {
        let base = ["chest": 7, "lats": 7, "calves": 7]
        XCTAssertEqual(week(2, base, [(1, "chest", .tooMuch)])?.dose("chest"), .init(muscleId: "chest", baseSets: 7, sets: 6, reason: .reduced))
        XCTAssertEqual(week(3, base, [(1, "chest", .tooMuch), (2, "chest", .tooMuch)])?.dose("chest")?.reason, .lighterAfterSignals)
        XCTAssertEqual(week(2, base, [(1, "chest", .tooMuch), (1, "chest", .tooMuch)])?.dose("chest")?.reason, .lighterAfterSignals)
        XCTAssertEqual(week(4, base, [(1, "chest", .tooMuch), (2, "chest", .fine), (3, "chest", .tooMuch)])?.dose("chest")?.reason, .reduced)
    }

    func testHalfThePlanDueTakesTheWholePlan() {
        let both = [(1, "chest", MuscleFeedback.Signal.tooMuch), (1, "chest", .tooMuch), (1, "lats", .fine)]
        let w = week(2, ["chest": 7, "lats": 7], both)
        XCTAssertEqual(w?.isLighter, true)
        XCTAssertEqual(w?.dose("lats")?.reason, .lighterWithPlan)
        XCTAssertEqual(week(3, ["chest": 7, "lats": 7], both)?.dose("lats")?.sets, 7)
    }

    func testTheBlocksOwnLighterWeekCountsAndNoSettingMeansNoRamp() {
        XCTAssertEqual(week(12, ["chest": 7], [], block: block(final: true))?.isLighter, true)
        XCTAssertNil(VolumeRamp.week(block: TrainingProgramBlock(startedOn: "2026-10-05"), today: day(2), baseSets: ["chest": 7], readings: []))
    }

    func testWeeklySetsReachTheSessionsOneByOne() {
        let a = UUID(), b = UUID(), twice = UUID()
        let slots = [VolumeRamp.Slot(lineId: a, muscleId: "chest", sets: 4, perWeek: 1), .init(lineId: b, muscleId: "chest", sets: 3, perWeek: 1),
                     .init(lineId: twice, muscleId: "lats", sets: 3, perWeek: 2)]
        XCTAssertEqual(VolumeRamp.weeklySets(slots), ["chest": 7, "lats": 6])
        XCTAssertEqual(VolumeRamp.sets(slots, deltas: ["chest": 1]), [a: 4, b: 4, twice: 3])
        XCTAssertEqual(VolumeRamp.sets(slots, deltas: ["chest": 9])[a], 6)
        XCTAssertEqual(VolumeRamp.sets(slots, deltas: ["lats": 1])[twice], 3, "one set would be two a week")
        XCTAssertEqual(VolumeRamp.sets(slots, deltas: ["lats": 2])[twice], 4)
        XCTAssertEqual(VolumeRamp.sets(slots, deltas: ["chest": -2]), [a: 3, b: 2, twice: 3])
    }

    func testABlockAndAPlanWrittenBeforeTheRampStillDecode() throws {
        let old = #"{"weeks":8,"deloadInFinalWeek":true,"deloadFactor":0.9,"progression":"weeklyLoad","startedOn":"2026-12-01"}"#
        XCTAssertNil(try JSONDecoder().decode(TrainingProgramBlock.self, from: Data(old.utf8)).volumeRamp)
        XCTAssertEqual(try JSONDecoder().decode(TrainingProgramBlock.self, from: JSONEncoder().encode(block())), block())
    }

    // MARK: Accepted adjustments

    private func draft() -> WorkoutDraft {
        WorkoutDraft(title: "", startedAt: 0, plannedDay: "2026-12-22", exercises: [
            NativeWorkoutExercise(exerciseId: "bench", sets: [
                NativeWorkoutSet(index: 0, phase: .warmup, weightKg: 40, reps: 6),
                NativeWorkoutSet(index: 1, weightKg: 100, reps: 5), NativeWorkoutSet(index: 2, weightKg: 100, reps: 5),
                NativeWorkoutSet(index: 3, intensifier: .amrap, weightKg: 100, reps: 5)]),
            NativeWorkoutExercise(exerciseId: "squat", sets: [NativeWorkoutSet(index: 0, weightKg: 140, reps: 3)])])
    }

    func testAnAcceptedDayEasesTheDraftAndNothingElse() {
        var a = StrengthAdjustments()
        a.take(day: "2026-12-22", choice: .fewerSets, offerId: "strengthDay:2026-12-22")
        var d = draft()
        a.apply(to: &d, day: "2026-12-22", stepKg: { _ in 2.5 })
        XCTAssertEqual(d.exercises[0].sets.count, 3)
        XCTAssertEqual(d.exercises[0].sets.map(\.weightKg), [40, 100, 100])
        XCTAssertEqual(d.exercises[1].sets.count, 1)
        XCTAssertEqual(d.exercises[0].progressionReason, .easierDay)
        var other = draft()
        a.apply(to: &other, day: "2026-12-23", stepKg: { _ in 2.5 })
        XCTAssertEqual(other, draft().with(updatedAt: other.updatedAt, ids: other))
        a.takeBack(day: "2026-12-22")
        XCTAssertTrue(a.days.isEmpty)
    }

    func testALighterWeightIsRoundedDownAndNeverStartsTheNextSession() {
        var a = StrengthAdjustments()
        a.take(day: "2026-12-22", choice: .lighterWeight)
        var d = draft()
        a.apply(to: &d, day: "2026-12-22", stepKg: { _ in 2.5 }, loads: { $0.exerciseId == "squat" ? [100, 120, 140] : nil })
        XCTAssertEqual(d.exercises[0].sets.map(\.weightKg), [40, 90, 90, 90])
        XCTAssertEqual(d.exercises[0].sets.last?.intensifier, TrainingSetIntensifier.none)
        XCTAssertEqual(d.exercises[1].sets[0].weightKg, 120)
        XCTAssertTrue(a.isLightSession("bench", lifted: "2026-12-22", today: "2026-12-25"))
        XCTAssertFalse(a.isLightSession("bench", lifted: "2026-12-20", today: "2026-12-25"))
    }

    func testAnEasedExerciseIsNotEasedFromItsOwnLighterSession() {
        var a = StrengthAdjustments()
        a.ease("bench", from: "2026-12-20")
        XCTAssertNotNil(a.eased("bench", on: "2026-12-26"))
        XCTAssertNil(a.eased("bench", on: "2026-12-27"))
        XCTAssertTrue(a.isLightSession("bench", lifted: "2026-12-20", today: "2026-12-23"))
        XCTAssertFalse(a.isLightSession("bench", lifted: "2026-12-20", today: "2026-12-28"), "after the spell the climb starts there")
        XCTAssertEqual(StrengthAdjustments.decode(a.encode()), a)
        XCTAssertEqual(StrengthAdjustments.decode("{}"), StrengthAdjustments())
        XCTAssertEqual(StrengthAdjustments.decode(#"{"days":{"2026-12-22":"unknown"}}"#), StrengthAdjustments())
    }

    func testAcceptedDosesAddUpAndCanBeTakenBack() {
        var a = StrengthAdjustments()
        for offer in offers([.fine, .tooMuch]) { a.accept(offer, today: "2026-12-12") }
        XCTAssertEqual(a.doses(of: program), ["chest": -1])
        for offer in offers([.fine, .tooMuch]) { a.accept(offer, today: "2026-12-12") }
        XCTAssertEqual(a.doses(of: program), ["chest": -1], "a second tap counts once")
        for offer in offers([.room, .room], from: 12) { a.accept(offer, today: "2026-12-14") }
        XCTAssertEqual(a.doses, [])
    }

    // MARK: The day's offer

    private var routine: TrainingRoutine {
        TrainingRoutine(title: "A", exercises: [RoutineExercise(exerciseId: "bench", sets: RoutineSetPlan.defaults(for: .weightReps, count: 4))])
    }

    func testTheMorningOfferNamesBothWays() {
        let easy = StrengthDayOffer.evaluate(today: "2026-12-22", routines: [routine], advice: .easy)
        XCTAssertEqual(easy?.ways.map(\.choice), [.fewerSets, .lighterWeight, .both])
        XCTAssertEqual(easy?.ways.first?.setsNow, 4)
        XCTAssertEqual(easy?.ways.first?.setsThen, 3)
        XCTAssertEqual(easy?.ways.last?.loadShare, 0.9)
        XCTAssertEqual(StrengthDayOffer.evaluate(today: "2026-12-22", routines: [routine], advice: .rest)?.ways.first?.choice, .both)
    }

    func testTheMorningOfferStaysQuietWhenItHasNothingToAdd() {
        func offer(_ advice: MorningAdviceLevel?, lane: MorningAdviceLane? = nil, ill: Bool = false, studio: Bool = false,
                   lighter: Bool = false, a: StrengthAdjustments = .init()) -> StrengthDayOffer? {
            StrengthDayOffer.evaluate(today: "2026-12-22", routines: [routine], advice: advice, lane: lane, illness: ill,
                                      studioCovers: studio, alreadyLighter: lighter, adjustments: a)
        }
        XCTAssertNil(offer(.steady)); XCTAssertNil(offer(nil)); XCTAssertNil(offer(.easy, lane: .cardio))
        XCTAssertNil(offer(.easy, ill: true)); XCTAssertNil(offer(.easy, studio: true)); XCTAssertNil(offer(.easy, lighter: true))
        var declined = StrengthAdjustments(); declined.decline("strengthDay:2026-12-22", today: "2026-12-22")
        XCTAssertNil(offer(.easy, a: declined))
        XCTAssertNil(StrengthDayOffer.evaluate(today: "2026-12-22", routines: [], advice: .easy))
    }

    // MARK: Standstill

    private func lift(_ values: [Double], every: Int = 4, end: String = "2026-12-20") -> [LighterWeekOffer.Session] {
        values.enumerated().map { .init(day: StudioDay.add(end, (Int($0.offset) - values.count + 1) * every), e1rmKg: $0.element) }
    }

    func testALiftThatStoppedMovingIsOfferedALighterSpellOnItsOwn() {
        func stall(_ values: [Double], every: Int = 4, dieting: Bool = false, lighter: Bool = false,
                   a: StrengthAdjustments = .init()) -> [ExerciseStall.Offer] {
            ExerciseStall.evaluate(exercises: [("bench", lift(values, every: every))], today: "2026-12-22", dieting: dieting,
                                   wholePlanLighter: lighter, adjustments: a)
        }
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100.5]).map(\.sessions), [4])
        XCTAssertEqual(stall([95, 97, 99, 101, 103]), [])
        XCTAssertEqual(stall([100, 100, 100, 100]), [], "three sessions after the best are too few")
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100], every: 2), [], "eight days are too short")
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100], dieting: true), [])
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100], lighter: true), [])
        var eased = StrengthAdjustments(); eased.ease("bench", from: "2026-12-21")
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100], a: eased), [])
        var no = StrengthAdjustments(); no.decline("stall:bench:2026-12-20", today: "2026-12-20")
        XCTAssertEqual(stall([95, 100, 100, 99, 100, 100], a: no), [])
    }
}

private extension WorkoutDraft {
    /// The same draft with another's random ids, so only what a rule changed can differ.
    func with(updatedAt: Int, ids other: WorkoutDraft) -> WorkoutDraft {
        var copy = WorkoutDraft(id: other.id, title: title, startedAt: startedAt, plannedDay: plannedDay, exercises: other.exercises)
        copy.updatedAt = updatedAt
        for e in copy.exercises.indices {
            for s in copy.exercises[e].sets.indices {
                copy.exercises[e].sets[s].weightKg = exercises[e].sets[s].weightKg
                copy.exercises[e].sets[s].reps = exercises[e].sets[s].reps
            }
        }
        return copy
    }
}
