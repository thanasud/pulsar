import XCTest
import StrandAnalytics
import StrandTraining
@testable import StrandCore

/// The athlete model against synthetic athletes whose true values are known (AGENTS.md: a method must track a
/// varying input, not match one case). Critical speed is recovered for three runners with different speeds and D′,
/// with noise, easy runs, a GPS glitch and an old effort mixed in; strength gains and recovery times for two people
/// each; little data falls back to the prior with a population label.
final class AthleteModelTests: XCTestCase {

    let today = "2026-12-10"
    let maxHR = 190.0

    // MARK: - Synthetic runs

    /// A deterministic noise source in [-1, 1].
    struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    struct Piece { let seconds: Double; let speed: Double; let hrFrom: Double; let hrTo: Double }

    /// A run sampled every 5 s: cumulative distance and heart rate.
    func run(_ day: String, _ pieces: [Piece], family: PlannedDay.Family = .running) -> AthleteModelInputs.Workout {
        var trace: [AthleteModelInputs.TracePoint] = [.init(seconds: 0, distanceM: 0)]
        var hr: [AthleteModelInputs.HeartRatePoint] = []
        var t = 0.0, d = 0.0
        for piece in pieces {
            let steps = Int(piece.seconds / 5)
            for k in 1...steps {
                t += 5; d += piece.speed * 5
                trace.append(.init(seconds: t, distanceM: d))
                hr.append(.init(seconds: t, bpm: piece.hrFrom + (piece.hrTo - piece.hrFrom) * Double(k) / Double(steps)))
            }
        }
        return AthleteModelInputs.Workout(startTs: 0, day: day, startMinute: 7 * 60, family: family, durationS: t,
                                          distanceM: d, avgHr: hr.map(\.bpm).reduce(0, +) / Double(hr.count),
                                          maxHr: hr.map(\.bpm).max(), trace: trace, heartRate: hr)
    }

    /// Warm-up, one hard effort of `minutes` at the speed the CS model gives (times `1 + noise`), cool-down.
    func effortRun(_ day: String, cs: Double, dPrime: Double, minutes: Double, noise: Double) -> AthleteModelInputs.Workout {
        let v = (cs + dPrime / (minutes * 60)) * (1 + noise)
        return run(day, [Piece(seconds: 600, speed: 0.7 * cs, hrFrom: 0.62 * maxHR, hrTo: 0.72 * maxHR),
                         Piece(seconds: minutes * 60, speed: v, hrFrom: 0.80 * maxHR, hrTo: 0.96 * maxHR),
                         Piece(seconds: 480, speed: 0.65 * cs, hrFrom: 0.85 * maxHR, hrTo: 0.70 * maxHR)])
    }

    func easyRun(_ day: String, cs: Double, minutes: Double = 45) -> AthleteModelInputs.Workout {
        run(day, [Piece(seconds: minutes * 60, speed: 0.72 * cs, hrFrom: 0.66 * maxHR, hrTo: 0.72 * maxHR)])
    }

    /// Eight weeks of a runner: four efforts of 3, 6, 10 and 14 minutes on different days with ±1.5 % noise, six easy
    /// runs, a GPS glitch (3 minutes far too fast at an easy heart rate) and a very fast effort ten weeks ago.
    func runner(cs: Double, dPrime: Double, seed: UInt64) -> [AthleteModelInputs.Workout] {
        var noise = Noise(state: seed)
        var runs: [AthleteModelInputs.Workout] = []
        for (i, minutes) in [3.0, 6, 10, 14].enumerated() {
            runs.append(effortRun(PlannedWeek.addDays(today, -(5 + 10 * i)), cs: cs, dPrime: dPrime, minutes: minutes,
                                  noise: 0.015 * noise.next()))
        }
        for i in 0..<6 { runs.append(easyRun(PlannedWeek.addDays(today, -(2 + 8 * i)), cs: cs)) }
        runs.append(run(PlannedWeek.addDays(today, -20), [
            Piece(seconds: 900, speed: 0.72 * cs, hrFrom: 0.66 * maxHR, hrTo: 0.70 * maxHR),
            Piece(seconds: 180, speed: 1.35 * cs, hrFrom: 0.70 * maxHR, hrTo: 0.72 * maxHR),
            Piece(seconds: 900, speed: 0.72 * cs, hrFrom: 0.70 * maxHR, hrTo: 0.72 * maxHR)]))
        runs.append(effortRun(PlannedWeek.addDays(today, -70), cs: cs * 1.3, dPrime: dPrime, minutes: 8, noise: 0))
        return runs
    }

