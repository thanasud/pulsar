import XCTest
@testable import StrandTraining

final class EnduranceRideTests: XCTestCase {

    private let rider = Rider(weightKg: 70, gearKg: 10, measuredDragArea: 0.35)
    private func cp(_ w: Double, _ spread: Double = 0) -> RidePower {
        RidePower(critical: StudioEstimate(value: w, low: w - spread, high: w + spread, basis: .measured))
    }

    // MARK: The original's numbers

    /// virtual-cyclist (MIT) expects 175 W of air resistance at 10 m/s with an aero coefficient of 0.175 (drag area
    /// times density over two), eight times the power at twice the speed, and 31.4 W of rolling resistance at 10 m/s,
    /// 80 kg and 0.004.
    func testForcesMatchVirtualCyclist() {
        func watts(_ v: Double, rho: Double) -> Double {
            RideModel.resistance(v, gradient: 0, rider: rider, rho: rho, wind: 0) * v
        }
        XCTAssertEqual(watts(10, rho: 1) - watts(10, rho: 0), 175, accuracy: 1e-9)
        XCTAssertEqual((watts(20, rho: 1) - watts(20, rho: 0)) / (watts(10, rho: 1) - watts(10, rho: 0)), 8, accuracy: 1e-9)
        let bearings = 10 * (91 + 8.7 * 10) / 1_000
        XCTAssertEqual(watts(10, rho: 0) - bearings, 31.4, accuracy: 0.05)
    }

    func testAirDensity() {
        // The barometric formula and gas law evaluated outside this code.
        XCTAssertEqual(RideModel.airDensity(elevationM: 0, temperatureC: 15), 1.22501, accuracy: 1e-4)
        XCTAssertEqual(RideModel.airDensity(elevationM: 1_000, temperatureC: 8.5), 1.11165, accuracy: 1e-4)
        XCTAssertEqual(RideModel.airDensity(elevationM: 2_000, temperatureC: 20), 0.94470, accuracy: 1e-4)
    }

    // MARK: Speed and power

    func testSpeedAndPowerAreInverse() {
        for w in [60.0, 150, 250, 400] { for g in [-0.02, 0, 0.03, 0.08, 0.2] { for wind in [-3.0, 0, 5] {
            let v = RideModel.speed(powerW: w, gradient: g, rider: rider, headwindMps: wind)!
            XCTAssertEqual(RideModel.power(speedMps: v, gradient: g, rider: rider, headwindMps: wind), w, accuracy: 0.01)
        } } }
    }

    func testSpeedMovesTheRightWay() {
        func v(_ w: Double = 200, _ g: Double = 0, _ r: Rider? = nil, rho: Double = 1.225, wind: Double = 0) -> Double {
            RideModel.speed(powerW: w, gradient: g, rider: r ?? rider, airDensity: rho, headwindMps: wind)!
        }
        XCTAssertGreaterThan(v(250), v(200))
        XCTAssertGreaterThan(v(), v(200, 0.02))
        XCTAssertGreaterThan(v(rho: 1.0), v())
        XCTAssertLessThan(v(wind: 4), v())
        XCTAssertGreaterThan(v(200, 0.08, Rider(weightKg: 60)), v(200, 0.08, Rider(weightKg: 90)))
        XCTAssertGreaterThan(v(200, 0, Rider(weightKg: 75, position: .aeroBars)), v(200, 0, Rider(weightKg: 75)))
        XCTAssertLessThan(v(200, 0, Rider(weightKg: 75, surface: .gravel)), v(200, 0, Rider(weightKg: 75)))
        // 200 W on the flat at the hoods is a bit over 33 km/h for 75 kg.
        XCTAssertEqual(v(200, 0, Rider(weightKg: 75)) * 3.6, 34, accuracy: 1.5)
    }

    func testZeroAndSillyPower() {
        XCTAssertEqual(RideModel.speed(powerW: 0, gradient: 0, rider: rider), 0)
        XCTAssertEqual(RideModel.speed(powerW: 0, gradient: 0.1, rider: rider), 0)
        XCTAssertGreaterThan(RideModel.speed(powerW: 0, gradient: -0.06, rider: rider)!, 10)
        XCTAssertNil(RideModel.speed(powerW: -5, gradient: 0, rider: rider))
        XCTAssertNil(RideModel.speed(powerW: .nan, gradient: 0, rider: rider))
        let r = TestCourse.route(5_000) { _ in 100 }
        XCTAssertNil(RideModel.ride(r, rider: rider) { _ in 0 })
        XCTAssertNil(CoursePacing.ride(r, rider: rider, power: cp(0), strategy: .steady))
        XCTAssertNil(CoursePacing.ride(r, rider: rider, power: cp(900), strategy: .steady))
    }

