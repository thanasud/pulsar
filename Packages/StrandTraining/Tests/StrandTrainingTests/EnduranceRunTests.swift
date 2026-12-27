import XCTest
@testable import StrandTraining

final class EnduranceRunTests: XCTestCase {

    private let tenK = RunReference(distanceM: 10_000, seconds: 3_000)

    // MARK: Gradient

    /// The values ai-running-coach (MIT) pins in its own tests and lists in its documentation.
    func testGradientMatchesAiRunningCoach() {
        func f(_ g: Double) -> Double { GradientPace.mountainRunner(gradient: g) }
        XCTAssertEqual(f(0), 1)
        XCTAssertEqual(f(0.10), 1.5359866, accuracy: 1e-9)
        XCTAssertEqual(f(-0.10), 0.8143866, accuracy: 1e-9)
        for (g, v) in [(-0.30, 1.38), (-0.20, 0.97), (-0.15, 0.85), (-0.05, 0.86), (0.05, 1.23), (0.15, 1.92),
                       (0.20, 2.38), (0.30, 3.41)] { XCTAssertEqual(f(g), v, accuracy: 0.006, "\(g)") }
        let fastest = stride(from: -0.3, through: 0.1, by: 0.0001).min { f($0) < f($1) }!
        XCTAssertEqual(fastest, -0.1026, accuracy: 0.001)
        XCTAssertGreaterThan(f(-0.25), 1)
    }

    func testExtremeGradientsStayFinite() {
        for g in [-5.0, -1, -0.45, -0.2632, 0.3214, 0.45, 1, 5, .nan, .infinity] {
            let r = PersonalGradient.everyday.paceRatio(gradient: g)
            XCTAssertTrue(r.isFinite && r >= 0.8 && r < 6, "\(g) \(r)")
        }
        XCTAssertEqual(GradientPace.mountainRunner(gradient: 3), GradientPace.mountainRunner(gradient: 0.45))
        // No step where the straight continuation begins.
        for g in [-0.2632, 0.3214] {
            XCTAssertEqual(GradientPace.mountainRunner(gradient: g - 1e-6), GradientPace.mountainRunner(gradient: g + 1e-6),
                           accuracy: 1e-3)
        }
    }

    func testEverydayRunnerGainsHalfDownhill() {
        XCTAssertEqual(GradientPace.everydayRunner(gradient: -0.10), 1 - (1 - 0.8143866) / 2, accuracy: 1e-9)
        XCTAssertEqual(GradientPace.everydayRunner(gradient: 0.10), 1.5359866, accuracy: 1e-9)
    }

    func testPersonalModelMovesWithTheRunner() {
        func model(_ factor: Double, metres: Double) -> PersonalGradient {
            .learn([PersonalGradient.Observation(gradient: 0.08,
                paceRatio: GradientPace.everydayRunner(gradient: 0.08) * factor, distanceM: metres)])
        }
        let base = GradientPace.everydayRunner(gradient: 0.08)
        for f in [0.85, 1.0, 1.2] {
            XCTAssertEqual(model(f, metres: 3_000).paceRatio(gradient: 0.08), base * (1 + (f - 1) / 2), accuracy: 1e-9)
            XCTAssertEqual(model(f, metres: 1e9).paceRatio(gradient: 0.08), base * f, accuracy: 1e-4)
        }
        // Uphill practice says nothing about downhill, and nothing about the flat.
        let m = model(1.2, metres: 1e6)
        XCTAssertEqual(m.paceRatio(gradient: -0.08), GradientPace.everydayRunner(gradient: -0.08))
        XCTAssertEqual(m.paceRatio(gradient: 0), 1)
        XCTAssertEqual(PersonalGradient.learn([.init(gradient: .nan, paceRatio: 1, distanceM: 5),
                                               .init(gradient: 0.1, paceRatio: 50, distanceM: 5)]), .everyday)
    }

