import XCTest
import StrandAnalytics
@testable import StrandCore
import WhoopStore

/// The year letter read from a store: the 300-day rule, the January window and the ledger's say.
final class LongViewReadsTests: XCTestCase {
    private func metric(_ day: String) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 430, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: 55, avgHrv: 60, recovery: 62, strain: 11,
                    exerciseCount: nil, steps: nil)
    }

    func store(days: Int, from start: String) async throws -> (WhoopStore, StoreReader) {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics((0..<days).map { metric(WeeklyDigestEngine.addDays(start, $0)) },
                                               deviceId: "my-whoop-noop")
        return (store, StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: []))
    }

    private func noon(_ day: String) -> Date { StoreReader.localDay(fromKey: day)!.addingTimeInterval(12 * 3600) }

    func testAnnualLetterNeedsAFullYearAndTheFirstWeeksOfJanuary() async throws {
        let (_, reader) = try await store(days: 320, from: "2025-01-01")
        let letter = await YearReviewRead.annual(reader: reader, now: noon("2026-01-05"), goals: { _ in nil },
                                                 dismissedDetectedSpans: [])
        XCTAssertEqual(letter?.year, 2025)
        XCTAssertEqual(letter?.kind, .fullYear)
        XCTAssertEqual(letter?.numbers["dataDays"], 320)
        // Asked once: the ledger has it, so the same letter is not offered twice.
        let again = await YearReviewRead.annual(reader: reader, now: noon("2026-01-06"), goals: { _ in nil },
                                                dismissedDetectedSpans: [])
        XCTAssertNil(again)
        // Outside the window nothing is offered by itself.
        let (_, later) = try await store(days: 320, from: "2025-01-01")
        let feb = await YearReviewRead.annual(reader: later, now: noon("2026-02-01"), goals: { _ in nil },
                                              dismissedDetectedSpans: [])
        XCTAssertNil(feb)
    }

    func testTooFewDaysOfferNothingByItselfButSoFarOnDemand() async throws {
        let (_, reader) = try await store(days: 200, from: "2025-03-01")
        let annual = await YearReviewRead.annual(reader: reader, now: noon("2026-01-05"), goals: { _ in nil },
                                                 dismissedDetectedSpans: [])
        XCTAssertNil(annual)
        let asked = await YearReviewRead.onDemand(reader: reader, today: "2025-12-18", goals: { _ in nil },
                                                  dismissedDetectedSpans: [])
        XCTAssertEqual(asked?.kind, .soFar)
        XCTAssertEqual(asked?.id, "year-letter:2025-sofar")
    }

    func testCandidateIsAnInboxDataNotice() {
        let c = YearReviewRead.candidate(year: 2025)
        XCTAssertEqual(c.channel, .inbox)
        XCTAssertEqual(c.kind, NotificationVoice.dataNotices.rawValue)
        XCTAssertEqual(c.id, "year-letter.2025")
    }
}

extension LongViewReadsTests {
    func testTrendHistoryStopsBeforeTheLiveWindow() async throws {
        let (_, reader) = try await store(days: 40, from: "2026-01-01")
        let older = await TrendHistoryRead.days(reader: reader, before: "2026-01-21")
        XCTAssertEqual(older.first?.day, "2026-01-01")
        XCTAssertEqual(older.last?.day, "2026-01-20")
        XCTAssertEqual(older.count, 20)
    }
}