    // MARK: - Critical speed

    func testRecoversThreeDifferentCriticalSpeedsWithinFourPercent() {
        let cases: [(cs: Double, dPrime: Double, seed: UInt64)] = [(3.2, 150, 1), (3.8, 220, 2), (4.4, 300, 3)]
        var recovered: [Double] = []
        for c in cases {
            let result = AthleteModel.criticalSpeed(runs: runner(cs: c.cs, dPrime: c.dPrime, seed: c.seed),
                                                    maxHeartRate: maxHR, today: today)
            let fit = try? XCTUnwrap(result.fit, "no fit for CS \(c.cs): \(String(describing: result.refusal))")
            guard let fit else { continue }
            XCTAssertEqual(fit.criticalSpeed, c.cs, accuracy: 0.04 * c.cs, "CS \(c.cs)")
            // D′ is kept only as instrumentation; it still lands in the right region on clean efforts.
            XCTAssertEqual(fit.dPrime, c.dPrime, accuracy: 0.5 * c.dPrime)
            XCTAssertEqual(fit.efforts.count, 4, "one effort per length; slices, warm-ups and the glitch left out")
            recovered.append(fit.criticalSpeed)
            print(String(format: "CS %.1f m/s, D' %.0f m -> CS %.3f, D' %.0f, R2 %.5f, SE %.3f", c.cs, c.dPrime,
                         fit.criticalSpeed, fit.dPrime, fit.rSquared, fit.standardError))
        }
        // The estimate tracks the input: three different runners, three ordered values.
        XCTAssertEqual(recovered.count, 3)
        XCTAssertEqual(recovered, recovered.sorted())
    }

    func testTheProfileCarriesCriticalSpeedAsPersonalWithABandAndNoDPrime() {
        var inputs = AthleteModelInputs(maxHeartRate: MaxHeartRate.resolve(override: maxHR, age: 40))
        inputs.workouts = runner(cs: 3.8, dPrime: 220, seed: 9)
        let profile = AthleteModel.estimate(inputs: inputs, today: today)
        let cs = try? XCTUnwrap(profile.criticalSpeed)
        XCTAssertEqual(cs?.basis, .personal, "habitual-data CS is an estimate, never a measurement")
        XCTAssertEqual(cs?.observations, 4)
        XCTAssertLessThan(cs?.low ?? 0, cs?.value ?? 0)
        XCTAssertGreaterThanOrEqual((cs?.high ?? 0) - (cs?.value ?? 0), 0.03 * 3.8 - 1e-9)
        XCTAssertNil(profile.dPrime, "D′ from habitual data is never planned with")
        XCTAssertFalse(StudioConstants.csUseDPrimeFromHabitualData)
    }

    func testSplitOnlyTimeTrialsRecoverCriticalSpeed() {
        // Three time trials recorded with 400 m splits: 800, 1600 and 3200 m on CS 3.8 m/s, D′ 180 m.
        let cs = 3.8, dPrime = 180.0
        var runs: [AthleteModelInputs.Workout] = []
        for (i, meters) in [800.0, 1600, 3200].enumerated() {
            let seconds = (meters - dPrime) / cs
            let splits = Int(meters / 400)
            let trace = (0...splits).map { k in
                AthleteModelInputs.TracePoint(seconds: seconds * Double(k) / Double(splits), distanceM: 400 * Double(k))
            }
            let hr = stride(from: 5.0, through: seconds, by: 5).map {
                AthleteModelInputs.HeartRatePoint(seconds: $0, bpm: (0.80 + 0.16 * $0 / seconds) * maxHR)
            }
            runs.append(.init(startTs: 0, day: PlannedWeek.addDays(today, -(3 + 7 * i)), startMinute: 600,
                              family: .running, durationS: seconds, distanceM: meters, trace: trace, heartRate: hr))
        }
        let result = AthleteModel.criticalSpeed(runs: runs, maxHeartRate: maxHR, today: today)
        XCTAssertEqual(result.fit?.criticalSpeed ?? 0, cs, accuracy: 0.01 * cs)
        XCTAssertEqual(result.fit?.dPrime ?? 0, dPrime, accuracy: 5)
    }

