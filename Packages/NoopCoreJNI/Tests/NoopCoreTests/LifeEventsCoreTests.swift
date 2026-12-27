import XCTest
@testable import NoopCore
import StrandAnalytics
import StrandCore
import WhoopStore

/// The life events and Today's state line as both phones read them (plan "lebendig", steps 2.6 and 4): the shared
/// words, the answer that ends the sick status, and the shape of `today.stateLine`.
final class LifeEventsCoreTests: XCTestCase {
    func defaults() -> UserDefaults { UserDefaults(suiteName: "life-core-\(UUID().uuidString)")! }

    func testBackOnFeetAsksWhileIllAndYesEndsTheStatusAndStartsTheLightWeek() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let d = defaults()
        let now = Date()
        let today = StoreReader.localDayKey(now)
        ActivityStatusStore.save(ActivityStatus(state: .sick, validUntil: nil, setAt: now.addingTimeInterval(-2 * 86_400)),
                                 to: d)
        let rows = await LifeEventsText.messages(reader: reader, now: now, defaults: d)
        let ask = try XCTUnwrap(rows.first { $0.kind == .backOnFeet })
        XCTAssertEqual(ask.answers.map(\.value), [1, 2])
        XCTAssertEqual(ask.answerKey, today)
        XCTAssertNil(ask.answered)

        // Not yet: the status holds, the row says the question returns.
        let notYet = await LifeEventsText.answer(store: store, kind: .backOnFeet, key: today, value: 2, now: now, defaults: d)
        XCTAssertTrue(notYet)
        XCTAssertEqual(ActivityStatusStore.load(from: d, now: now).state, .sick)
        XCTAssertNil(IllnessComeback.endedOn(d))
        let waiting = await LifeEventsText.messages(reader: reader, now: now, defaults: d)
        XCTAssertEqual(waiting.first { $0.kind == .backOnFeet }?.answered, 2)

