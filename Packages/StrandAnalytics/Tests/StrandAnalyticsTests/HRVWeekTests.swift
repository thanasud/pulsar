import XCTest
@testable import StrandAnalytics

/// The week's HRV against the wearer's usual (issue 143): the calendar, the gaps and the hold at the edge.
final class HRVWeekTests: XCTestCase {
    private let today = 20_000

    /// Nights by how many days ago they were.
    private func nights(_ values: [(ago: Int, ms: Double)]) -> [(day: String, ms: Double)] {
        values.map { (TrendLongView.dayKey(epoch: today - $0.ago), $0.ms) }
    }

    private func read(_ values: [(ago: Int, ms: Double)]) -> HRVWeek.Outcome {
        HRVWeek.read(nights(values), today: TrendLongView.dayKey(epoch: today))
    }

    /// 40 to 60 ms in turn: a usual with a real spread.
    private func usual(_ range: ClosedRange<Int>) -> [(ago: Int, ms: Double)] {
        range.map { ($0, $0 % 2 == 0 ? 60.0 : 40.0) }
    }

    func testAWeekAtBelowAndAboveTheUsual() {
        for (ms, place) in [(30.0, HRVWeek.Place.below), (49, .inside), (80, .above)] {
            guard case .reading(let r) = read(usual(7...50) + (0...6).map { ($0, ms) }) else { return XCTFail("\(ms)") }
            XCTAssertEqual(r.place, place)
            XCTAssertEqual(r.weekMs, ms, accuracy: 0.001)
            XCTAssertLessThan(r.lowMs, r.highMs)
        }
    }

    func testAFullWeekReadsTheSameBandAsTheEngine() throws {
        let values = usual(7...50) + (0...6).map { ($0, 45.0) }
        let engine = try XCTUnwrap(HRVReadiness.evaluate(avgHrv: values.sorted { $0.ago > $1.ago }.map(\.ms)))
        guard case .reading(let r) = read(values) else { return XCTFail() }
        XCTAssertEqual(r.lowMs, engine.normalLowMs, accuracy: 1e-9)
        XCTAssertEqual(r.highMs, engine.normalHighMs, accuracy: 1e-9)
        XCTAssertEqual(r.weekMs, engine.baseline7Ms, accuracy: 1e-9)
    }

    func testAWeekWithoutTheStrapHasNoVerdict() {
        XCTAssertEqual(read(usual(8...60)), .moreNights(3), "sixty good nights, none of them this week")
        XCTAssertEqual(read(usual(8...60) + [(1, 50), (3, 50)]), .moreNights(1))
        guard case .reading = read(usual(8...60) + [(1, 50), (3, 50), (5, 50)]) else { return XCTFail() }
    }

    func testANewWearerIsToldHowManyNightsAreMissing() {
        XCTAssertEqual(read([]), .moreNights(HRVReadiness.minNights))
        XCTAssertEqual(read(usual(0...11)), .moreNights(HRVReadiness.minNights - 12))
        guard case .reading = read(usual(0...13)) else { return XCTFail("fourteen nights are enough") }
    }

    func testNightsFromAnotherSeasonAreNotUsual() {
        XCTAssertEqual(read(usual(200...300) + usual(0...4)), .moreNights(HRVReadiness.minNights - 5))
    }

    func testAnUnreadableNightDoesNotCount() {
        XCTAssertEqual(read(usual(8...60) + [(0, 0), (1, 900), (2, 50), (3, 50)]), .moreNights(1))
        XCTAssertEqual(read(usual(8...60) + [(-1, 50), (2, 50), (3, 50)]), .moreNights(1), "a night after today")
    }

    func testTheChartHoldsFourWeeksAndLeavesGapsOut() {
        guard case .reading(let r) = read(usual(20...80) + usual(0...6)) else { return XCTFail() }
        XCTAssertEqual(r.trail.last?.day, TrendLongView.dayKey(epoch: today))
        XCTAssertTrue(r.trail.allSatisfy { TrendLongView.epochDay($0.day)! > today - HRVWeek.trailDays })
        XCTAssertFalse(r.trail.contains { $0.day == TrendLongView.dayKey(epoch: today - 10) }, "no nights that week")
        XCTAssertEqual(r.trail.last?.ms ?? 0, r.weekMs, accuracy: 1e-9)
    }

    func testTheVerdictHoldsAtTheEdge() {
        XCTAssertEqual(HRVWeek.held(nil, z: 0.55), .above)
        XCTAssertEqual(HRVWeek.held(.inside, z: 0.65), .inside)
        XCTAssertEqual(HRVWeek.held(.inside, z: 0.75), .above)
        XCTAssertEqual(HRVWeek.held(.above, z: 0.35), .above)
        XCTAssertEqual(HRVWeek.held(.above, z: 0.25), .inside)
        XCTAssertEqual(HRVWeek.held(.below, z: 0.9), .above, "a clear jump is not held")
    }
}

