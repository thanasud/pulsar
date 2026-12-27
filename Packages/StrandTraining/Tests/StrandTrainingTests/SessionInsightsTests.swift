import XCTest
@testable import StrandTraining

/// What one session says: drift, long runs, durability and running form, each against injected values.
final class SessionInsightsTests: XCTestCase {

    private let start = 1_700_000_000

    private func grid(_ seconds: Int, _ f: (Int) -> Double?) -> SecondGrid {
        SecondGrid(firstTs: start, values: (0..<seconds).map(f))
    }
    private func trace(_ family: PlannedDay.Family, _ seconds: Int, heart: SecondGrid?, _ series: [MeasuredKind: SecondGrid])
        -> SessionTrace {
        SessionTrace(family: family, startTs: start, endTs: start + seconds, heartRate: heart, series: series)
    }
    private func failure<T>(_ r: Result<T, InsightRefusal>) -> InsightRefusal? {
        if case .failure(let e) = r { return e } else { return nil }
    }

    // MARK: Decoupling

    /// (EF1 - EF2) / EF1 for several injected drifts, on the bike and on foot.
    func testDecouplingRecoversTheInjectedDrift() throws {
        let s = 3_600
        for drift in [0.0, 0.05, 0.12] {
            let heart = grid(s) { $0 < s / 2 ? 140 : 140 / (1 - drift) }
            let ride = try SessionInsights.decoupling(trace(.cycling, s, heart: heart, [.power: grid(s) { _ in 200 }]),
                                                      maxHeartRate: 190).get()
            XCTAssertEqual(ride.percent, drift * 100, accuracy: 1e-6)
            XCTAssertEqual(ride.output, .power)
            let run = try SessionInsights.decoupling(trace(.running, s, heart: heart, [.speed: grid(s) { _ in 3 }]),
                                                     maxHeartRate: 190).get()
            XCTAssertEqual(run.percent, drift * 100, accuracy: 1e-6)
            XCTAssertEqual(run.output, .speed)
        }
    }

    func testDecouplingSaysWhyThereIsNone() {
        let s = 3_600, heart = grid(s) { _ in 140 }, watts = grid(s) { _ in 200 }
        func why(_ t: SessionTrace) -> InsightRefusal? { failure(SessionInsights.decoupling(t, maxHeartRate: 190)) }
        XCTAssertEqual(why(trace(.cycling, 1_800, heart: heart, [.power: watts])), .tooShort)
        XCTAssertEqual(why(trace(.cycling, s, heart: nil, [.power: watts])), .noHeartRate)
        XCTAssertEqual(why(trace(.cycling, s, heart: heart, [.speed: grid(s) { _ in 8 }])), .noMeasurement,
                       "bicycle speed is wind and hills, not output")
        XCTAssertEqual(why(trace(.cycling, s, heart: heart, [.power: grid(s) { $0 % 5 == 0 ? 200 : nil }])), .noMeasurement)
        XCTAssertEqual(why(trace(.cycling, s, heart: heart, [.power: grid(s) { $0 / 300 % 2 == 0 ? 300 : 120 }])), .uneven)
        XCTAssertEqual(why(trace(.cycling, s, heart: grid(s) { _ in 175 }, [.power: watts])), .tooHard)
        XCTAssertEqual(why(trace(.running, s, heart: heart, [
            .speed: grid(s) { _ in 3 }, .altitude: grid(s) { 100 + Double($0) * 0.06 }])), .hilly)
    }

    // MARK: The marathon by 5 km (Smyth 2022)

    /// Speed 3.5 m/s; heart rate rises from 30 km on. Ratio, onset and class follow the paper's definitions.
    func testLongRunDriftUsesTheFiveKilometreRatio() throws {
        let v = 3.5, seconds = Int(42_195 / v)
        func run(_ late: Double) throws -> LongRunDrift {
            let heart = grid(seconds) { Double($0) * v < 30_000 ? 150 : 150 * late }
            return try SessionInsights.longRunDrift(trace(.running, seconds, heart: heart, [.speed: grid(seconds) { _ in v }])).get()
        }
        let steady = try run(1)
        XCTAssertNil(steady.onsetM)
        XCTAssertEqual(steady.size, .low)
        XCTAssertEqual(steady.stretches.count, 6, "km 10 to 40 against km 5 to 10")
        let moderate = try run(1.15)
        XCTAssertEqual(moderate.onsetM, 30_000)
        XCTAssertEqual(moderate.size, .moderate)
        XCTAssertEqual(try XCTUnwrap(moderate.stretches.last).ratio, 1.15, accuracy: 0.002)
        XCTAssertEqual(try run(1.21).size, .high)
        let short = trace(.running, 4_000, heart: grid(4_000) { _ in 150 }, [.speed: grid(4_000) { _ in v }])
        XCTAssertEqual(failure(SessionInsights.longRunDrift(short)), .tooShort)
    }

    // MARK: Durability

