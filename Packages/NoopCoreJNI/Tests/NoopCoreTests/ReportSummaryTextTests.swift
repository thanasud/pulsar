import XCTest
@testable import NoopCore

/// The words of the morning and the workout summary.
final class ReportSummaryTextTests: XCTestCase {
    func testMissingFiguresAreLeftOut() {
        XCTAssertNil(ReportSummaryText.morning(charge: nil, chargeName: "Charge", rest: nil, restName: "Rest"))
        XCTAssertEqual(ReportSummaryText.morning(charge: nil, chargeName: "Charge", rest: 80.6, restName: "Rest")?.body, "Rest 81")
        XCTAssertEqual(ReportSummaryText.morning(charge: 63.5, chargeName: "Charge", rest: 81, restName: "Rest")?.body, "Charge 64 · Rest 81")
        XCTAssertEqual(ReportSummaryText.workout(sport: "Running", effort: nil, effortName: "Effort", seconds: 20, avgHr: nil).body,
                       "under a minute")
        let full = ReportSummaryText.workout(sport: "Running", effort: "9.4/21", effortName: "Effort", seconds: 4080, avgHr: 141)
        XCTAssertEqual(full.title, "Workout logged: Running")
        XCTAssertEqual(full.body, "Effort 9.4/21 · 1 h 8 min · avg 141 bpm")
        XCTAssertEqual(ReportSummaryText.duration(minutes: 120), "2 h")
    }
}
