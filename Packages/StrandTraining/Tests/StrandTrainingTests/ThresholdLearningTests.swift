import XCTest
@testable import StrandTraining

/// Thresholds learned from ordinary sessions, against the published formulas and injected values.
final class ThresholdLearningTests: XCTestCase {

    private let today = "2026-12-20"
    private func day(_ back: Int) -> String { PlannedWeek.addDays(today, -back) }

    /// A ride of easy pedalling with one effort in it; heart rate at `heart` during the last minutes of the effort.
    private func ride(_ back: Int, watts: Double, seconds: Int, heart: Double = 185, start: Int = 1_000_000) -> RideTrace {
        let power = [Double?](repeating: 120, count: 600) + [Double?](repeating: watts, count: seconds)
            + [Double?](repeating: 100, count: 600)
        let hr = [Double?](repeating: 130, count: 600) + [Double?](repeating: heart, count: seconds)
            + [Double?](repeating: 130, count: 600)
        return RideTrace(day: day(back), power: SecondGrid(firstTs: start, values: power),
                         heartRate: SecondGrid(firstTs: start, values: hr))
    }

    private func success(_ r: Result<LearnedThreshold, ThresholdRefusal>, file: StaticString = #filePath,
                         line: UInt = #line) throws -> LearnedThreshold {
        switch r {
        case .success(let v): return v
        case .failure(let e): XCTFail("\(e)", file: file, line: line); throw e
        }
    }

    // MARK: Critical power

    /// P = CP + W'/t with several injected pairs: the fit must follow both, not one lucky value.
    func testCriticalPowerFollowsTheInjectedAthlete() throws {
        for (cp, w) in [(180.0, 12_000.0), (250, 20_000), (330, 24_000)] {
            let rides = [180, 360, 720].enumerated().map { i, t in
                ride(i * 7 + 1, watts: cp + w / Double(t), seconds: t, start: 1_000_000 + i * 100_000)
            }
            let learned = try success(ThresholdLearning.criticalPower(rides: rides, maxHeartRate: 190, today: today))
            XCTAssertEqual(learned.value, cp, accuracy: 0.03 * cp)
            XCTAssertLessThanOrEqual(learned.low, 0.95 * learned.value + 1e-6)
            XCTAssertGreaterThanOrEqual(learned.high, 1.05 * learned.value - 1e-6)
            XCTAssertFalse(learned.atLeast)
        }
    }

