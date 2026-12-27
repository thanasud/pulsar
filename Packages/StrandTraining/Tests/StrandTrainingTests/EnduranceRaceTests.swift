import XCTest
@testable import StrandTraining

final class EnduranceRaceTests: XCTestCase {

    // MARK: Fuel

    private func fuel(_ hours: Double, kg: Double = 70, sport: CourseSport = .running,
                      change: (inout FuelInput) -> Void = { _ in }) -> FuelPlan {
        var x = FuelInput(seconds: hours * 3_600, sport: sport, weightKg: kg)
        change(&x)
        return RaceFuel.plan(x)!
    }

    func testCarbohydrateGrowsWithTheTime() {
        XCTAssertEqual(fuel(0.6).carbsPerHour, 0...0)
        XCTAssertFalse(fuel(0.6).notes.contains(.sweetSip))
        XCTAssertTrue(fuel(1).notes.contains(.sweetSip))
        XCTAssertEqual(fuel(1.6).carbsPerHour, 30...60)
        XCTAssertEqual(fuel(4).carbsPerHour, 45...60)
        XCTAssertEqual(fuel(12, sport: .trail).carbsPerHour, 30...50)
        let trained = fuel(4) { $0.trainedCarbsPerHour = 140 }
        XCTAssertEqual(trained.carbsPerHour, 75...90)                  // never above 90
        XCTAssertTrue(trained.notes.contains(.mixedSugars))
        XCTAssertNil(RaceFuel.plan(FuelInput(seconds: 0, sport: .running, weightKg: 70)))
        XCTAssertNil(RaceFuel.plan(FuelInput(seconds: .nan, sport: .running, weightKg: 70)))
    }

    func testDrinkNeverExceedsTheSweatOrTheCeiling() {
        for sweat in stride(from: 0.0, through: 3.5, by: 0.1) { for h in [1.5, 4, 14] {
            let p = fuel(h) { $0.sweatLitresPerHour = sweat }
            XCTAssertLessThanOrEqual(Double(p.drinkMlPerHour.upperBound), max(sweat * 1_000, 0) + 0.01)
            XCTAssertLessThanOrEqual(p.drinkMlPerHour.upperBound, h > 6 ? 750 : 800)
        } }
        XCTAssertGreaterThan(fuel(3) { $0.heat = .hot }.drinkMlPerHour.upperBound, fuel(3) { $0.heat = .cool }.drinkMlPerHour.upperBound)
        XCTAssertLessThan(fuel(3, kg: 48).drinkMlPerHour.upperBound, fuel(3).drinkMlPerHour.upperBound)
        XCTAssertTrue(fuel(5).notes.contains(.drinkToThirst)); XCTAssertTrue(fuel(5).notes.contains(.hyponatremiaSigns))
    }

    func testSodiumOnlyWhenItMatters() {
        XCTAssertNil(fuel(1.5).sodiumMgPerHour)
        XCTAssertNotNil(fuel(1.5) { $0.sweatLitresPerHour = 1.6 }.sodiumMgPerHour)
        let normal = fuel(4).sodiumMgPerHour!, salty = fuel(4) { $0.sweatSodiumMmol = 70 }.sodiumMgPerHour!
        XCTAssertEqual(normal, 250...450)      // 35.9 mmol/l in 0.6 l is 495 mg
        XCTAssertGreaterThan(salty.upperBound, normal.upperBound)
        XCTAssertLessThanOrEqual(fuel(4) { $0.sweatSodiumMmol = 500; $0.heat = .hot }.sodiumMgPerHour!.upperBound, 1_000)
    }

