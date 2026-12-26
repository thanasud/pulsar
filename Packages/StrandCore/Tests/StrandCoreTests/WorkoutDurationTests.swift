import XCTest
@testable import StrandCore

final class WorkoutDurationTests: XCTestCase {
    func testDisplayedMinutesRoundsToNearestWholeMinuteWithMinimumOne() {
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 0), 1)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 20), 1)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 89), 1)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 90), 2)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 59 * 60 + 29), 59)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 59 * 60 + 30), 60)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 60 * 60), 60)
        XCTAssertEqual(WorkoutDuration.displayedMinutes(seconds: 75 * 60 + 40), 76)
    }
}