    func testClimbPowerIsTheInverse() {
        let r = TestCourse.route(12_000, height: TestCourse.ramp(start: 2_000, length: 8_000, gain: 560))
        let climb = CourseSections.climbs(r, sport: .cycling)[0]
        let w = RideModel.power(forSeconds: 1_800, over: climb, rider: rider)!
        let v = RideModel.speed(powerW: w, gradient: climb.gradient, rider: rider,
                                airDensity: RideModel.airDensity(elevationM: climb.topElevationM - climb.gainM / 2))!
        XCTAssertEqual(climb.lengthM / v, 1_800, accuracy: 1)
        XCTAssertGreaterThan(RideModel.power(forSeconds: 1_500, over: climb, rider: rider)!, w)
        XCTAssertNil(RideModel.power(forSeconds: 0, over: climb, rider: rider))
    }

    // MARK: Courses

    func testALongFlatRideReachesTheSteadySpeed() {
        let r = TestCourse.route(40_000) { _ in 100 }
        for w in [120.0, 200, 300] {
            let steady = RideModel.speed(powerW: w, gradient: 0, rider: rider,
                                         airDensity: RideModel.airDensity(elevationM: 100))!
            let ride = RideModel.ride(r, rider: rider) { _ in w }!
            XCTAssertEqual(r.lengthM / ride.movingS, steady, accuracy: steady * 0.01)
            XCTAssertEqual(ride.pushedM, 0)
        }
    }

    func testHillsCostTimeAndCornersToo() {
        let flat = TestCourse.route(20_000) { _ in 100 }
        let hills = TestCourse.route(20_000) { 200 + 60 * sin($0 / 600) }
        let a = RideModel.ride(flat, rider: rider) { _ in 200 }!, b = RideModel.ride(hills, rider: rider) { _ in 200 }!
        XCTAssertGreaterThan(b.movingS, a.movingS * 1.02)
        // The same flat distance as a staircase of right angles.
        var p: [CoursePoint] = [], lat = 47.0, lon = 11.0
        for i in 0..<100 { p.append(CoursePoint(lat: lat, lon: lon, elevationM: 100))
            if i % 2 == 0 { lat += 0.0018 } else { lon += 0.0026 } }
        let zigzag = try! CourseRoute.build(p)
        let c = RideModel.ride(zigzag, rider: rider) { _ in 200 }!
        XCTAssertLessThan(zigzag.lengthM / c.movingS, flat.lengthM / a.movingS)
        XCTAssertGreaterThan(zigzag.lengthM / c.movingS, 5)
    }

    func testAWallIsPushedNotRiddenBackwards() {
        let r = TestCourse.route(1_000) { 100 + 0.45 * $0 }
        let ride = RideModel.ride(r, rider: rider) { _ in 150 }!
        XCTAssertGreaterThan(ride.pushedM, 500)
        XCTAssertEqual(ride.movingS, r.lengthM / RideModel.pushingSpeed, accuracy: 60)
        let cliff = TestCourse.route(1_000) { 900 - 0.6 * $0 }
        XCTAssertLessThanOrEqual(r.lengthM / RideModel.ride(cliff, rider: rider) { _ in 0.1 }!.movingS, RideModel.topSpeed)
    }

    func testNoElevationNoRide() {
        let r = TestCourse.route(20_000) { _ in nil }
        XCTAssertNil(RideModel.ride(r, rider: rider) { _ in 200 })
        XCTAssertNil(CoursePacing.ride(r, rider: rider, power: cp(250), strategy: .steady))
    }

    // MARK: Power over time and pacing