    func testLoadingAndTheWeightCap() {
        XCTAssertNil(fuel(1.2).loading)
        XCTAssertEqual(fuel(2).loading, FuelPlan.Loading(days: 1, gramsPerDay: 560...700))
        XCTAssertEqual(fuel(4).loading?.days, 2)
        let heavy = fuel(4, kg: 200), tall = fuel(4, kg: 200) { $0.heightCm = 190 }
        XCTAssertEqual(heavy.loading?.gramsPerDay, 720...900)
        XCTAssertEqual(tall.loading?.gramsPerDay.upperBound, 900)
        XCTAssertTrue(heavy.notes.contains(.weightCapped)); XCTAssertFalse(fuel(4).notes.contains(.weightCapped))
        XCTAssertLessThanOrEqual(heavy.drinkBeforeMl.upperBound, 700)
    }

    func testCaffeineStaysInsideTheSafeAmounts() {
        for kg in [45.0, 70, 120, 250] { for h in [1.0, 5, 12, 30] { for post in [false, true] {
            let c = fuel(h, kg: kg, sport: .trail) { $0.usedToCaffeine = true; $0.safety.postpartum = post }.caffeine
            XCTAssertFalse(c.isEmpty)
            XCTAssertTrue(c.allSatisfy { $0.mg <= 200 && $0.mg > 0 })
            XCTAssertLessThanOrEqual(c.reduce(0) { $0 + $1.mg }, post ? 200 : 400)
            XCTAssertTrue(c.allSatisfy { $0.atS < h * 3_600 })
        } } }
        XCTAssertTrue(fuel(4).caffeine.isEmpty, "someone who does not drink coffee gets no suggestion")
        XCTAssertTrue(fuel(3) { $0.usedToCaffeine = true; $0.startMinute = 19 * 60 }.notes.contains(.caffeineCostsSleep))
        XCTAssertFalse(fuel(3) { $0.usedToCaffeine = true; $0.startMinute = 9 * 60 }.notes.contains(.caffeineCostsSleep))
    }

    func testAKnownConditionGetsNoRiskyNumbers() {
        let cases: [(String, (inout EnduranceSafety) -> Void)] = [
            ("condition", { $0.knownCondition = true }), ("medication", { $0.pulseMedication = true }),
            ("pregnant", { $0.pregnant = true }), ("minor", { $0.age = 16 })]
        for (name, set) in cases {
            let p = fuel(4) { $0.usedToCaffeine = true; set(&$0.safety) }
            XCTAssertTrue(p.caffeine.isEmpty, name)
            XCTAssertTrue(p.notes.contains(.noCaffeine), name)
            XCTAssertEqual(p.notes.contains(.askDoctor), name != "minor", name)
            if name != "medication" { XCTAssertNil(p.loading, name) }
        }
        let ill = fuel(4) { $0.safety.knownCondition = true }
        XCTAssertNil(ill.sodiumMgPerHour); XCTAssertNil(ill.breakfastGrams)
        XCTAssertNil(RaceFuel.plan(FuelInput(seconds: 9_000, sport: .running, weightKg: 70, safety: EnduranceSafety(stop: true))))
    }

    func testSweatTest() throws {
        let r = try SweatTest(beforeKg: 70, afterKg: 69.2, drunkMl: 500, urineMl: 100, minutes: 90).result()
        XCTAssertEqual(r.litresPerHour, 0.8, accuracy: 1e-9)
        XCTAssertEqual(r.weightLost, 0.8 / 70, accuracy: 1e-9)
        XCTAssertFalse(r.drankTooMuch)
        XCTAssertTrue(try SweatTest(beforeKg: 70, afterKg: 70.3, drunkMl: 1_000, minutes: 60).result().drankTooMuch)
        func problem(_ t: SweatTest) -> SweatTest.Problem? {
            do { _ = try t.result(); return nil } catch { return error as? SweatTest.Problem }
        }
        XCTAssertEqual(problem(SweatTest(beforeKg: 70, afterKg: 69, minutes: 20)), .tooShort)
        XCTAssertEqual(problem(SweatTest(beforeKg: 70, afterKg: 60, minutes: 60)), .implausible)
        XCTAssertEqual(problem(SweatTest(beforeKg: 70, afterKg: 72, minutes: 60)), .implausible)
        XCTAssertEqual(problem(SweatTest(beforeKg: .nan, afterKg: 72, minutes: 60)), .unreadable)
        XCTAssertEqual(problem(SweatTest(beforeKg: 0, afterKg: 0, minutes: 60)), .unreadable)
    }