/// How often the verdict changes over histories whose shape is known. The figures stand in `HRVWeek`'s header.
final class HRVWeekStabilityTests: XCTestCase {
    private struct Dice {
        var state: UInt64
        mutating func unit() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func normal() -> Double {
            (-2 * log(max(unit(), 1e-12))).squareRoot() * cos(2 * .pi * unit())
        }
    }

    private enum Shape: CaseIterable { case flat, drift, block, step, weekendDips }

    /// ln RMSSD per day, nil where the strap was off.
    private func history(_ shape: Shape, sd: Double, phi: Double, missing: Double, gaps: Bool, dice: inout Dice) -> [Double?] {
        let days = 200
        var off = Set<Int>()
        if gaps { for _ in 0..<3 { let s = 40 + Int(dice.unit() * 140); off.formUnion(s..<(s + 4 + Int(dice.unit() * 11))) } }
        let level = log([25.0, 45, 70, 110][Int(dice.unit() * 4)])
        var x = 0.0
        return (0..<days).map { d in
            x = phi * x + dice.normal() * sd * (1 - phi * phi).squareRoot()
            var m = level
            switch shape {
            case .flat: break
            case .drift: m += 0.15 * sin(2 * .pi * Double(d) / 90)
            case .block: m -= (d / 7) % 4 == 2 ? 0.12 : 0
            case .step: m -= d > 120 ? 0.25 : 0
            case .weekendDips: m -= d % 7 == 5 ? 0.3 : 0
            }
            return dice.unit() < missing || off.contains(d) ? nil : m + x
        }
    }

    /// Changes, changes undone within two days, days outside and days read, over the replay `HRVWeek.read` makes.
    private func count(_ h: [Double?], hold: Double) -> (changes: Int, short: Int, outside: Int, days: Int) {
        var place: HRVWeek.Place?, length = 0
        var out = (changes: 0, short: 0, outside: 0, days: 0)
        for d in h.indices {
            let week = h[max(0, d - 6)...d].compactMap { $0 }
            guard week.count >= HRVWeek.minNightsInWeek,
                  let band = HRVReadiness.usualBand(logNights: h[max(0, d - HRVWeek.usualDays + 1)...d].compactMap { $0 })
            else { place = nil; continue }
            let now = HRVWeek.held(place, z: (RecoveryForecaster.mean(week) - band.mean) / band.sd, hold: hold)
            if let place, place != now { out.changes += 1; if length <= 2 { out.short += 1 }; length = 1 } else {
                length = place == nil ? 1 : length + 1
            }
            place = now
            out.days += 1
            if now != .inside { out.outside += 1 }
        }
        return out
    }

    func testTheHoldTakesTheFlickerAway() {
        var rates: [(hold: Double, changes: Double, short: Double, outside: Double)] = []
        for hold in [0, HRVWeek.edgeHoldSD] {
            var dice = Dice(state: 7), sum = (changes: 0, short: 0, outside: 0, days: 0)
            for shape in Shape.allCases { for sd in [0.10, 0.18, 0.28] { for phi in [0, 0.3, 0.6] {
                for (missing, gaps) in [(0.0, false), (0.15, false), (0.35, false), (0.1, true)] { for _ in 0..<3 {
                    let c = count(history(shape, sd: sd, phi: phi, missing: missing, gaps: gaps, dice: &dice), hold: hold)
                    sum = (sum.changes + c.changes, sum.short + c.short, sum.outside + c.outside, sum.days + c.days)
                } }
            } } }
            let months = Double(sum.days) / 30
            rates.append((hold, Double(sum.changes) / months, Double(sum.short) / months, Double(sum.outside) / Double(sum.days)))
        }
        print("HRVWeek stability:", rates)
        XCTAssertGreaterThan(rates[0].short, 1, "without a hold the verdict flickers")
        XCTAssertLessThan(rates[1].short, 0.25)
        XCTAssertLessThan(rates[1].changes, rates[0].changes * 0.6)
        XCTAssertEqual(rates[1].outside, rates[0].outside, accuracy: 0.06, "the hold delays a verdict, it does not hide one")
    }

    /// The replay in `read` is the rule the figures are for.
    func testReadGivesTheSameVerdictAsTheReplay() {
        var dice = Dice(state: 11)
        for shape in Shape.allCases {
            let h = history(shape, sd: 0.18, phi: 0.3, missing: 0.15, gaps: false, dice: &dice)
            var place: HRVWeek.Place?
            for d in h.indices {
                let week = h[max(0, d - 6)...d].compactMap { $0 }
                guard week.count >= 3, let band = HRVReadiness.usualBand(
                    logNights: h[max(0, d - HRVWeek.usualDays + 1)...d].compactMap { $0 }) else { place = nil; continue }
                place = HRVWeek.held(place, z: (RecoveryForecaster.mean(week) - band.mean) / band.sd)
            }
            let nights = h.enumerated().compactMap { d, v in v.map { (day: TrendLongView.dayKey(epoch: 20_000 + d), ms: exp($0)) } }
            guard case .reading(let r) = HRVWeek.read(nights, today: TrendLongView.dayKey(epoch: 20_000 + h.count - 1)) else {
                XCTAssertNil(place); continue
            }
            XCTAssertEqual(r.place, place)
        }
    }
}