    func testTooFewEffortsGiveNoCriticalSpeed() {
        let runs = [effortRun(PlannedWeek.addDays(today, -4), cs: 4, dPrime: 200, minutes: 6, noise: 0),
                    easyRun(PlannedWeek.addDays(today, -2), cs: 4), easyRun(PlannedWeek.addDays(today, -9), cs: 4)]
        let result = AthleteModel.criticalSpeed(runs: runs, maxHeartRate: maxHR, today: today)
        XCTAssertNil(result.fit)
        XCTAssertEqual(result.refusal, .tooFewEfforts)
    }

    func testOneSteadyHardRunIsNotThreeEfforts() {
        // A 15-minute time trial at even pace: every shorter window is a slice of it, so there is one effort.
        let runs = [run(PlannedWeek.addDays(today, -3), [Piece(seconds: 900, speed: 4.2, hrFrom: 0.85 * maxHR,
                                                               hrTo: 0.97 * maxHR)])]
        let result = AthleteModel.criticalSpeed(runs: runs, maxHeartRate: maxHR, today: today)
        XCTAssertNil(result.fit)
        XCTAssertEqual(result.refusal, .tooFewEfforts)
    }

    func testEffortsOfSimilarLengthGiveNoCriticalSpeed() {
        let runs = [3.0, 4.0, 5.2].enumerated().map { i, minutes in
            effortRun(PlannedWeek.addDays(today, -(3 + 6 * i)), cs: 4, dPrime: 200, minutes: minutes, noise: 0)
        }
        let result = AthleteModel.criticalSpeed(runs: runs, maxHeartRate: maxHR, today: today)
        XCTAssertNil(result.fit)
        XCTAssertEqual(result.refusal, .effortsTooSimilar)
    }

    func testEffortsWithoutAHighHeartRateAtTheirEndDoNotCount() {
        // The same efforts as a full runner, but the heart rate never passes 80 % of the maximum: nothing is
        // near-maximal, so there is no critical speed.
        let runs = [3.0, 6, 10, 14].enumerated().map { i, minutes in
            run(PlannedWeek.addDays(today, -(3 + 6 * i)), [
                Piece(seconds: 600, speed: 2.8, hrFrom: 120, hrTo: 130),
                Piece(seconds: minutes * 60, speed: 4 + 200 / (minutes * 60), hrFrom: 130, hrTo: 150)])
        }
        XCTAssertEqual(AthleteModel.criticalSpeed(runs: runs, maxHeartRate: maxHR, today: today).refusal,
                       .tooFewEfforts)
        XCTAssertEqual(AthleteModel.criticalSpeed(runs: runs, maxHeartRate: nil, today: today).refusal,
                       .noMaximumHeartRate)
    }

    // MARK: - Strength

    /// Twelve weeks, two sessions a week, three lifts whose e1RM grows by `gain` a week.
    func lifter(gain: Double, weeks: Int = 12, sessionsPerWeek: Int = 2) -> [AthleteModelInputs.StrengthSet] {
        var sets: [AthleteModelInputs.StrengthSet] = []
        let lifts: [(key: String, region: TrainingBodyRegion, start: Double)] =
            [("anatomy:bench", .chest, 80), ("anatomy:squat", .legs, 110), ("anatomy:row", .back, 70)]
        for w in 0..<weeks {
            for s in 0..<sessionsPerWeek {
                let daysAgo = (weeks - 1 - w) * 7 + (s == 0 ? 4 : 1)
                let day = PlannedWeek.addDays(today, -daysAgo)
                let weeksFromNow = -Double(daysAgo) / 7
                for lift in lifts {
                    let weight = lift.start * pow(1 + gain, weeksFromNow + Double(weeks))
                    for _ in 0..<3 {
                        sets.append(.init(sessionId: "s\(w)-\(s)", day: day, exerciseKey: lift.key, region: lift.region,
                                          weightKg: weight, reps: 5, rir: 2))
                    }
                }
            }
        }
        return sets
    }