    // MARK: Safety and the whole plan

    func testAllOutIsNotOfferedToEveryone() {
        XCTAssertEqual(EnduranceSafety().strategies, [.safe, .steady, .allOut])
        XCTAssertEqual(EnduranceSafety(knownCondition: true).strategies, [.safe, .steady])
        XCTAssertEqual(EnduranceSafety(pulseMedication: true).strategies, [.safe, .steady])
        XCTAssertEqual(EnduranceSafety(age: 15).strategies, [.safe, .steady])
        XCTAssertEqual(EnduranceSafety(pregnant: true).strategies, [.safe])
        XCTAssertEqual(EnduranceSafety(stop: true, pregnant: true).strategies, [])
    }

    private let trail = TestCourse.route(50_000) { 900 + 300 * sin($0 / 2_500) }
    private func input(_ s: PaceStrategy = .steady, safety: EnduranceSafety = EnduranceSafety(),
                       weather: RaceWeather? = nil) -> EnduranceRaceInput {
        EnduranceRaceInput(
            sport: .trail, route: trail,
            ability: .running(RunReference(distanceM: 21_097.5, seconds: 6_300), second: nil, gradient: .everyday),
            strategy: s,
            setting: RaceSetting(startMinute: 360, weather: weather, sun: .rises(sunrise: 420, sunset: 1_140), stations: [
                AidStation(distanceM: 40_000, cutoffS: 4.5 * 3_600), AidStation(distanceM: 15_000, cutoffS: 12 * 3_600),
                AidStation(distanceM: 27_000, offers: [.food]), AidStation(distanceM: 90_000)]),
            fuel: FuelInput(seconds: 1, sport: .running, weightKg: 68, usedToCaffeine: true), safety: safety,
            travelMinutes: 40)
    }

    func testAWholeTrailRace() throws {
        let hot = RaceWeather(kind: .forecast, hours: [RaceConditions(temperatureC: 14, dewPointC: 10),
                                                       RaceConditions(temperatureC: 26, dewPointC: 16)])
        let p = try EnduranceRace.plan(input(weather: hot))
        XCTAssertGreaterThan(p.course.finish.valueS, 5 * 3_600)
        XCTAssertEqual(p.stations.map(\.station.distanceM), [15_000, 27_000, 40_000])
        XCTAssertEqual(p.stations.map(\.limit), [.safe, nil, .missed])
        XCTAssertLessThan(p.stations[2].spareS!, 0)
        XCTAssertEqual(p.stations.map(\.arrival.valueS), p.stations.map(\.arrival.valueS).sorted())
        // The same station with a few minutes in hand is reached, but not on a slow day.
        var late = input(weather: hot)
        late.setting.stations[0].cutoffS = p.stations[2].arrival.valueS + 400
        XCTAssertEqual(try EnduranceRace.plan(late).stations[2].limit, .tight)
        // Water at 15 and 40 km, food only at 27.
        XCTAssertEqual(p.legs.map(\.toM), [15_000, 40_000, trail.lengthM])
        XCTAssertEqual(p.legs.reduce(0) { $0 + $1.seconds }, p.course.finish.valueS, accuracy: 1)
        XCTAssertTrue(p.legs.allSatisfy { $0.drinkMl > 0 && $0.carbsG > 0 })
        XCTAssertEqual(p.heat, .hot)
        XCTAssertEqual(p.course.sections.first?.dark, true)
        XCTAssertTrue(p.week.contains { $0.kind == .testLamp })
        XCTAssertGreaterThan(p.course.finish.valueS, EnduranceRace.ifToday(input(weather: hot))!.valueS)
        let d = EnduranceRace.demand(p, route: trail)
        XCTAssertTrue(Set(d.practise).isSuperset(of: [.downhill, .inTheDark, .heat, .eatingAndDrinking]))
        XCTAssertGreaterThan(d.climbingPerKm, 20)
        XCTAssertNil(d.climbWatts)
        XCTAssertGreaterThan(d.climbingShare, 0.3); XCTAssertLessThan(d.climbingShare, 0.9)
        // What the page stores comes back unchanged.
        XCTAssertEqual(try JSONDecoder().decode(EnduranceRacePlan.self, from: JSONEncoder().encode(p)), p)
        XCTAssertEqual(try JSONDecoder().decode(EnduranceRaceInput.self, from: JSONEncoder().encode(input(weather: hot))),
                       input(weather: hot))
    }

