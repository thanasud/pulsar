import XCTest
@testable import StrandTraining

/// What is laid over a session's draft when it is built (S2.1, S2.2, S5.6). Every case checks that the routine itself
/// stays as it was written.
final class StrengthDraftRulesTests: XCTestCase {
    private let bench = TrainingExercise(id: "bench", title: "Bench", mode: .weightReps, primaryMuscleId: "chest",
                                         equipmentIds: ["barbell"])
    private var library: [String: TrainingExercise] { ["bench": bench] }
    private let programId = UUID()

    private func routine(sets: Int = 3) -> TrainingRoutine {
        TrainingRoutine(title: "A", exercises: [RoutineExercise(exerciseId: "bench", sets: (0..<sets).map { _ in
            RoutineSetPlan(targetWeightKg: 80, repsMin: 8, repsMax: 8)
        })], programId: programId)
    }
    private func program(_ routine: TrainingRoutine, block: TrainingProgramBlock? = nil) -> TrainingProgram {
        TrainingProgram(id: programId, title: "P", block: block, schedule: [.monday: [routine.id]], isActive: true)
    }
    private func draft(_ routine: TrainingRoutine) -> WorkoutDraft {
        NativeWorkoutEngine.draft(title: "", day: "2026-12-22", startTs: 0, routines: [routine])
    }
    private func workout(_ day: String, _ kg: Double, reps: Int = 8) -> NativeWorkout {
        let start = Int(TrainingBlockState.date(day)!.timeIntervalSince1970) + 36_000
        return NativeWorkout(id: UUID(), title: "", startedAt: start, endedAt: start + 3_600, plannedDay: day, routineIds: [],
                             exercises: [NativeWorkoutExercise(exerciseId: "bench", sets: (0..<3).map {
            NativeWorkoutSet(index: $0, weightKg: kg, reps: reps, isCompleted: true)
        })], tracker: nil)
    }
    @discardableResult
    private func dose(_ draft: inout WorkoutDraft, _ routine: TrainingRoutine, _ program: TrainingProgram,
                      _ adjustments: StrengthAdjustments = .init(), workouts: [NativeWorkout] = [],
                      answers: [MuscleSessionFeedback] = [], today: String = "2026-12-22") -> Set<UUID> {
        StrengthDraftRules.applyDoses(to: &draft, routines: [routine], programs: [program], allRoutines: [routine],
                                      workouts: workouts, answers: answers, adjustments: adjustments, exercises: library,
                                      today: today) { $0.plannedDay }
    }

    func testAnAcceptedDoseIsInTheDraftAndNotInTheRoutine() {
        let r = routine()
        var d = draft(r)
        dose(&d, r, program(r))
        XCTAssertEqual(d.exercises[0].sets.count, 3, "nothing accepted, nothing changed")
        dose(&d, r, program(r), StrengthAdjustments(doses: [.init(programId: programId, muscleId: "chest", sets: 1)]))
        XCTAssertEqual(d.exercises[0].sets.count, 4)
        XCTAssertEqual(d.exercises[0].sets.last?.weightKg, d.exercises[0].sets.first?.weightKg)
        XCTAssertEqual(r.exercises[0].sets.count, 3)
    }

    func testADoseLeavesATrainingMaxAlone() {
        var r = routine()
        r.exercises[0].progression = ProgressionConfiguration(policy: .trainingMax)
        var d = draft(r)
        dose(&d, r, program(r), StrengthAdjustments(doses: [.init(programId: programId, muscleId: "chest", sets: 1)]))
        XCTAssertEqual(d.exercises[0].sets.count, 3)
    }

    /// The three sets of a training max rise. The heavy one stays on an easier day, or the wave would count as failed.
    func testFewerSetsLeaveTheHeaviestOne() {
        var r = routine()
        for (i, kg) in [65.0, 75, 85].enumerated() { r.exercises[0].sets[i].targetWeightKg = kg }
        var d = draft(r)
        StrengthAdjustments.ease(0, in: &d, sets: true, weight: false, stepKg: 2.5, loads: nil)
        XCTAssertEqual(d.exercises[0].sets.map(\.weightKg), [75, 85])
        XCTAssertEqual(d.exercises[0].sets.map(\.index), [0, 1])
        var same = draft(routine())
        let first = same.exercises[0].sets.prefix(2).map(\.id)
        StrengthAdjustments.ease(0, in: &same, sets: true, weight: false, stepKg: 2.5, loads: nil)
        XCTAssertEqual(same.exercises[0].sets.map(\.id), first, "among equals the last one goes")
    }

    func testAnAssistedMovementGetsNoWarmupOutOfItsHelp() {
        XCTAssertEqual(WarmupPlanner.suggestedSets(firstWorkSetKg: 40, mode: .assistedBodyweight, incrementKg: 2.5), [])
        XCTAssertEqual(WarmupPlanner.suggestedSets(firstWorkSetKg: 40, mode: .weightReps, incrementKg: 2.5).count, 3)
    }

    func testABlockWithRisingSetsAddsOneAfterAGoodWeek() {
        let r = routine()
        var block = TrainingProgramBlock(weeks: 6, startedOn: "2026-12-14")
        block.volumeRamp = VolumeRampPlan(experience: .intermediate)
        let good = workout("2026-12-15", 80)
        let answer = MuscleSessionFeedback(workoutId: good.id, day: "2026-12-15", muscleId: "chest", load: .right)
        var d = draft(r)
        let lighter = dose(&d, r, program(r, block: block), workouts: [good], answers: [answer])
        XCTAssertEqual(d.exercises[0].sets.count, 4)
        XCTAssertTrue(lighter.isEmpty)
    }

