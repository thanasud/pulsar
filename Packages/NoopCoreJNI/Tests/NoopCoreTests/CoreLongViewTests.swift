import XCTest
import NoopCore
import StrandAnalytics

/// The long view's pure ops as Android asks them (`trends.window.buckets`, `trends.window.jump`) and the year letter's
/// words from its figures (`messages.post` with kind "year-letter"), each through `CoreCall.run`.
final class CoreLongViewTests: XCTestCase {
    private func call(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let json = await CoreCall.run(op, String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self))
        XCTAssertFalse(json.contains("\"error\""), "\(op) answered \(json)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testThreeYearsOfAllHistoryDrawMonthsAndAQuarterDrawsWeeks() async throws {
        let points = (0..<1100).map { [TrendLongView.dayKey(epoch: TrendLongView.epochDay("2024-01-01")! + $0), 50.0] as [Any] }
        let all = try await call("trends.window.buckets", ["points": points, "today": "2027-01-04", "firstWeekday": 2])
        XCTAssertEqual(all["granularity"] as? String, "month")
        XCTAssertEqual((all["points"] as? [Any])?.count, 37)
        let quarter = try await call("trends.window.buckets", ["points": Array(points.suffix(90)), "today": "2027-01-04",
                                                                "spanDays": 90, "firstWeekday": 2])
        XCTAssertEqual(quarter["granularity"] as? String, "week")
    }

    func testJumpFindsTheWeekAndOffersTwoYearsOnlyPastOne() async throws {
        let jump = try await call("trends.window.jump", ["day": "2026-12-07", "today": "2026-12-18", "firstWeekday": 2,
                                                         "earliest": "2025-06-01"])
        XCTAssertEqual(jump["offset"] as? Int, -1)
        XCTAssertEqual(jump["twoYears"] as? Bool, true)
        let young = try await call("trends.window.jump", ["today": "2026-12-18", "firstWeekday": 2, "earliest": "2026-03-01"])
        XCTAssertEqual(young["twoYears"] as? Bool, false)
    }

    func testTheYearLetterIsWrittenFromItsFigures() async throws {
        let numbers: [String: Double] = ["year": 2025, "full": 1, "dataDays": 320, "nights": 300, "sleepMedian": 430,
                                         "sessions": 120, "trainingMin": 6000]
        let posted = try await call("messages.post", ["inbox": "", "kind": "year-letter", "id": "year-letter:2025",
                                                      "numbers": numbers, "now": 1_767_600_000])
        let title = try XCTUnwrap(posted["title"] as? String)
        let body = try XCTUnwrap(posted["body"] as? String)
        XCTAssertTrue(title.contains("2025"))
        XCTAssertTrue(body.contains("320"))
        XCTAssertTrue(body.contains("120"))
        XCTAssertEqual(posted["topic"] as? String, "data")
        // The inbox gets one short line; the figures have their own page.
        XCTAssertFalse(body.contains("\n"))
        XCTAssertLessThan(body.count, 120)
    }

    /// The letter's page as Android draws it (`messages.letter`, `year`).
    private func page(_ numbers: [String: Double]) async throws -> [String: Any] {
        let id = "year-letter:2025", now = 1_767_600_000
        let posted = try await call("messages.post", ["inbox": "", "kind": "year-letter", "id": id, "numbers": numbers, "now": now])
        let letter = try await call("messages.letter", ["inbox": try XCTUnwrap(posted["inbox"] as? String), "id": id,
                                                        "coachName": "Ada", "now": now])
        // The coach still gets the letter in sentences.
        XCTAssertGreaterThan((letter["paragraphs"] as? [String])?.count ?? 0, 2)
        return try XCTUnwrap(letter["year"] as? [String: Any])
    }

    func testTheYearLettersPageHoldsFiguresAndMonths() async throws {
        let page = try await page(["year": 2025, "full": 0, "dataDays": 90, "nights": 88, "sleepMedian": 430, "sessions": 40,
                                   "trainingMin": 2400, "sleepM4": 420, "sleepM5": 450, "sleepM7": 435,
                                   "chargeM4": 40, "chargeM5": 55, "chargeHighMonth": 5, "chargeHighMean": 55, "chargeHighDays": 30,
                                   "chargeLowMonth": 4, "chargeLowMean": 40, "chargeLowDays": 28, "chargeLow": 35, "chargeHigh": 60,
                                   "trainingMinM4": 600, "trainingMinM5": 0, "trainingMinM7": 1800, "sessionsM7": 25,
                                   "changeMeasure": 1, "changeFromMonth": 4, "changeFrom": 60, "changeFromCount": 28,
                                   "changeToMonth": 7, "changeTo": 54, "changeToCount": 30, "goalsAchieved": 2, "waypoints": 0])
        XCTAssertEqual(page["year"] as? String, "2025")
        XCTAssertEqual((page["tiles"] as? [[String: Any]])?.compactMap { $0["value"] as? String }.first, "90")
        XCTAssertEqual((page["tiles"] as? [Any])?.count, 4)
        let sections = try XCTUnwrap(page["sections"] as? [[String: Any]])
        XCTAssertEqual(sections.compactMap { $0["id"] as? String }, ["sleep", "charge", "training"])
        // April to July in every chart, so a month stands at the same place in each; June has no figures and is a gap.
        for section in sections {
            let bars = try XCTUnwrap((section["chart"] as? [String: Any])?["bars"] as? [[String: Any]])
            XCTAssertEqual(bars.count, 4)
            XCTAssertNil(bars[2]["share"])
        }
        // 7:30 h on a scale to 8 h; May is the longest.
        let sleep = try XCTUnwrap((sections[0]["chart"] as? [String: Any])?["bars"] as? [[String: Any]])
        XCTAssertEqual(try XCTUnwrap(sleep[1]["share"] as? Double), 450.0 / 480, accuracy: 0.001)
        XCTAssertEqual(sleep.compactMap { $0["highest"] as? Bool }, [false, true, false, false])
        // A month worn without training is a bar of nought, not a gap.
        let training = try XCTUnwrap((sections[2]["chart"] as? [String: Any])?["bars"] as? [[String: Any]])
        XCTAssertEqual(training[1]["share"] as? Double, 0)
        XCTAssertEqual((page["change"] as? [String: Any])?["to"] as? String, "54")
        // Only the goals reached: no row for waypoints that were not passed.
        XCTAssertEqual((page["goals"] as? [Any])?.count, 1)
    }

    func testALetterWrittenBeforeTheMonthsWereKeptHasNoCharts() async throws {
        let page = try await page(["year": 2025, "full": 1, "dataDays": 320, "nights": 300, "sleepMedian": 430,
                                   "chargeHighMonth": 5, "chargeHighMean": 55, "chargeHighDays": 30, "chargeLowMonth": 4,
                                   "chargeLowMean": 40, "chargeLowDays": 28, "sessions": 120, "trainingMin": 6000])
        let sections = try XCTUnwrap(page["sections"] as? [[String: Any]])
        XCTAssertEqual(sections.compactMap { $0["id"] as? String }, ["charge"])
        XCTAssertNil(sections[0]["chart"])
        XCTAssertNil(page["change"])
    }
}