    func testAForbiddenStrategyIsSoftened() throws {
        XCTAssertEqual(try EnduranceRace.plan(input(.allOut)).course.strategy, .allOut)
        XCTAssertEqual(try EnduranceRace.plan(input(.allOut, safety: EnduranceSafety(knownCondition: true))).course.strategy, .steady)
        XCTAssertThrowsError(try EnduranceRace.plan(input(safety: EnduranceSafety(stop: true)))) {
            XCTAssertEqual($0 as? EnduranceRaceError, .stopped) }
        XCTAssertNil(EnduranceRace.ifToday(input(safety: EnduranceSafety(stop: true))))
    }

    func testWrongAbilityAndMissingHeight() {
        let flat = TestCourse.route(20_000) { _ in nil }
        let power = RaceAbility.cycling(Rider(weightKg: 70), RidePower(critical: StudioEstimate(value: 250, basis: .measured)))
        XCTAssertThrowsError(try EnduranceRace.plan(EnduranceRaceInput(sport: .cycling, route: flat, ability: power))) {
            XCTAssertEqual($0 as? EnduranceRaceError, .noElevation) }
        XCTAssertThrowsError(try EnduranceRace.plan(EnduranceRaceInput(sport: .running, route: flat, ability: power))) {
            XCTAssertEqual($0 as? EnduranceRaceError, .noAbility) }
    }

    func testACyclingRaceEndToEnd() throws {
        let r = TestCourse.route(90_000, height: TestCourse.ramp(start: 30_000, length: 12_000, gain: 900))
        let p = try EnduranceRace.plan(EnduranceRaceInput(
            sport: .cycling, route: r, ability: .cycling(Rider(weightKg: 78),
                RidePower(critical: StudioEstimate(value: 240, low: 230, high: 250, basis: .measured)))))
        let d = EnduranceRace.demand(p, route: r)
        XCTAssertGreaterThan(d.longestClimbS, 1_800)
        XCTAssertEqual(Double(d.climbWatts!), 200, accuracy: 35)
        XCTAssertTrue(d.practise.contains(.longClimbs))
        XCTAssertNil(p.fuel); XCTAssertTrue(p.legs.isEmpty); XCTAssertTrue(p.day.isEmpty)
        XCTAssertEqual(p.course.sections.first { $0.section.kind == .climb }?.section.grade, .beyondCategory)
    }

    // MARK: Week, day, splits, after

    func testRaceWeek() {
        let long = RaceCalendar.week(sport: .running, seconds: 4 * 3_600, fuel: fuel(4), night: false)
        XCTAssertEqual(long.map(\.daysBefore), long.map(\.daysBefore).sorted(by: >))
        XCTAssertEqual(long.filter { $0.kind == .loadCarbs }.map(\.daysBefore), [2, 1])
        XCTAssertFalse(long.contains { $0.kind == .testLamp })
        let short = RaceCalendar.week(sport: .running, seconds: 1_500, fuel: fuel(0.4), night: true)
        XCTAssertFalse(short.contains { $0.kind == .loadCarbs })
        XCTAssertEqual(short.filter { $0.kind == .lastRacePace }.map(\.daysBefore), [4])
        XCTAssertTrue(short.contains { $0.kind == .testLamp })
        XCTAssertTrue((long + short).allSatisfy { (1...7).contains($0.daysBefore) })
    }

