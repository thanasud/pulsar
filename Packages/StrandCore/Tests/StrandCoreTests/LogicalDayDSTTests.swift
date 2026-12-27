import XCTest
import StrandCore

/// The 04:00 day boundary across daylight-saving changes. The rule is the local wall clock: before 04:00 the logical
/// day is the calendar date before, from 04:00 it is the calendar date. Each zone runs in its own fixed calendar, so
/// the results do not depend on the machine's zone.
///
/// Transitions used (2026): New York 8 Mar (02:00 -> 03:00) and 1 Nov (02:00 -> 01:00); London 29 Mar (01:00 -> 02:00)
/// and 25 Oct (02:00 -> 01:00); Lord Howe 5 Apr (02:00 -> 01:30) and 4 Oct (02:00 -> 02:30), a 30-minute change.
/// Qatar has no daylight saving and stands for the zones whose behaviour must not change.
final class LogicalDayDSTTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    /// A local wall-clock moment in `cal`'s zone. Only times that exist exactly once are used.
    private func local(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func dayString(_ date: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private func logical(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> String {
        dayString(LogicalDay.date(local(cal, y, m, d, h, min), calendar: cal), cal)
    }

    private let dstZones: [(zone: String, spring: (Int, Int), fall: (Int, Int))] = [
        ("America/New_York", (3, 8), (11, 1)),
        ("Europe/London", (3, 29), (10, 25)),
        ("Australia/Lord_Howe", (10, 4), (4, 5)),
    ]

    private func prev(_ cal: Calendar, _ m: Int, _ d: Int) -> String {
        dayString(cal.date(byAdding: .day, value: -1, to: local(cal, 2026, m, d, 12))!, cal)
    }

    func testOnASpringForwardDayTheDayStillRollsAt0400() {
        for z in dstZones {
            let cal = calendar(z.zone)
            let (m, d) = z.spring
            let today = String(format: "2026-%02d-%02d", m, d)
            XCTAssertEqual(logical(cal, 2026, m, d, 3, 59), prev(cal, m, d), "\(z.zone) 03:59")
            for (h, min) in [(4, 0), (4, 1), (4, 30), (4, 59), (5, 0), (12, 0), (23, 59)] {
                XCTAssertEqual(logical(cal, 2026, m, d, h, min), today, "\(z.zone) \(h):\(min)")
            }
        }
    }

    func testOnAFallBackDayTheDayStillRollsAt0400() {
        for z in dstZones {
            let cal = calendar(z.zone)
            let (m, d) = z.fall
            let today = String(format: "2026-%02d-%02d", m, d)
            for (h, min) in [(3, 0), (3, 30), (3, 59)] {
                XCTAssertEqual(logical(cal, 2026, m, d, h, min), prev(cal, m, d), "\(z.zone) \(h):\(min)")
            }
            for (h, min) in [(4, 0), (4, 1), (5, 0), (12, 0), (23, 59)] {
                XCTAssertEqual(logical(cal, 2026, m, d, h, min), today, "\(z.zone) \(h):\(min)")
            }
        }
    }

    func testAZoneWithoutDaylightSavingIsUnchanged() {
        let cal = calendar("Asia/Qatar")
        for (m, d) in [(3, 8), (3, 29), (10, 4), (10, 25), (11, 1), (4, 5)] {
            let today = String(format: "2026-%02d-%02d", m, d)
            XCTAssertEqual(logical(cal, 2026, m, d, 0, 30), prev(cal, m, d))
            XCTAssertEqual(logical(cal, 2026, m, d, 3, 59), prev(cal, m, d))
            XCTAssertEqual(logical(cal, 2026, m, d, 4, 0), today)
            XCTAssertEqual(logical(cal, 2026, m, d, 4, 1), today)
            // The old rule (four hours of seconds back) gives the same date on every minute of the day here.
            for minute in stride(from: 0, to: 24 * 60, by: 10) {
                let now = local(cal, 2026, m, d, minute / 60, minute % 60)
                XCTAssertEqual(dayString(LogicalDay.date(now, calendar: cal), cal),
                               dayString(now.addingTimeInterval(-4 * 3_600), cal))
            }
        }
    }

    func testOrdinaryDaysAndTheYearBoundary() {
        for zone in ["America/New_York", "Europe/London", "Asia/Qatar", "Australia/Lord_Howe"] {
            let cal = calendar(zone)
            XCTAssertEqual(logical(cal, 2026, 12, 31, 23, 59), "2026-12-31", zone)
            XCTAssertEqual(logical(cal, 2027, 1, 1, 0, 30), "2026-12-31", zone)
            XCTAssertEqual(logical(cal, 2027, 1, 1, 3, 59), "2026-12-31", zone)
            XCTAssertEqual(logical(cal, 2027, 1, 1, 4, 0), "2027-01-01", zone)
            XCTAssertEqual(logical(cal, 2026, 6, 15, 12, 0), "2026-06-15", zone)
            XCTAssertEqual(logical(cal, 2026, 6, 16, 1, 0), "2026-06-15", zone)
        }
    }

    func testTheDayIsNoonOfTheLogicalDate() {
        let cal = calendar("America/New_York")
        let d = LogicalDay.date(local(cal, 2026, 3, 8, 4, 30), calendar: cal)
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: d), DateComponents(hour: 12, minute: 0))
        XCTAssertEqual(dayString(d, cal), "2026-03-08")
    }

    /// Every 10 minutes from 8 days before to 8 days after each transition: the 7-day window (what the water
    /// history shows) ends on the logical day and holds 7 consecutive dates, none repeated or missing.
    func testSevenDayWindowsAcrossTransitionsHaveNoRepeatedOrMissingDates() {
        for z in dstZones + [("Asia/Qatar", (3, 8), (11, 1))] {
            let cal = calendar(z.zone)
            for (m, d) in [z.spring, z.fall] {
                let centre = local(cal, 2026, m, d, 12)
                var t = centre.addingTimeInterval(-8 * 86_400)
                while t < centre.addingTimeInterval(8 * 86_400) {
                    let window = LogicalDay.days(endingAt: t, count: 7, calendar: cal)
                    XCTAssertEqual(window.count, 7)
                    // The wall-clock rule written out, independent of the code under test.
                    let hour = cal.component(.hour, from: t)
                    let ruleDay = hour < 4 ? cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: t))! : t
                    XCTAssertEqual(dayString(window[6], cal), dayString(ruleDay, cal), "\(z.zone) \(t)")
                    for i in 1..<window.count {
                        let step = cal.dateComponents([.day], from: cal.startOfDay(for: window[i - 1]),
                                                      to: cal.startOfDay(for: window[i])).day
                        if step != 1 {
                            XCTFail("\(z.zone) at \(t): \(window.map { dayString($0, cal) })")
                            break
                        }
                    }
                    t.addTimeInterval(600)
                }
            }
        }
    }

    /// The Today timeline's today and yesterday (ForgeTodayView) come from one `now` by calendar steps. "Now minus
    /// 86,400 s" gave 6 Mar for yesterday at 04:30 on 8 Mar, and 31 Oct (= today) at 03:30 on 1 Nov.
    func testTheTimelinesTodayAndYesterdayAcrossNewYorkChanges() {
        let cal = calendar("America/New_York")
        let cases: [(DateComponents, String, String)] = [
            (DateComponents(year: 2026, month: 3, day: 8, hour: 4, minute: 30), "2026-03-08", "2026-03-07"),
            (DateComponents(year: 2026, month: 11, day: 1, hour: 3, minute: 30), "2026-10-31", "2026-10-30"),
            (DateComponents(year: 2026, month: 3, day: 8, hour: 3, minute: 30), "2026-03-07", "2026-03-06"),
            (DateComponents(year: 2026, month: 11, day: 1, hour: 4, minute: 0), "2026-11-01", "2026-10-31"),
            (DateComponents(year: 2027, month: 1, day: 1, hour: 3, minute: 59), "2026-12-31", "2026-12-30"),
        ]
        for (parts, today, yesterday) in cases {
            let now = cal.date(from: parts)!
            let pair = LogicalDay.days(endingAt: now, count: 2, calendar: cal).map { dayString($0, cal) }
            XCTAssertEqual(pair, [yesterday, today], "\(parts)")
        }
    }

    func testKeysAreTheDaysAsDayKeys() {
        let now = Date(timeIntervalSince1970: 1_773_000_000)
        XCTAssertEqual(LogicalDay.keys(endingAt: now, count: 2),
                       LogicalDay.days(endingAt: now, count: 2).map(StoreReader.localDayKey))
        XCTAssertEqual(LogicalDay.keys(endingAt: now, count: 2).last, LogicalDay.key(now))
    }

    func testTheWaterHistoryUsesTheSameWindow() async throws {
        // In the machine's own zone: `history` lists exactly the window `days(endingAt:)` gives.
        let now = Date(timeIntervalSince1970: 1_773_000_000)
        let rows = await HydrationRead.history(store: nil, days: 7, now: now)
        XCTAssertEqual(rows.map(\.day), LogicalDay.days(endingAt: now, count: 7).map(StoreReader.localDayKey))
        XCTAssertEqual(Set(rows.map(\.day)).count, 7)
    }
}