    func testRecoversTwoDifferentWeeklyStrengthGains() {
        for gain in [0.010, 0.003] {
            let evaluation = AthleteModel.evaluate(
                inputs: AthleteModelInputs(strengthSets: lifter(gain: gain), experience: .intermediate), today: today)
            XCTAssertEqual(evaluation.personalStrengthGain ?? -1, gain, accuracy: 0.0005, "gain \(gain)")
            let estimate = evaluation.profile.strengthGainPerWeek
            XCTAssertEqual(estimate?.basis, .personal)
            XCTAssertEqual(estimate?.observations, 72)
            // Shrunk toward the intermediate prior by 6 of 78 parts.
            let expected = (72 * gain + 6 * AthleteModel.strengthGainPrior(.intermediate)) / 78
            XCTAssertEqual(estimate?.value ?? 0, expected, accuracy: 1e-6)
        }
    }

    func testLittleStrengthDataIsThePopulationPrior() {
        let sets = lifter(gain: 0.02, weeks: 1, sessionsPerWeek: 2)
        let profile = AthleteModel.estimate(inputs: AthleteModelInputs(strengthSets: sets, experience: .beginner),
                                            today: today)
        XCTAssertEqual(profile.strengthGainPerWeek?.basis, .population)
        XCTAssertEqual(profile.strengthGainPerWeek?.value, AthleteModel.strengthGainPrior(.beginner))
        // Volume tolerance below eight weeks: the published range, labelled population.
        let chest = profile.volumeTolerance[.chest]
        XCTAssertEqual(chest?.basis, .population)
        XCTAssertEqual(chest?.low, 6)
        XCTAssertEqual(chest?.high, 10)
    }

    func testShrinkageMovesFromThePriorToTheWearerWithMoreSessions() {
        let few = StudioEstimate.shrunk(personal: 0.02, observations: 6, prior: 0.005, priorStrength: 6, spread: 0.01)
        let many = StudioEstimate.shrunk(personal: 0.02, observations: 60, prior: 0.005, priorStrength: 6, spread: 0.01)
        XCTAssertEqual(few.value, 0.0125, accuracy: 1e-9)
        XCTAssertGreaterThan(many.value, few.value)
        XCTAssertLessThan(many.high - many.low, few.high - few.low)
    }

    func testOneRepMaxUsesTheAppsEpleyAndLabelsASingleAsMeasured() {
        let sets: [AthleteModelInputs.StrengthSet] = [
            .init(sessionId: "a", day: PlannedWeek.addDays(today, -3), exerciseKey: "anatomy:bench", region: .chest,
                  weightKg: 100, reps: 5, rir: 2),
            .init(sessionId: "b", day: PlannedWeek.addDays(today, -10), exerciseKey: "anatomy:squat", region: .legs,
                  weightKg: 150, reps: 1, rir: 0),
            .init(sessionId: "c", day: PlannedWeek.addDays(today, -200), exerciseKey: "anatomy:row", region: .back,
                  weightKg: 90, reps: 5),
        ]
        let e1rm = AthleteModel.oneRepMax(sets: sets, today: today)
        XCTAssertEqual(e1rm["anatomy:bench"]?.value ?? 0, OneRepMax.epley(weightKg: 100, reps: 5, rir: 2)!, accuracy: 1e-9)
        XCTAssertEqual(e1rm["anatomy:bench"]?.basis, .personal)
        XCTAssertEqual(e1rm["anatomy:squat"]?.value, 150)
        XCTAssertEqual(e1rm["anatomy:squat"]?.basis, .measured)
        XCTAssertNil(e1rm["anatomy:row"], "outside the twelve-week window")
    }

