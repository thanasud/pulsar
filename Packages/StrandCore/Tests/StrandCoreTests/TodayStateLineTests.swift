import XCTest
@testable import StrandCore
import StrandAnalytics

/// The one resolver behind the line under Today's rings (plan "lebendig", step 2.6): its priority order, the strap
/// silence it leaves to the warning card, the visit log a return is read from, and the coach's night rule it shares.
final class TodayStateLineTests: XCTestCase {
    let today = "2026-12-17"
    let now = 1_766_000_000

    func testStatusLeadsEverything() {
        let i = TodayStateLine.Inputs(status: "sick", nightPendingWakeTs: now - 3_600, hasStrap: true,
                                      lastContactTs: now - 86_400, openLog: .init(lastDay: "2026-12-10"),
                                      carriedDay: "2026-12-16")
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .unwell(injured: false))
        var injured = i
        injured.status = "injured"
        XCTAssertEqual(TodayStateLine.resolve(injured, nowTs: now, today: today), .unwell(injured: true))
        // A break is not a state the line speaks for: the status chip carries it.
        var onBreak = i
        onBreak.status = "onBreak"
        XCTAssertEqual(TodayStateLine.resolve(onBreak, nowTs: now, today: today),
                       .nightPending(wakeTs: now - 3_600, fetching: false))
    }

    func testPendingNightBeforeSilenceBeforeReturnBeforeCarry() {
        var i = TodayStateLine.Inputs(nightPendingWakeTs: now - 3_600, fetching: true, hasStrap: true,
                                      lastContactTs: now - 5 * 3_600, openLog: .init(lastDay: "2026-12-10"),
                                      nightsWhileAway: 3, carriedDay: "2026-12-16", carriedAnchorDay: today)
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .nightPending(wakeTs: now - 3_600, fetching: true))
        i.nightPendingWakeTs = nil
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .strapSilent(since: now - 5 * 3_600))
        i.lastContactTs = now - 600
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .welcomeBack(nights: 3, awayDays: 7))
        i.openLog = .init(lastDay: "2026-12-16")
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .carried(day: "2026-12-16", anchorDay: today))
        i.carriedDay = nil
        XCTAssertNil(TodayStateLine.resolve(i, nowTs: now, today: today))
    }

    func testCarriedStampsAgainstTodayWithoutAnAnchor() {
        let i = TodayStateLine.Inputs(carriedDay: "2026-12-10")
        XCTAssertEqual(TodayStateLine.resolve(i, nowTs: now, today: today), .carried(day: "2026-12-10", anchorDay: today))
    }

    func testStrapSilenceIsLeftToTheWarningCardAndToALiveLink() {
        let long = now - TodayStateLine.silentAfter - 60
        XCTAssertEqual(TodayStateLine.strapSilentSince(hasStrap: true, connected: false, warningShown: false,
                                                       lastContactTs: long, nowTs: now), long)
        XCTAssertNil(TodayStateLine.strapSilentSince(hasStrap: true, connected: false, warningShown: true,
                                                     lastContactTs: long, nowTs: now), "the warning card says it")
        XCTAssertNil(TodayStateLine.strapSilentSince(hasStrap: true, connected: true, warningShown: false,
                                                     lastContactTs: long, nowTs: now))
        XCTAssertNil(TodayStateLine.strapSilentSince(hasStrap: false, connected: false, warningShown: false,
                                                     lastContactTs: long, nowTs: now))
        XCTAssertNil(TodayStateLine.strapSilentSince(hasStrap: true, connected: false, warningShown: false,
                                                     lastContactTs: now - 60, nowTs: now))
        XCTAssertNil(TodayStateLine.strapSilentSince(hasStrap: true, connected: false, warningShown: false,
                                                     lastContactTs: nil, nowTs: now))
        XCTAssertEqual(TodayStateLine.silentAfter, Int(StrapSyncHealth.historyGap))
    }

    func testOpenLogReadsTheSameReturnBeforeAndAfterItRolls() {
        let fresh = TodayStateLine.OpenLog(lastDay: "2026-12-14", previousDay: "2026-12-13")
        XCTAssertEqual(fresh.awayDays(today: today), 3)
        let rolled = fresh.rolled(today: today)
        XCTAssertEqual(rolled, .init(lastDay: today, previousDay: "2026-12-14"))
        XCTAssertEqual(rolled.awayDays(today: today), 3, "a second reader the same day reads the same return")
        XCTAssertEqual(rolled.rolled(today: today), rolled)
        XCTAssertNil(TodayStateLine.OpenLog().awayDays(today: today), "the first day ever is no return")
        XCTAssertEqual(TodayStateLine.OpenLog(lastDay: "2026-12-16").awayDays(today: today), 1)
    }

    func testOpenLogRoundTripsThroughTheDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TodayStateLineTests"))
        defaults.removePersistentDomain(forName: "TodayStateLineTests")
        XCTAssertEqual(TodayStateLine.OpenLog.load(defaults), .init())
        TodayStateLine.OpenLog(lastDay: today, previousDay: "2026-12-12").save(defaults)
        XCTAssertEqual(TodayStateLine.OpenLog.load(defaults), .init(lastDay: today, previousDay: "2026-12-12"))
    }

    func testNightsWhileAwayCountsMainNightsByWakeDay() {
        let day = 86_400
        let nights = [(start: now - 3 * day - 8 * 3_600, end: now - 3 * day),
                      (start: now - 2 * day - 8 * 3_600, end: now - 2 * day),
                      (start: now - 2 * day + 3_600, end: now - 2 * day + 2 * 3_600),   // a nap
                      (start: now - day - 7 * 3_600, end: now - day)]
        // Wake days, oldest first: 14th, 15th (night and nap), 16th.
        let keys = [now - 3 * day: "2026-12-14", now - 2 * day: "2026-12-15", now - 2 * day + 2 * 3_600: "2026-12-15",
                    now - day: "2026-12-16"]
        XCTAssertEqual(TodayStateLine.nightsAfter("2026-12-14", today: today, nights: nights, wakeDay: { keys[$0] ?? "" }), 2)
        XCTAssertEqual(TodayStateLine.nightsAfter("2026-12-16", today: today, nights: nights, wakeDay: { keys[$0] ?? "" }), 0)
    }

    func testNightStillOnStrapIsTheCoachRule() {
        let end = now - 2 * 3_600
        // The data stops at the wake and that was more than 45 minutes ago: still on the strap.
        XCTAssertEqual(TodayStateLine.nightStillOnStrap(latestNightEndTs: end, lastHrSampleTs: end + 30, nowTs: now,
                                                        wakeConfirmed: false, deadlineSeconds: 3 * 3_600), end)
        XCTAssertNil(TodayStateLine.nightStillOnStrap(latestNightEndTs: end, lastHrSampleTs: end + 30, nowTs: now,
                                                      wakeConfirmed: true, deadlineSeconds: 3 * 3_600), "vouched for")
        XCTAssertNil(TodayStateLine.nightStillOnStrap(latestNightEndTs: end, lastHrSampleTs: end + 30, nowTs: now,
                                                      wakeConfirmed: false, deadlineSeconds: 3_600), "past the deadline")
        XCTAssertNil(TodayStateLine.nightStillOnStrap(latestNightEndTs: end, lastHrSampleTs: end + 3_600, nowTs: now,
                                                      wakeConfirmed: false, deadlineSeconds: 3 * 3_600), "data goes on")
        XCTAssertNil(TodayStateLine.nightStillOnStrap(latestNightEndTs: nil, lastHrSampleTs: nil, nowTs: now,
                                                      wakeConfirmed: false, deadlineSeconds: 3 * 3_600))
    }
}