    func testObservationsFromARecordedRun() {
        // 2 km flat at 5:00, 1 km at 6 percent at a pace ratio of 1.5, 2 km flat.
        var d: [Double] = [], e: [Double] = [], t: [Double] = [], x = 0.0, h = 0.0, s = 0.0
        while x <= 5_000 {
            d.append(x); e.append(h); t.append(s)
            let hill = x >= 2_000 && x < 3_000
            x += 20; h += hill ? 1.2 : 0; s += 6 * (hill ? 1.5 : 1)
        }
        let o = PersonalGradient.observations(distancesM: d, elevationsM: e, secondsS: t)
        XCTAssertEqual(o.count, 5)
        for v in o { XCTAssertEqual(v.gradient, 0.06, accuracy: 1e-9); XCTAssertEqual(v.paceRatio, 1.5, accuracy: 1e-9) }
        // With a pulse far above the flat one the climb was a push, not a comparison.
        let push = d.map { $0 >= 2_000 && $0 <= 3_000 ? 175.0 : 145.0 }
        XCTAssertTrue(PersonalGradient.observations(distancesM: d, elevationsM: e, secondsS: t, heartRates: push).isEmpty)
        XCTAssertEqual(PersonalGradient.observations(distancesM: d, elevationsM: e, secondsS: t,
                                                     heartRates: d.map { _ in 150 }).count, 5)
        XCTAssertTrue(PersonalGradient.observations(distancesM: [], elevationsM: [], secondsS: []).isEmpty)
    }

    // MARK: Time

    func testRiegelUpToTheHalfMarathon() {
        let r = RunTime.predict(distanceM: 21_097.5, from: tenK)!
        XCTAssertEqual(r.valueS, 3_000 * pow(2.10975, 1.06), accuracy: 0.01)
        XCTAssertLessThan(r.lowS, r.valueS); XCTAssertGreaterThan(r.highS, r.valueS)
        XCTAssertEqual(RunTime.predict(distanceM: 10_000, from: tenK)!.valueS, 3_000, accuracy: 1e-9)
        // There and back again.
        let back = RunTime.predict(distanceM: 10_000, from: RunReference(distanceM: 21_097.5, seconds: r.valueS))!
        XCTAssertEqual(back.valueS, 3_000, accuracy: 0.01)
    }

    func testMarathonIsSlowerThanRiegelAndUltraWider() {
        let half = RunReference(distanceM: 21_097.5, seconds: 6_600)
        let m = RunTime.predict(distanceM: 42_195, from: half)!
        XCTAssertGreaterThan(m.valueS, 6_600 * pow(2, 1.06))
        // Ten minutes over the k = 1.07 time, what half of the runners in Vickers 2016 needed at least, is in the range.
        XCTAssertGreaterThan(m.highS, 6_600 * pow(2, 1.07) + 600)
        let hundred = RunTime.predict(distanceM: 100_000, from: half)!
        XCTAssertGreaterThan((hundred.highS - hundred.lowS) / hundred.valueS, (m.highS - m.lowS) / m.valueS)
    }

    func testTwoRacesGiveTheRunnersOwnExponent() {
        let half = RunReference(distanceM: 21_097.5, seconds: 3_000 * pow(2.10975, 1.12))
        let own = RunTime.predict(distanceM: 42_195, from: half, second: tenK)!
        XCTAssertEqual(own.valueS, half.seconds * pow(2, 1.12), accuracy: 0.01)
        // A second race of nearly the same length, or one that was a jog, changes nothing.
        let plain = RunTime.predict(distanceM: 42_195, from: half)!
        XCTAssertEqual(RunTime.predict(distanceM: 42_195, from: half,
                                       second: RunReference(distanceM: 20_000, seconds: 7_000)), plain)
        XCTAssertEqual(RunTime.predict(distanceM: 42_195, from: half,
                                       second: RunReference(distanceM: 5_000, seconds: 2_400)), plain)
    }

    func testUnusableReferences() {
        for r in [RunReference(distanceM: 0, seconds: 0), RunReference(distanceM: 10_000, seconds: 600),
                  RunReference(distanceM: .nan, seconds: 3_000), RunReference(distanceM: 400, seconds: 60)] {
            XCTAssertNil(RunTime.predict(distanceM: 10_000, from: r))
        }
        XCTAssertNil(RunTime.predict(distanceM: 500, from: tenK))
        XCTAssertNil(RunReference.criticalSpeed(StudioEstimate(value: 0, basis: .personal)))
        XCTAssertEqual(RunReference.criticalSpeed(StudioEstimate(value: 4, basis: .personal))?.distanceM, 7_200)
    }

    // MARK: A course

    private func plan(_ r: CourseRoute, _ sport: CourseSport = .running, _ s: PaceStrategy = .allOut,
                      terrain: [TerrainMark] = [], setting: RaceSetting = RaceSetting(),
                      gradient: PersonalGradient = .everyday) -> CoursePlan {
        CoursePacing.run(r, sport: sport, reference: tenK, gradient: gradient, terrain: terrain, strategy: s,
                         setting: setting)!
    }

