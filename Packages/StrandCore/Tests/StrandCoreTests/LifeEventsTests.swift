import XCTest
@testable import StrandCore
import StrandAnalytics
import WhoopStore

/// The life events of plan "lebendig" step 4: when each may speak, what it carries, and the light week a "yes" starts.
final class LifeEventsTests: XCTestCase {
    let today = "2026-12-17"

    // MARK: Back on your feet?

    func testAsksOnlyWhileSickAndNotOnTheDayTheStatusWasSet() {
        XCTAssertTrue(LifeEvents.asksBackOnFeet(status: "sick", setDay: "2026-12-16", today: today))
        XCTAssertFalse(LifeEvents.asksBackOnFeet(status: "sick", setDay: today, today: today))
        XCTAssertFalse(LifeEvents.asksBackOnFeet(status: "injured", setDay: "2026-12-10", today: today))
        XCTAssertFalse(LifeEvents.asksBackOnFeet(status: "active", setDay: "2026-12-10", today: today))
    }

    func testTheQuestionIsOneMorningVoiceThatTheMorningTalkDoesNotSilence() {
        let c = LifeEvents.backOnFeetCandidate(day: today)
        XCTAssertEqual(c.id, "backOnFeet.2026-12-17")
        XCTAssertEqual(c.moment, .morning)
        XCTAssertEqual(c.channel, .card)
        let talk = ConversationEntryRow(id: "morningTalk.2026-12-16", kind: "morningTalk", topic: "night",
                                        moment: "morning", channel: "card", day: today, saidAt: 1)
        XCTAssertEqual(ConversationLedger.admit(c, entries: [talk], preferences: .init(), today: today, now: 2), .speak)
        // The dial at "important" still asks it; "quiet" rests it.
        XCTAssertEqual(ConversationLedger.admit(c, entries: [], preferences: .init(level: .important), today: today, now: 2),
                       .speak)
        XCTAssertEqual(ConversationLedger.admit(c, entries: [], preferences: .init(level: .quiet), today: today, now: 2),
                       .silent(.dial))
    }

    func testYesStartsTheLightWeekOnTheDayItWasSaid() {
        // Trained on the 13th, ill from the 14th, back on the 15th: four days off is no break, but the illness
        // still earns the light week.
        let r = TrainingComeback.reading(trainingDays: ["2026-12-13"], today: today, illnessEndedOn: "2026-12-15")
        XCTAssertFalse(r.away)
        XCTAssertEqual(r.returnedOn, "2026-12-15")
        XCTAssertEqual(r.lightUntil, "2026-12-21")
        // Without the answer the same days read as an ordinary week.
        XCTAssertFalse(TrainingComeback.reading(trainingDays: ["2026-12-13"], today: today).lightWeek)
        // The week ends seven days on.
        XCTAssertFalse(TrainingComeback.reading(trainingDays: ["2026-12-13", "2026-12-20"], today: "2026-12-22",
                                                illnessEndedOn: "2026-12-15").lightWeek)
        // Declared away again (ill again) wins over an older answer.
        XCTAssertTrue(TrainingComeback.reading(trainingDays: ["2026-12-13"], today: today, declaredAway: true,
                                               illnessEndedOn: "2026-12-15").away)
        // No training at all yet: the week still starts.
        XCTAssertEqual(TrainingComeback.reading(trainingDays: [], today: today, illnessEndedOn: today).lightUntil,
                       "2026-12-23")
    }

    func testALaterReturnFromABreakKeepsItsOwnWeek() {
        // Away from the 1st to the 9th, back training on the 10th; the illness answer lies before it.
        let r = TrainingComeback.reading(trainingDays: ["2026-11-30", "2026-12-10"], today: "2026-12-12",
                                         illnessEndedOn: "2026-12-08")
        XCTAssertEqual(r.returnedOn, "2026-12-10")
    }

    // MARK: Caught up