    func testTwoBadSignalsMakeTheNextWeekLighter() {
        let r = routine(sets: 4)
        var block = TrainingProgramBlock(weeks: 6, startedOn: "2026-12-14")
        block.volumeRamp = VolumeRampPlan(experience: .intermediate)
        let log = [workout("2026-12-15", 80), workout("2026-12-18", 80)]
        let answers = log.map { MuscleSessionFeedback(workoutId: $0.id, day: $0.plannedDay, muscleId: "chest", load: .tooMuch) }
        var d = draft(r)
        let lighter = dose(&d, r, program(r, block: block), workouts: log, answers: answers)
        XCTAssertLessThan(d.exercises[0].sets.count, 4)
        XCTAssertEqual(lighter, [d.exercises[0].id])
    }

    func testATrainingMaxWritesItsWeekAndKeepsWarmupsAndDoneSets() {
        let r = routine()
        var d = draft(r)
        d.exercises[0].sets[0].phase = .warmup
        let plan = TrainingMaxPlan(trainingMaxKg: 100, from: "2026-12-01", incrementKg: 2.5)
        StrengthDraftRules.applyTrainingMax(plan, sessions: [], easier: nil, stepKg: 2.5, loads: nil, exerciseAt: 0, in: &d)
        XCTAssertEqual(d.exercises[0].sets.map(\.phase), [.warmup, .work, .work, .work])
        XCTAssertEqual(d.exercises[0].sets.dropFirst().map(\.weightKg), [65, 75, 85])
        XCTAssertEqual(d.exercises[0].sets.map(\.index), [0, 1, 2, 3])
        XCTAssertEqual(d.exercises[0].progressionReason, .trainingMaxWeek)
    }

    func testAnEasierDayTakesTheLightWeekAndTheWaveWaits() {
        let r = routine()
        var d = draft(r)
        let plan = TrainingMaxPlan(trainingMaxKg: 100, from: "2026-12-01", incrementKg: 2.5)
        StrengthDraftRules.applyTrainingMax(plan, sessions: [], easier: .lightWeek, stepKg: 2.5, loads: nil, exerciseAt: 0, in: &d)
        XCTAssertEqual(d.exercises[0].sets.map(\.weightKg), [40, 50, 60])
        XCTAssertEqual(d.exercises[0].progressionReason, .lightWeek)
        let after = plan.state(sessions: [.init(day: "2026-12-22", topWeightKg: 60, topReps: 5)])
        XCTAssertEqual(after.week, 1)
    }

    func testAShortCircuitOrTrainingMaxFromJSONGetsItsLimitsAndDefaults() throws {
        let circuit = try JSONDecoder().decode(CircuitPlan.self, from: Data(
            #"{"groupId":"\#(UUID().uuidString)","kind":"on_the_minute","intervalSeconds":0}"#.utf8))
        XCTAssertGreaterThan(circuit.intervalSeconds, 0)
        XCTAssertEqual(circuit.rounds, 3)
        let max = try JSONDecoder().decode(TrainingMaxPlan.self, from: Data(
            #"{"trainingMaxKg":100,"from":"2026-12-01","backOff":"light"}"#.utf8))
        XCTAssertEqual(max, TrainingMaxPlan(trainingMaxKg: 100, from: "2026-12-01", backOff: .light))
    }

    func testATrainingMaxTakesTheWeightsThatExist() {
        let r = routine()
        var d = draft(r)
        StrengthDraftRules.applyTrainingMax(TrainingMaxPlan(trainingMaxKg: 40, from: "2026-12-01"), sessions: [], easier: nil,
                                            stepKg: 2, loads: [20, 24, 28, 32], exerciseAt: 0, in: &d)
        for kg in d.exercises[0].sets.compactMap(\.weightKg) { XCTAssertTrue([20, 24, 28, 32].contains(kg)) }
    }

    func testALightSessionIsNotWhereTheNextOneStarts() {
        let log = [workout("2026-12-15", 80), workout("2026-12-18", 70)]
        let eased = StrengthAdjustments(days: ["2026-12-18": .lighterWeight])
        XCTAssertEqual(eased.withoutLightSessions(log, today: "2026-12-22") { $0.plannedDay }.flatMap(\.exercises).count, 1)
        XCTAssertEqual(eased.withoutLightSessions([log[1]], today: "2026-12-22") { $0.plannedDay }, [log[1]],
                       "with nothing else to go by the light session stays")
        let fewer = StrengthAdjustments(days: ["2026-12-18": .fewerSets])
        XCTAssertEqual(fewer.withoutLightSessions(log, today: "2026-12-22") { $0.plannedDay }, log)
    }

    func testSetCountsTheAppChangedAreNoWishOfTheWearers() {
        let r = routine(), w = workout("2026-12-22", 80)
        func eased(_ a: StrengthAdjustments = .init(), _ p: TrainingProgram? = nil) -> Bool {
            RoutineStructureUpdate.setsAreEased(w, program: p ?? program(r), adjustments: a, day: "2026-12-22")
        }
        XCTAssertFalse(eased())
        XCTAssertTrue(eased(StrengthAdjustments(days: ["2026-12-22": .both])))
        XCTAssertFalse(eased(StrengthAdjustments(days: ["2026-12-22": .lighterWeight])))
        XCTAssertTrue(eased(StrengthAdjustments(doses: [.init(programId: programId, muscleId: "chest", sets: 1)])))
        var block = TrainingProgramBlock(weeks: 6, startedOn: "2026-12-14")
        block.volumeRamp = VolumeRampPlan(experience: .beginner)
        XCTAssertTrue(eased(.init(), program(r, block: block)))
    }
}
