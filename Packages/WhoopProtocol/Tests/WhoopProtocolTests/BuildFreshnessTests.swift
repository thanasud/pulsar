import XCTest
@testable import WhoopProtocol

final class BuildFreshnessTests: XCTestCase {

    func testParsesTheWorkflowStamp() {
        let s = BuildFreshness.parse("testing da48b60 2026-12-12")
        XCTAssertEqual(s, .init(channel: "testing", commit: "da48b60", day: "2026-12-12"))
        XCTAssertTrue(s?.isTesting ?? false)
        XCTAssertFalse(BuildFreshness.parse("release 99244c5 2026-12-14")?.isTesting ?? true)
    }

    func testALocalStampHasNoDate() {
        XCTAssertNil(BuildFreshness.parse("da48b60"))
        XCTAssertNil(BuildFreshness.parse("da48b60+changes"))
        XCTAssertNil(BuildFreshness.parse("testing da48b60 yesterday"))
        XCTAssertNil(BuildFreshness.parse(nil))
    }

    func testAgeCountsWholeDaysAcrossMonthsAndYears() {
        XCTAssertEqual(BuildFreshness.ageDays(buildDay: "2026-12-12", today: "2026-12-19"), 7)
        XCTAssertEqual(BuildFreshness.ageDays(buildDay: "2026-11-28", today: "2026-12-05"), 7)
        XCTAssertEqual(BuildFreshness.ageDays(buildDay: "2026-12-30", today: "2027-01-02"), 3)
        XCTAssertEqual(BuildFreshness.ageDays(buildDay: "2028-02-28", today: "2028-03-01"), 2)
        XCTAssertEqual(BuildFreshness.ageDays(buildDay: "2026-12-19", today: "2026-12-18"), 0)
        XCTAssertEqual(BuildFreshness.dayNumber("1970-01-01"), 0)
    }

    func testOnlyATestingBuildFromTwoWeeksOnIsStale() {
        let testing = BuildFreshness.parse("testing da48b60 2026-12-01")
        XCTAssertFalse(BuildFreshness.isStale(testing, today: "2026-12-14"))
        XCTAssertTrue(BuildFreshness.isStale(testing, today: "2026-12-15"))
        XCTAssertFalse(BuildFreshness.isStale(BuildFreshness.parse("release 99244c5 2026-01-01"), today: "2026-12-15"))
        XCTAssertFalse(BuildFreshness.isStale(nil, today: "2026-12-15"))
    }

    /// The 2026-12-19 report: the testing build of 12 Dec and the release of 14 Dec both read 13.1.0.
    func testATestingBuildSeesTheReleaseItLedUpTo() {
        let testing = BuildFreshness.parse("testing da48b60 2026-12-12")
        XCTAssertTrue(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-14T00:24:05Z",
                                                    currentVersion: "13.1.0", stamp: testing))
        // Same day: the stamp has no time, so the testing build may be the later one.
        XCTAssertFalse(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-12T20:00:00Z",
                                                     currentVersion: "13.1.0", stamp: testing))
        // A testing build made after the release of its version is not behind it.
        XCTAssertFalse(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-10T08:00:00Z",
                                                     currentVersion: "13.1.0", stamp: testing))
        // A testing build of the next version is never behind an older release, whatever the days.
        XCTAssertFalse(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-14T00:24:05Z",
                                                     currentVersion: "13.2.0", stamp: testing))
    }

    func testAReleaseComparesVersionsOnly() {
        let release = BuildFreshness.parse("release 99244c5 2026-12-12")
        XCTAssertFalse(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-20T00:00:00Z",
                                                     currentVersion: "13.1.0", stamp: release))
        XCTAssertTrue(BuildFreshness.releaseIsNewer(latestVersion: "13.1.1", publishedAt: nil,
                                                    currentVersion: "13.1.0", stamp: release))
        XCTAssertFalse(BuildFreshness.releaseIsNewer(latestVersion: "13.1.0", publishedAt: "2026-12-20T00:00:00Z",
                                                     currentVersion: "13.1.0", stamp: nil))
    }

    /// Only a later UTC day counts as made after the release: a stamp of the same day may predate it.
    func testBuiltAfterReleaseNeedsALaterDay() {
        let published = "2026-12-14T00:24:05Z"
        XCTAssertEqual(BuildFreshness.builtAfterRelease(publishedAt: published,
                                                        stamp: BuildFreshness.parse("testing abc1234 2026-12-15")), true)
        XCTAssertEqual(BuildFreshness.builtAfterRelease(publishedAt: published,
                                                        stamp: BuildFreshness.parse("testing abc1234 2026-12-14")), false)
        XCTAssertNil(BuildFreshness.builtAfterRelease(publishedAt: nil,
                                                      stamp: BuildFreshness.parse("testing abc1234 2026-12-15")))
        XCTAssertNil(BuildFreshness.builtAfterRelease(publishedAt: published, stamp: nil))
    }

    func testUTCDay() {
        XCTAssertEqual(BuildFreshness.utcDay(Date(timeIntervalSince1970: 0)), "1970-01-01")
        XCTAssertEqual(BuildFreshness.utcDay(Date(timeIntervalSince1970: 86_400 * 365 - 1)), "1970-12-31")
    }
}
