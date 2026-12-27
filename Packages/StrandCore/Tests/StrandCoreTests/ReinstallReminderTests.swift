import XCTest
@testable import StrandCore

final class ReinstallReminderTests: XCTestCase {
    func testShowsInTheLastThreeDaysOfASideloadedBuildOnly() {
        XCTAssertNil(ReinstallReminder.daysToShow(isSideloaded: false, daysRemaining: 1), "App Store or TestFlight")
        XCTAssertNil(ReinstallReminder.daysToShow(isSideloaded: true, daysRemaining: nil), "no profile read")
        XCTAssertNil(ReinstallReminder.daysToShow(isSideloaded: true, daysRemaining: 4))
        XCTAssertEqual(ReinstallReminder.daysToShow(isSideloaded: true, daysRemaining: 3), 3)
        XCTAssertEqual(ReinstallReminder.daysToShow(isSideloaded: true, daysRemaining: 0), 0)
        XCTAssertNil(ReinstallReminder.daysToShow(isSideloaded: true, daysRemaining: -1), "an expired build does not start")
    }
}
