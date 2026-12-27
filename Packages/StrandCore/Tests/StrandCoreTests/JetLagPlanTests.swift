import XCTest
@testable import StrandCore
import StrandAnalytics
import WhoopStore

/// The jet-lag plan (Forge wave 2): when a move of the phone's zone is a trip, what the plan says day by day on the
/// destination's clock, and that the card and the one notification ask the conversation ledger.
final class JetLagPlanTests: XCTestCase {
    let today = "2026-12-18"
    let now = 1_766_050_000

    // MARK: Detection

    func testTheFirstLookOnlyRecordsTheZone() {
        let seen = JetLag.observe(JetLag.State(), deviceOffsetMinutes: 60, today: today, now: now)
        XCTAssertNil(seen.detected)
        XCTAssertEqual(seen.state.settledOffsetMinutes, 60)
        XCTAssertNil(seen.state.trip)
    }

    func testASmallMoveIsTakenOverQuietly() {
        // Daylight saving: one hour.
        let seen = JetLag.observe(JetLag.State(settledOffsetMinutes: 60), deviceOffsetMinutes: 120, today: today, now: now)
        XCTAssertNil(seen.detected)
        XCTAssertEqual(seen.state.settledOffsetMinutes, 120)
        // Just under the threshold.
        XCTAssertNil(JetLag.observe(JetLag.State(settledOffsetMinutes: 0), deviceOffsetMinutes: 119, today: today,
                                    now: now).detected)
    }

    func testTwoHoursOrMoreIsATripFromTheLastZone() {
        let seen = JetLag.observe(JetLag.State(settledOffsetMinutes: 60), deviceOffsetMinutes: 540, today: today, now: now)
        let trip = try! XCTUnwrap(seen.detected)
        XCTAssertEqual(trip.homeOffsetMinutes, 60)
        XCTAssertEqual(trip.destinationOffsetMinutes, 540)
        XCTAssertEqual(trip.startDay, today)
        XCTAssertEqual(trip.source, .detected)
        XCTAssertEqual(trip.shiftMinutes, 480)
        XCTAssertEqual(seen.state.trip, trip)
        XCTAssertEqual(seen.state.settledOffsetMinutes, 540)
        // The next look in the same zone detects nothing more.
        XCTAssertNil(JetLag.observe(seen.state, deviceOffsetMinutes: 540, today: today, now: now + 60).detected)
        // Flying home is a trip of its own, the other way.
        let back = try! XCTUnwrap(JetLag.observe(seen.state, deviceOffsetMinutes: 60, today: "2026-12-28",
                                                 now: now + 10 * 86_400).detected)
        XCTAssertEqual(back.shiftMinutes, -480)
    }

    func testTheShiftTakesTheShortWayAroundTheClock() {
        XCTAssertEqual(JetLag.signedDelta(from: -600, to: 780), -60)
        XCTAssertEqual(JetLag.signedDelta(from: 780, to: -600), 60)
        XCTAssertEqual(JetLag.signedDelta(from: 0, to: 720), 720)
        XCTAssertEqual(JetLag.signedDelta(from: 0, to: -720), 720)
        XCTAssertEqual(JetLag.signedDelta(from: 60, to: -300), -360)
    }

