import XCTest
@testable import StrandTraining

/// The one sentence a session ends on (`SessionTakeaway`).
final class SessionTakeawayTests: XCTestCase {
    private func strength(_ days: Int? = 3, bests: [String] = [], up: Int = 0, down: Int = 0, compared: Int = 4,
                          sets: Int = 12) -> SessionTakeaway? {
        SessionTakeaway.strength(daysSinceLast: days, bests: bests, up: up, down: down, compared: compared, sets: sets)
    }

    func testTheMostTellingLineWins() {
        XCTAssertEqual(strength(nil, bests: ["Squat"]), .firstStrength)
        XCTAssertEqual(strength(14, bests: ["Squat"], up: 2), .back(days: 14))
        XCTAssertEqual(strength(13, bests: ["Squat", "Row"], up: 2), .best(exercise: "Squat", more: 1))
        XCTAssertEqual(strength(up: 2, down: 1), .stronger(up: 2, compared: 4))
        XCTAssertEqual(strength(), .held)
        XCTAssertEqual(strength(up: 1, down: 2), .lighter)
        XCTAssertEqual(strength(compared: 0), .sets(12))
        XCTAssertNil(strength(sets: 0))
    }

    private func cardio(_ minutes: Double, _ zones: [Double], endurance: Bool = true) -> SessionTakeaway? {
        SessionTakeaway.cardio(seconds: minutes * 60, zoneSeconds: zones.map { $0 * 60 }, endurance: endurance)
    }

    func testCardioFollowsThePulse() {
        XCTAssertEqual(cardio(40, [20, 15, 5, 0, 0]), .easyMinutes(40))
        XCTAssertEqual(cardio(40, [5, 10, 20, 5, 0]), .steadyMinutes(40))
        XCTAssertEqual(cardio(40, [5, 10, 10, 10, 5]), .hardMinutes(15))
        XCTAssertEqual(cardio(40, [20, 15, 5, 0, 0], endurance: false), .minutes(40))
    }

    func testAThinPulseSaysOnlyTheTime() {
        XCTAssertEqual(cardio(40, [10, 5, 0, 0, 0]), .minutes(40))
        XCTAssertEqual(cardio(40, []), .minutes(40))
        XCTAssertNil(cardio(4, []))
    }
}