    func testCaughtUpNeedsSeveralOverdueNightsAndOnlyAFirstLookRecords() {
        let h = 3_600, d = 86_400
        let lookedAt = 1_766_000_000
        let mark = LifeEvents.Watermark(newestNightEnd: lookedAt - 3 * d, at: lookedAt)
        let nights = [lookedAt - 3 * d, lookedAt - 2 * d, lookedAt - d, lookedAt + d - 8 * h]
        let now = lookedAt + d
        let result = LifeEvents.catchUp(nightEnds: nights, watermark: mark, away: false, nowTs: now, today: today)
        XCTAssertEqual(result.catchUp, .init(day: today, nights: 3))
        XCTAssertEqual(result.watermark, .init(newestNightEnd: lookedAt + d - 8 * h, at: now))
        // Read again with the new mark: nothing new.
        XCTAssertNil(LifeEvents.catchUp(nightEnds: nights, watermark: result.watermark, away: false, nowTs: now + 60,
                                        today: today).catchUp)
        // The first look only records.
        let first = LifeEvents.catchUp(nightEnds: nights, watermark: nil, away: false, nowTs: now, today: today)
        XCTAssertNil(first.catchUp)
        XCTAssertNotNil(first.watermark)
        // One new night is an ordinary morning.
        XCTAssertNil(LifeEvents.catchUp(nightEnds: [lookedAt - 3 * d, lookedAt + 2 * h], watermark: mark, away: false,
                                        nowTs: now, today: today).catchUp)
        // Two new nights that both ended after the last look were never missing: an ordinary pair of syncs.
        let early = LifeEvents.Watermark(newestNightEnd: lookedAt - 3 * d, at: lookedAt - 3 * d + h)
        XCTAssertNil(LifeEvents.catchUp(nightEnds: [lookedAt - 2 * d, lookedAt - d], watermark: early, away: false,
                                        nowTs: now, today: today).catchUp)
        // Away: the state line's welcome carries the arrival.
        XCTAssertNil(LifeEvents.catchUp(nightEnds: nights, watermark: mark, away: true, nowTs: now, today: today).catchUp)
    }

    func testCaughtUpIsATimelineFactSaidOnce() {
        let c = LifeEvents.caughtUpCandidate(.init(day: today, nights: 3))
        XCTAssertEqual(c.id, "caughtUp.2026-12-17")
        XCTAssertEqual(c.channel, .timeline)
        XCTAssertEqual(c.factKey, "nightsArrived.2026-12-17")
    }

    // MARK: The first Charge

    func row(_ day: String, hrv: Double?, recovery: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: 55, avgHrv: hrv, recovery: recovery, strain: nil, exerciseCount: nil)
    }

    func testFirstChargeSaysHowManyOwnNightsItWasMeasuredAgainst() {
        let before = (11...16).map { row("2026-12-\($0)", hrv: 50 + Double($0 % 3), recovery: nil) }
        let todayRow = row(today, hrv: 55, recovery: 64)
        let first = LifeEvents.firstCharge(days: before + [todayRow], todayRow: todayRow, floor: nil, hrvEpoch: 0)
        XCTAssertEqual(first, .init(day: today, pct: 64, baselineNights: 6, floor: nil))
        XCTAssertEqual(LifeEvents.firstChargeCandidate(first!).id, "firstCharge")
        // An earlier scored night: not the first.
        var earlier = before
        earlier[5] = row("2026-12-16", hrv: 52, recovery: 58)
        XCTAssertNil(LifeEvents.firstCharge(days: earlier + [todayRow], todayRow: todayRow, floor: nil, hrvEpoch: 0))
        // A recalibration counts from its floor: an older Charge does not stop the first one after it.
        let recal = LifeEvents.firstCharge(days: earlier + [todayRow], todayRow: todayRow, floor: "2026-12-17", hrvEpoch: 0)
        XCTAssertEqual(recal?.floor, "2026-12-17")
        XCTAssertEqual(recal.map(LifeEvents.firstChargeCandidate)?.id, "firstCharge.2026-12-17")
        // Today unscored: nothing.
        XCTAssertNil(LifeEvents.firstCharge(days: before, todayRow: row(today, hrv: 55, recovery: nil), floor: nil,
                                            hrvEpoch: 0))
    }
}
