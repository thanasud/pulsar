import XCTest
@testable import StrandAnalytics

/// The Sleep page's night-in-words readouts: the gap to the need, the sleep-debt history and bedtime
/// regularity.
final class SleepNightReadoutsTests: XCTestCase {

    // MARK: SleepNeedGap

    func testNeedGapReadsMoreShortAndOnNeed() {
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 554, needMin: 482), .more(minutes: 72))
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 409, needMin: 482), .short(minutes: 73))
        // Inside the ledger's on-target band either way.
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 489, needMin: 480), .onNeed)
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 471, needMin: 480), .onNeed)
        // The band edge already counts as a gap.
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 490, needMin: 480), .more(minutes: 10))
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 409, needMin: 482)?.signedMinutes, -73)
        // The gap of the two times on the page: 7:15 and 7:57.
        XCTAssertEqual(SleepNeedGap.resolve(asleepMin: 435.4, needMin: 476.6), .short(minutes: 42))
    }

    func testNeedGapIsNilWithoutUsableFigures() {
        XCTAssertNil(SleepNeedGap.resolve(asleepMin: 0, needMin: 480))
        XCTAssertNil(SleepNeedGap.resolve(asleepMin: 420, needMin: 0))
        XCTAssertNil(SleepNeedGap.resolve(asleepMin: .nan, needMin: 480))
    }

    // MARK: SleepDebtHistory

    private func day(_ n: Int) -> String { HealthspanWindow.dayKey("2026-06-01", plus: n) }

    /// The newest point is the ledger card's balance, whatever the span shows.
    func testCurrentDebtMatchesTheLedger() {
        let minutes: [Double?] = [480, 360, 300, nil, 420, 510, 390, 300, 480, 450, 330, 360, 480, 420, 300, 360, 400]
        let series = minutes.enumerated().map { (day: day($0.offset), totalSleepMin: $0.element) }
        let ledger = SleepDebt.ledger(series: series, needHours: 8)
        for span in [3, 14, 30, 90] {
            let s = SleepDebtHistory.summary(series: series, needHours: 8, endDay: day(minutes.count - 1), spanNights: span)
            XCTAssertEqual(s.currentDebtMin, ledger.magnitudeMin, "span \(span)")
            XCTAssertEqual(s.points.last?.debtMin, ledger.magnitudeMin, "span \(span)")
            XCTAssertEqual(s.needMin, 480)
        }
    }

    /// The first night of a short span starts from the debt carried in, not from zero.
    func testShortSpanCarriesTheDebtFromBefore() {
        let series: [(day: String, totalSleepMin: Double?)] = [(day(0), 360), (day(1), 360), (day(2), 480)]
        let s = SleepDebtHistory.summary(series: series, needHours: 8, endDay: day(2), spanNights: 1)
        XCTAssertEqual(s.points.map(\.day), [day(2)])
        // Debt after night 1: 66; after night 2: 0.55*(480+66-360)=102.3; after night 3: 0.55*(480+102.3-480)=56.3 (1 dp).
        XCTAssertEqual(s.points.first?.debtMin ?? -1, 56.3, accuracy: 0.05)
        // Fell from 102.3 to 56.3 on the one night inside the span.
        XCTAssertEqual(s.wonBackMin, 46.0, accuracy: 0.05)
    }

    func testMissingNightsOpenASegmentAndAreNotCounted() {
        let series: [(day: String, totalSleepMin: Double?)] = [
            (day(0), 480), (day(1), 300), (day(2), nil), (day(4), 600), (day(5), 480),
        ]
        let s = SleepDebtHistory.summary(series: series, needHours: 8, endDay: day(5), spanNights: 14)
        XCTAssertEqual(s.points.map(\.day), [day(0), day(1), day(4), day(5)])
        XCTAssertEqual(s.points.map(\.segment), [0, 0, 1, 1])
        XCTAssertEqual(s.nightsCounted, 4)
        XCTAssertEqual(s.shortestNight?.day, day(1))
        XCTAssertEqual(s.shortestNight?.sleptMin, 300)
        // Night 0 at need, night 1 short (debt 99), night 4 long enough to clear it, night 5 at need.
        XCTAssertEqual(s.nightsWithoutDebt, 3)
        XCTAssertEqual(s.wonBackMin, 99, accuracy: 0.05)
    }

    func testEmptySeriesHasNoPointsAndNoDebt() {
        let s = SleepDebtHistory.summary(series: [], needHours: 8, endDay: day(0), spanNights: 30)
        XCTAssertTrue(s.points.isEmpty)
        XCTAssertNil(s.currentDebtMin)
        XCTAssertNil(s.shortestNight)
        XCTAssertEqual(s.wonBackMin, 0)
    }

    func testNightsOutsideTheSpanAreLeftOut() {
        let series = (0..<40).map { (day: day($0), totalSleepMin: Optional(450.0)) }
        let s = SleepDebtHistory.summary(series: series, needHours: 8, endDay: day(39), spanNights: 14)
        XCTAssertEqual(s.points.count, 14)
        XCTAssertEqual(s.points.first?.day, day(26))
    }

    // MARK: BedtimeRegularity

    /// UTC for the tests: a local clock with no offset.
    private func ts(_ dayIndex: Int, _ hour: Int, _ minute: Int) -> Int {
        let base = Int(HealthspanWindow.date("2026-06-01")!.timeIntervalSince1970)
        return base + dayIndex * 86_400 + hour * 3_600 + minute * 60
    }

    private func utcDay(_ ts: Int) -> String { AnalyticsEngine.dayString(ts, offsetSec: 0) }

    func testCircularOffsetTakesTheShortWayRound() {
        XCTAssertEqual(BedtimeRegularity.circularOffset(10, from: 1_430), 20)      // 00:10 vs 23:50
        XCTAssertEqual(BedtimeRegularity.circularOffset(1_430, from: 10), -20)
        XCTAssertEqual(BedtimeRegularity.circularOffset(60, from: 0), 60)
        XCTAssertEqual(BedtimeRegularity.circularOffset(0, from: 720), -720)
    }

    /// Onsets either side of midnight have a usual near midnight, and both count as steady.
    func testUsualOnsetAcrossMidnight() {
        let starts = [(23, 40), (0, 10), (23, 50), (0, 20), (23, 55), (0, 5), (23, 45)]
        let onsets = starts.enumerated().map { i, hm in
            // An evening onset belongs to the night ending the next morning.
            let start = hm.0 >= 12 ? ts(i, hm.0, hm.1) : ts(i + 1, hm.0, hm.1)
            return BedtimeRegularity.Onset(day: utcDay(ts(i + 1, 7, 0)), onsetTs: start)
        }
        let s = BedtimeRegularity.summary(onsets: onsets, endDay: utcDay(ts(7, 7, 0)), spanNights: 30, offsetSec: 0)
        XCTAssertNotNil(s)
        let usual = s!.usualOnsetMinute
        XCTAssertTrue(usual >= 1_430 || usual <= 10, "usual \(usual) should sit at midnight")
        XCTAssertEqual(s!.nights.count, 7)
        XCTAssertEqual(s!.steadyNights, 7)
        XCTAssertEqual(s!.longestSteadyStretch, 7)
        XCTAssertTrue(s!.nights.allSatisfy { abs($0.offsetMin) <= 25 })
    }

    func testSteadyStretchBreaksOnALateNightAndOnAMissingNight() {
        // Nights 1..10 at 23:00, except night 4 at 01:30 (late) and night 8 missing.
        var onsets: [BedtimeRegularity.Onset] = []
        for n in 1...10 where n != 8 {
            let start = n == 4 ? ts(n, 1, 30) : ts(n - 1, 23, 0)
            onsets.append(.init(day: utcDay(ts(n, 7, 0)), onsetTs: start))
        }
        let s = BedtimeRegularity.summary(onsets: onsets, endDay: utcDay(ts(10, 7, 0)), spanNights: 30, offsetSec: 0)!
        XCTAssertEqual(s.usualOnsetMinute, 23 * 60)
        XCTAssertEqual(s.nights.first { $0.day == utcDay(ts(4, 7, 0)) }?.offsetMin, 150)
        // Runs: 1-3 (3), 5-7 (3), 9-10 (2).
        XCTAssertEqual(s.longestSteadyStretch, 3)
        XCTAssertEqual(s.steadyNights, 8)
    }

    func testTooFewNightsGiveNoSummary() {
        let onsets = (1...4).map { BedtimeRegularity.Onset(day: utcDay(ts($0, 7, 0)), onsetTs: ts($0 - 1, 23, 0)) }
        XCTAssertNil(BedtimeRegularity.summary(onsets: onsets, endDay: utcDay(ts(4, 7, 0)), spanNights: 30, offsetSec: 0))
    }

    /// A night split by a short wake starts at its first fragment; a nap on the same day is not the night.
    func testOnsetsPickTheMainNightAndBridgeAShortWake() {
        let sessions: [SleepTimingConsistency.Interval] = [
            .init(start: ts(0, 23, 10), end: ts(1, 2, 0)),     // first half of the night
            .init(start: ts(1, 2, 20), end: ts(1, 7, 0)),      // second half after a 20-minute wake
            .init(start: ts(1, 14, 0), end: ts(1, 14, 40)),    // afternoon nap, too short to be a night
        ]
        let onsets = BedtimeRegularity.onsets(sessions: sessions, offsetSec: 0, dayOf: utcDay)
        XCTAssertEqual(onsets, [.init(day: utcDay(ts(1, 7, 0)), onsetTs: ts(0, 23, 10))])
    }
}
