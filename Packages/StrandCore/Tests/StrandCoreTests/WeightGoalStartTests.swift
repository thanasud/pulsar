import XCTest
@testable import StrandCore

/// Where a goal to lose or gain weight may count from.
final class WeightGoalStartTests: XCTestCase {
    private func entry(_ day: String, _ kg: Double) -> WeightEntry {
        WeightEntry(id: day, day: day, value: kg, source: .manual, takenAt: nil, note: nil)
    }

    /// Now 90, target 85, started on a day at 83: read as it stands, that goal counts upwards and is reached at once.
    func testLosingNeedsAStartAboveTheTarget() {
        func problem(_ start: Double) -> WeightGoalStart.Problem? {
            WeightGoalStart.problem(direction: .lose, startDay: "2026-10-01", startKg: start, targetKg: 85)
        }
        XCTAssertEqual(problem(83), .notAboveTarget)
        XCTAssertEqual(problem(85), .notAboveTarget)
        XCTAssertEqual(problem(85.01), .notAboveTarget, "a distance no screen can show is none")
        XCTAssertNil(problem(90))
    }

    func testGainingNeedsAStartBelowTheTarget() {
        func problem(_ start: Double) -> WeightGoalStart.Problem? {
            WeightGoalStart.problem(direction: .gain, startDay: nil, startKg: start, targetKg: 70)
        }
        XCTAssertEqual(problem(72), .notBelowTarget)
        XCTAssertEqual(problem(70), .notBelowTarget)
        XCTAssertNil(problem(66))
    }

    func testAMissingStartIsOnlyAProblemWithAStartDay() {
        XCTAssertNil(WeightGoalStart.problem(direction: .lose, startDay: nil, startKg: nil, targetKg: 85))
        XCTAssertEqual(WeightGoalStart.problem(direction: .lose, startDay: "2026-10-01", startKg: nil, targetKg: 85),
                       .noReading)
        XCTAssertEqual(WeightGoalStart.problem(direction: .lose, startDay: nil, startKg: 900, targetKg: 85), .implausible)
        XCTAssertNil(WeightGoalStart.problem(direction: nil, startDay: nil, startKg: 83, targetKg: 85))
    }

    func testDirectionOfARange() {
        XCTAssertEqual(WeightGoalStart.direction(from: 90, to: 85), .lose)
        XCTAssertEqual(WeightGoalStart.direction(from: 60, to: 65), .gain)
        XCTAssertNil(WeightGoalStart.direction(from: 60, to: 60))
        XCTAssertNil(WeightGoalStart.direction(from: nil, to: 60))
    }

    func testTheStartDayTakesItsLastWeighInOrTheNearestBefore() {
        let history = [entry("2026-10-12", 80), entry("2026-10-09", 85), entry("2026-10-09", 86), entry("2026-10-05", 87)]
        XCTAssertEqual(WeightGoalStart.entry(onDay: "2026-10-09", history: history)?.value, 85)
        XCTAssertEqual(WeightGoalStart.entry(onDay: "2026-10-10", history: history)?.value, 85)
        XCTAssertNil(WeightGoalStart.entry(onDay: "2026-10-04", history: history))
        XCTAssertNil(WeightGoalStart.entry(onDay: nil, history: history))
        XCTAssertNil(WeightGoalStart.entry(onDay: "2026-10-20", history: history,
                                           now: StoreReader.localDay(fromKey: "2026-10-12")!), "a day still ahead")
    }

    func testTheCurrentWeightIsARecentOne() {
        let now = Date()
        let key = { (days: Double) in StoreReader.localDayKey(now.addingTimeInterval(-days * 86_400)) }
        XCTAssertEqual(WeightGoalStart.currentKg(history: [entry(key(1), 5), entry(key(3), 84)], now: now), 84)
        XCTAssertNil(WeightGoalStart.currentKg(history: [entry(key(200), 95)], now: now))
    }
}