        // Yes: the status ends, the light week starts today, the row stays for the day with what happens next.
        let yes = await LifeEventsText.answer(store: store, kind: .backOnFeet, key: today, value: 1, now: now, defaults: d)
        XCTAssertTrue(yes)
        XCTAssertEqual(ActivityStatusStore.load(from: d, now: now).state, .active)
        XCTAssertEqual(IllnessComeback.endedOn(d), today)
        let afterRows = await LifeEventsText.messages(reader: reader, now: now, defaults: d)
        let after = try XCTUnwrap(afterRows.first { $0.kind == .backOnFeet })
        XCTAssertEqual(after.answered, 1)
        XCTAssertEqual(after.detail, LifeEventsText.backOnFeetDetail(1))
        XCTAssertEqual(LivelyMomentsText.answering(ask, value: 1).detail, LifeEventsText.backOnFeetDetail(1))
        // Not a life event: not handled.
        let other = await LifeEventsText.answer(store: store, kind: .morningTalk, key: today, value: 1, defaults: d)
        XCTAssertFalse(other)
    }

    func testNoQuestionOnTheDayTheStatusWasSetOrForAnInjury() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let d = defaults()
        let now = Date()
        ActivityStatusStore.save(ActivityStatus(state: .sick, validUntil: nil, setAt: now), to: d)
        let sameDay = await LifeEventsText.messages(reader: reader, now: now, defaults: d)
        XCTAssertNil(sameDay.first { $0.kind == .backOnFeet })
        ActivityStatusStore.save(ActivityStatus(state: .injured, validUntil: nil, setAt: now.addingTimeInterval(-3 * 86_400)),
                                 to: d)
        let injured = await LifeEventsText.messages(reader: reader, now: now, defaults: d)
        XCTAssertNil(injured.first { $0.kind == .backOnFeet })
    }

    func testStateLineWordsComeFromTheSourcesThatWordEachFact() {
        let now = Date()
        let wake = Int(now.timeIntervalSince1970) - 3_600
        let reading = UnsettledNightReadout.reading(wakeTs: wake, fetching: true)
        XCTAssertEqual(TodayStateLineText.words(.nightPending(wakeTs: wake, fetching: true), now: now),
                       "\(reading.headline) · \(reading.line)")
        XCTAssertEqual(TodayStateLineText.words(.carried(day: "2026-12-16", anchorDay: "2026-12-17"), chargeName: "Charge"),
                       "Charge · " + CarriedRecovery.caption(priorDayKey: "2026-12-16", todayKey: "2026-12-17"))
        XCTAssertTrue(TodayStateLineText.words(.carried(day: "2026-12-01", anchorDay: "2026-12-17"))
            .contains(CarriedRecovery.caption(priorDayKey: "2026-12-01", todayKey: "2026-12-17")))
        XCTAssertEqual(TodayStateLineText.words(.unwell(injured: false)), "Resting while you're ill. Forge keeps today light.")
        XCTAssertTrue(TodayStateLineText.words(.welcomeBack(nights: 3, awayDays: 4)).contains("3 nights"))
        XCTAssertEqual(TodayStateLineText.words(.welcomeBack(nights: 0, awayDays: 4)), "Welcome back.")
        let silent = TodayStateLineText.words(.strapSilent(since: wake), now: now)
        XCTAssertTrue(silent.contains(UnsettledNightReadout.timeString(wake)), silent)
    }

    func testTheLineReadsTheStatusAndRollsTheVisitLog() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let d = defaults()
        let now = Date()
        let facts = StrapLinkFacts(hasStrap: false, connected: false, connectedSince: nil, handshakeOff: false,
                                   pairingRefused: false)
        let ordinary = await TodayStateLineText.line(reader: reader, deviceId: "my-whoop", facts: facts, nightPending: nil,
                                                     carried: nil, now: now, defaults: d)
        XCTAssertNil(ordinary)
        XCTAssertEqual(TodayStateLine.OpenLog.load(d).lastDay, LogicalDay.key(now))
        ActivityStatusStore.save(ActivityStatus(state: .sick, validUntil: nil, setAt: now), to: d)
        let ill = await TodayStateLineText.line(reader: reader, deviceId: "my-whoop", facts: facts, nightPending: nil,
                                                carried: ("2026-12-16", "2026-12-17"), now: now, defaults: d)
        XCTAssertEqual(ill, TodayStateLineText.words(.unwell(injured: false)) + "\n"
                       + TodayStateLineText.words(.carried(day: "2026-12-16", anchorDay: "2026-12-17")),
                       "a carried Charge keeps its stamp under a state that leads")
        // Back after days away, with nothing stored meanwhile.
        ActivityStatusStore.save(.active, to: d)
        TodayStateLine.OpenLog(lastDay: ConversationLedger.day(LogicalDay.key(now), minus: 4)).save(d)
        let back = await TodayStateLineText.line(reader: reader, deviceId: "my-whoop", facts: facts, nightPending: nil,
                                                 carried: nil, now: now, defaults: d)
        XCTAssertEqual(back, "Welcome back.")
    }

    func testMissingNightSharesTheCarriedScoreStamp() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let facts = StrapLinkFacts(hasStrap: false, connected: false, connectedSince: nil, handshakeOff: false,
                                   pairingRefused: false)
        let day = "2026-12-16", anchor = "2026-12-17"
        let carried = (day: day, anchorDay: anchor)
        let stamp = TodayStateLineText.words(.carried(day: day, anchorDay: anchor))
        let missing = TodayStateLine.RingsEmpty.nightsMissing(lastNight: day)
        let shared = await TodayStateLineText.line(reader: reader, deviceId: "my-whoop", facts: facts,
                                                  nightPending: nil, carried: carried, ringsEmpty: missing,
                                                  defaults: defaults())
        XCTAssertEqual(shared, "Last night is missing\n" + stamp)
        let separate = await TodayStateLineText.line(reader: reader, deviceId: "my-whoop", facts: facts,
                                                    nightPending: nil, carried: nil, ringsEmpty: missing,
                                                    defaults: defaults())
        XCTAssertEqual(separate, TodayStateLineText.words(.ringsEmpty(missing)))
        XCTAssertEqual(TrainingGuidanceText.basisLine(nights: 8, lastNight: .carried(day: day, anchorDay: anchor)),
                       "Based on 8 nights.")
    }

    func testTheOpReadsTheCoreItselfWithoutAStrap() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let json = await CoreTodayState.run(["hasStrap": false, "connected": false, "fetching": false,
                                             "chargeName": "Charge", "hrvEpoch": 0, "recoveryEpoch": 0], reader: reader)
        // An empty store: no night, no carried Charge, no strap. Whatever the visit log says, the answer is one object.
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertTrue(object.isEmpty || object["line"] is String, json)
        let pending = await CoreTodayState.nightPending(reader: reader, fetching: false, now: Date())
        XCTAssertNil(pending, "no night stored, nothing pending")
    }

    func testTheOpAnswersOneLineOrNull() {
        XCTAssertEqual(CoreRead.json(CoreTodayState.Out(line: "Welcome back.")), #"{"line":"Welcome back."}"#)
        XCTAssertEqual(CoreRead.json(CoreTodayState.Out(line: nil)), "{}")
    }
}
