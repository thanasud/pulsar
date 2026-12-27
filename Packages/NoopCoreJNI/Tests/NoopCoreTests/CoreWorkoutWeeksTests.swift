import XCTest
@testable import NoopCore

/// `math.workoutWeeks`: Android's training tile asks the core for its 30 days and its four bars.
final class CoreWorkoutWeeksTests: XCTestCase {
    func testGroupsStartAtMidnightInTheGivenZoneAndTheFutureIsLeftOut() async throws {
        // 2026-12-22 23:58:30 in Doha; the workout is at noon there on 2026-12-16.
        let opened = 1_797_973_110, workout = 1_797_411_600
        func weeks(_ now: Int, _ zone: String) async throws -> (counts: [Double], recent: [Int]) {
            let json = await CoreCall.run("math.workoutWeeks", """
                {"startTs":[\(workout),\(now + 1),\(now - 31 * 86_400)],"now":\(now),"zone":"\(zone)"}
                """)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            return (object["counts"] as? [Double] ?? [], object["recent"] as? [Int] ?? [])
        }
        let before = try await weeks(opened, "Asia/Qatar")
        XCTAssertEqual(before.counts, [0, 0, 0, 1])
        XCTAssertEqual(before.recent, [workout])
        let afterMidnight = try await weeks(opened + 120, "Asia/Qatar")
        XCTAssertEqual(afterMidnight.counts, [0, 0, 1, 0])
        let newYork = try await weeks(opened + 180, "America/New_York")
        XCTAssertEqual(newYork.counts, [0, 0, 0, 1])
    }
}
