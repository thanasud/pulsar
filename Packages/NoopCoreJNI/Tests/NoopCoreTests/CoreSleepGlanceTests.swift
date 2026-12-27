import XCTest
@testable import NoopCore
import StrandCore

/// `sleep.glance` as Android reads it: the words, the week with its gaps and the axis both phones draw.
final class CoreSleepGlanceTests: XCTestCase {
    private func glance(_ night: Int?, _ usual: Double, nights: Int = 10) -> SleepGlance {
        SleepGlance.make(asleepMinutes: night, wakeDay: "2026-12-23",
                         days: (0..<nights).map { (JournalDayProgress.shift("2026-12-22", by: $0 - nights + 1)!, usual) },
                         today: "2026-12-23")
    }

    func testTheWordsSayWhichWayTheNightWent() {
        XCTAssertEqual(SleepGlanceText.againstUsual(glance(491, 439)), "52 min longer than usual")
        XCTAssertEqual(SleepGlanceText.againstUsual(glance(369, 439)), "1 h 10 min shorter than usual")
        XCTAssertEqual(SleepGlanceText.againstUsual(glance(450, 439)), "about usual")
        XCTAssertNil(SleepGlanceText.againstUsual(glance(450, 439, nights: 3)))
        XCTAssertNil(SleepGlanceText.againstUsual(glance(nil, 439)))
    }

    func testTheAxisStandsStillForANormalWeek() {
        XCTAssertEqual(SleepGlanceText.axisHours(glance(430, 439)), 8)
        XCTAssertEqual(SleepGlanceText.axisHours(glance(491, 439)), 10)
    }
}
