import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// The Trends page as Android gets it (`trends.page`): every range of the seeded demo account answers, its events are
/// marked, and a short history is shown without being judged.
final class CoreTrendsPageTests: XCTestCase {
    private func demo() async throws -> StoreReader {
        let store = try await WhoopStore.inMemory()
        let seeded = try await DemoDataset.seedIfEmpty(store: store)
        XCTAssertTrue(seeded)
        _ = await JournalDemoSeed.seedIfEmpty(store: store)
        return StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
    }

    func testEveryRangeOfTheDemoAnswers() async throws {
        let reader = try await demo()
        for (span, points) in [(7, 7), (30, 30), (90, 13), (180, 26), (nil, 28)] as [(Int?, Int)] {
            let page = await CoreTrendsPage.page(reader: reader, args: span.map { ["span": $0] } ?? [:])
            XCTAssertFalse(page.isEmpty)
            XCTAssertLessThanOrEqual(abs(page.points.count - points), 2, "\(String(describing: span))")
            XCTAssertFalse(page.headline.isEmpty)
            XCTAssertEqual(page.averages.map(\.link.key), ["recovery", "strain", "sleep_performance"])
            XCTAssertTrue(page.averages.allSatisfy { $0.value != "–" })
            XCTAssertEqual(page.slow.count, 4)
            XCTAssertEqual(page.weekdays.first?.days.count, 7)
            XCTAssertFalse(page.balance.isEmpty)
            XCTAssertNotNil(page.nextMorningBasis)
            XCTAssertLessThanOrEqual(page.changes.count, 3)
            XCTAssertEqual(page.changes.isEmpty, page.noChange != nil)
            XCTAssertGreaterThanOrEqual(page.measures.count, 6)
            XCTAssertTrue(page.ticks.allSatisfy { page.points.indices.contains($0.index) })
            XCTAssertTrue(page.markers.allSatisfy { $0.index <= $0.endIndex && page.points.indices.contains($0.endIndex) })
        }
    }

    func testTheDemoShowsWhatHappened() async throws {
        let page = await CoreTrendsPage.page(reader: try await demo(), args: ["span": 90])
        let kinds = Set(page.markers.map(\.kind))
        XCTAssertTrue(kinds.isSuperset(of: ["strapChange", "sick", "gap", "timeZone", "alcohol"]), "\(kinds)")
        XCTAssertEqual(page.markers.filter(\.named).count, 3)
        XCTAssertEqual(page.markers.first { $0.kind == "strapChange" }?.label, "WHOOP 5.0")
    }

    func testTheUnitsAreTheWearers() async throws {
        let reader = try await demo()
        let metric = await CoreTrendsPage.page(reader: reader, args: ["span": 30])
        let pounds = await CoreTrendsPage.page(reader: reader, args: ["span": 30, "imperial": true, "effortScale": "whoop"])
        XCTAssertTrue(metric.slow.last?.value.hasSuffix("kg") ?? false, metric.slow.last?.value ?? "")
        XCTAssertTrue(pounds.slow.last?.value.hasSuffix("lb") ?? false, pounds.slow.last?.value ?? "")
        XCTAssertNotEqual(metric.averages[1].value, pounds.averages[1].value)
        // The axis stays 0 to 100, so the 0 to 21 reader is told what the line is drawn on.
        XCTAssertNil(metric.scaleNote)
        XCTAssertNotNil(pounds.scaleNote)
    }

    func testAShortHistoryIsShownAndSaysSo() {
        var input = TrendsPageInput()
        let days = (0..<12).map { WeeklyDigestEngine.addDays("2026-10-10", -$0) }
        input.scores.charge = Dictionary(uniqueKeysWithValues: days.map { ($0, 60) })
        input.dataDays = Set(days)
        let page = TrendsPageModel.make(input, spanDays: 30, today: "2026-10-10")
        XCTAssertTrue(page.headlineNote.contains("12"))
        XCTAssertTrue(page.headlineNote.contains("28"))
        XCTAssertEqual(page.points.compactMap(\.charge).count, 12)
        XCTAssertTrue(page.balance.isEmpty)
        // The days before the first one are no gap.
        XCTAssertTrue(page.markers.isEmpty)
    }

    /// The page read in the morning and in the evening of one day says the same, apart from today's own point.
    func testTodaysStrainChangesOnlyItsPoint() async throws {
        let today = "2026-10-10"
        var input = TrendsPageInput()
        for i in 0..<420 {
            let day = WeeklyDigestEngine.addDays(today, -i)
            input.scores.charge[day] = 40 + Double((i * 11) % 30)
            input.scores.effort[day] = 30 + Double((i * 7) % 40)
        }
        func page(_ strain: Double) -> TrendsPageModel {
            var one = input
            one.scores.effort[today] = strain
            return TrendsPageModel.make(one, spanDays: 7, today: today)
        }
        let morning = page(0), evening = page(90)
        XCTAssertEqual(morning.headline, evening.headline)
        XCTAssertEqual(morning.headlineNote, evening.headlineNote)
        XCTAssertEqual(morning.averages, evening.averages)
        XCTAssertEqual(morning.balance, evening.balance)
        XCTAssertEqual(morning.weekdays, evening.weekdays)
        XCTAssertEqual([morning.points.last?.effort, evening.points.last?.effort], [0, 90])
    }

    func testAnEmptyStoreIsEmpty() async throws {
        let reader = StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let page = await CoreTrendsPage.page(reader: reader, args: ["span": 30])
        XCTAssertTrue(page.isEmpty)
        XCTAssertTrue(page.slow.isEmpty)
    }
}
