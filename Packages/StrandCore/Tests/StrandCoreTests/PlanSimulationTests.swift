import XCTest
import StrandAnalytics
import StrandTraining
@testable import StrandCore

// Analysis migration required: no. Tests of a computation on read.

final class PlanSimulationTests: XCTestCase {

    // 2027-01-04 is a Monday.
    let start = "2027-01-04"

    func profile(cs: StudioEstimate? = nil, gain: StudioEstimate? = nil, oneRM: [String: StudioEstimate] = [:],
                 adherence: [TrainingWeekday: StudioEstimate] = [:]) -> AthleteProfile {
        AthleteProfile(oneRepMax: oneRM, strengthGainPerWeek: gain, criticalSpeed: cs,
                       maxHeartRate: StudioEstimate(value: 190, basis: .measured),
                       restingHeartRate: StudioEstimate(value: 60, basis: .measured),
                       adherenceByWeekday: adherence, computedFor: start, sex: .male)
    }

    func run(_ weekday: TrainingWeekday, _ minutes: Int, _ effort: StudioEffort,
             family: PlannedDay.Family = .running) -> StudioSession {
        StudioSession(family: family, effort: effort, title: "", weekday: weekday, minutes: minutes,
                      content: .endurance(StudioEndurance(steps: [])))
    }

    func lift(_ weekday: TrainingWeekday, sets: [StudioSet]) -> StudioSession {
        StudioSession(family: .strength, effort: .hard, title: "", weekday: weekday, minutes: 60,
                      content: .strength(StudioStrength(exercises: [StudioExercise(exerciseId: "noop:squat", sets: sets)])))
    }

    func plan(_ phases: [StudioPhase], goals: [StudioGoal] = []) -> StudioPlan {
        StudioPlan(title: "t", goals: StudioGoalStack(goals), availability: StudioAvailability(days: []),
                   setup: StudioSetup(), startDay: start, phases: phases, createdAt: 0)
    }

    var everyDay: [TrainingWeekday] { TrainingWeekday.allCases }

    /// Banister's average-HR TRIMP written out by hand for the men's pair: minutes × x × 0.64 × e^(1.92x).
    func handTRIMP(minutes: Double, bpm: Double) -> Double {
        let x = (bpm - 60) / (190 - 60)
        return minutes * x * 0.64 * exp(1.92 * x)
    }

    // MARK: Load and recurrence

    func testRecurrenceMatchesAHandComputedSeries() {
        // Week 1: an easy hour on Monday, a tempo half hour on Thursday. No history: the curve starts at zero.
        let p = plan([StudioPhase(kind: .base, weeks: 1, template: [run(.monday, 60, .easy), run(.thursday, 30, .tempo)])])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: [], from: start)
        XCTAssertEqual(forecast.days.count, 7)

