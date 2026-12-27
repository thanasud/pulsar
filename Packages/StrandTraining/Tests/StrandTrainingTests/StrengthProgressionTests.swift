import XCTest
@testable import StrandTraining

/// Triple progression, the training-max wave, weights that exist and the one-rep max as a range (S2.5, S5.6).
final class StrengthProgressionTests: XCTestCase {
    private func session(_ kg: Double, _ reps: [Int], min: Int = 8) -> ProgressionSession {
        ProgressionSession(weightKg: kg, completedReps: reps, targetReps: Array(repeating: min, count: reps.count))
    }

    private func triple(_ last: ProgressionSession, extra: Int? = nil) -> ProgressionPrescription {
        TrainingProgressionEngine.next(
            configuration: .init(policy: .tripleProgression, weightIncrementKg: 2, repsMin: 8, repsMax: 10, extraSets: extra),
            history: [last], mode: .weightReps, currentWeightKg: 20, currentReps: 8, currentSets: 3)
    }

    func testTripleProgressionGoesRepetitionsThenSetsThenWeight() {
        let reps = triple(session(20, [8, 8, 8]))
        XCTAssertEqual(reps, .init(weightKg: 20, reps: 9, setCount: 3, reason: .addRepetition))
        let set = triple(session(20, [10, 10, 10]))
        XCTAssertEqual(set, .init(weightKg: 20, reps: 8, setCount: 4, reason: .addSet))
        let within = triple(session(20, [9, 9, 9, 9]))
        XCTAssertEqual(within, .init(weightKg: 20, reps: 10, setCount: 4, reason: .addRepetition))
        let weight = triple(session(20, [10, 10, 10, 10]))
        XCTAssertEqual(weight, .init(weightKg: 22, reps: 8, setCount: 3, reason: .topOfRepRange))
        XCTAssertEqual(triple(session(20, [10, 10, 10, 10]), extra: 2).reason, .addSet)
    }

    func testTripleProgressionRepeatsAfterAMissAndAfterASessionCutShort() {
        XCTAssertEqual(triple(session(20, [8, 7, 6])), .init(weightKg: 20, reps: 8, setCount: 3, reason: .repeatTarget))
        XCTAssertEqual(triple(session(20, [10, 10])).reason, .repeatTarget)
    }

    // MARK: Training max

    private let plan = TrainingMaxPlan(trainingMaxKg: 100, from: "2026-12-01", incrementKg: 2.5)
    private func top(_ day: Int, _ kg: Double, _ reps: Int) -> TrainingMaxPlan.Session {
        .init(day: String(format: "2026-12-%02d", day), topWeightKg: kg, topReps: reps)
    }

    func testTheWaveWalksItsWeeksByLoggedSessions() {
        XCTAssertEqual(plan.state(sessions: []).week, 1)
        XCTAssertEqual(plan.state(sessions: [top(1, 85, 8)]).week, 2)
        let light = plan.state(sessions: [top(1, 85, 8), top(4, 90, 5), top(8, 95, 2)])
        XCTAssertTrue(light.isLightWeek)
        let next = plan.state(sessions: [top(1, 85, 8), top(4, 90, 5), top(8, 95, 2), top(11, 60, 5)])
        XCTAssertEqual(next, .init(wave: 2, week: 1, isLightWeek: false, trainingMaxKg: 102.5, lastChange: .raised))
        // A session before the training max was set does not count.
        XCTAssertEqual(plan.state(sessions: [.init(day: "2026-11-30", topWeightKg: 85, topReps: 5)]).week, 1)
    }

    func testAShortWaveHoldsAndTwoInARowTakeTheMaxBack() {
        var noLight = plan; noLight.lightWeek = false
        let short = [top(1, 85, 5), top(2, 90, 2), top(3, 95, 1)]
        XCTAssertEqual(noLight.state(sessions: short).lastChange, .held)
        XCTAssertEqual(noLight.state(sessions: short).trainingMaxKg, 100)
        let twice = short + [top(4, 85, 5), top(5, 90, 3), top(6, 80, 1)]
        XCTAssertEqual(noLight.state(sessions: twice).lastChange, .lowered)
        XCTAssertEqual(noLight.state(sessions: twice).trainingMaxKg, 90, accuracy: 0.001)
    }

    func testTheSetsOfAWeekAndTheirBackOff() {
        let sets = plan.sets(for: plan.state(sessions: []), stepKg: 2.5)
        XCTAssertEqual(sets.map(\.targetWeightKg), [65, 75, 85])
        XCTAssertEqual(sets.map(\.repsMin), [5, 5, 5])
        XCTAssertEqual(sets.map(\.intensifier), [.none, .none, .amrap])
        var back = plan; back.backOff = .firstSet; back.backOffSets = 5; back.backOffReps = 5
        XCTAssertEqual(back.sets(for: back.state(sessions: []), stepKg: 2.5).suffix(5).map(\.targetWeightKg),
                       Array(repeating: 65, count: 5))
        let light = TrainingMaxPlan.State(wave: 1, week: 4, isLightWeek: true, trainingMaxKg: 100, lastChange: nil)
        XCTAssertEqual(back.sets(for: light, stepKg: 2.5).map(\.targetWeightKg), [40, 50, 60])
        XCTAssertEqual(back.sets(for: light, stepKg: 2.5).map(\.intensifier), [.none, .none, .none])
    }

    func testASuggestedTrainingMaxIsNinetyPerCentRoundedDown() {
        XCTAssertEqual(TrainingMaxPlan.suggested(oneRepMaxKg: 113, stepKg: 2.5), 100)
        XCTAssertEqual(TrainingMaxPlan.suggested(oneRepMaxKg: 100, stepKg: 2.5), 90)
        XCTAssertNil(TrainingMaxPlan.suggested(oneRepMaxKg: nil, stepKg: 2.5))
    }

