import XCTest
import StrandAnalytics
@testable import StrandCore
import WhoopStore

final class JournalDemoSeedTests: XCTestCase {

    /// Mornings drawn independently of any habit, as the demo seeders write them.
    private func mornings(today: String) -> [DailyMetric] {
        var rng = JournalDemoSeed.Generator(seed: 42)
        return (0...130).map { back in
            let day = WeeklyDigestEngine.addDays(today, -back)
            let hrv = rng.gauss(75, 12), efficiency = min(max(rng.gauss(89, 4), 70), 98)
            return DailyMetric(day: day, totalSleepMin: rng.gauss(430, 30), efficiency: efficiency, deepMin: 85,
                               remMin: 95, lightMin: 240, disturbances: 5, restingHr: Int(rng.gauss(55, 3)),
                               avgHrv: hrv, recovery: min(max(40 + (hrv - 70) * 0.6 + rng.gauss(0, 6), 5), 99),
                               strain: rng.gauss(40, 12), exerciseCount: rng.next() < 0.5 ? 1 : 0, steps: nil)
        }
    }

    /// A fixed week, so a failure names a day anyone can rerun. The demo is seeded on whatever day the app opens, so
    /// the links must hold on every weekday: the comparison runs on seven days in a row from this Monday noon.
    private let firstDay: Date = {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (2026, 12, 7, 12)
        return Calendar.current.gregorianForDayKeys.date(from: parts)!
    }()

    private var now: Date { firstDay }

    private func seeded(now: Date) async throws -> (WhoopStore, [BehaviourEffectRow]) {
        let today = StoreReader.localDayKey(now)
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics(mornings(today: today), deviceId: JournalDemoSeed.deviceId)
        let wrote = await JournalDemoSeed.seedIfEmpty(store: store, now: now)
        XCTAssertGreaterThan(wrote, 1000)
        return (store, try await store.behaviourEffects(window: String(JournalEffectsPass.recentDays)))
    }

    /// The links the seed leans on are found by the same comparison the app runs, and the one it leaves out is not.
    func testTheComparisonFindsWhatTheSeedPutThere() async throws {
        for offset in 0..<7 {
            let now = firstDay.addingTimeInterval(Double(offset) * 86_400)
            let day = StoreReader.localDayKey(now)
            let (_, rows) = try await seeded(now: now)
            func shown(_ id: String, _ outcome: String, kind: String = "occurrence") -> BehaviourEffectRow? {
                rows.first { $0.behaviourId == id && $0.outcome == outcome && $0.kind == kind && $0.shown }
            }
            XCTAssertLessThan(shown("alcohol", "hrv")?.delta ?? 0, 0, "\(day): drinks before the lower HRV mornings")
            XCTAssertGreaterThan(shown("sauna", "hrv")?.delta ?? 0, 0, "\(day): the sauna before the higher HRV mornings")
            XCTAssertNotNil(rows.first { $0.behaviourId == "caffeine_late" && $0.shown },
                            "\(day): a late cup before the worse nights")
            XCTAssertNil(rows.first { $0.behaviourId == "magnesium" && $0.shown }, "\(day): magnesium is taken with no link")
        }
    }

    /// Today stays open, a journal that already holds events is left alone, and the asked set is switched on.
    func testLeavesTodayOpenAndNeverSeedsTwice() async throws {
        let (store, _) = try await seeded(now: now)
        let today = StoreReader.localDayKey(now)
        let todays = try await store.journalEvents(from: today, to: today)
        XCTAssertTrue(todays.isEmpty)
        let again = await JournalDemoSeed.seedIfEmpty(store: store, now: now)
        XCTAssertEqual(again, 0)
        let active = Set(try await store.journalBehaviourSettings().filter(\.active).map(\.id))
        XCTAssertEqual(active, Set(JournalDemoSeed.asked))
    }
}
