import XCTest
@testable import NoopCore

/// What Today's measure tiles say beside the figure on both phones (`MeasureTileReading`): the change against the
/// usual, its colour, and what a tile over two columns adds.
final class MeasureTileReadingTests: XCTestCase {
    func testTheChangeAndTheSummaryReadTheSameUsual() {
        let rhr: [Double] = [52, 54, 53, 51, 55, 52, 53, 54, 58]
        XCTAssertEqual(MeasureTileReading.delta(key: "rhr", values: rhr), "↗ +5")
        XCTAssertEqual(MeasureTileReading.tone(key: "rhr", values: rhr), .large)
        let summary = MeasureTileReading.summary(key: "rhr", values: rhr)
        XCTAssertEqual(summary?.usual, "53")
        XCTAssertEqual(summary?.low, "51")
        XCTAssertEqual(summary?.high, "58")
    }

    func testSleepReadsAsHoursAndStressHasNoSummary() {
        let sleep: [Double] = [420, 450, 400, 480, 435, 410, 445, 470, 455]
        XCTAssertEqual(MeasureTileReading.summary(key: "sleep_total_min", values: sleep)?.low, "6:40")
        XCTAssertNil(MeasureTileReading.summary(key: "stress", values: sleep))
        XCTAssertNil(MeasureTileReading.summary(key: "hrv", values: [50, 52]))
    }

    /// Sleep debt and the zone minutes read as a clock everywhere, and the change beside them, which would be written in
    /// minutes, is left out.
    func testMinutesThatReadAsAClockAreNeverWrittenAsMinutes() {
        let debt: [Double] = [60, 70, 55, 62, 90, 45, 80, 62, 75]
        for key in ["sleep_debt_min", "hr_zones13_min", "hr_zones45_min"] {
            XCTAssertEqual(MeasureTileReading.figure(key: key, value: 62), "1:02", key)
            XCTAssertNil(MeasureTileReading.delta(key: key, values: debt), key)
        }
    }

    /// The caption of a row-wide card names the range only where the strip under its chart does not.
    func testTheStripSaysWhenItNamesTheRange() {
        XCTAssertFalse(MeasureFacts.stripNamesRange(key: "hrv"))
        XCTAssertTrue(MeasureFacts.stripNamesRange(key: "some_measure_without_its_own_strip"))
    }
}
