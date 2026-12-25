import XCTest
@testable import StrandCore

final class StrapRefreshNoteTests: XCTestCase {
    func testSaysNothingWithoutAStrap() {
        XCTAssertNil(StrapRefreshNote.resolve(hasStrap: false, ready: false, syncing: false))
        XCTAssertNil(StrapRefreshNote.resolve(hasStrap: false, ready: true, syncing: true))
    }

    func testAStrapOutOfReachIsNamed() {
        XCTAssertEqual(StrapRefreshNote.resolve(hasStrap: true, ready: false, syncing: false), .away)
    }

    func testSyncingOnlyWhileHistoryArrives() {
        XCTAssertEqual(StrapRefreshNote.resolve(hasStrap: true, ready: true, syncing: true), .syncing)
        XCTAssertNil(StrapRefreshNote.resolve(hasStrap: true, ready: true, syncing: false))
    }
}