    /// The line itself against a worked example done by hand: work 60, 110, 210 kJ at 180, 360, 720 s.
    func testTheWorkTimeLineIsTheTwoParameterModel() throws {
        let line = try XCTUnwrap(FittedLine([(180, 60_000), (360, 110_000), (720, 210_000)]))
        XCTAssertEqual(line.slope, 277.777_777, accuracy: 1e-5)
        XCTAssertEqual(line.intercept, 10_000, accuracy: 1e-6)
        XCTAssertEqual(line.rSquared, 1, accuracy: 1e-12)
        XCTAssertEqual(line.slopeError, 0, accuracy: 1e-6)
        // y = 1, 2, 2 at x = 0, 1, 2: slope 1/2, intercept 7/6, SSE 1/6, R² 3/4, SE sqrt((1/6)/1/2).
        let rough = try XCTUnwrap(FittedLine([(0, 1), (1, 2), (2, 2)]))
        XCTAssertEqual(rough.slope, 0.5, accuracy: 1e-12)
        XCTAssertEqual(rough.intercept, 7.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(rough.rSquared, 0.75, accuracy: 1e-12)
        XCTAssertEqual(rough.slopeError, (1.0 / 12).squareRoot(), accuracy: 1e-12)
        XCTAssertNil(FittedLine([(1, 1), (1, 2)]))
    }

    func testNothingIsLearnedFromEasyOldOrUnprovenRides() {
        func why(_ rides: [RideTrace], max: Double? = 190) -> ThresholdRefusal? {
            if case .failure(let e) = ThresholdLearning.criticalPower(rides: rides, maxHeartRate: max, today: today) { return e }
            return nil
        }
        XCTAssertEqual(why([]), .noSessions)
        XCTAssertEqual(why([ride(1, watts: 300, seconds: 720)], max: nil), .noHeartRate)
        XCTAssertEqual(why([ride(1, watts: 300, seconds: 720, heart: 150)]), .tooFewEfforts, "an easy pulse is no effort")
        XCTAssertEqual(why([ride(90, watts: 300, seconds: 720)]), .noSessions, "older than the window")
        // One steady effort is every shorter effort too; only its longest is all-out.
        XCTAssertEqual(why([ride(1, watts: 250, seconds: 900)]), .tooFewEfforts)
    }

    // MARK: Swimming

    private func lengths(from start: Double, _ meters: Double, speed: Double, style: SwimStyle? = .freestyle) -> [PoolLength] {
        (0..<Int(meters / 25)).map {
            PoolLength(startTs: start + Double($0) * 25 / speed, seconds: 25 / speed, meters: 25, strokes: 18, style: style)
        }
    }

    /// With a 200 and a 400 the answer is Wakayoshi's and Dekerle's 200 / (t400 - t200), which the stated test uses.
    func testTwoHundredAndFourHundredGiveThePublishedFormula() throws {
        for (t200, t400) in [(170.0, 360.0), (150, 320), (200, 425)] {
            let swims = [(day: day(3), lengths: lengths(from: 1_000_000, 200, speed: 200 / t200)),
                         (day: day(8), lengths: lengths(from: 2_000_000, 400, speed: 400 / t400))]
            let learned = try success(ThresholdLearning.swimSpeed(swims: swims, today: today))
            XCTAssertEqual(learned.value, try XCTUnwrap(StudioSwim.css(t400: t400, t200: t200)), accuracy: 1e-6)
            XCTAssertTrue(learned.atLeast)
            XCTAssertEqual(learned.efforts.map(\.seconds), [t200, t400])
        }
    }

    func testRestsStylesAndASteadySwimTeachNothing() {
        func why(_ l: [PoolLength]) -> ThresholdRefusal? {
            if case .failure(let e) = ThresholdLearning.swimSpeed(swims: [(day: day(1), lengths: l)], today: today) { return e }
            return nil
        }
        XCTAssertEqual(why([]), .noSessions)
        XCTAssertEqual(why(lengths(from: 1_000, 1_000, speed: 1.1)), .tooFewEfforts, "one steady kilometre is one effort")
        XCTAssertEqual(why(lengths(from: 1_000, 400, speed: 1.1, style: .breaststroke)), .noSessions)
        // 100 m, a rest, 100 m: no 200 in it.
        XCTAssertEqual(why(lengths(from: 1_000, 100, speed: 1.4) + lengths(from: 1_100, 100, speed: 1.4)), .tooFewEfforts)
    }

    // MARK: Climbs

    /// A steady climb between two flat kilometres. `v` in m/s, gradient as a fraction.
    private func climb(_ back: Int, v: Double, gradient: Double, seconds: Int, heart: Double = 180) -> RideTrace {
        var altitude: [Double?] = [], speed: [Double?] = [], hr: [Double?] = []
        var h = 400.0
        for i in 0..<(seconds + 400) {
            let up = i >= 200 && i < 200 + seconds
            speed.append(up ? v : 9); altitude.append(h); hr.append(up ? heart : 130)
            if up { h += v * gradient }
        }
        let t = 1_000_000 + back * 86_400
        return RideTrace(day: day(back), heartRate: SecondGrid(firstTs: t, values: hr),
                         speed: SecondGrid(firstTs: t, values: speed), altitude: SecondGrid(firstTs: t, values: altitude))
    }

    /// Two independent references for one climb: the forces worked out by hand, and Ferrari's published climbing rule
    /// (watts per kg = metres an hour / (200 + 10 x gradient in %)), which knows nothing of rolling or air.
    func testClimbWattsAgreeWithTheForcesAndWithFerrarisRule() throws {
        let ride = climb(1, v: 4, gradient: 0.08, seconds: 1_200)
        let speed = try XCTUnwrap(ride.speed), altitude = try XCTUnwrap(ride.altitude)
        let from = speed.firstTs + 200
        let watts = try XCTUnwrap(ThresholdLearning.climbWatts(speed: speed, altitude: altitude, from: from, to: from + 1_200,
                                                              massKg: 80))
        // 80 kg x 9.80665 x 0.32 m/s = 251.05 W lift; x cos x 0.004 x 4 m/s = 12.51 W; air at 592 m about 12.9 W; / 0.976.
        XCTAssertEqual(watts, (251.05 + 12.51 + 12.95) / 0.976, accuracy: 2)
        for (v, g) in [(3.0, 0.10), (4.0, 0.08), (4.8, 0.06)] {
            let r = climb(1, v: v, gradient: g, seconds: 1_200)
            let s = try XCTUnwrap(r.speed), a = try XCTUnwrap(r.altitude)
            let own = try XCTUnwrap(ThresholdLearning.climbWatts(speed: s, altitude: a, from: s.firstTs + 200,
                                                                 to: s.firstTs + 1_400, massKg: 75)) / 65
            let ferrari = v * g * 3_600 / (200 + 10 * g * 100)
            XCTAssertEqual(own, ferrari, accuracy: 0.10 * ferrari, "rider 65 kg, bicycle 10 kg, \(g)")
        }
    }

    func testClimbPowerNeedsTwoHardDaysOnARealClimb() throws {
        func learn(_ rides: [RideTrace], kg: Double? = 70) -> Result<LearnedThreshold, ThresholdRefusal> {
            ThresholdLearning.climbPower(rides: rides, riderKg: kg, maxHeartRate: 190, today: today)
        }
        let a = climb(3, v: 4, gradient: 0.08, seconds: 1_300), b = climb(10, v: 3.9, gradient: 0.08, seconds: 1_300)
        let learned = try success(learn([a, b]))
        XCTAssertEqual(learned.method, .climbs)
        XCTAssertEqual(learned.efforts.count, 2)
        XCTAssertEqual(learned.low, 0.9 * learned.value, accuracy: 1e-9)
        XCTAssertEqual(learned.value, 0.95 * 280, accuracy: 0.05 * 266, "about 280 W for 20 minutes, 95 % of it for an hour")
        XCTAssertEqual(learn([a]), .failure(.tooFewEfforts))
        XCTAssertEqual(learn([a, b], kg: nil), .failure(.noWeight))
        XCTAssertEqual(learn([climb(3, v: 4, gradient: 0.08, seconds: 1_300, heart: 140),
                              climb(4, v: 4, gradient: 0.08, seconds: 1_300, heart: 140)]), .failure(.tooFewEfforts))
        XCTAssertEqual(learn([climb(3, v: 8, gradient: 0.02, seconds: 1_300),
                              climb(4, v: 8, gradient: 0.02, seconds: 1_300)]), .failure(.tooFewEfforts), "too flat to say")
    }

    func testTwentyMinutesHoldNinetyFivePercentAnHourAllOfIt() {
        XCTAssertEqual(ThresholdLearning.hourShare(seconds: 1_200), 0.95, accuracy: 1e-9)
        XCTAssertEqual(ThresholdLearning.hourShare(seconds: 3_600), 1, accuracy: 1e-9)
        XCTAssertLessThan(ThresholdLearning.hourShare(seconds: 600), 0.95)
    }
}

final class ThresholdOffersTests: XCTestCase {

