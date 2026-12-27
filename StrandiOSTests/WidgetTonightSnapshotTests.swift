#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The Tonight widget names only what is still to come, for the app's day, which rolls at 04:00.
final class WidgetTonightSnapshotTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private var tonight: WidgetTonightSnapshot {
        WidgetTonightSnapshot(nights: [.init(day: "2026-12-22", bedtime: at(22, 22, 45)),
                                       .init(day: "2026-12-23", bedtime: at(23, 23, 15))],
                              alarm: at(23, 7), chargeUntil: at(22, 23), uses24Hour: true)
    }

    func testAnEveningsBedtimeStandsUntilFourAndThenTheNextNightsComes() {
        XCTAssertEqual(tonight.bedtime(at: at(22, 12), calendar: berlin), at(22, 22, 45))
        XCTAssertEqual(tonight.bedtime(at: at(23, 1), calendar: berlin), at(22, 22, 45))
        XCTAssertEqual(tonight.bedtime(at: at(23, 4), calendar: berlin), at(23, 23, 15))
        XCTAssertNil(tonight.bedtime(at: at(24, 12), calendar: berlin), "a night nobody planned is not guessed")
    }

    func testAnAlarmThatRangAndAPastChargeNoteAreGone() {
        XCTAssertEqual(tonight.alarm(at: at(23, 6)), at(23, 7))
        XCTAssertNil(tonight.alarm(at: at(23, 7)))
        XCTAssertTrue(tonight.chargeFirst(at: at(22, 21)))
        XCTAssertFalse(tonight.chargeFirst(at: at(22, 23)))
    }

    func testTheWidgetDrawsAgainAtEveryChange() {
        let turns = tonight.turns(after: at(22, 21), calendar: berlin)
        XCTAssertEqual(turns, [at(22, 22, 45), at(22, 23), at(23, 4), at(23, 7), at(23, 23, 15), at(24, 4)])
    }

    func testAnAlarmMoreThanADayAwayNamesItsDay() {
        let locale = Locale(identifier: "de_DE")
        XCTAssertEqual(tonight.clock(at(23, 7), now: at(22, 21), locale: locale, calendar: berlin), "07:00")
        XCTAssertTrue(tonight.clock(at(25, 7), now: at(22, 21), locale: locale, calendar: berlin).contains("Fr"))
    }

    func testTheSnapshotIsWrittenOnlyWhenItChanged() throws {
        let suite = "tonight-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(WidgetTonightSnapshot.load(defaults))
        XCTAssertTrue(tonight.save(defaults))
        XCTAssertFalse(tonight.save(defaults))
        XCTAssertEqual(WidgetTonightSnapshot.load(defaults), tonight)
    }
}
#endif
