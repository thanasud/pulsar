import XCTest
@testable import StrandAnalytics

final class FreeDaySleepTests: XCTestCase {
    private let end = "2026-06-28"   // a Sunday

    /// One night a day for `weeks` weeks up to `end`; `clock` gives minutes from the wake day's midnight.
    private func nights(weeks: Int = 6, _ clock: (Int) -> (onset: Int, wake: Int)?) -> [BedtimeRegularity.MainNight] {
        (0..<(weeks * 7)).compactMap { back in
            let day = HealthspanWindow.dayKey(end, plus: -back)
            guard let c = clock(FreeDaySleep.weekday(day)!) else { return nil }
            let midnight = DaySeconds.midnight(day)
            return .init(day: day, onsetTs: midnight + c.onset * 60, wakeTs: midnight + c.wake * 60)
        }
    }

    private enum DaySeconds {
        static func midnight(_ day: String) -> Int {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
            return Int(f.date(from: day)!.timeIntervalSince1970)
        }
    }

    private func summary(_ n: [BedtimeRegularity.MainNight], free: Set<Int> = FreeDaySleep.defaultWeekdays) -> FreeDaySleep.Summary {
        FreeDaySleep.summary(nights: n, endDay: end, freeWeekdays: free) { ($0 % 86_400) / 60 }
    }

    func testTheWeekdayFollowsTheCalendar() {
        XCTAssertEqual(FreeDaySleep.weekday("2026-06-28"), 1)
        XCTAssertEqual(FreeDaySleep.weekday("2026-06-27"), 7)
        XCTAssertEqual(FreeDaySleep.weekday("2026-06-22"), 2)
        XCTAssertNil(FreeDaySleep.weekday("nonsense"))
    }

    func testFreeNightsLaterThanWorkNights() throws {
        // Work 22:50 to 06:30 (middle 02:40), free 00:10 to 07:50 (middle 04:00).
        let s = summary(nights { [1, 7].contains($0) ? (10, 470) : (-70, 390) })
        XCTAssertEqual(s.freeNights, 12)
        XCTAssertEqual(s.workNights, 30)
        let c = try XCTUnwrap(s.comparison)
        XCTAssertEqual(c.shiftMin, 80)
        XCTAssertEqual(c.work.onsetMin, -70); XCTAssertEqual(c.work.wakeMin, 390)
        XCTAssertEqual(c.free.onsetMin, 10); XCTAssertEqual(c.free.wakeMin, 470)
        XCTAssertFalse(c.isSameTime)
        XCTAssertEqual(c.axisFromMin, -120); XCTAssertEqual(c.axisToMin, 480)
        XCTAssertEqual(c.ticks, [-120, 0, 120, 240, 360, 480])
    }

    /// Several injected shifts, not one: the answer has to follow the input.
    func testTheShiftFollowsTheInjectedOne() throws {
        for shift in [-120, -45, 0, 30, 95, 180] {
            let s = summary(nights { [1, 7].contains($0) ? (-60 + shift, 400 + shift) : (-60, 400) })
            XCTAssertEqual(try XCTUnwrap(s.comparison).shiftMin, shift)
        }
    }

    /// Onsets either side of midnight, and a night whose middle is at midnight, average on the clock face.
    func testTheMeanWrapsAroundMidnight() throws {
        var i = 0
        let s = summary(nights { weekday in
            i += 1
            let wobble = i % 2 == 0 ? 20 : -20
            return [1, 7].contains(weekday) ? (-180 + 60, 180 + 60) : (-180 + wobble, 180 + wobble)
        })
        let c = try XCTUnwrap(s.comparison)
        XCTAssertEqual(c.shiftMin, 60)
        XCTAssertLessThan(abs(c.work.onsetMin + 180), 5)
    }

    /// Someone who works nights and sleeps by day, and by night on free days: the short way round, never 14 hours.
    func testADaySleeperIsComparedTheShortWayRound() throws {
        let s = summary(nights { [1, 7].contains($0) ? (0, 480) : (540, 1_020) })
        XCTAssertEqual(try XCTUnwrap(s.comparison).shiftMin, -540)
    }

    func testFewerThanFourNightsOfEitherKindSayNothing() {
        let threeFree = summary(nights(weeks: 6) { [7].contains($0) ? (0, 480) : $0 == 1 ? nil : (-60, 400) }
            .filter { !(FreeDaySleep.weekday($0.day) == 7 && $0.day < "2026-06-10") })
        XCTAssertEqual(threeFree.freeNights, 3)
        XCTAssertNil(threeFree.comparison)
        XCTAssertNil(summary([]).comparison)
    }

    func testNightsOlderThanTheSpanOrAfterTheEndAreLeftOut() {
        let all = summary(nights(weeks: 20) { _ in (-60, 400) })
        XCTAssertEqual(all.freeNights + all.workNights, FreeDaySleep.spanDays)
        let later = [BedtimeRegularity.MainNight(day: "2026-06-29", onsetTs: 0, wakeTs: 100)]
        XCTAssertEqual(summary(later).workNights, 0)
    }

    /// A rota that turns every week has no usual time on its work days.
    func testNightsAllRoundTheClockHaveNoUsualTime() {
        var i = 0
        let s = summary(nights { weekday in
            if [1, 7].contains(weekday) { return (-60, 400) }
            i += 1
            let start = (i % 3) * 480
            return (start, start + 420)
        })
        XCTAssertGreaterThan(s.workNights, 20)
        XCTAssertNil(s.comparison)
    }

    func testTheFreeDaysAreTheWearersToChoose() throws {
        let n = nights { [2, 3].contains($0) ? (60, 540) : (-60, 400) }
        XCTAssertEqual(try XCTUnwrap(summary(n, free: [2, 3]).comparison).shiftMin, 130)
        XCTAssertEqual(FreeDaySleep.weekdays(stored: nil), [1, 7])
        XCTAssertEqual(FreeDaySleep.weekdays(stored: "2, 3"), [2, 3])
        XCTAssertEqual(FreeDaySleep.weekdays(stored: ""), [1, 7])
        XCTAssertEqual(FreeDaySleep.weekdays(stored: "1,2,3,4,5,6,7"), [1, 7])
        XCTAssertEqual(FreeDaySleep.weekdays(stored: "9,x"), [1, 7])
        XCTAssertEqual(FreeDaySleep.weekdays(stored: FreeDaySleep.stored([5, 2])), [2, 5])
        XCTAssertEqual(FreeDaySleep.toggled(7, in: [7]), [7], "one free day has to stay")
        XCTAssertEqual(FreeDaySleep.toggled(7, in: [1, 2, 3, 4, 5, 6]), [1, 2, 3, 4, 5, 6], "and one work day")
        XCTAssertEqual(FreeDaySleep.toggled(2, in: [1, 7]), [1, 2, 7])
    }

    func testASmallDifferenceReadsAsTheSameTime() throws {
        let s = summary(nights { [1, 7].contains($0) ? (-50, 410) : (-60, 400) })
        let c = try XCTUnwrap(s.comparison)
        XCTAssertEqual(c.shiftMin, 10)
        XCTAssertTrue(c.isSameTime)
    }
}
