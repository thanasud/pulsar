import XCTest
@testable import StrandCore

final class StrapHistoryAccessTests: XCTestCase {
    func testTheStrapsOwnWordWins() {
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: "locked", historyEmpty: false, firmware: "50.41.1.0"), .locked)
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: "unlocked", historyEmpty: false, firmware: "50.44.1.0"), .open)
    }

    func testAnEmptyHistoryIsReportedEvenWhenUnlocked() {
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: "unlocked", historyEmpty: true, firmware: nil), .heldBack)
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: nil, historyEmpty: true, firmware: "50.38.1.0"), .heldBack)
    }

    func testTheVersionOnlyRaisesACaution() {
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: nil, historyEmpty: false, firmware: "50.43.1.0"), .mayLock)
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: "not_initialised", historyEmpty: false, firmware: "50.44.1.0"), .mayLock)
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: nil, historyEmpty: false, firmware: "50.42.0.0"), .open)
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: true, lockState: nil, historyEmpty: false, firmware: nil), .open)
    }

    func testAWhoop4IsNeverWarned() {
        XCTAssertEqual(StrapHistoryAccess.assess(isWhoop5: false, lockState: "locked", historyEmpty: true, firmware: "50.43.1.0"), .open)
    }
}
