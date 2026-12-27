import XCTest
@testable import StrandAnalytics

/// Pins the sleep window, the quiet hours and the training notification policy (phase 3, Q64, Q65, Q71, Q76).
final class TrainingRhythmTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 2026-11-30 00:00 UTC.
    private let midnight = 1_764_460_800

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Int {
        midnight + day * 86_400 + hour * 3_600 + minute * 60
    }

    /// Nights from 23:30 to 07:00 ending on the given mornings (days back from the 30th).
    private func nights(_ count: Int) -> [(start: Int, end: Int)] {
        (1...count).map { back in (at(23, 30, day: -back - 1), at(7, 0, day: -back)) }
    }

    private let normalQuiet = QuietHours.Settings(enabled: false, times: .sleep)
    private let window = SleepWindow(bedtimeMinute: 23 * 60, wakeMinute: 7 * 60, source: .measured)

    // MARK: - Sleep window

    func testMeasuredNightsWinOverTheAlarm() {
        let w = SleepWindow.resolve(nights: nights(5), now: at(12), alarmWakeMinute: 6 * 60, sleepNeedMinutes: 480,
                                    calendar: calendar)
        XCTAssertEqual(w.source, .measured)
        XCTAssertEqual(w.bedtimeMinute, 23 * 60 + 30)
        XCTAssertEqual(w.wakeMinute, 7 * 60)
    }

    func testTooFewNightsFallBackToTheAlarmThenTheStandardWindow() {
        let alarm = SleepWindow.resolve(nights: nights(2), now: at(12), alarmWakeMinute: 6 * 60 + 30,
                                        sleepNeedMinutes: 8 * 60, calendar: calendar)
        XCTAssertEqual(alarm.source, .alarm)
        XCTAssertEqual(alarm.bedtimeMinute, 22 * 60 + 30)
        XCTAssertEqual(SleepWindow.resolve(nights: [], now: at(12), calendar: calendar), .standard)
    }

    func testWindDownIsTheTwoHoursBeforeBedtime() {
        XCTAssertTrue(window.isWindingDown(minute: 21 * 60))
        XCTAssertTrue(window.isWindingDown(minute: 22 * 60 + 59))
        XCTAssertFalse(window.isWindingDown(minute: 20 * 60 + 59))
        XCTAssertFalse(window.isWindingDown(minute: 23 * 60))
        XCTAssertTrue(window.contains(minute: 2 * 60))
        XCTAssertFalse(window.contains(minute: 7 * 60))
    }

    // MARK: - Quiet hours

    func testQuietHoursFollowTheSleepWindowUnlessTheWearerSetTimes() {
        XCTAssertEqual(QuietHours.times(stored: nil, customTimesSet: false), .sleep)
        XCTAssertEqual(QuietHours.times(stored: nil, customTimesSet: true), .custom)
        XCTAssertEqual(QuietHours.times(stored: "sleep", customTimesSet: true), .sleep)
        let coupled = QuietHours.Settings(enabled: true, times: .sleep)
        XCTAssertTrue(QuietHours.isQuiet(minute: 23 * 60 + 30, settings: coupled, sleep: window))
        XCTAssertFalse(QuietHours.isQuiet(minute: 22 * 60 + 30, settings: coupled, sleep: window))
        let custom = QuietHours.Settings(enabled: true, times: .custom, startMinute: 22 * 60, endMinute: 6 * 60)
        XCTAssertTrue(QuietHours.isQuiet(minute: 22 * 60 + 30, settings: custom, sleep: window))
        XCTAssertFalse(QuietHours.isQuiet(minute: 23 * 60 + 30, settings: .init(enabled: false, times: .sleep), sleep: window))
    }

    // MARK: - Policy

    private func decide(_ kind: TrainingNotificationKind, at time: Int, mode: TrainingNotificationMode = .normal,
                        ledger: TrainingNotificationLedger = .init(), followUp: Bool = false, urgent: Bool = false,
                        id: String = "x") -> TrainingNotificationPolicy.Decision {
        TrainingNotificationPolicy.decide(.init(kind: kind, id: id, at: time, followUp: followUp, urgent: urgent),
                                          mode: mode, ledger: ledger, sleep: window, quiet: normalQuiet,
                                          calendar: calendar)
    }

    func testNormalIsTheDefaultAndStayOnItIsNeverPreselected() {
        XCTAssertEqual(TrainingNotificationMode.stored(nil), .normal)
        XCTAssertEqual(TrainingNotificationMode.stored("bogus"), .normal)
        XCTAssertEqual(TrainingNotificationMode.stored("stayOnIt"), .stayOnIt)
    }

    /// The day's count is the conversation ledger's now (decision 3, 2026-12-17): this policy no longer drops for a
    /// budget. An urgent message still speaks in the two hours before bed, but the night holds it for the morning like
    /// everything else.
    func testNoBudgetIsKeptHereAndUrgentOnesSpeakBeforeBed() {
        var ledger = TrainingNotificationLedger()
        ledger.recordSent(id: "a", kind: .strainTarget, at: at(9))
        ledger.recordSent(id: "b", kind: .appMessage, at: at(10))
        XCTAssertEqual(decide(.appMessage, at: at(11), ledger: ledger), .send)
        ledger.recordSent(id: "c", kind: .appMessage, at: at(11))
        XCTAssertEqual(decide(.appMessage, at: at(12), ledger: ledger), .send)
        XCTAssertEqual(decide(.strainTarget, at: at(12), ledger: ledger), .send)
        XCTAssertEqual(ledger.sentToday(now: at(12), calendar: calendar), 0)
        // Urgent: at 22:00 inside the wind-down.
        XCTAssertEqual(decide(.urgentMessage, at: at(12), ledger: ledger), .send)
        XCTAssertEqual(decide(.urgentMessage, at: at(22), ledger: ledger), .send)
        XCTAssertEqual(decide(.appMessage, at: at(22, day: 1)), .hold(until: at(7, 30, day: 2)))
        // Inside the night it waits for half past seven.
        XCTAssertEqual(decide(.urgentMessage, at: at(2), ledger: ledger), .hold(until: at(7, 30)))
    }

    func testAFourthTrainingNotificationIsTheLedgersToCountNotThisPolicys() {
        var ledger = TrainingNotificationLedger()
        for (i, hour) in [9, 11, 13].enumerated() {
            XCTAssertEqual(decide(.strainTarget, at: at(hour), ledger: ledger), .send)
            ledger.recordSent(id: "n\(i)", kind: .strainTarget, at: at(hour))
        }
        XCTAssertEqual(decide(.trainingLoad, at: at(15), ledger: ledger), .send)
        XCTAssertEqual(decide(.trainingLoad, at: at(15), mode: .stayOnIt, ledger: ledger, urgent: true), .send)
        // The next day and the food reminder send as before.
        XCTAssertEqual(decide(.trainingLoad, at: at(9, day: 1), ledger: ledger), .send)
        XCTAssertEqual(decide(.foodReminder, at: at(18), ledger: ledger), .send)
    }

    func testEssentialsOnlySendsWhatTheDayRestsOn() {
        XCTAssertEqual(decide(.morningAdvice, at: at(8), mode: .essentials), .send)
        XCTAssertEqual(decide(.strainTarget, at: at(14), mode: .essentials), .drop(.mode))
        XCTAssertEqual(decide(.activitySuggestion, at: at(14), mode: .essentials), .drop(.mode))
    }

    func testNothingInTheTwoHoursBeforeBedFoodWaitsForTheMorning() {
        XCTAssertEqual(decide(.strainTarget, at: at(21, 30)), .drop(.windDown))
        XCTAssertEqual(decide(.trainingLoad, at: at(2)), .drop(.sleep))
        // Food and a detected session are held to half an hour after waking.
        XCTAssertEqual(decide(.foodReminder, at: at(21, 30)), .hold(until: at(7, 30, day: 1)))
        XCTAssertEqual(decide(.activitySuggestion, at: at(3)), .hold(until: at(7, 30)))
    }

    func testQuietHoursHoldLikeTheNight() {
        let quiet = QuietHours.Settings(enabled: true, times: .custom, startMinute: 19 * 60, endMinute: 8 * 60)
        let d = TrainingNotificationPolicy.decide(.init(kind: .activitySuggestion, id: "a", at: at(19, 30)),
                                                  mode: .normal, ledger: .init(), sleep: window, quiet: quiet,
                                                  calendar: calendar)
        XCTAssertEqual(d, .hold(until: at(8, day: 1)))
        let e = TrainingNotificationPolicy.decide(.init(kind: .strainTarget, id: "s", at: at(19, 30)),
                                                  mode: .normal, ledger: .init(), sleep: window, quiet: quiet,
                                                  calendar: calendar)
        XCTAssertEqual(e, .drop(.quietHours))
    }

    func testASecondReminderOnlyInStayOnItAfterAnIgnoredOneAndOnlyOnce() {
        var ledger = TrainingNotificationLedger()
        ledger.recordSent(id: "walk", kind: .activitySuggestion, at: at(9))
        XCTAssertEqual(decide(.activitySuggestion, at: at(13), mode: .normal, ledger: ledger, followUp: true, id: "walk"),
                       .drop(.followUpNotChosen))
        XCTAssertEqual(decide(.activitySuggestion, at: at(10), mode: .stayOnIt, ledger: ledger, followUp: true, id: "walk"),
                       .drop(.notIgnored))
        XCTAssertEqual(TrainingNotificationPolicy.followUpCandidate(ledger: ledger, mode: .stayOnIt, now: at(13),
                                                                    calendar: calendar)?.id, "walk")
        XCTAssertNil(TrainingNotificationPolicy.followUpCandidate(ledger: ledger, mode: .normal, now: at(13),
                                                                  calendar: calendar))
        XCTAssertEqual(decide(.activitySuggestion, at: at(13), mode: .stayOnIt, ledger: ledger, followUp: true, id: "walk"),
                       .send)
        ledger.recordSent(id: "walk", kind: .activitySuggestion, at: at(13), followUp: true)
        XCTAssertEqual(decide(.activitySuggestion, at: at(17), mode: .stayOnIt, ledger: ledger, followUp: true, id: "walk"),
                       .drop(.alreadyFollowedUp))
        // An opened one is never followed up.
        var opened = TrainingNotificationLedger()
        opened.recordSent(id: "m", kind: .morningAdvice, at: at(8))
        opened.markOpened(id: "m", at: at(8, 5))
        XCTAssertEqual(decide(.morningAdvice, at: at(12), mode: .stayOnIt, ledger: opened, followUp: true, id: "m"),
                       .drop(.notIgnored))
    }

    func testTheLedgerSurvivesADamagedValueAndForgetsOldDays() {
        XCTAssertEqual(TrainingNotificationLedger.decode("not json"), TrainingNotificationLedger())
        var ledger = TrainingNotificationLedger()
        ledger.recordSent(id: "old", kind: .trainingLoad, at: at(9, day: -5))
        ledger.recordSent(id: "new", kind: .trainingLoad, at: at(9))
        XCTAssertEqual(ledger.entries.map(\.id), ["new"])
        XCTAssertEqual(TrainingNotificationLedger.decode(ledger.encoded()), ledger)
    }
    // MARK: - Review findings (M1, M2, DST)

    func testHeldMessagesWaitForTheMorningAndNoBudgetDropsThemHere() {
        // Three detected sessions in the night, each held to 07:30 the next morning and noted there.
        var ledger = TrainingNotificationLedger()
        for i in 0..<3 {
            let d = decide(.activitySuggestion, at: at(1, 10 * i), ledger: ledger, id: "s\(i)")
            XCTAssertEqual(d, .hold(until: at(7, 30)))
            ledger.recordSent(id: "s\(i)", kind: .activitySuggestion, at: d.countsAt(at(1, 10 * i)))
        }
        // A fourth is held as well: the day's count is the conversation ledger's, asked when it goes out.
        XCTAssertEqual(decide(.activitySuggestion, at: at(2), ledger: ledger, id: "s3"), .hold(until: at(7, 30)))
        XCTAssertEqual(decide(.morningAdvice, at: at(8), ledger: ledger), .send)
        // The previous evening's count does not reach the morning.
        var evening = TrainingNotificationLedger()
        for i in 0..<3 { evening.recordSent(id: "e\(i)", kind: .strainTarget, at: at(12 + i, day: -1)) }
        XCTAssertEqual(decide(.activitySuggestion, at: at(23, 30, day: -1), ledger: evening, id: "late"),
                       .hold(until: at(7, 30)))
    }

    func testOnlyASentOrABudgetOrModeDropSettlesTheDay() {
        XCTAssertTrue(TrainingNotificationPolicy.Decision.send.settles)
        XCTAssertTrue(TrainingNotificationPolicy.Decision.drop(.budget).settles)
        XCTAssertTrue(TrainingNotificationPolicy.Decision.drop(.mode).settles)
        XCTAssertFalse(TrainingNotificationPolicy.Decision.drop(.sleep).settles)
        XCTAssertFalse(TrainingNotificationPolicy.Decision.drop(.windDown).settles)
        XCTAssertFalse(TrainingNotificationPolicy.Decision.drop(.quietHours).settles)
        XCTAssertFalse(TrainingNotificationPolicy.Decision.hold(until: 1).settles)
        // The morning advice asked at 08:00 inside quiet hours is not done for the day; asked again at 09:30 it goes.
        let quiet = QuietHours.Settings(enabled: true, times: .custom, startMinute: 22 * 60, endMinute: 9 * 60)
        let early = TrainingNotificationPolicy.decide(.init(kind: .morningAdvice, id: "m", at: at(8)), mode: .normal,
                                                      ledger: .init(), sleep: window, quiet: quiet, calendar: calendar)
        XCTAssertEqual(early, .drop(.quietHours))
        XCTAssertFalse(early.settles)
        let later = TrainingNotificationPolicy.decide(.init(kind: .morningAdvice, id: "m", at: at(9, 30)), mode: .normal,
                                                      ledger: .init(), sleep: window, quiet: quiet, calendar: calendar)
        XCTAssertTrue(later.settles)
    }

    func testTheMorningIsTheWallClockTimeOnADayTheClocksChange() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 2026-03-29 is the spring change in Berlin (02:00 -> 03:00): 01:30 local is 00:30 UTC.
        let night = Int(berlin.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 1, minute: 30))!
            .timeIntervalSince1970)
        let until = TrainingNotificationPolicy.nextMorning(after: night, sleep: window, quiet: normalQuiet,
                                                           calendar: berlin)
        let parts = berlin.dateComponents([.day, .hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(until)))
        XCTAssertEqual(parts.day, 29)
        XCTAssertEqual(parts.hour, 7)
        XCTAssertEqual(parts.minute, 30)
        // And the autumn change (2026-10-25, 03:00 -> 02:00).
        let autumn = Int(berlin.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 1, minute: 30))!
            .timeIntervalSince1970)
        let autumnUntil = TrainingNotificationPolicy.nextMorning(after: autumn, sleep: window, quiet: normalQuiet,
                                                                 calendar: berlin)
        let a = berlin.dateComponents([.day, .hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(autumnUntil)))
        XCTAssertEqual(a.day, 25)
        XCTAssertEqual(a.hour, 7)
        XCTAssertEqual(a.minute, 30)
    }
}
