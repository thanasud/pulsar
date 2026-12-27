import XCTest
@testable import StrandAnalytics

/// The quiet hours the wrist alerts and NOOP's own notices keep (PR #124 by @Partixel, moved into the core): the lead
/// before bedtime, the end at a confirmed wake or the smart alarm, and the boundaries the Android DND rule follows.
/// Cases ported from the pull request's Kotlin `QuietHoursTest`.
final class QuietHoursAlertTests: XCTestCase {

    private func calendar(_ zone: String = "UTC") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func epoch(_ iso: String) -> Int {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return Int(f.date(from: iso)!.timeIntervalSince1970)
    }

    private let sleep = SleepWindow(bedtimeMinute: 15, wakeMinute: 420, source: .measured)

    func testLeadMovesOnlyTheStartAndIsClampedToFiveMinuteSteps() {
        for lead in stride(from: 0, through: 240, by: 5) {
            let s = QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: lead)
            XCTAssertEqual(s.leadMinutes, lead)
            let w = QuietHours.alertWindow(s, sleep: sleep)!
            XCTAssertEqual(w.start, ((15 - lead) % 1440 + 1440) % 1440)
            XCTAssertEqual(w.end, 420)
        }
        XCTAssertEqual(QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: 243).leadMinutes, 240)
        XCTAssertEqual(QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: -5).leadMinutes, 0)
        XCTAssertEqual(QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: 7).leadMinutes, 5)
        XCTAssertEqual(QuietHours.Settings(enabled: true, times: .sleep, wakeExtensionMinutes: 299).wakeExtensionMinutes, 240)
        XCTAssertEqual(QuietHours.Settings(enabled: true, times: .sleep, wakeExtensionMinutes: -15).wakeExtensionMinutes, 0)
    }

    func testAlertWindowAppliesLeadAndWakeLimitToTheSleepTimesOnly() {
        func window(_ lead: Int, _ awake: Bool, _ extra: Int, _ times: QuietHours.Times = .sleep) -> [Int] {
            let s = QuietHours.Settings(enabled: true, times: times, startMinute: 1330, endMinute: 410,
                                        leadMinutes: lead, endWhenAwake: awake, wakeExtensionMinutes: extra)
            let w = QuietHours.alertWindow(s, sleep: sleep)!
            return [w.start, w.end]
        }
        XCTAssertEqual(window(60, false, 90), [1395, 420])
        XCTAssertEqual(window(60, true, 90), [1395, 510])
        XCTAssertEqual(window(0, false, 0), [15, 420])
        // The wearer's own times are kept as set.
        XCTAssertEqual(window(60, true, 90, .custom), [1330, 410])
        // The overnight readers keep the plain window.
        let s = QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: 60)
        XCTAssertEqual(QuietHours.window(s, sleep: sleep)!.start, 15)
        XCTAssertNil(QuietHours.alertWindow(QuietHours.Settings(enabled: false, times: .sleep), sleep: sleep))
    }

    func testWakeLimitWrapsMidnightWithoutReachingTheNextBedtime() {
        XCTAssertEqual(QuietHours.wakeDeadline(start: 1320, wake: 420, extra: 0), 420)
        XCTAssertEqual(QuietHours.wakeDeadline(start: 960, wake: 1410, extra: 60), 30)
        XCTAssertEqual(QuietHours.wakeDeadline(start: 960, wake: 900, extra: 240), 959)
        XCTAssertEqual(QuietHours.wakeDeadline(start: 420, wake: 420, extra: 60), 420)
    }

    func testWindowStartFollowsLocalTimeAcrossSummerTime() {
        let cal = calendar()
        XCTAssertEqual(QuietHours.windowStart(at: epoch("2026-12-13T06:30:00Z"), startMinute: 1350, calendar: cal),
                       epoch("2026-12-12T22:30:00Z"))
        XCTAssertEqual(QuietHours.windowStart(at: epoch("2026-12-13T23:00:00Z"), startMinute: 1350, calendar: cal),
                       epoch("2026-12-13T22:30:00Z"))
        // 06:30 BST on the morning the clocks went forward: the window began at 22:00 GMT the evening before.
        XCTAssertEqual(QuietHours.windowStart(at: epoch("2026-03-29T05:30:00Z"), startMinute: 1320,
                                              calendar: calendar("Europe/London")),
                       epoch("2026-03-28T22:00:00Z"))
    }

    func testSmartAlarmEndsOnlyTheCurrentWindow() {
        let cal = calendar()
        let s = QuietHours.Settings(enabled: true, times: .custom, startMinute: 1320, endMinute: 420)
        let now = epoch("2026-12-13T06:30:00Z")
        XCTAssertTrue(QuietHours.isAlertQuiet(at: now, settings: s, sleep: sleep, calendar: cal))
        let rang = QuietHours.WakeEvents(smartAlarmAt: now)
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now, settings: s, sleep: sleep, wake: rang, calendar: cal))
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now + 900, settings: s, sleep: sleep, wake: rang, calendar: cal))
        // The next evening starts quiet again.
        XCTAssertTrue(QuietHours.isAlertQuiet(at: epoch("2026-12-13T22:00:00Z"), settings: s, sleep: sleep, wake: rang,
                                              calendar: cal))
        // An alarm before this window began says nothing about it.
        let yesterday = QuietHours.WakeEvents(smartAlarmAt: now - 86_400)
        XCTAssertTrue(QuietHours.isAlertQuiet(at: now, settings: s, sleep: sleep, wake: yesterday, calendar: cal))
    }

    func testConfirmedWakeEndsOnlyThisWindowAndKeepsTheNextBedtime() {
        let cal = calendar()
        // Bedtime 22:30 (the sleep window's 23:30 with an hour's lead), wake 07:00, an hour's limit: 22:30 to 08:00.
        let night = SleepWindow(bedtimeMinute: 1410, wakeMinute: 420, source: .measured)
        var s = QuietHours.Settings(enabled: true, times: .sleep, leadMinutes: 60, endWhenAwake: true,
                                    wakeExtensionMinutes: 60)
        let now = epoch("2026-12-13T06:30:00Z")
        XCTAssertTrue(QuietHours.isAlertQuiet(at: now, settings: s, sleep: night, calendar: cal))
        XCTAssertTrue(QuietHours.isAlertQuiet(at: now + 3600, settings: s, sleep: night, calendar: cal))
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now + 5400, settings: s, sleep: night, calendar: cal))
        let awake = QuietHours.WakeEvents(confirmedWakeAt: now - 900)
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now, settings: s, sleep: night, wake: awake, calendar: cal))
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now + 3600, settings: s, sleep: night, wake: awake, calendar: cal))
        XCTAssertTrue(QuietHours.isAlertQuiet(at: epoch("2026-12-13T22:30:00Z"), settings: s, sleep: night, wake: awake,
                                              calendar: cal))
        // Without the switch, a confirmed wake changes nothing and the window ends at the usual wake time.
        s.endWhenAwake = false
        XCTAssertTrue(QuietHours.isAlertQuiet(at: now, settings: s, sleep: night, wake: awake, calendar: cal))
        XCTAssertFalse(QuietHours.isAlertQuiet(at: now + 3600, settings: s, sleep: night, wake: awake, calendar: cal))
    }

    func testIncompleteNightBriefWakeAndMissingStrapDataCannotEndQuietHours() {
        let start = 100_000
        let end = start + 8 * 3600
        let night = [(start: start, end: end)]
        let samples = [(ts: end + 60, bpm: 65), (ts: end + 600, bpm: 70)]
        let now = end + 600
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now, nights: [], heartRate: samples))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now - 1, nights: night, heartRate: samples))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now, nights: night, heartRate: Array(samples.prefix(1))))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now, nights: night, heartRate: Array(samples.dropFirst())))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: end + 1, now: now, nights: night, heartRate: samples))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now, nights: night + [(start: start, end: now)],
                                              heartRate: samples))
        XCTAssertNil(QuietHours.confirmedWake(windowStart: start, now: now, nights: night,
                                              heartRate: samples.map { (ts: $0.ts, bpm: 0) }))
        XCTAssertEqual(QuietHours.confirmedWake(windowStart: start, now: now, nights: night, heartRate: samples), end)
    }

    func testBoundariesUseLocalTimeAndSkipEmptyWindows() {
        let cal = calendar()
        let evening = Date(timeIntervalSince1970: TimeInterval(epoch("2026-12-12T22:30:00Z")))
        let wake = Date(timeIntervalSince1970: TimeInterval(epoch("2026-12-13T07:00:00Z")))
        func next(_ d: Date) -> Date? { QuietHours.nextBoundary(after: d, start: 1350, end: 420, calendar: cal) }
        XCTAssertEqual(next(evening.addingTimeInterval(-1)), evening)
        XCTAssertEqual(next(evening), wake)
        XCTAssertEqual(next(wake), evening.addingTimeInterval(86_400))
        XCTAssertNil(QuietHours.nextBoundary(after: evening, start: 420, end: 420, calendar: cal))
    }

    func testBoundariesRecheckOnSummerTimeChanges() {
        let cal = calendar("Europe/London")
        let before = Date(timeIntervalSince1970: TimeInterval(epoch("2026-03-29T00:55:00Z")))
        let transition = before.addingTimeInterval(300)
        XCTAssertEqual(QuietHours.nextBoundary(after: before, start: 90, end: 420, calendar: cal), transition)
        XCTAssertEqual(QuietHours.nextBoundary(after: transition, start: 90, end: 420, calendar: cal),
                       transition.addingTimeInterval(5 * 3600))
    }
}