    func testAPlannedTripExplainsTheMoveItWasEnteredFor() {
        let planned = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: -300, startDay: "2026-12-17",
                                     now: now - 86_400 * 5)
        let state = JetLag.State(settledOffsetMinutes: 60, trip: planned)
        let seen = JetLag.observe(state, deviceOffsetMinutes: -300, today: today, now: now)
        XCTAssertNil(seen.detected)
        XCTAssertEqual(seen.state.trip?.id, planned.id)
        XCTAssertEqual(seen.state.trip?.body?.usualUntil, now, "nights in the new zone do not become the usual ones")
        XCTAssertEqual(seen.state.trip?.bodyShiftMinutes, -360)
        // A different destination is a trip of its own.
        XCTAssertNotNil(JetLag.observe(state, deviceOffsetMinutes: 540, today: today, now: now).detected)
        // So is the same zone a week after the planned day.
        XCTAssertNotNil(JetLag.observe(state, deviceOffsetMinutes: -300, today: "2026-12-24", now: now).detected)
    }

    // MARK: Back after a short stay

    /// Three days in New York move the body clock about three hours of six. The way back starts there and ends at the
    /// bedtime of before, not at 17:00, where the home nights stand on New York's clock.
    func testTheWayBackFromAShortTripStartsWhereTheBodyClockIs() throws {
        let away = JetLag.observe(JetLag.State(settledOffsetMinutes: 60), deviceOffsetMinutes: -300, today: today, now: now)
        let seen = JetLag.observe(away.state, deviceOffsetMinutes: 60, today: "2026-12-21", now: now + 3 * 86_400)
        let back = try XCTUnwrap(seen.detected)
        XCTAssertEqual(back.shiftMinutes, 360, "the clocks moved six hours")
        XCTAssertEqual(back.bodyShiftMinutes, 180, "the body three")
        XCTAssertEqual(back.body?.usualOffsetMinutes, 60)
        XCTAssertEqual(back.body?.usualUntil, now)
        let plan = JetLag.plan(trip: back, usual: JetLag.UsualWindow(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 14),
                               caffeineLeadMinutes: nil)
        XCTAssertEqual(plan.days.map(\.bedMinute), [60, 0, 23 * 60])
        XCTAssertEqual(plan.direction, .earlier)
    }

    func testALongStayMakesTheNewZoneTheUsualOne() throws {
        let away = JetLag.observe(JetLag.State(settledOffsetMinutes: 60), deviceOffsetMinutes: -300, today: "2026-12-01", now: now)
        let nineDays = try XCTUnwrap(JetLag.observe(away.state, deviceOffsetMinutes: 60, today: "2026-12-10", now: now).detected)
        XCTAssertEqual(nineDays.bodyShiftMinutes, 360, "the body had arrived")
        XCTAssertEqual(nineDays.body?.usualOffsetMinutes, 60, "but most of the last nights are from before")
        let weeks = try XCTUnwrap(JetLag.observe(away.state, deviceOffsetMinutes: 60, today: "2026-12-15", now: now).detected)
        XCTAssertNil(weeks.body)
        XCTAssertEqual(weeks.bodyShiftMinutes, 360)
    }

    func testATripOnwardCountsFromTheBodyClockToo() throws {
        let away = JetLag.observe(JetLag.State(settledOffsetMinutes: 60), deviceOffsetMinutes: -300, today: today, now: now)
        // Two days later on to Los Angeles: nine hours from home, two of them done.
        let on = try XCTUnwrap(JetLag.observe(away.state, deviceOffsetMinutes: -480, today: "2026-12-20", now: now).detected)
        XCTAssertEqual(on.shiftMinutes, -180)
        XCTAssertEqual(on.bodyShiftMinutes, -420)
    }

    func testHomeAgainOnTheSameDayNeedsNoPlanAndNoNotification() async throws {
        let store = try await WhoopStore.inMemory()
        let book = JetLagBook(store: store)
        _ = await book.observe(deviceOffsetMinutes: 60, today: today, now: now)
        _ = await book.observe(deviceOffsetMinutes: -300, today: today, now: now)
        await book.removeTrip()
        let seen = await book.observe(deviceOffsetMinutes: 60, today: today, now: now + 40_000)
        let back = try XCTUnwrap(seen, "the clocks moved, also with the way out removed")
        XCTAssertEqual(back.bodyShiftMinutes, 0)
        let notifies = await book.mayNotify(back, today: today, now: now + 40_000)
        XCTAssertFalse(notifies)
        XCTAssertTrue(JetLag.plan(trip: back, usual: JetLag.UsualWindow(bedMinute: 1_380, wakeMinute: 420, nights: 14),
                                  caffeineLeadMinutes: nil).days.isEmpty)
    }

    func testAWayBackEnteredAheadKnowsTheShortStay() async throws {
        let store = try await WhoopStore.inMemory()
        let book = JetLagBook(store: store)
        _ = await book.observe(deviceOffsetMinutes: 60, today: today, now: now)
        _ = await book.observe(deviceOffsetMinutes: -300, today: today, now: now)
        let back = await book.planTrip(homeOffsetMinutes: -300, destinationOffsetMinutes: 60, startDay: "2026-12-22", now: now + 86_400)
        XCTAssertEqual(back.bodyShiftMinutes, 240)
        XCTAssertEqual(back.body?.usualUntil, now)
    }

    // MARK: The usual window

    func testTheUsualWindowIsReadOnTheHomeClockWithItsNightCount() {
        // Five nights 22:30 to 06:30 at UTC+1, i.e. 21:30 to 05:30 UTC.
        let base = 1_765_756_200 // 2026-12-14 23:10 UTC
        let midnight = base - base % 86_400
        let nights = (0..<5).map { i -> (start: Int, end: Int) in
            let start = midnight + i * 86_400 + 21 * 3_600 + 1_800
            return (start: start, end: start + 8 * 3_600)
        }
        let usual = JetLag.usualWindow(nights: nights, endingBy: midnight + 6 * 86_400, homeOffsetMinutes: 60)
        XCTAssertEqual(usual.bedMinute, 22 * 60 + 30)
        XCTAssertEqual(usual.wakeMinute, 6 * 60 + 30)
        XCTAssertEqual(usual.nights, 5)
    }

    func testTooFewNightsFallBackToTheStandardWindowAndSaySo() {
        let usual = JetLag.usualWindow(nights: [(start: 0, end: 8 * 3_600)], endingBy: 86_400, homeOffsetMinutes: 0)
        XCTAssertEqual(usual, JetLag.UsualWindow(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 0))
    }

    // MARK: The plan

    func testEastwardStepsEarlierEachDayUntilTheUsualWindowOnLocalTime() {
        // Home UTC+1, usual 23:00 to 07:00; three hours east.
        let trip = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: 240, startDay: today, now: now)
        let plan = JetLag.plan(trip: trip, usual: .init(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 14),
                               caffeineLeadMinutes: 660)
        XCTAssertEqual(plan.direction, .earlier)
        XCTAssertEqual(plan.days.map(\.day), ["2026-12-18", "2026-12-19", "2026-12-20"])
        // On local time the body starts two hours late on the travel day and lands on 23:00.
        XCTAssertEqual(plan.days.map(\.bedMinute), [1 * 60, 0, 23 * 60])
        XCTAssertEqual(plan.days.map(\.wakeMinute), [9 * 60, 8 * 60, 7 * 60])
        // Light after waking, dim the two hours before bed.
        let first = plan.days[0]
        XCTAssertEqual(first.lightStartMinute, 9 * 60)
        XCTAssertEqual(first.lightEndMinute, 11 * 60)
        XCTAssertEqual(first.dimStartMinute, 23 * 60)
        XCTAssertEqual(first.dimEndMinute, 1 * 60)
        // The caffeine model's lead before bed.
        XCTAssertEqual(first.caffeineCutoffMinute, 14 * 60)
        XCTAssertEqual(plan.endDay, "2026-12-20")
    }

    func testWestwardStepsLaterWithEveningLightAndQuietMornings() {
        // Home UTC+1, usual 23:00 to 07:00; six hours west.
        let trip = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: -300, startDay: today, now: now)
        let plan = JetLag.plan(trip: trip, usual: .init(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 10),
                               caffeineLeadMinutes: nil)
        XCTAssertEqual(plan.direction, .later)
        XCTAssertEqual(plan.days.count, 6)
        // Local time: the body wants bed at 17:00 on arrival and is moved an hour later each day.
        XCTAssertEqual(plan.days.map(\.bedMinute), [18, 19, 20, 21, 22, 23].map { $0 * 60 })
        let first = plan.days[0]
        XCTAssertEqual(first.lightStartMinute, 15 * 60)
        XCTAssertEqual(first.lightEndMinute, 17 * 60)
        XCTAssertEqual(first.dimStartMinute, first.wakeMinute)
        XCTAssertEqual(first.dimEndMinute, first.wakeMinute + 120)
        XCTAssertNil(first.caffeineCutoffMinute)
        XCTAssertEqual(plan.days.last?.wakeMinute, 7 * 60)
    }

    func testAnHalfHourShiftNeedsNoPlan() {
        let trip = JetLag.planned(homeOffsetMinutes: 330, destinationOffsetMinutes: 300, startDay: today, now: now)
        let plan = JetLag.plan(trip: trip, usual: .init(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 3),
                               caffeineLeadMinutes: nil)
        XCTAssertEqual(plan.direction, .none)
        XCTAssertTrue(plan.days.isEmpty)
        XCTAssertNil(JetLag.card(plan: plan, today: today))
    }

    // MARK: Today

    func testTheCardShowsTheDayOfThePlanAndNotWhenDeclined() {
        var trip = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: 240, startDay: today, now: now)
        let usual = JetLag.UsualWindow(bedMinute: 23 * 60, wakeMinute: 7 * 60, nights: 14)
        let plan = JetLag.plan(trip: trip, usual: usual, caffeineLeadMinutes: nil)
        XCTAssertEqual(JetLag.card(plan: plan, today: "2026-12-19")?.day.index, 2)
        XCTAssertNil(JetLag.card(plan: plan, today: "2026-12-17"))
        XCTAssertNil(JetLag.card(plan: plan, today: "2026-12-21"))
        trip.declined = true
        XCTAssertNil(JetLag.card(plan: JetLag.plan(trip: trip, usual: usual, caffeineLeadMinutes: nil), today: today))
    }

    func testTheCardIsATaskTheDialAtImportantStillLetsThroughAndQuietRests() {
        let trip = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: 240, startDay: today, now: now)
        let c = JetLag.cardCandidate(trip)
        XCTAssertEqual(c.channel, .card)
        XCTAssertEqual(ConversationLedger.admit(c, entries: [], preferences: .init(level: .important), today: today,
                                                now: now), .speak)
        XCTAssertEqual(ConversationLedger.admit(c, entries: [], preferences: .init(level: .quiet), today: today, now: now),
                       .silent(.dial))
        // The notification is a sleep notice at the progress stage: "important only" holds it.
        let push = JetLag.pushCandidate(trip)
        XCTAssertEqual(push.kind, NotificationVoice.sleepNotices.rawValue)
        XCTAssertEqual(push.channel, .push)
        XCTAssertEqual(ConversationLedger.admit(push, entries: [], preferences: .init(level: .important), today: today,
                                                now: now), .silent(.dial))
        XCTAssertEqual(ConversationLedger.admit(push, entries: [], preferences: .init(), today: today, now: now), .speak)
    }

    // MARK: The store

    func testTheStateRoundTripsThroughTheConversationPreferences() async throws {
        let store = try await WhoopStore.inMemory()
        let book = JetLagBook(store: store)
        let firstLook = await book.observe(deviceOffsetMinutes: 60, today: "2026-12-17", now: now - 86_400)
        XCTAssertNil(firstLook)
        let detected = await book.observe(deviceOffsetMinutes: 540, today: today, now: now)
        let trip = try XCTUnwrap(detected)
        let stored = await book.state()
        XCTAssertEqual(stored.trip, trip)
        XCTAssertEqual(stored.settledOffsetMinutes, 540)
        // The ledger's own preferences are untouched by the key.
        let prefs = ConversationLedger.Preferences(stored: try await store.conversationPreferences())
        XCTAssertEqual(prefs, ConversationLedger.Preferences())
    }

    func testOneNotificationPerTripAndNoneOnceTheCardSpoke() async throws {
        let store = try await WhoopStore.inMemory()
        let book = JetLagBook(store: store)
        let trip = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: 540, startDay: today, now: now)
        let first = await book.mayNotify(trip, today: today, now: now)
        XCTAssertTrue(first)
        let again = await book.mayNotify(trip, today: today, now: now + 60)
        XCTAssertFalse(again)
        // A second trip whose card already spoke inside the app gets no notification.
        let other = JetLag.planned(homeOffsetMinutes: 540, destinationOffsetMinutes: 60, startDay: "2026-12-28", now: now)
        await ConversationLedger.Book(store: store).ask(JetLag.cardCandidate(other), today: "2026-12-28", now: now)
        let afterCard = await book.mayNotify(other, today: "2026-12-28", now: now + 60)
        XCTAssertFalse(afterCard)
    }

    func testDecliningPutsTheCardAwayForThisTrip() async throws {
        let store = try await WhoopStore.inMemory()
        let book = JetLagBook(store: store)
        let trip = await book.planTrip(homeOffsetMinutes: 60, destinationOffsetMinutes: 240, startDay: today, now: now)
        let ledger = ConversationLedger.Book(store: store)
        let said = await ledger.ask(JetLag.cardCandidate(trip), today: today, now: now)
        XCTAssertEqual(said, .speak)
        await book.decline(now: now + 10)
        let declined = await book.state().trip
        XCTAssertEqual(declined?.declined, true)
        let again = await ledger.peek(JetLag.cardCandidate(trip), today: today, now: now + 20)
        XCTAssertEqual(again, .silent(.putAway))
        let notify = await book.mayNotify(try XCTUnwrap(declined), today: today, now: now + 30)
        XCTAssertFalse(notify)
        await book.removeTrip()
        let removed = await book.state().trip
        XCTAssertNil(removed)
    }
}
