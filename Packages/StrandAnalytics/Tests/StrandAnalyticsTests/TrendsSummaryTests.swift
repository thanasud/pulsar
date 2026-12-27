import XCTest
@testable import StrandAnalytics

/// The Trends page's figures (`TrendsSummary`, `TrendsChanges`, `TrendsPatterns`): what is stated, what is left
/// unsaid with too little data, and that a missing day stays missing.
final class TrendsSummaryTests: XCTestCase {
    private let today = "2026-10-10"     // a Saturday

    /// `n` days ending at `today`, the value from `f(i)` where 0 is the oldest day.
    private func series(_ n: Int, _ f: (Int) -> Double) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: (0..<n).map { (WeeklyDigestEngine.addDays(today, -(n - 1 - $0)), f($0)) })
    }
    private func summary(_ charge: [String: Double], _ effort: [String: Double], span: Int?, dayBefore: Bool = false) -> TrendsSummary {
        TrendsSummaryEngine.summarize(TrendsScores(charge: charge, effort: effort), spanDays: span, today: today,
                                      effortFromDayBefore: dayBefore)
    }

    // MARK: Ranks

    func testRanksCountTiesHalfAndTheMiddleHalfIsNormal() throws {
        let ref = [10.0, 20, 30, 40]
        XCTAssertEqual(try XCTUnwrap(TrendsRank.percentile(25, inSorted: ref)), 50)
        XCTAssertEqual(try XCTUnwrap(TrendsRank.percentile(20, inSorted: ref)), 37.5)
        XCTAssertEqual(TrendsRank.percentile(5, inSorted: ref), 0)
        XCTAssertEqual(TrendsRank.percentile(45, inSorted: ref), 100)
        XCTAssertNil(TrendsRank.percentile(1, inSorted: []))
        XCTAssertEqual([24.9, 25, 75, 75.1].map(TrendsBand.init(rank:)), [.below, .normal, .normal, .above])
        let window = TrendsRank.reference(series(120) { Double($0) }, today: today)
        XCTAssertEqual([window.count, Int(window[0]), Int(window[89])], [90, 30, 119])
    }

    // MARK: Points

    func testAShortHistoryIsShownAndNotJudged() {
        let s = summary(series(20) { 40 + Double($0) }, series(20) { 60 - Double($0) }, span: 7)
        XCTAssertFalse(s.hasReference)
        XCTAssertEqual(s.referenceCount, 20)
        XCTAssertEqual(s.load, .unknown)
        XCTAssertEqual(s.recovery, .unknown)
        XCTAssertTrue(s.balance.isEmpty)
        XCTAssertNil(s.nextMorning)
        XCTAssertEqual(s.points.count, 7)
        XCTAssertEqual(s.points.last?.charge, 59)
    }

    func testDaysWeeksAndMonthsFollowTheRange() throws {
        let charge = series(1_000) { Double($0 % 10) * 10 }
        XCTAssertEqual(summary(charge, charge, span: 30).points.count, 30)
        let quarter = summary(charge, charge, span: 90)
        XCTAssertEqual(quarter.granularity, .week)
        // The last week starts on Monday the 5th and holds six days so far.
        XCTAssertEqual(quarter.points.last?.firstDay, "2026-10-05")
        let week = (0..<6).compactMap { charge[WeeklyDigestEngine.addDays(today, -$0)] }
        XCTAssertEqual(try XCTUnwrap(quarter.points.last?.charge), week.reduce(0, +) / 6, accuracy: 1e-9)
        let all = summary(charge, charge, span: nil)
        XCTAssertEqual(all.granularity, .month)
        XCTAssertEqual(all.firstDay, charge.keys.min())
        XCTAssertNil(all.charge?.before)
    }

    func testAMissingDayStaysMissing() {
        var charge = series(120) { _ in 50 }
        for day in ["2026-10-04", "2026-10-05"] { charge[day] = nil }
        let s = summary(charge, charge, span: 7)
        XCTAssertEqual(s.points.map { $0.charge == nil }, [true, true, false, false, false, false, false])
        XCTAssertEqual(s.charge?.days, 5)
    }

    func testStrainFromTheDayBeforeMovesOnlyTheLine() {
        let charge = series(120) { _ in 50 }, effort = series(120) { Double($0) }
        let same = summary(charge, effort, span: 7), moved = summary(charge, effort, span: 7, dayBefore: true)
        XCTAssertEqual(same.points.last?.effort, 119)
        XCTAssertEqual(moved.points.last?.effort, 118)
        XCTAssertEqual(moved.effort, same.effort)
        XCTAssertEqual(moved.balance, same.balance)
    }

    // MARK: Headline

    /// A year of 30-day blocks alternating Strain 40 and 50, then the last 30 days at `last`.
    private func load(_ last: Double) -> TrendsLoad {
        summary(series(420) { Double($0 % 50) + 25 }, series(420) { $0 >= 390 ? last : ($0 / 30) % 2 == 0 ? 40 : 50 }, span: 30).load
    }

    func testStrainIsComparedInTheUsualDifferenceBetweenStretches() {
        // The stretch before was a 40. Neighbours differ by 10, so a move must clear about 21 points.
        XCTAssertEqual(load(70), .more)
        XCTAssertEqual(load(45), .same)
        XCTAssertEqual(load(10), .less)
    }

    func testWithoutEarlierStretchesTheDirectionIsRead() {
        let charge = series(60) { Double($0 % 30) + 40 }
        XCTAssertEqual(summary(charge, series(60) { 20 + Double($0) }, span: 30).load, .rising)
        XCTAssertEqual(summary(charge, series(60) { Double(($0 * 7) % 10) }, span: 30).load, .unclear)
    }

    func testRecoveryIsPlacedInTheNormalRangeOrGivenADirection() {
        let steady = series(400) { 40 + Double(($0 * 7) % 30) }
        XCTAssertEqual(summary(steady, steady, span: 7).recovery, .normal)
        XCTAssertEqual(summary(series(120) { $0 >= 113 ? 10 : 40 + Double($0 % 30) }, steady, span: 7).recovery, .below)
        XCTAssertEqual(summary(series(120) { $0 >= 113 ? 95 : 40 + Double($0 % 30) }, steady, span: 7).recovery, .above)
        // Over a year the last 90 days are part of the range itself, so the line's own direction is read.
        XCTAssertEqual(summary(series(400) { 40 + Double($0) / 10 }, steady, span: 365).recovery, .rising)
    }

    // MARK: Next morning and balance

    func testTheMorningsAfterHardDaysNeedTenOnEachSide() throws {
        let effort = series(200) { Double(($0 * 37) % 100) }
        let charge = Dictionary(uniqueKeysWithValues: effort.map { (WeeklyDigestEngine.addDays($0.key, 1), 90 - $0.value * 0.4) })
        let next = try XCTUnwrap(TrendsSummaryEngine.nextMorning(charge: charge, effort: effort, today: today))
        XCTAssertGreaterThan(next.drop, 15)
        XCTAssertEqual(next.hardDays + next.otherDays, 199)
        XCTAssertNil(TrendsSummaryEngine.nextMorning(charge: series(16) { _ in 50 }, effort: series(15) { Double($0) }, today: today))
    }

    func testTheBalanceNamesTheWeekStrainRankedAboveRecovery() {
        let charge = series(120) { $0 >= 114 ? 15 : 40 + Double($0 % 30) }
        let effort = series(120) { $0 >= 114 ? 95 : 40 + Double(($0 * 7) % 30) }
        let weeks = summary(charge, effort, span: 7).balance
        XCTAssertEqual(weeks.count, 12)
        XCTAssertEqual(weeks.last?.firstDay, "2026-10-05")
        XCTAssertEqual(weeks.last?.zone, .harder)
        XCTAssertEqual([-15.1, -15, 15, 15.1].map(TrendsSummaryEngine.zone(gap:)), [.easier, .balanced, .balanced, .harder])
    }

    // MARK: The unfinished day

    func testTodaysUnfinishedStrainIsNotJudged() {
        let charge = series(420) { 40 + Double(($0 * 11) % 30) }
        func with(_ last: Double, _ n: Int) -> [String: Double] {
            var effort = series(n) { 30 + Double(($0 * 7) % 40) }
            effort[today] = last
            return effort
        }
        // 420 days compare with the year, 40 days read their own direction, nil is the whole history.
        for n in [420, 40] {
            for span in [7, 30, 90, nil] as [Int?] {
                let morning = summary(charge, with(0, n), span: span), evening = summary(charge, with(90, n), span: span)
                XCTAssertNotNil(morning.effort)
                XCTAssertEqual(morning.effort, evening.effort, "\(n) \(String(describing: span))")
                XCTAssertEqual(morning.load, evening.load, "\(n) \(String(describing: span))")
                XCTAssertEqual(morning.recovery, evening.recovery)
                XCTAssertFalse(morning.balance.isEmpty)
                XCTAssertEqual(morning.balance, evening.balance, "\(n) \(String(describing: span))")
                XCTAssertEqual(morning.nextMorning, evening.nextMorning)
            }
        }
        // The line still shows today, and the stretch is as long as the others.
        XCTAssertEqual(summary(charge, with(90, 420), span: 7).points.last?.effort, 90)
        XCTAssertEqual(summary(charge, with(90, 420), span: 7).effort?.days, 7)
        XCTAssertEqual(summary(charge, with(90, 420), span: 7).balance.last?.lastDay, "2026-10-09")
    }

    func testStepsOfTheUnfinishedDayAreNotJudged() throws {
        func steps(_ last: Double) throws -> TrendsChangeEngine.Row {
            var values = series(392) { 8_000 + Double(($0 * 7) % 10) * 100 }
            values[today] = last
            return try XCTUnwrap(TrendsChangeEngine.row(.init(key: "steps", source: "s", values: values, growsOverDay: true),
                                                        span: 7, today: today))
        }
        XCTAssertEqual(try steps(0), try steps(30_000))
        XCTAssertEqual(try steps(0).readings, 7)
    }

    // MARK: Changes

    private func row(_ values: [String: Double], span: Int = 28, sparse: Bool = false) -> TrendsChangeEngine.Row? {
        TrendsChangeEngine.row(.init(key: "x", source: "s", values: values, sparse: sparse), span: span, today: today)
    }

    func testAMoveBeyondTheUsualIsListed() throws {
        let r = try XCTUnwrap(row(series(392) { $0 >= 364 ? 48 : 55 + Double(($0 / 28) % 3) }))
        XCTAssertEqual(r.now, 48)
        XCTAssertNotNil(r.notable)
        XCTAssertEqual(r.history.count, 14)
        XCTAssertEqual(r.history.last, 48)
    }

    func testOrdinaryUpsAndDownsAreNot() throws {
        let r = try XCTUnwrap(row(series(392) { 55 + Double(($0 / 28) % 3) }))
        XCTAssertNil(r.notable)
        XCTAssertTrue(r.judged)
        XCTAssertNotNil(r.before)
    }

    func testTooFewEarlierStretchesAreNotJudged() throws {
        let r = try XCTUnwrap(row(series(100) { $0 >= 72 ? 90 : 50 }))
        XCTAssertFalse(r.judged)
        XCTAssertNil(r.notable)
        XCTAssertEqual(r.before, 50)
    }

    func testAWeighInStandsForItsStretch() {
        XCTAssertNil(row([today: 80]))
        XCTAssertEqual(row([today: 80], sparse: true)?.readings, 1)
    }

    func testTheStrongestThreeAreShown() {
        func moved(_ by: Double) -> [String: Double] { series(392) { $0 >= 364 ? 50 + by : 50 + Double(($0 / 28) % 2) } }
        let rows = TrendsChangeEngine.rows([("hrv", 10.0), ("rhr", -6), ("steps", 4), ("weight", 20), ("resp", 0.2)].map {
            .init(key: $0.0, source: "s", values: moved($0.1))
        }, spanDays: 28, today: today)
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(TrendsChangeEngine.notable(rows).map(\.key), ["weight", "hrv", "rhr"])
    }

    // MARK: Patterns

    func testWeekdaysStartOnMondayOverAtLeastTwelveWeeks() throws {
        // Every Monday is low; 2026-10-05 is one.
        let monday = try XCTUnwrap(TrendLongView.epochDay("2026-10-05"))
        let p = TrendsPatternEngine.weekdays(series(200) { i in
            (monday - (TrendLongView.epochDay(today) ?? 0) + 199 - i) % 7 == 0 ? 30 : 60 + Double(i % 2)
        }, spanDays: 7, today: today)
        XCTAssertEqual(p.firstDay, WeeklyDigestEngine.addDays(today, -83))
        XCTAssertEqual(p.means[0], 30)
        XCTAssertEqual(p.lowest, 0)
        XCTAssertEqual(p.fewest, 12)
    }

    func testNoWeekdayIsNamedFromTwoWeeks() {
        let p = TrendsPatternEngine.weekdays(series(14) { Double($0) }, spanDays: 7, today: today)
        XCTAssertNil(p.highest)
        XCTAssertEqual(p.means.compactMap { $0 }.count, 0)
    }

    func testTwelveMonthsCrossTheYearAndKeepEmptyOnes() {
        let months = TrendsPatternEngine.months(series(100) { _ in 10 }, today: today)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months.first, TrendsMonth(month: "2025-11", mean: nil))
        XCTAssertEqual(months.last, TrendsMonth(month: "2026-10", mean: 10))
    }

    func testAGapNeedsThreeMissingDays() {
        let all = Set(TrendsSummaryEngine.days(from: "2026-09-20", through: today))
        let kept = all.subtracting(["2026-09-25", "2026-09-26", "2026-10-06", "2026-10-07", "2026-10-08"])
        XCTAssertEqual(TrendsPatternEngine.gaps(kept, from: "2026-09-20", through: today),
                       [TrendsMarker(kind: .gap, firstDay: "2026-10-06", lastDay: "2026-10-08")])
    }

    func testMarkersKeepTheirPlaceAndThreeGetAName() {
        let shown = TrendsPatternEngine.shown([
            TrendsMarker(kind: .alcohol, firstDay: "2026-10-02"),
            TrendsMarker(kind: .strapChange, firstDay: "2026-10-01", detail: "WHOOP 5.0"),
            TrendsMarker(kind: .travel, firstDay: "2026-09-20"),
            TrendsMarker(kind: .sick, firstDay: "2026-09-10", lastDay: "2026-09-14"),
            TrendsMarker(kind: .alcohol, firstDay: "2026-08-01"),
        ], from: "2026-09-13", through: today)
        XCTAssertEqual(shown.map(\.marker.kind), [.sick, .travel, .strapChange, .alcohol])
        XCTAssertEqual(shown.map(\.named), [true, true, true, false])
    }
}