    func testDurabilityComparesTheFreshAndTheTiredFiveMinutes() throws {
        // 70 kg at 200 W: 20 kJ/kg after 7,000 s.
        func ride(_ day: String, _ at: Int, _ watts: Double, heart: Double = 180) -> RideTrace {
            let s = 9_000
            return RideTrace(day: day, power: grid(s) { $0 >= at && $0 < at + 300 ? watts : 200 },
                             heartRate: grid(s) { $0 >= at && $0 < at + 300 ? heart : 130 })
        }
        for (fresh, tired) in [(350.0, 300.0), (350, 340)] {
            let d = try SessionInsights.durability(rides: [ride("a", 600, fresh), ride("b", 8_000, tired)], weightKg: 70,
                                                   maxHeartRate: 190).get()
            XCTAssertEqual(d.freshWatts, fresh, accuracy: 1e-6)
            XCTAssertEqual(d.kept, tired / fresh, accuracy: 1e-9)
            XCTAssertEqual(d.workPerKg, 8_000 * 200 / 1_000 / 70, accuracy: 0.01)
        }
        XCTAssertEqual(failure(SessionInsights.durability(rides: [ride("a", 600, 350), ride("b", 8_000, 300, heart: 140)],
                                                          weightKg: 70, maxHeartRate: 190)), .noLateEffort)
    }

    // MARK: Running form

    func testRunningFormAveragesTheRunningSecondsOnly() throws {
        let s = 2_400
        let walking: (Int) -> Bool = { $0 >= 1_000 && $0 < 1_100 }
        let t = trace(.running, s, heart: nil, [
            .cadence: grid(s) { walking($0) ? 100 : 170 }, .speed: grid(s) { walking($0) ? 1.4 : 3.4 },
            .groundContact: grid(s) { walking($0) ? 700 : ($0 >= 1_800 ? 260 : 250) },
            .verticalOscillation: grid(s) { walking($0) ? 4 : 9 },
        ])
        let form = try SessionInsights.runningForm(t).get()
        XCTAssertEqual(try XCTUnwrap(form.cadence), 170, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(form.stepLengthM), 1.2, accuracy: 1e-9)         // 3.4 m/s x 60 / 170
        XCTAssertEqual(try XCTUnwrap(form.verticalRatio), 7.5, accuracy: 1e-9)       // 9 cm of 120 cm
        XCTAssertEqual(try XCTUnwrap(form.late?["groundContact"]), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(form.late?["cadence"]), 0, accuracy: 1e-9)
        XCTAssertEqual(failure(SessionInsights.runningForm(trace(.cycling, s, heart: nil, [.cadence: grid(s) { _ in 90 }]))),
                       .noMeasurement)
    }
}

final class RouteComparisonTests: XCTestCase {

    /// A loop of about 4 km as fixes every few metres, with an offset and an uneven rhythm.
    private func loop(offsetM: Double = 0, step: Int = 3, reversed: Bool = false, bulge: Double = 1) -> [RouteFix] {
        let line = stride(from: 0, through: 360, by: step).map { deg -> RouteFix in
            let a = Double(deg) * .pi / 180, r = 640.0 + offsetM
            return RouteFix(lat: 52 + r * sin(a) / 111_195, lon: 13 + r * bulge * cos(a) / 111_195 / cos(52 * .pi / 180))
        }
        return reversed ? line.reversed() : line
    }

    func testTheSameLoopIsRecognisedDespiteGPSNoiseAndAnotherRhythm() {
        XCTAssertTrue(RouteMatch.same(loop(), loop(offsetM: 15, step: 7)))
        XCTAssertFalse(RouteMatch.same(loop(), loop(reversed: true)), "the other way round climbs other hills")
        XCTAssertFalse(RouteMatch.same(loop(), loop(offsetM: 120)))
        XCTAssertFalse(RouteMatch.same(loop(), loop(bulge: 1.3)))
        XCTAssertFalse(RouteMatch.same(loop(), Array(loop().prefix(60))), "half of it")
        XCTAssertFalse(RouteMatch.same([], loop()))
        XCTAssertEqual(RouteMatch.matches(loop(), in: [loop(reversed: true), loop(step: 5), []]), [1])
    }

    /// The worked example of Google's format description.
    func testPolylineDecodesThePublishedExample() throws {
        let line = try XCTUnwrap(RouteMatch.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@"))
        XCTAssertEqual(line, [RouteFix(lat: 38.5, lon: -120.2), RouteFix(lat: 40.7, lon: -120.95),
                              RouteFix(lat: 43.252, lon: -126.453)])
        XCTAssertNil(RouteMatch.decode("_p~iF~ps|U_"))
        XCTAssertEqual(RouteMatch.decode(""), [])
    }

    func testAComparisonNamesThePlaceAndTheChange() throws {
        func ran(_ ts: Int, _ seconds: Double, _ hr: Double?) -> RouteAttempt {
            RouteAttempt(startTs: ts, day: "d\(ts)", seconds: seconds, meters: 4_000, heartRate: hr)
        }
        let c = try XCTUnwrap(RouteComparison(ran(40, 1_250, 150), others: [ran(10, 1_300, 150), ran(30, 1_200, 160),
                                                                            ran(20, 1_300, 150)]))
        XCTAssertEqual(c.rank, 2)
        XCTAssertEqual(c.fastestSeconds, 1_200)
        XCTAssertEqual(c.previous?.startTs, 30)
        XCTAssertEqual(c.secondsToPrevious, 50)
        XCTAssertEqual(c.heartRateToPrevious, -10)
        // metres per beat: now 1.28, before 1.2308, 1.2308, 1.25: mean 1.23718.
        XCTAssertEqual(try XCTUnwrap(c.perBeatChange), (1.28 / ((16.0 / 13 * 2 + 1.25) / 3) - 1) * 100, accuracy: 1e-9)
        XCTAssertNil(RouteComparison(ran(40, 1_250, 150), others: [ran(30, 1_200, 160)])?.perBeatChange)
        XCTAssertNil(RouteComparison(ran(40, 1_250, 150), others: []))
    }
}
