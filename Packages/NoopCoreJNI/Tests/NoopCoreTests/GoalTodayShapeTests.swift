import Foundation
import XCTest
import StrandAnalytics
@testable import NoopCore

/// The pictures of Today's goals card: each goal keeps its own shape with both ends named, and a goal nothing was
/// measured for yet has no figure.
final class GoalTodayShapeTests: XCTestCase {

    private func target(current: Double, progress: Double) -> GoalShapeReading {
        .target(.init(metric: .bodyFat, current: current, baseline: 30, target: 20, progress: progress, ratePerWeek: nil,
                      milestones: LongTermGoalMath.milestoneWindow(baseline: 30, target: 20, current: current),
                      nextMarkDate: nil, arrivalDate: nil, isProvisional: false, state: nil))
    }

    func testATargetGoalIsAWayBetweenItsStartAndItsTarget() {
        let shape = GoalTodayShape(target(current: 26, progress: 0.4), target: 20)
        XCTAssertEqual(shape.kind, .way)
        XCTAssertEqual(shape.fraction ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(shape.start, LongTermFormat.value(30, .bodyFat))
        XCTAssertEqual(shape.end, LongTermFormat.value(20, .bodyFat))
        XCTAssertEqual(shape.figure, LongTermFormat.value(26, .bodyFat))
        XCTAssertTrue(shape.marks.allSatisfy { $0 > 0 && $0 < 1 })
        // What is left is said, the target is not said a second time.
        XCTAssertTrue(shape.caption?.contains(LongTermFormat.value(6, .bodyFat)) == true, shape.caption ?? "nil")
        XCTAssertFalse(shape.caption?.contains(LongTermFormat.value(20, .bodyFat)) == true)
        XCTAssertNil(GoalTodayShape(target(current: 20, progress: 1), target: 20).caption)
    }

    func testABestValueWithoutAReadingHasATrackButNoFigure() {
        let now = Date(timeIntervalSince1970: 1_791_374_400)
        let reading = LongTermGoalMath.best(samples: [], since: now, target: 10, now: now)
        let shape = GoalTodayShape(.best(.init(reading: reading, milestones: nil, recentWeeklyDistance: nil)), target: 10)
        XCTAssertEqual(shape.kind, .track)
        XCTAssertNil(shape.figure)
        XCTAssertNil(shape.fraction)
        XCTAssertEqual(shape.start, "0")
        XCTAssertEqual(shape.end, LongTermFormat.value(10, .longestDistance))
        XCTAssertNotNil(shape.caption)
    }

    func testAnAverageKeepsItsGapsAndItsLine() {
        let reading = LongTermGoalMath.average(samples: [], target: 8, now: Date(timeIntervalSince1970: 1_791_374_400))
        let days: [Double?] = [nil, 4, 8, nil, 10]
        let shape = GoalTodayShape(.average(.init(metric: .sleepAverage, reading: reading, days: days, target: 8,
                                                  higherIsBetter: true, bestWeekMean: nil)), target: 8)
        XCTAssertEqual(shape.kind, .columns)
        XCTAssertEqual(shape.columns.map { $0 == nil }, [true, false, false, true, false])
        XCTAssertEqual(shape.met, [false, false, true, false, true])
        XCTAssertNil(shape.figure)
        let line = shape.line ?? 0
        XCTAssertEqual(shape.columns[2] ?? -1, line, accuracy: 1e-9)
        XCTAssertGreaterThan(shape.columns[4] ?? 0, line)
        XCTAssertNotNil(shape.start)
        XCTAssertNotNil(shape.end)
    }

    func testABandNamesTheEndsOfItsScale() {
        let reading = LongTermGoalMath.maintain(samples: [], center: 20, band: 2, now: Date())
        let shape = GoalTodayShape(.maintain(.init(metric: .bodyFat, reading: reading, center: 20, band: 2)), target: 20)
        XCTAssertEqual(shape.kind, .band)
        XCTAssertEqual(shape.bandLow ?? -1, 0.25, accuracy: 1e-9)
        XCTAssertEqual(shape.bandHigh ?? -1, 0.75, accuracy: 1e-9)
        XCTAssertNil(shape.latest)
        XCTAssertNil(shape.figure)
        XCTAssertEqual(shape.start, LongTermFormat.value(16, .bodyFat))
        XCTAssertEqual(shape.end, LongTermFormat.value(24, .bodyFat))
    }
}