    func testPowerFallsWithTime() {
        let p = cp(250)
        XCTAssertEqual(p.sustainable(seconds: 1_800), 250, accuracy: 1e-9)
        XCTAssertEqual(p.sustainable(seconds: 5 * 3_600), 250 * pow(10, -0.1), accuracy: 1e-9)
        // Holding exactly the sustainable power for its duration uses the rider up once, however long it is.
        for t in [900.0, 3_600, 18_000] {
            XCTAssertEqual(p.spent([(p.sustainable(seconds: t), t)]), 1, accuracy: 1e-9)
        }
        // The same average, ridden unevenly, costs more.
        let w = p.sustainable(seconds: 3_600)
        XCTAssertGreaterThan(p.spent([(w * 1.2, 1_800), (w * 0.8, 1_800)]), 2)
        XCTAssertGreaterThan(p.spread(seconds: 18_000), p.spread(seconds: 1_800))
    }

    func testAllOutUsesTheRiderExactlyOnce() {
        // Even slopes, so the mean of a section is what is ridden everywhere on it.
        let r = TestCourse.route(60_000) { d in 200 + 0.06 * min(max(0, d - 20_000), 10_000)
            - 0.06 * min(max(0, d - 35_000), 10_000) }
        let plan = CoursePacing.ride(r, rider: rider, power: cp(260), strategy: .allOut)!
        let parts = plan.sections.map { (Double($0.watts!.lowerBound + $0.watts!.upperBound) / 2, $0.movingS) }
        XCTAssertEqual(plan.effort!, 1, accuracy: 0.01)
        // Recomputed from what the page shows. One percent of a watt value is ten percent here, and the page rounds.
        XCTAssertEqual(cp(260).spent(parts), 1, accuracy: 0.12)
        XCTAssertLessThan(CoursePacing.ride(r, rider: rider, power: cp(260), strategy: .safe)!.effort!, 0.5)
        let up = plan.sections.filter { $0.section.kind == .climb }, down = plan.sections.filter { $0.section.kind == .descent }
        XCTAssertFalse(up.isEmpty); XCTAssertFalse(down.isEmpty)
        XCTAssertGreaterThan(up.map { $0.watts!.lowerBound }.min()!, down.map { $0.watts!.upperBound }.max()!)
        XCTAssertLessThanOrEqual(up.map { $0.watts!.lowerBound }.max()!, 260)
    }

    func testStrategiesAndRiderOrderTheTimes() {
        let r = TestCourse.route(50_000, height: TestCourse.ramp(start: 20_000, length: 10_000, gain: 700))
        func t(_ s: PaceStrategy, _ w: Double = 250, _ x: Rider? = nil) -> TimeRange {
            CoursePacing.ride(r, rider: x ?? rider, power: cp(w, 10), strategy: s)!.finish
        }
        XCTAssertLessThan(t(.allOut).valueS, t(.steady).valueS)
        XCTAssertLessThan(t(.steady).valueS, t(.safe).valueS)
        XCTAssertLessThan(t(.steady, 300).valueS, t(.steady, 200).valueS)
        XCTAssertLessThan(t(.steady, 250, Rider(weightKg: 60)).valueS, t(.steady, 250, Rider(weightKg: 110)).valueS)
        let x = t(.steady)
        XCTAssertLessThan(x.lowS, x.valueS); XCTAssertLessThan(x.valueS, x.highS)
        XCTAssertLessThan((x.highS - x.lowS) / x.valueS, 0.35)
    }

    func testWindAndStops() {
        let r = TestCourse.route(40_000) { _ in 100 }    // straight north
        func finish(_ from: Double?, stations: [AidStation] = []) -> CoursePlan {
            let w = RaceConditions(temperatureC: 12, dewPointC: 5, windMps: 8, windFromDeg: from)
            return CoursePacing.ride(r, rider: rider, power: cp(240), strategy: .steady,
                                     setting: RaceSetting(weather: RaceWeather(kind: .forecast, hours: [w]),
                                                          stations: stations))!
        }
        XCTAssertGreaterThan(finish(0).finish.valueS, finish(nil).finish.valueS)
        XCTAssertLessThan(finish(180).finish.valueS, finish(nil).finish.valueS)
        XCTAssertEqual(finish(90).finish.valueS, finish(nil).finish.valueS, accuracy: 5)
        let stop = finish(nil, stations: [AidStation(distanceM: 20_000, stopS: 300), AidStation(distanceM: 39_990, stopS: 300)])
        XCTAssertEqual(stop.finish.valueS - finish(nil).finish.valueS, 300, accuracy: 2)
        XCTAssertEqual(stop.stopsS, 300)
    }
}