    func testAFlatCourseIsTheFlatPrediction() {
        let p = plan(TestCourse.route(10_000) { _ in 100 })
        XCTAssertEqual(p.finish.valueS, 3_000, accuracy: 1)
        XCTAssertEqual(p.flatEquivalentM!, 10_000, accuracy: 1)
        XCTAssertEqual(p.notes, [.noWeather])
        XCTAssertEqual(p.sections.reduce(0) { $0 + $1.movingS }, p.finish.valueS, accuracy: 0.01)
    }

    func testNoElevationIsSaid() {
        let p = plan(TestCourse.route(10_000) { _ in nil })
        XCTAssertEqual(p.finish.valueS, 3_000, accuracy: 1)
        XCTAssertTrue(p.notes.contains(.assumesFlat))
    }

    func testHillsTerrainNightAndHeightCostTime() {
        let flat = TestCourse.route(20_000) { _ in 100 }, hilly = TestCourse.route(20_000) { 200 + 80 * sin($0 / 500) }
        let base = plan(flat, .trail).finish.valueS
        XCTAssertGreaterThan(plan(hilly, .trail).finish.valueS, base * 1.03)
        let rough = plan(flat, .trail, terrain: [TerrainMark(startM: 0, endM: 10_000, difficulty: .technical)])
        XCTAssertEqual(rough.flatEquivalentM!, 21_500, accuracy: 30)
        XCTAssertFalse(rough.notes.contains(.terrainNotRated))
        XCTAssertTrue(plan(flat, .trail).notes.contains(.terrainNotRated))
        let night = RaceSetting(startMinute: 0, sun: .rises(sunrise: 420, sunset: 1_000))
        XCTAssertEqual(plan(flat, .trail, setting: night).finish.valueS, base * 1.05, accuracy: 5)
        XCTAssertTrue(plan(flat, .trail, setting: night).sections.allSatisfy { $0.dark == true })
        XCTAssertNil(plan(flat, .trail).sections[0].dark)
        let high = TestCourse.route(20_000) { _ in 2_300 }
        XCTAssertEqual(plan(high, .trail).finish.valueS, base * (1 + 0.063 * 2), accuracy: 5)
        XCTAssertEqual(plan(high, .trail, setting: RaceSetting(livesAtM: 2_300)).finish.valueS, base, accuracy: 5)
    }

    func testSteepSectionsAreWalked() {
        let p = plan(TestCourse.route(6_000, height: TestCourse.ramp(start: 2_000, length: 1_500, gain: 450)), .trail)
        let climb = p.sections.first { $0.section.kind == .climb }!
        XCTAssertTrue(climb.walk)
        XCTAssertGreaterThan(climb.climbPerHourM!, 300); XCTAssertLessThan(climb.climbPerHourM!, 2_500)
        XCTAssertFalse(p.sections.filter { $0.section.kind == .rolling }.contains { $0.walk })
    }

    func testStrategiesAreOrderedAndDriftKeepsTheTotal() {
        let r = TestCourse.route(80_000) { _ in 100 }
        let all = plan(r), safe = plan(r, .running, .safe)
        XCTAssertGreaterThan(safe.finish.valueS, all.finish.valueS)
        XCTAssertEqual(all.finish.valueS, RunTime.predict(distanceM: r.lengthM, from: tenK)!.valueS, accuracy: 15)
        XCTAssertLessThan(all.sections.first!.secondsPerKm!, all.sections.last!.secondsPerKm!)
    }

    func testArrivalsAreRisingAndInsideTheFinish() {
        let st = [AidStation(distanceM: 5_000, stopS: 60), AidStation(distanceM: 12_000, stopS: 120)]
        let r = TestCourse.route(20_000) { 200 + 80 * sin($0 / 900) }
        let p = plan(r, .trail, setting: RaceSetting(stations: st))
        let t = stride(from: 0.0, through: 20_000, by: 250).map { p.arrival(at: $0, on: r).valueS }
        XCTAssertEqual(t, t.sorted())
        XCTAssertEqual(t[0], 0)
        XCTAssertEqual(p.arrival(at: r.lengthM, on: r).valueS, p.finish.valueS, accuracy: 0.5)
        XCTAssertEqual(p.arrival(at: r.lengthM, on: r).highS, p.finish.highS, accuracy: 0.5)
        // Arrival at a station does not include its own stop.
        XCTAssertEqual(p.arrival(at: 5_000.01, on: r).valueS - p.arrival(at: 5_000, on: r).valueS, 60, accuracy: 0.1)
    }

    func testRunRefusesTheWrongSport() {
        XCTAssertNil(CoursePacing.run(TestCourse.route(10_000) { _ in 1 }, sport: .cycling, reference: tenK, strategy: .safe))
    }
}