    func testRaceMorning() {
        let f = fuel(4) { $0.usedToCaffeine = true }, t = TimeRange(lowS: 13_000, valueS: 14_400, highS: 16_000)
        let d = RaceCalendar.day(startMinute: 540, sport: .running, finish: t, fuel: f, travelMinutes: 45)
        XCTAssertEqual(d.map(\.offset), d.map(\.offset).sorted())
        XCTAssertEqual(d.first?.kind, .wake)
        XCTAssertEqual(d.first { $0.kind == .breakfast }?.minute, 360)
        XCTAssertEqual(d.first { $0.kind == .leave }?.minute, 435)
        XCTAssertEqual(d.first { $0.kind == .start }?.minute, 540)
        XCTAssertEqual(d.last?.kind, .finish); XCTAssertEqual(d.last?.minute, 780)
        XCTAssertNil(d.first { $0.kind == .warmUp })
        let short = RaceCalendar.day(startMinute: 60, sport: .running, finish: t.scaled(by: 0.1), fuel: nil)
        XCTAssertNotNil(short.first { $0.kind == .warmUp })
        XCTAssertLessThan(short[0].minute, 0)                        // the evening before
    }

    func testFlatSplits() {
        let s = RaceSplits.flat(distanceM: 42_195, targetS: 14_400, everyM: 5_000)
        XCTAssertEqual(s.count, 9)
        XCTAssertEqual(s.last!.clockS, 14_400, accuracy: 1e-6); XCTAssertEqual(s.last!.distanceM, 42_195)
        XCTAssertEqual(s[0].seconds, 14_400 * 5_000 / 42_195, accuracy: 1e-6)
        let n = RaceSplits.flat(distanceM: 10_000, targetS: 3_000, everyM: 5_000, shape: .secondHalfFaster)
        XCTAssertEqual(n.map(\.seconds).reduce(0, +), 3_000, accuracy: 1e-6)
        XCTAssertEqual(n[0].seconds, 1_515, accuracy: 0.01); XCTAssertEqual(n[1].seconds, 1_485, accuracy: 0.01)
        XCTAssertEqual(RaceSplits.flat(distanceM: 10_020, targetS: 3_000, everyM: 5_000).count, 2)
        XCTAssertTrue(RaceSplits.flat(distanceM: 0, targetS: 3_000, everyM: 5_000).isEmpty)
        XCTAssertTrue(RaceSplits.flat(distanceM: 10_000, targetS: 3_000, everyM: 0).isEmpty)
    }

    func testCourseSplitsKeepTheHill() {
        let r = TestCourse.route(10_000, height: TestCourse.ramp(start: 4_000, length: 2_000, gain: 120))
        let p = CoursePacing.run(r, reference: RunReference(distanceM: 10_000, seconds: 3_000), strategy: .allOut)!
        let s = RaceSplits.course(p, route: r, everyM: 2_000, targetS: 3_600)
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(s.last!.clockS, 3_600, accuracy: 0.5)
        XCTAssertEqual(s.max { $0.seconds < $1.seconds }?.distanceM, 6_000)
        XCTAssertGreaterThan(s[2].seconds, s[0].seconds * 1.2)
    }

