import XCTest
import WhoopStore
@testable import StrandCore

/// A Thai iPhone counts years in the Buddhist calendar (2026 is 2569). A stored day key stays Gregorian there, so
/// every reader of one names the same moment as on any other phone.
final class BuddhistCalendarTests: XCTestCase {
    private let gregorian: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Bangkok")!; return c }()
    private let buddhist: Calendar = { var c = Calendar(identifier: .buddhist); c.timeZone = TimeZone(identifier: "Asia/Bangkok")!; return c }()
    private var noon: Date { gregorian.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))! }

    func testTodaysEnergyIsStillRunningAtNoon() {
        let context = EnergySummaryPreparation.dayContext(day: "2026-12-24", now: noon, calendar: buddhist)
        XCTAssertTrue(context.isToday)
        XCTAssertEqual(context.elapsedSeconds, 12 * 3_600)
        XCTAssertEqual(context.startTs, Int(gregorian.startOfDay(for: noon).timeIntervalSince1970))
    }

    func testAnEmptyMealIsEnteredOnItsOwnDay() {
        XCTAssertEqual(FoodAddSlot.empty(.breakfast, day: "2026-12-24", now: noon, calendar: buddhist).at,
                       FoodAddSlot.empty(.breakfast, day: "2026-12-24", now: noon, calendar: gregorian).at)
    }

    func testDayKeysAreTheSame() {
        XCTAssertEqual(LivelyMoments.dayKey(noon, calendar: buddhist), "2026-12-24")
        XCTAssertEqual(JournalDemoSeed.dayDate("2026-12-24", calendar: buddhist), gregorian.startOfDay(for: noon))
    }
}