    private let now = 1_800_000_000
    private func learned(_ value: Double, _ method: ThresholdMethod = .powerMeter, atLeast: Bool = false) -> LearnedThreshold {
        LearnedThreshold(method: method, value: value, low: value * 0.95, high: value * 1.05, efforts: [], reserve: nil,
                         atLeast: atLeast)
    }
    private func said(_ answer: ThresholdDecision.Answer, _ value: Double, daysAgo: Int, _ method: ThresholdMethod = .powerMeter,
                      kind: ThresholdKind = .cyclingPower) -> ThresholdDecision {
        ThresholdDecision(kind: kind, answer: answer, value: value, low: value, high: value, method: method,
                          decidedAt: now - daysAgo * 86_400)
    }
    private func offered(_ l: LearnedThreshold, _ d: [ThresholdDecision] = [], stated: Double? = nil,
                         kind: ThresholdKind = .cyclingPower) -> Double? {
        ThresholdOffers.offer(kind, learned: l, decisions: d, stated: stated, now: now)?.learned.value
    }

    func testAnOfferComesOnlyWhenThereIsSomethingNewToSay() {
        XCTAssertEqual(offered(learned(250)), 250)
        XCTAssertNil(offered(learned(250), stated: 245), "within the method's own error")
        XCTAssertEqual(offered(learned(265), [said(.accepted, 250, daysAgo: 5)]), 265)
        XCTAssertNil(offered(learned(230), [said(.accepted, 250, daysAgo: 5)]), "quiet weeks are not a lost threshold")
        XCTAssertEqual(offered(learned(230), [said(.accepted, 250, daysAgo: 60)]), 230)
        XCTAssertNil(offered(learned(230, .poolLengths, atLeast: true), [said(.accepted, 250, daysAgo: 60)]),
                     "\"at least\" never lowers")
    }

    func testANoIsRespectedAndAnEstimateNeverQuestionsAMeasurement() {
        XCTAssertNil(offered(learned(252), [said(.declined, 250, daysAgo: 10)]))
        XCTAssertEqual(offered(learned(280), [said(.declined, 250, daysAgo: 10)]), 280)
        XCTAssertEqual(offered(learned(252), [said(.declined, 250, daysAgo: 70)]), 252)
        XCTAssertNil(offered(learned(320, .climbs), [said(.accepted, 250, daysAgo: 70)]))
    }

    func testOnlyAnAcceptedValueReachesThePlanAndItCanBeTakenBack() {
        let profile = AthleteProfile(experience: .intermediate, computedFor: "2026-12-20")
        XCTAssertNil(ThresholdOffers.applied([said(.declined, 250, daysAgo: 1)], to: profile).criticalPower)
        let accepted = [said(.accepted, 250, daysAgo: 3), said(.accepted, 1.3, daysAgo: 2, .poolLengths, kind: .swimSpeed)]
        let p = ThresholdOffers.applied(accepted, to: profile)
        XCTAssertEqual(p.criticalPower?.value, 250)
        XCTAssertEqual(p.criticalSwimSpeed?.value, 1.3)
        let cleared = ThresholdOffers.applied(accepted + [said(.cleared, 250, daysAgo: 1)], to: profile)
        XCTAssertNil(cleared.criticalPower)
        XCTAssertEqual(cleared.criticalSwimSpeed?.value, 1.3)
    }
}
