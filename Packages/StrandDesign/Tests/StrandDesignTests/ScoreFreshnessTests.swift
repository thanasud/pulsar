import XCTest
@testable import StrandDesign

/// One rule for how old a score may look outside the app (decision 3, 2026-12-17): the watch and the phone's widgets
/// both read `ScoreFreshness`, so they cannot disagree about whether a figure is today's.
final class ScoreFreshnessTests: XCTestCase {
    private func noon(_ key: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: "\(key) 12:00")!
    }

    func testTheDayTheScoreIsAboutDecidesTheLabel() {
        let now = noon("2026-12-17")
        XCTAssertTrue(ScoreFreshness.isFreshToday(scoreDay: "2026-12-17", asOf: now, now: now))
        XCTAssertFalse(ScoreFreshness.isFreshToday(scoreDay: "2026-12-16", asOf: now, now: now))
        XCTAssertEqual(ScoreFreshness.kind(scoreDay: "2026-12-16", asOf: now, now: now), .yesterday)
        XCTAssertEqual(ScoreFreshness.kind(scoreDay: "2026-12-07", asOf: now, now: now), .daysAgo(10))
    }

    /// A score day is a logical (04:00) day: at 01:00 the scores of the day before are still today's.
    func testTheSmallHoursStillBelongToTheDayBefore() {
        let oneAM = noon("2026-12-18").addingTimeInterval(-11 * 3600)
        XCTAssertEqual(ScoreFreshness.kind(scoreDay: "2026-12-17", asOf: oneAM, now: oneAM), .today)
        XCTAssertTrue(ScoreFreshness.isFreshToday(scoreDay: "2026-12-17", asOf: oneAM, now: oneAM))
        XCTAssertNil(ScoreFreshness.ageKind(of: "2026-12-17", asOf: oneAM, now: oneAM))
        XCTAssertEqual(ScoreFreshness.kind(scoreDay: "2026-12-16", asOf: oneAM, now: oneAM), .yesterday)
        let fiveAM = oneAM.addingTimeInterval(4 * 3600)
        XCTAssertEqual(ScoreFreshness.kind(scoreDay: "2026-12-17", asOf: fiveAM, now: fiveAM), .yesterday)
    }

    func testStaleAfterADayAndAHalf() {
        let asOf = noon("2026-12-15")
        XCTAssertFalse(ScoreFreshness.isStale(asOf: asOf, now: asOf.addingTimeInterval(35 * 3600)))
        XCTAssertTrue(ScoreFreshness.isStale(asOf: asOf, now: asOf.addingTimeInterval(37 * 3600)))
    }

    func testTheWatchSnapshotForwardsToTheSameRule() {
        let now = noon("2026-12-17")
        let snap = WatchScoreSnapshot(charge: 60, chargeCalibrating: false, effort: nil, effortCalibrating: false,
                                      rest: nil, restCalibrating: false, hr: nil, sleepSummary: "",
                                      asOf: now.addingTimeInterval(-40 * 3600), scoreDay: "2026-12-15")
        XCTAssertEqual(snap.isStale(now: now), ScoreFreshness.isStale(asOf: snap.asOf, now: now))
        XCTAssertEqual(snap.freshnessText(now: now), ScoreFreshness.text(scoreDay: "2026-12-15", asOf: snap.asOf, now: now))
        XCTAssertFalse(snap.isFreshToday(now: now))
    }
    /// The age beside a widget's score: nothing while it is today's and fresh, the day otherwise, and without a day only
    /// a stale snapshot names its build age. Android's widgets read the same kind through `widgets.scoreAge`.
    func testAgeBesideAScore() {
        let now = noon("2026-12-17")
        XCTAssertNil(ScoreFreshness.ageText(of: "2026-12-17", asOf: now, now: now))
        XCTAssertNil(ScoreFreshness.ageText(of: nil, asOf: now, now: now))
        XCTAssertEqual(ScoreFreshness.ageKind(of: "2026-12-16", asOf: now, now: now), .yesterday)
        let old = now.addingTimeInterval(-40 * 3600)
        XCTAssertEqual(ScoreFreshness.ageKind(of: nil, asOf: old, now: now), .builtDaysAgo(1))
        // A stale snapshot names even today's day rather than staying silent.
        XCTAssertEqual(ScoreFreshness.ageKind(of: "2026-12-17", asOf: old, now: now), .today)
        XCTAssertEqual(ScoreFreshness.ageText(of: "2026-12-16", asOf: now, now: now),
                       ScoreFreshness.text(scoreDay: "2026-12-16", asOf: now, now: now))
    }
}
