import StrandAnalytics
import XCTest
@testable import NoopCore

final class CoreHRVWeekTests: XCTestCase {
    private func answer(_ nights: [[Any]], today: String) async throws -> [String: Any] {
        let args = try JSONSerialization.data(withJSONObject: ["nights": nights, "today": today])
        let text = await CoreCall.run("hrv.week", String(decoding: args, as: UTF8.self))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func nights(_ days: Int, _ ms: (Int) -> Double) -> [[Any]] {
        (0..<days).map { [TrendLongView.dayKey(epoch: 20_000 + $0), ms($0)] }
    }

    func testAReadingCarriesItsWordsAndItsChart() async throws {
        let o = try await answer(nights(50) { $0 >= 43 ? 30 : $0 % 2 == 0 ? 60 : 40 }, today: TrendLongView.dayKey(epoch: 20_049))
        XCTAssertEqual(o["place"] as? String, "below")
        XCTAssertEqual(o["line"] as? String, "Your week: below your usual range")
        XCTAssertEqual((o["trailDays"] as? [String])?.count, HRVWeek.trailDays)
        XCTAssertEqual((o["trailMs"] as? [Double])?.count, HRVWeek.trailDays)
        XCTAssertTrue((o["detail"] as? String)?.contains("average 30 ms") == true)
    }

    func testMissingNightsAreCountedInWords() async throws {
        let two = try await answer(nights(12) { _ in 50 }, today: TrendLongView.dayKey(epoch: 20_011))
        XCTAssertEqual(two["line"] as? String, "Your week: 2 more nights")
        XCTAssertNil(two["place"] as? String)
        let one = try await answer(nights(13) { _ in 50 }, today: TrendLongView.dayKey(epoch: 20_012))
        XCTAssertEqual(one["line"] as? String, "Your week: 1 more night")
    }
}