        // Zone 2 middle is 65 % of 190, zone 3 middle 75 %.
        let loads = [handTRIMP(minutes: 60, bpm: 0.65 * 190), 0, 0, handTRIMP(minutes: 30, bpm: 0.75 * 190), 0, 0, 0]
        let a1 = 1 - exp(-1 / 42.0), a2 = 1 - exp(-1 / 7.0)
        var ctl = 0.0, atl = 0.0
        for (k, load) in loads.enumerated() {
            // Form is read the morning of the day: the balance after the day before (zero before day one).
            let morning = ctl - atl
            ctl += a1 * (load - ctl)
            atl += a2 * (load - atl)
            let d = forecast.days[k]
            XCTAssertEqual(d.day, StudioDay.add(start, k))
            XCTAssertEqual(d.load, load, accuracy: 1e-9)
            XCTAssertEqual(d.fitness, ctl, accuracy: 1e-9)
            XCTAssertEqual(d.fatigue, atl, accuracy: 1e-9)
            XCTAssertEqual(d.form, morning, accuracy: 1e-9)
        }
    }

    func testSeedingFromHistoryContinuesTheRealCurve() {
        let history = (1...60).map { PlanSimulation.DailyLoad(day: StudioDay.add(start, -$0), load: $0 % 2 == 0 ? 40 : 60) }
        let real = TrainingLoadEngine.evaluate(days: history, configuration: PlanSimulation.configuration)
        let p = plan([StudioPhase(kind: .base, weeks: 1, template: [run(.monday, 60, .easy)])])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: history, from: start)
        let load = handTRIMP(minutes: 60, bpm: 0.65 * 190)
        let ctl = real.ctl! + (1 - exp(-1 / 42.0)) * (load - real.ctl!)
        let atl = real.atl! + (1 - exp(-1 / 7.0)) * (load - real.atl!)
        XCTAssertEqual(forecast.days[0].fitness, ctl, accuracy: 1e-9)
        XCTAssertEqual(forecast.days[0].fatigue, atl, accuracy: 1e-9)
        // Without the history the same plan starts from zero, so the seed really came from the history.
        let cold = PlanSimulation.run(plan: p, profile: profile(), history: [], from: start)
        XCTAssertLessThan(cold.days[0].fitness, forecast.days[0].fitness)
        XCTAssertTrue(cold.past.isEmpty)
    }

    func testThePastShowsTheLastSixWeeksAndMeetsTheForecastWithoutASeam() {
        let history = (1...60).map { PlanSimulation.DailyLoad(day: StudioDay.add(start, -$0), load: $0 % 3 == 0 ? 90 : 30) }
        let p = plan([StudioPhase(kind: .base, weeks: 1, template: [run(.monday, 60, .easy)])])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: history, from: start)
        XCTAssertEqual(forecast.past.first?.day, StudioDay.add(start, -PlanSimulation.pastShownDays))
        XCTAssertEqual(forecast.past.last?.day, StudioDay.add(start, -1))
        XCTAssertEqual(forecast.past.count, PlanSimulation.pastShownDays)
        // Morning form: the first forecast day starts where the last past day's fitness and fatigue ended.
        let last = forecast.past.last!
        XCTAssertEqual(forecast.days[0].form, last.fitness - last.fatigue, accuracy: 1e-9)
    }

    func testAShortGapIsBridgedAtTheUsualLoad() {
        // History ends three days before the plan: the two days between carry the usual load (50).
        let history = (3...60).map { PlanSimulation.DailyLoad(day: StudioDay.add(start, -$0), load: 50) }
        let p = plan([StudioPhase(kind: .base, weeks: 1, template: [])])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: history, from: start)
        let bridged = TrainingLoadEngine.evaluate(
            days: history + [.init(day: StudioDay.add(start, -2), load: 50), .init(day: StudioDay.add(start, -1), load: 50),
                             .init(day: start, load: 0)],
            configuration: PlanSimulation.configuration)
        XCTAssertEqual(forecast.days[0].fitness, bridged.ctl!, accuracy: 1e-9)
    }

    func testATaperRaisesFormOnRaceDayAgainstTheWeekBefore() {
        let build = StudioPhase(kind: .build, weeks: 3, template: everyDay.map { run($0, 60, .tempo) })
        let taper = StudioPhase(kind: .taper, weeks: 1, template: [run(.monday, 30, .easy), run(.wednesday, 20, .tempo),
                                                                    run(.friday, 20, .easy)])
        let raceDay = StudioDay.add(start, 27)
        let race = StudioGoal(kind: .race, dueDay: raceDay, family: .running, distanceM: 10_000)
        let history = (1...60).map { PlanSimulation.DailyLoad(day: StudioDay.add(start, -$0), load: 60) }
        let forecast = PlanSimulation.run(plan: plan([build, taper], goals: [race]), profile: profile(),
                                          history: history, from: start)
        let form = Dictionary(uniqueKeysWithValues: forecast.days.map { ($0.day, $0.form) })
        XCTAssertGreaterThan(form[raceDay]!, form[StudioDay.add(raceDay, -7)]!)
        XCTAssertGreaterThan(form[raceDay]!, 0)
    }

    /// The race page's sentence about race day, over the same record: three runs a week for twelve weeks, the race on
    /// the tenth day. A 36-minute taper starts fresh, a hard week starts tired, and a record without training says nothing.
    func testRaceDayFormReadsATaperAsFreshAndAHardWeekAsTired() {
        let raceDay = StudioDay.add(start, 9)
        let steady = (1...84).map { back -> PlanSimulation.DailyLoad in
            let load: Double
            switch (84 - back) % 7 { case 1: load = 90; case 3: load = 55; case 6: load = 95; default: load = 0 }
            return PlanSimulation.DailyLoad(day: StudioDay.add(start, -back), load: load)
        }
        func read(_ sessions: [StudioSession], _ history: [PlanSimulation.DailyLoad]) -> RaceDayForm? {
            let p = plan([StudioPhase(kind: .taper, weeks: 2, template: sessions)])
            return RaceDayForm.read(PlanSimulation.run(plan: p, profile: profile(), history: history, from: start),
                                    raceDay: raceDay, today: start)
        }
        let taper = [run(.tuesday, 20, .easy), run(.saturday, 16, .easy)]
        let hard = everyDay.map { run($0, 90, .tempo) }
        XCTAssertTrue([.fresh, .veryFresh].contains(read(taper, steady)?.freshness))
        XCTAssertEqual(read(hard, steady)?.freshness, .tired)
        // The same taper after five weeks of recorded rest is no tired start, and without any training no statement.
        let rested = steady.map { d in d.day < StudioDay.add(start, -35) ? d : PlanSimulation.DailyLoad(day: d.day, load: 0) }
        XCTAssertNotEqual(read(taper, rested)?.freshness, .tired)
        XCTAssertNil(read(taper, steady.map { PlanSimulation.DailyLoad(day: $0.day, load: 0) }))
    }

    func testValleysAreLocalLowsBelowTheUsualRange() {
        let history = (1...60).map { PlanSimulation.DailyLoad(day: StudioDay.add(start, -$0), load: $0 % 2 == 0 ? 40 : 70) }
        let hard = StudioPhase(kind: .build, weeks: 1, template: everyDay.map { run($0, 90, .threshold) })
        let easy = StudioPhase(kind: .recovery, weeks: 1, template: [])
        let p = plan([hard, easy])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: history, from: start)
        XCTAssertFalse(forecast.valleys.isEmpty)
        let real = TrainingLoadEngine.evaluate(days: history, configuration: PlanSimulation.configuration)
        let usual = PlanSimulation.usualFormLow(real.points)!
        for valley in forecast.valleys {
            let i = forecast.days.firstIndex { $0.day == valley }!
            XCTAssertLessThan(forecast.days[i].form, usual)
            XCTAssertLessThan(forecast.days[i].form, forecast.days[i - 1].form)
            XCTAssertLessThanOrEqual(forecast.days[i].form, forecast.days[i + 1].form)
        }
        // The deepest point is the morning after the last hard day, the valley the screen marks.
        XCTAssertEqual(forecast.valleys, [StudioDay.add(start, 7)])
        // No history, no usual range, no valleys.
        XCTAssertEqual(PlanSimulation.run(plan: p, profile: profile(), history: [], from: start).valleys, [])
    }

    func testStrengthLaneUsesTheLanesWeightedSetsAndCardioIgnoresLifting() {
        let session = lift(.monday, sets: [StudioSet(kind: .warmup, repsMin: 5),
                                           StudioSet(repsMin: 5, rir: 2), StudioSet(repsMin: 5, rir: 2),
                                           StudioSet(repsMin: 5)])
        let expected = TrainingLoad.strengthLoad(setRpes: [8, 8, nil]).weightedSets
        XCTAssertEqual(PlanSimulation.strengthLoad(session), expected, accuracy: 1e-12)
        XCTAssertEqual(PlanSimulation.cardioLoad(session, profile: profile()), 0)
        XCTAssertEqual(PlanSimulation.strengthLoad(run(.monday, 60, .easy)), 0)
        let p = plan([StudioPhase(kind: .base, weeks: 1, template: [session])])
        let forecast = PlanSimulation.run(plan: p, profile: profile(), history: [], from: start, lane: .strength)
        XCTAssertEqual(forecast.days[0].load, expected, accuracy: 1e-12)
    }

    func testAStrollCarriesNoCardioLoadAndABriskWalkDoes() {
        // Zone 1 middle (55 % of 190) is 34 % of the reserve, below the moderate edge; zone 2 (65 %) is 49 %.
        XCTAssertEqual(PlanSimulation.cardioLoad(run(.monday, 60, .recovery, family: .walking), profile: profile()), 0)
        XCTAssertEqual(PlanSimulation.cardioLoad(run(.monday, 60, .easy, family: .walking), profile: profile()),
                       handTRIMP(minutes: 60, bpm: 0.65 * 190), accuracy: 1e-9)
    }

    func testStepsTakeTheirOwnTimeAndOpenStepsShareTheRest() {
        let steps = [StudioStep(role: .warmup, length: .open, target: .effort(.easy)),
                     StudioStep(role: .work, length: .seconds(240), target: .zone(5), children: [], repeats: 1),
                     StudioStep(role: .cooldown, length: .open, target: .effort(.recovery))]
        let s = StudioSession(family: .running, effort: .hard, title: "", weekday: .monday, minutes: 24,
                              content: .endurance(StudioEndurance(steps: steps)))
        let timed = PlanSimulation.timedSteps(s, profile: profile())
        XCTAssertEqual(timed.map(\.minutes), [10, 4, 10])
        for (got, want) in zip(timed.map(\.heartRate), [0.65 * 190, 0.95 * 190, 0.55 * 190]) {
            XCTAssertEqual(got, want, accuracy: 1e-9)
        }
    }

    // MARK: Goal outlooks

    func testRaceBandNeedsCriticalSpeedAndWidensWithFewerEfforts() {
        let race = StudioGoal(id: "r", kind: .race, dueDay: StudioDay.add(start, 27), family: .running, distanceM: 10_000)
        let p = plan([StudioPhase(kind: .build, weeks: 4, template: [run(.tuesday, 45, .easy), run(.saturday, 60, .easy)])],
                     goals: [race])
        let none = PlanSimulation.outlooks(plan: p, profile: profile(), from: start)
        XCTAssertEqual(none.first?.measure, .raceTimeS)
        XCTAssertNil(none.first?.expected)
        XCTAssertEqual(none.first?.coverage, 1)

        let few = PlanSimulation.outlooks(plan: p, profile: profile(cs: StudioEstimate(value: 4, basis: .personal,
                                                                                         observations: 3)), from: start)
        let many = PlanSimulation.outlooks(plan: p, profile: profile(cs: StudioEstimate(value: 4, basis: .personal,
                                                                                          observations: 12)), from: start)
        let a = few.first!.expected!, b = many.first!.expected!
        // The course model on a level course: CS held 30 minutes (7200 m), carried to 10 km by Riegel, run a little
        // inside the limit (steady, 98 percent of the speed).
        XCTAssertEqual(a.value, 1800 * pow(10_000 / 7200, 1.06) / 0.98, accuracy: 2)
        XCTAssertEqual(a.basis, .personal)
        XCTAssertLessThan(a.low, a.value)
        XCTAssertGreaterThan(a.high, a.value)
        XCTAssertGreaterThan(a.high - a.low, b.high - b.low)
    }

    /// The forecast, the solver and the race page answer "how long will I take" with one number.
    func testForecastShowsTheCourseModelsTime() throws {
        let cs = StudioEstimate(value: 4, basis: .personal, observations: 6)
        var race = StudioGoal(id: "r", kind: .race, dueDay: StudioDay.add(start, 27), family: .running, distanceM: 42_195)
        let p = plan([StudioPhase(kind: .build, weeks: 4, template: [run(.tuesday, 45, .easy)])], goals: [race])
        let level = try XCTUnwrap(EnduranceRace.levelTime(race, profile: profile(cs: cs)))
        let shown = PlanSimulation.outlooks(plan: p, profile: profile(cs: cs), from: start).first?.expected
        XCTAssertEqual(shown?.value ?? 0, level.valueS, accuracy: 1e-9)
        // Inside the 84.8 +/- 13.6 percent of critical speed Smyth & Muniz-Pumares (2020) saw in 25,000 marathoners.
        XCTAssertEqual(42_195 / level.valueS / 4, 0.848, accuracy: 0.136)
        // With the race page's own time (hills, weather) the forecast shows that one.
        let page = TimeRange(lowS: 13_000, valueS: 14_000, highS: 15_000)
        XCTAssertEqual(PlanSimulation.outlooks(plan: p, profile: profile(cs: cs), from: start, raceTimes: ["r": page])
            .first?.expected?.value, 14_000)
        // A result the wearer named goes before the speed read from training.
        race.race = RaceSetup(known: RunReference(distanceM: 21_097.5, seconds: 6_000))
        let known = try XCTUnwrap(EnduranceRace.levelTime(race, profile: profile()))
        XCTAssertEqual(known.valueS, 6_000 * pow(2, 1.10) / 0.98, accuracy: 5)
    }

    func testStrengthBandOnlyWithAPersonalGainRate() {
        let goal = StudioGoal(id: "s", kind: .strength, lifts: [.init(exerciseId: "noop:squat")])
        let p = plan([StudioPhase(kind: .accumulation, weeks: 4, template: [lift(.monday, sets: [StudioSet(repsMin: 5, rir: 2)])])],
                     goals: [goal])
        let oneRM = ["noop:squat": StudioEstimate(value: 100, low: 95, high: 105, basis: .personal, observations: 6)]

        let without = PlanSimulation.outlooks(plan: p, profile: profile(oneRM: oneRM), from: start).first!
        XCTAssertEqual(without.now, 100)
        XCTAssertNil(without.expected)

        let population = StudioEstimate(value: 0.01, low: 0, high: 0.02, basis: .population, observations: 0)
        XCTAssertNil(PlanSimulation.outlooks(plan: p, profile: profile(gain: population, oneRM: oneRM), from: start)
            .first!.expected)

        let personal = StudioEstimate(value: 0.01, low: 0.005, high: 0.015, basis: .personal, observations: 8)
        let band = PlanSimulation.outlooks(plan: p, profile: profile(gain: personal, oneRM: oneRM), from: start)
            .first!.expected!
        XCTAssertEqual(band.value, 100 * pow(1.01, 4), accuracy: 1e-9)
        XCTAssertEqual(band.low, 95 * pow(1.005, 4), accuracy: 1e-9)
        XCTAssertEqual(band.high, 105 * pow(1.015, 4), accuracy: 1e-9)
        XCTAssertEqual(band.basis, .personal)
        XCTAssertEqual(band.observations, 8)
    }

    /// The athlete model keys a lift by its `ExerciseIdentity` key while a goal names the catalogue id; the outlook
    /// finds the wearer's 1RM through the catalogue (found on the owner's data, 2026-12-11).
    func testStrengthOutlookFindsALiftKeyedByIdentity() throws {
        let catalog = TrainingStarterCatalog.exercises
        let bench = try XCTUnwrap(catalog.first { $0.id == "noop:barbell-bench-press" })
        let key = ExerciseIdentity.key(bench)
        XCTAssertNotEqual(key, bench.id)
        let goal = StudioGoal(id: "s", kind: .strength, lifts: [.init(exerciseId: bench.id)])
        let p = plan([StudioPhase(kind: .accumulation, weeks: 4, template: [lift(.monday, sets: [StudioSet(repsMin: 5, rir: 2)])])],
                     goals: [goal])
        let oneRM = [key: StudioEstimate(value: 100, low: 92, high: 108, basis: .personal, observations: 1)]
        XCTAssertNil(PlanSimulation.outlooks(plan: p, profile: profile(oneRM: oneRM), from: start).first!.now,
                     "without the catalogue the id cannot reach the key")
        XCTAssertEqual(PlanSimulation.outlooks(plan: p, profile: profile(oneRM: oneRM), from: start, catalog: catalog)
            .first!.now, 100)
    }

    func testHealthOutlookCountsWHOMinutesAndUsesOwnAdherence() {
        let goal = StudioGoal(id: "h", kind: .health)
        let p = plan([StudioPhase(kind: .maintenance, weeks: 2, template: [run(.monday, 50, .easy), run(.wednesday, 50, .easy),
                                                                           run(.friday, 25, .threshold)])],
                     goals: [goal])
        // Easy (zone 2) is moderate, threshold (zone 4, 85 % of 190) vigorous and counts double: 100 + 50.
        let plain = PlanSimulation.outlooks(plan: p, profile: profile(), from: start).first!
        XCTAssertEqual(plain.measure, .activeMinutesPerWeek)
        XCTAssertEqual(plain.expected?.value, 150)
        XCTAssertEqual(plain.expected?.basis, .population)
        XCTAssertEqual(plain.coverage, 1)

        let kept = StudioEstimate(value: 0.8, low: 0.6, high: 0.9, basis: .personal, observations: 12)
        let own = PlanSimulation.outlooks(plan: p, profile: profile(adherence: [.monday: kept, .wednesday: kept,
                                                                                .friday: kept]), from: start).first!
        XCTAssertEqual(own.expected!.value, 120, accuracy: 1e-9)
        XCTAssertEqual(own.expected!.low, 90, accuracy: 1e-9)
        XCTAssertEqual(own.expected!.high, 135, accuracy: 1e-9)
        XCTAssertEqual(own.expected!.basis, .personal)
    }
}