    // MARK: Old data

    func testAConfigurationWrittenBeforeTheNewFieldsStillDecodes() throws {
        let old = #"{"policy":"double_progression","weightIncrementKg":2.5,"durationIncrementS":5,"repsMin":6,"repsMax":10,"failuresBeforeDeload":3,"deloadFactor":0.9,"bodyweightMaxSets":6}"#
        let value = try JSONDecoder().decode(ProgressionConfiguration.self, from: Data(old.utf8))
        XCTAssertEqual(value.policy, .doubleProgression)
        XCTAssertNil(value.trainingMax)
        XCTAssertNil(value.extraSets)
        let new = ProgressionConfiguration(policy: .trainingMax, trainingMax: plan)
        XCTAssertEqual(try JSONDecoder().decode(ProgressionConfiguration.self, from: JSONEncoder().encode(new)), new)
    }

    // MARK: Owned weights

    private func fitted(_ kg: Double, now: Double?, reason: ProgressionReason = .topOfRepRange) -> ProgressionPrescription {
        TrainingProgressionEngine.fitted(.init(weightKg: kg, reps: 8, setCount: 3, reason: reason),
                                         loads: [10, 12, 16, 20], currentWeightKg: now, lastReps: 12)
    }

    func testAStepUpTakesTheNextWeightThatExists() {
        XCTAssertEqual(fitted(14, now: 12).weightKg, 16)
        XCTAssertEqual(fitted(14, now: 12).reps, 8)
        XCTAssertEqual(fitted(22, now: 20), .init(weightKg: 20, reps: 13, setCount: 3, reason: .addRepetition))
        XCTAssertEqual(fitted(18, now: 20, reason: .stalledDeload).weightKg, 16)
        XCTAssertEqual(fitted(12, now: 12, reason: .repeatTarget).weightKg, 12)
    }

    func testOwnedWeightsArePerPlaceAndSurviveTheirEncoding() {
        let owned = OwnedWeights().setting([12, 10, 10, -1, 16], kind: "dumbbell", place: .home)
        XCTAssertEqual(owned.loads(equipmentIds: ["dumbbell", "bench"], place: .home), [10, 12, 16])
        XCTAssertNil(owned.loads(equipmentIds: ["dumbbell"], place: nil))
        XCTAssertNil(owned.loads(equipmentIds: ["barbell"], place: .home))
        XCTAssertEqual(OwnedWeights.decode(owned.encode()), owned)
        XCTAssertEqual(owned.setting([], kind: "dumbbell", place: .home), OwnedWeights())
        XCTAssertEqual(OwnedWeights.decode("nonsense"), OwnedWeights())
        XCTAssertEqual(OwnedWeights.nearest(14, in: [12, 16]), 12)
    }

    // MARK: One-rep max

    func testTheOneRepMaxIsARangeAroundTheAppsOneEstimate() throws {
        let five = try XCTUnwrap(OneRepMaxRange(weightKg: 100, reps: 5))
        XCTAssertEqual(five.middleKg, 100 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(five.lowKg, 112.5, accuracy: 0.05)
        XCTAssertGreaterThan(five.highKg, five.middleKg)
        XCTAssertFalse(five.isRough)
        let twelve = try XCTUnwrap(OneRepMaxRange(weightKg: 100, reps: 12))
        XCTAssertTrue(twelve.isRough)
        XCTAssertGreaterThan(twelve.highKg - twelve.lowKg, five.highKg - five.lowKg)
        XCTAssertEqual(OneRepMaxRange(weightKg: 100, reps: 1)?.highKg, 100)
        XCTAssertNil(OneRepMaxRange(weightKg: 100, reps: 13))
        XCTAssertNil(OneRepMaxRange(weightKg: 0, reps: 5))
        XCTAssertEqual(OneRepMaxRange.best(of: [(80, 10), (100, 3)])?.middleKg ?? 0, 110, accuracy: 0.001)
    }

    // MARK: Warm-up

    func testTheStandardWarmUpIsTheRampTheAppAlwaysSuggested() {
        let old = WarmupPlanner.suggestedSets(firstWorkSetKg: 100, mode: .weightReps, incrementKg: 2.5)
        let new = WarmupPlanner.suggestedSets(firstWorkSetKg: 100, mode: .weightReps, incrementKg: 2.5, steps: WarmupSteps.standard)
        XCTAssertEqual(old.map(\.targetWeightKg), new.map(\.targetWeightKg))
        XCTAssertEqual(old.map(\.repsMin), new.map(\.repsMin))
        XCTAssertEqual(WarmupSteps.decode(nil), WarmupSteps.standard)
        XCTAssertEqual(WarmupSteps.decode("[]"), WarmupSteps.standard)
    }

    func testOwnStepsAreOrderedKeptBelowTheWorkSetAndMergedWhenEqual() {
        let steps = WarmupSteps.decode(#"[{"share":0.7,"reps":3},{"share":0.4,"reps":8},{"share":2,"reps":1}]"#)
        XCTAssertEqual(steps.map(\.share), [0.4, 0.7, 0.9])
        let sets = WarmupPlanner.suggestedSets(firstWorkSetKg: 100, mode: .weightReps, incrementKg: 2.5, steps: steps)
        XCTAssertEqual(sets.map(\.targetWeightKg), [40, 70, 90])
        XCTAssertEqual(sets.map(\.repsMin), [8, 3, 1])
        let owned = WarmupPlanner.suggestedSets(firstWorkSetKg: 16, mode: .weightReps, incrementKg: 2, steps: steps, loads: [8, 12, 16])
        XCTAssertEqual(owned.map(\.targetWeightKg), [8, 12])
    }
}