    func testVolumeKneeIsFoundWhereProgressStopsRising() {
        // Progress rises with sets up to 12 a week, then stays flat.
        let pairs: [(sets: Double, change: Double)] = [4, 6, 8, 10, 12, 14, 16, 18, 20].map { s in
            (s, 0.005 * min(s, 12))
        }
        XCTAssertEqual(AthleteModel.hingeKnee(pairs), 12)
        // A straight rise has no knee.
        XCTAssertNil(AthleteModel.hingeKnee([4, 8, 12, 16].map { ($0, 0.004 * $0) }))
    }

    // MARK: - Recovery

    /// Twenty weeks of daily Charge near 65 with a heavy leg session every Monday; Charge is low for
    /// `daysDown` mornings after it.
    func recoveryInputs(daysDown: Int) -> AthleteModelInputs {
        var noise = Noise(state: UInt64(daysDown) + 7)
        var charge: [String: Double] = [:]
        var sets: [AthleteModelInputs.StrengthSet] = []
        for d in 0..<180 { charge[PlannedWeek.addDays(today, -d)] = 65 + 2 * noise.next() }
        for week in 0..<20 {
            let day = PlannedWeek.addDays(today, -(7 * week + 6))
            for k in 0..<daysDown { charge[PlannedWeek.addDays(day, k + 1)] = 38 + 3 * noise.next() }
            for i in 0..<8 {
                sets.append(.init(sessionId: "legs\(week)", day: day, exerciseKey: "anatomy:squat", region: .legs,
                                  weightKg: 100, reps: 5, rir: Double(i % 3)))
            }
        }
        return AthleteModelInputs(strengthSets: sets, charge: charge)
    }

    func testRecoversTwoDifferentRecoveryTimes() {
        let slow = AthleteModel.estimate(inputs: recoveryInputs(daysDown: 2), today: today).recoveryHours
        let fast = AthleteModel.estimate(inputs: recoveryInputs(daysDown: 0), today: today).recoveryHours
        let slowLegs = slow[.heavyLowerBody], fastLegs = fast[.heavyLowerBody]
        XCTAssertEqual(slowLegs?.basis, .personal)
        XCTAssertEqual(fastLegs?.basis, .personal)
        // 72 h and 24 h, shrunk toward the 60 h prior by 3 of about 23 parts.
        XCTAssertEqual(slowLegs?.value ?? 0, 72, accuracy: 6)
        XCTAssertEqual(fastLegs?.value ?? 0, 24, accuracy: 8)
        XCTAssertGreaterThan((slowLegs?.value ?? 0) - (fastLegs?.value ?? 0), 30)
        // Kinds without sessions are the topic-10 prior, labelled population.
        XCTAssertEqual(fast[.intervals]?.basis, .population)
        XCTAssertEqual(fast[.intervals]?.value, AthleteModel.recoveryPrior(.intervals).hours)
        XCTAssertEqual(fast[.easyEndurance]?.observations, 0)
    }

    // MARK: - Labels and habits

    func testBasisLabelsFollowWhereEachValueCameFrom() {
        func profile(maxHR: MaxHeartRate.Resolved, vo2: MeasuredVO2.Reading?) -> AthleteProfile {
            AthleteModel.estimate(inputs: AthleteModelInputs(maxHeartRate: maxHR, vo2max: vo2), today: today)
        }
        XCTAssertEqual(profile(maxHR: MaxHeartRate.resolve(override: 188, age: 40), vo2: nil).maxHeartRate?.basis,
                       .measured)
        XCTAssertEqual(profile(maxHR: MaxHeartRate.resolve(override: nil, age: 40, measured: 195), vo2: nil)
            .maxHeartRate?.basis, .personal)
        let formula = profile(maxHR: MaxHeartRate.resolve(override: nil, age: 40), vo2: nil).maxHeartRate
        XCTAssertEqual(formula?.basis, .population)
        XCTAssertEqual(formula?.value, MaxHeartRate.gellish(age: 40))
        XCTAssertNil(profile(maxHR: MaxHeartRate.resolve(override: nil, age: 0), vo2: nil).maxHeartRate)
        let lab = MeasuredVO2.Reading(value: 48, source: .lab, day: today, note: nil)
        let watch = MeasuredVO2.Reading(value: 44, source: .appleHealth, day: today, note: nil)
        XCTAssertEqual(profile(maxHR: MaxHeartRate.resolve(override: nil, age: 0), vo2: lab).vo2max?.basis, .measured)
        XCTAssertEqual(profile(maxHR: MaxHeartRate.resolve(override: nil, age: 0), vo2: watch).vo2max?.basis, .personal)
        XCTAssertNil(profile(maxHR: MaxHeartRate.resolve(override: nil, age: 0), vo2: nil).vo2max)
    }

