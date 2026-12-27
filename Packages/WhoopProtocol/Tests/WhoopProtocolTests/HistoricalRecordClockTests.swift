import XCTest
@testable import WhoopProtocol

/// The one rule for when a history record was recorded, shared by the extractor and the pairing rule.
final class HistoricalRecordClockTests: XCTestCase {
    private let now = 1_781_000_000

    private func clock(device: Int = 0, wall: Int = 0) -> HistoricalRecordClock {
        HistoricalRecordClock(deviceClockRef: device, wallClockRef: wall, wallNow: now)
    }

    func testAStrapOnTimeKeepsItsOwnStamp() {
        XCTAssertEqual(clock(device: now - 5, wall: now).candidate(now - 7200), now - 7200)
    }

    func testAStaleStrapIsMovedByTheSnappedOffset() {
        let offset = 90 * 86_400
        let moved = clock(device: now - offset - 20, wall: now).candidate(now - offset - 7200)
        XCTAssertEqual(moved, now - 7200)
        // A second sync with the clocks read a few seconds apart lands on the same moment.
        XCTAssertEqual(clock(device: now - offset - 10, wall: now + 40).candidate(now - offset - 7200), moved)
    }

    func testACorrectionIntoTheFutureIsNotApplied() {
        XCTAssertEqual(clock(device: 1000, wall: now).candidate(now - 7200), now - 7200)
    }

    func testTheKindOfTimeAFrameCarries() {
        let damaged: [UInt8] = [0xaa, 9, 0, 0, 47, 24, 0]
        XCTAssertEqual(clock().time(of: parseFrame(damaged, family: .whoop4), raw: damaged, family: .whoop4), .unreadable)
        let console = frameFromPayload([1, 2, 3], type: 50, seq: 1)
        XCTAssertEqual(clock().time(of: parseFrame(console, family: .whoop4), raw: console, family: .whoop4), .none)
    }
}
