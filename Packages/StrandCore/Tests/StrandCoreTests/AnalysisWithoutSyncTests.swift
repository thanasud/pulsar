import XCTest
@testable import StrandCore

final class AnalysisWithoutSyncTests: XCTestCase {
    let now: TimeInterval = 1_800_000_000

    func testHeldBackHistoryRunsThePass() {
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: nil, lastPassAt: nil))
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: now - 60, lastPassAt: now - 3 * 3600))
    }

    func testAFreshSyncLeavesItToTheSync() {
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: now - 3600, lastPassAt: nil))
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: nil, lastPassAt: nil),
                       "no sync known yet: a first sync is still to come")
    }

    func testAStaleSyncRunsThePass() {
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: now - 13 * 3600, lastPassAt: nil))
    }

    /// A strap in a drawer or a wearer on another device: an old sync alone starts no pass (review 2026-12-20).
    func testAStaleSyncWithoutALinkedStrapRunsNothing() {
        let now: TimeInterval = 1_800_000_000
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: now - 3 * 86_400,
                                                 lastPassAt: nil, strapConnected: false))
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: now - 3 * 86_400,
                                                lastPassAt: nil, strapConnected: false))
    }

    func testAHeldBackHistoryOutlivesTheLink() {
        // Seen held back an hour ago, link dropped since: still due, never synced.
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: nil, lastPassAt: nil,
                                                heldBackSeenAt: now - 3600))
        // A sync completed after it: the history flows again.
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: now - 600, lastPassAt: nil,
                                                 heldBackSeenAt: now - 3600))
        // Too long ago.
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: false, lastSyncedAt: nil, lastPassAt: nil,
                                                 heldBackSeenAt: now - 80 * 3600))
    }

    func testPassesAreSpaced() {
        XCTAssertFalse(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: nil, lastPassAt: now - 3600))
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: nil, lastPassAt: now - 2 * 3600))
        // A clock set back does not block the pass for good.
        XCTAssertTrue(AnalysisWithoutSync.isDue(now: now, historyEmpty: true, lastSyncedAt: nil, lastPassAt: now + 3600))
    }
}
