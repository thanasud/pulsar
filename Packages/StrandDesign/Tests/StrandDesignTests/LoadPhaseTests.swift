import XCTest
@testable import StrandDesign

/// Loading is not empty (W2-7): a tile without a value says "no data" only once its read has finished.
final class LoadPhaseTests: XCTestCase {

    func testNoValueBeforeTheFirstReadIsLoadingNotEmpty() {
        XCTAssertEqual(LoadPhase.of(read: false, hasValue: false), .loading)
    }

    func testNoValueAfterTheReadIsEmpty() {
        XCTAssertEqual(LoadPhase.of(read: true, hasValue: false), .empty)
    }

    /// A value already on screen (the last known one) stays while a new read runs: never back to placeholders.
    func testAValueShowsWhetherOrNotARereadRuns() {
        XCTAssertEqual(LoadPhase.of(read: false, hasValue: true), .ready)
        XCTAssertEqual(LoadPhase.of(read: true, hasValue: true), .ready)
    }
}