    func testHabitsAdherenceStartTimesAndRestingHeartRate() {
        var inputs = AthleteModelInputs()
        // Mondays: four planned, all done at 7:00. Thursdays: four planned, one done.
        for week in 1...4 {
            let monday = PlannedWeek.addDays(PlannedWeek.weekStart(containing: today, weekStart: .monday), -7 * week)
            let thursday = PlannedWeek.addDays(monday, 3)
            inputs.plannedDays.append(PlannedDay(id: "m\(week)", day: monday, source: .studio, intent: .moderate,
                                                 family: .running, title: "Run", durationMin: 40, status: .done,
                                                 createdAt: 0, updatedAt: 0))
            inputs.plannedDays.append(PlannedDay(id: "t\(week)", day: thursday, source: .studio, intent: .hard,
                                                 family: .running, title: "Run", durationMin: 40,
                                                 status: week == 1 ? .done : .skipped, createdAt: 0, updatedAt: 0))
            inputs.workouts.append(.init(startTs: 0, day: monday, startMinute: 420, family: .running, durationS: 1_800))
            if week == 1 {
                inputs.workouts.append(.init(startTs: 0, day: thursday, startMinute: 1_080, family: .running,
                                             durationS: 2_400))
            }
        }
        for d in 0..<14 { inputs.restingHeartRate[PlannedWeek.addDays(today, -d)] = 50 + Double(d % 3) }
        let profile = AthleteModel.estimate(inputs: inputs, today: today)
        // Every endurance sport is counted over the same four weeks: 480 minutes on the bike are 120 a week.
        var rides = inputs
        rides.workouts += (1...4).map { .init(startTs: 0, day: PlannedWeek.addDays(today, -7 * $0 + 1), startMinute: 600,
                                              family: .cycling, durationS: 7_200) }
        rides.workouts.append(.init(startTs: 0, day: today, startMinute: 600, family: .strength, durationS: 3_600))
        let rider = AthleteModel.estimate(inputs: rides, today: today)
        XCTAssertEqual(rider.recentMinutesPerWeek, [.running: 33, .cycling: 120])
        XCTAssertEqual(rider.weeklyMinutes(.cycling), 120)
        XCTAssertEqual(rider.weeklyEnduranceMinutes, 153)
        let monday = profile.adherenceByWeekday[.monday], thursday = profile.adherenceByWeekday[.thursday]
        XCTAssertEqual(monday?.basis, .personal)
        // Shrunk to the overall 5 of 8 with the weight of four entries: (4·1 + 4·0.625) / 8.
        XCTAssertEqual(monday?.value ?? 0, 0.8125, accuracy: 1e-9)
        XCTAssertEqual(thursday?.value ?? 0, 0.4375, accuracy: 1e-9)
        XCTAssertEqual(profile.usualStartByWeekday[.monday], 420)
        XCTAssertNil(profile.usualStartByWeekday[.thursday], "one session is no usual time")
        XCTAssertEqual(profile.restingHeartRate?.value, 51)
        XCTAssertEqual(profile.restingHeartRate?.basis, .personal)
        // Kept: Mondays 30 of 40 minutes, the Thursday 40 of 40; shrunk to 1.0 with the weight of three.
        XCTAssertEqual(profile.durationKept?.value ?? 0, (5 * 0.75 + 3 * 1.0) / 8, accuracy: 1e-9)
        // The last 30 days hold three Mondays and the 40-minute Thursday; four weeks hold 130 minutes.
        XCTAssertEqual(profile.longestRecentMinutes[.running], 40)
        XCTAssertEqual(profile.recentRunMinutesPerWeek, 33)
        XCTAssertEqual(profile.recentMinutesPerWeek, [.running: 33])
    }
}