    func testRecovery() {
        let marathon = RaceRecovery.after(sport: .running, seconds: 4 * 3_600)
        XCTAssertEqual(marathon.restDays + marathon.easyDays, StudioConstants.easyDaysAfterRace)
        XCTAssertEqual(marathon.phase(on: "2027-04-19", raceDay: "2027-04-18"), .rest)
        XCTAssertEqual(marathon.phase(on: "2027-04-25", raceDay: "2027-04-18"), .easy)
        XCTAssertEqual(marathon.phase(on: "2027-04-26", raceDay: "2027-04-18"), .returning)
        XCTAssertEqual(marathon.phase(on: "2027-05-03", raceDay: "2027-04-18"), .done)
        XCTAssertNil(marathon.phase(on: "2027-04-18", raceDay: "2027-04-18"))
        for sport in CourseSport.allCases {
            let days = [0.5, 1.5, 4, 9, 25].map { RaceRecovery.after(sport: sport, seconds: $0 * 3_600).firstHardDay }
            XCTAssertEqual(days, days.sorted())
        }
        XCTAssertLessThan(RaceRecovery.after(sport: .cycling, seconds: 14_400).firstHardDay, marathon.firstHardDay)
    }

    func testShoes() {
        XCTAssertEqual([0.0, 29_000, 31_000, 499_000, 500_000, 800_000].map { ShoeMileage.state(usedM: $0, kind: .daily) },
                       [.new, .new, .good, .good, .ageing, .worn])
        XCTAssertEqual(ShoeMileage.state(usedM: 260_000, kind: .race), .ageing)
        XCTAssertEqual(ShoeMileage.state(usedM: .nan, kind: .race), .new)
        XCTAssertTrue(ShoeMileage.readyForRace(usedM: 10_000, plannedBeforeM: 25_000, raceM: 42_195, kind: .race))
        XCTAssertFalse(ShoeMileage.readyForRace(usedM: 0, plannedBeforeM: 10_000, raceM: 42_195, kind: .race))
        XCTAssertFalse(ShoeMileage.readyForRace(usedM: 380_000, plannedBeforeM: 0, raceM: 42_195, kind: .race))
    }

    // MARK: Form

    func testFormOnRaceDay() {
        func forecast(_ race: Double, fitness: Double = 50) -> StudioForecast {
            let past = (0..<20).map { StudioForecast.Day(day: StudioDay.add("2027-04-01", $0), load: 50, fitness: 50,
                                                         fatigue: 50, form: Double($0 % 10) - 5) }
            return StudioForecast(days: [StudioForecast.Day(day: "2027-04-30", load: 0, fitness: fitness, fatigue: 40,
                                                            form: race)], outlooks: [], valleys: [], past: past)
        }
        func read(_ f: StudioForecast) -> RaceDayForm? { RaceDayForm.read(f, raceDay: "2027-04-30", today: "2027-04-20") }
        XCTAssertEqual([-9.0, -1, 3, 12].map { read(forecast($0))?.freshness }, [.tired, .usual, .fresh, .veryFresh])
        XCTAssertEqual([40.0, 51, 60].map { read(forecast(0, fitness: $0))?.fitness }, [.lower, .same, .higher])
        XCTAssertNil(RaceDayForm.read(forecast(0), raceDay: "2027-05-01", today: "2027-04-20"))
        var few = forecast(0); few.past.removeLast(10)
        XCTAssertNil(read(few))
        // Rested for weeks (fitness above fatigue every day): the lowest of those days is still no tired start.
        var rested = forecast(8)
        for i in rested.past.indices { rested.past[i].form += 20 }
        XCTAssertEqual(read(rested)?.freshness, .usual)
        // Two training days in twenty are no usual to compare a race day with.
        var idle = forecast(-9)
        for i in idle.past.indices where i % 10 != 0 { idle.past[i].load = 0 }
        XCTAssertNil(read(idle))
        // The two weeks before the race are judged, never compared with.
        var crammed = forecast(-9)
        crammed.days.insert(contentsOf: (20..<29).map {
            StudioForecast.Day(day: StudioDay.add("2027-04-01", $0), load: 200, fitness: 60, fatigue: 90, form: -30) }, at: 0)
        XCTAssertEqual(read(crammed)?.freshness, .tired)
    }
}
