import XCTest
@testable import Strand

/// A `yyyy-MM-dd` day key names a calendar day, so its label must read the same in every time zone. These
/// labels parse the key at midnight UTC; written in the device's own zone, that instant is still the day
/// before everywhere west of UTC.
///
/// Each check switches the process's default zone itself, so it does not depend on the zone of the machine
/// it runs on. A `Date.FormatStyle` keeps the first zone the process formatted in and ignores that switch, so
/// the two labels built on one are also held to UTC directly.
@MainActor
final class DayLabelTimeZoneTests: XCTestCase {

    /// The furthest west and east, the zone this was found in, and UTC.
    private static let zones = ["Pacific/Pago_Pago", "America/Los_Angeles", "UTC", "Pacific/Kiritimati"]

    private static let utc = TimeZone(identifier: "UTC")

    private func inEachZone(_ check: (String) throws -> Void) rethrows {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        for zone in Self.zones {
            NSTimeZone.default = TimeZone(identifier: zone)!
            try check(zone)
        }
    }

    /// The label carries the key's own day number and not the one before it.
    private func assertNames25(_ label: String?, _ zone: String, line: UInt = #line) {
        let label = label ?? "nil"
        XCTAssertTrue(label.contains("25") && !label.contains("24"), "\(zone): got \(label)", line: line)
    }

    func testSleepCarriedDayLabel() {
        inEachZone { assertNames25(SleepModel.shortDayLabel("2026-08-25"), $0) }
    }

    func testVitalSignsDayLabel() {
        inEachZone { assertNames25(BodyVitalReading.dayLabel("2026-08-25"), $0) }
    }

    func testAppleHealthLabels() throws {
        XCTAssertEqual(AppleHealthView.asOfStyle.timeZone, Self.utc)
        try inEachZone { zone in
            assertNames25(AppleHealthView.asOfText("2026-08-25"), zone)
            let date = try XCTUnwrap(AppleHealthView.dayParser.date(from: "2026-08-25"))
            assertNames25(AppleHealthView.spanFormatter.string(from: date), zone)
        }
    }

    /// The year is added only for a reading from another year. New Year's Day is the key a zone shift would
    /// put into the wrong one.
    func testAppleHealthYearFollowsTheKey() throws {
        try inEachZone { zone in
            let calendar = Calendar(identifier: .gregorian)
            let june = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12)))
            let thisYear = try XCTUnwrap(AppleHealthView.asOfText("2026-01-01", now: june))
            XCTAssertFalse(thisYear.contains("202"), "\(zone): got \(thisYear)")
            let lastYear = try XCTUnwrap(AppleHealthView.asOfText("2025-12-31", now: june))
            XCTAssertTrue(lastYear.contains("31") && lastYear.contains("2025"), "\(zone): got \(lastYear)")
        }
    }

    func testXiaomiBandLabels() throws {
        try inEachZone { zone in
            let date = try XCTUnwrap(XiaomiBandView.dayParser.date(from: "2026-08-25"))
            assertNames25(XiaomiBandView.spanFormatter.string(from: date), zone)
            assertNames25(XiaomiBandView.asOfFormatter.string(from: date), zone)
        }
    }

    func testRoadmapDate() {
        XCTAssertEqual(RoadmapDates.style.timeZone, Self.utc)
        inEachZone { assertNames25(RoadmapDates.text("2026-08-25"), $0) }
        XCTAssertNil(RoadmapDates.text(nil))
        XCTAssertNil(RoadmapDates.text("soon"))
    }
}
