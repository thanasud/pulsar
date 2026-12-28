import XCTest
@testable import StrandAnalytics

final class BodyScanChangeTests: XCTestCase {

    private func reading(_ day: String, _ value: Double, source: String = "scan", takenAt: Int = 100) -> BodyReading {
        BodyReading(day: day, takenAt: takenAt, value: value, source: source)
    }

    private func change(_ readings: [String: [BodyReading]]) -> BodyScanChange? {
        BodyScanChange.latest(BodyMetrics(readings: readings))
    }

    private let first = "2001-01-01", second = "2001-02-01", third = "2001-03-01"

    func testTwoScansCompareEveryMeasureInOrder() {
        let result = change([
            "weight": [reading(first, 60, takenAt: 5), reading(second, 61, takenAt: 5)],
            "skeletal_muscle": [reading(first, 30), reading(second, 31)],
            "lean_mass": [reading(first, 50), reading(second, 50.5)],
            "fat_mass": [reading(first, 10), reading(second, 12)],
            "body_fat": [reading(first, 16), reading(second, 19)],
        ])
        XCTAssertEqual(result?.beforeDay, first)
        XCTAssertEqual(result?.nowDay, second)
        XCTAssertEqual(result?.rows.map(\.measure), BodyScanChange.Measure.allCases)
        XCTAssertEqual(result?.rows.map(\.isChange), [false, true, false, true, true])
    }

    func testOneScanIsNothing() {
        XCTAssertNil(change(["fat_mass": [reading(first, 10)], "lean_mass": [reading(first, 50)]]))
    }

    func testFatMassAloneIsNotAScan() {
        XCTAssertNil(change(["fat_mass": [reading(first, 10), reading(second, 11)],
                             "lean_mass": [reading(first, 50)]]))
    }

    func testMissingMeasureIsLeftOut() {
        let result = change([
            "fat_mass": [reading(first, 10), reading(second, 11)],
            "lean_mass": [reading(first, 50), reading(second, 51)],
            "skeletal_muscle": [reading(first, 30)],
            "weight": [reading(first, 60, source: "manual"), reading(second, 62, source: "manual")],
        ])
        XCTAssertEqual(result?.rows.map(\.measure), [.leanMass, .fatMass])
    }

    func testDifferentSourcesAreNotCompared() {
        XCTAssertNil(change([
            "fat_mass": [reading(first, 10, source: "a"), reading(second, 11, source: "b")],
            "lean_mass": [reading(first, 50, source: "a"), reading(second, 51, source: "b")],
        ]))
    }

    func testBelowAndAtTheLimits() {
        // 31.2 − 30.2 is a hair under 1 in binary and still counts.
        let at = change([
            "skeletal_muscle": [reading(first, 30.2), reading(second, 31.2)],
            "fat_mass": [reading(first, 10), reading(second, 8.5)],
        ])
        XCTAssertEqual(at?.rows.map(\.isChange), [true, true])
        let below = change([
            "skeletal_muscle": [reading(first, 30), reading(second, 30.9)],
            "fat_mass": [reading(first, 10), reading(second, 11.4)],
        ])
        XCTAssertEqual(below?.rows.map(\.isChange), [false, false])
    }

    func testThreeScansCompareTheNewestTwoAndTheLatestOfADay() {
        let result = change([
            "fat_mass": [reading(first, 10), reading(second, 11),
                         reading(third, 14, takenAt: 200), reading(third, 13)],
            "lean_mass": [reading(first, 50), reading(second, 51),
                          reading(third, 53, takenAt: 200), reading(third, 52)],
        ])
        XCTAssertEqual(result?.beforeDay, second)
        XCTAssertEqual(result?.nowDay, third)
        XCTAssertEqual(result?.rows.map(\.now), [53, 14])
    }
}
