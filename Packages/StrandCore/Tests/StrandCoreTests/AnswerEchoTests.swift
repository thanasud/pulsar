import XCTest
import WhoopStore
@testable import StrandCore

/// Wave 3 (W3-B): where an answer is named beside the figure it fed, and the before and after of a corrected night.
final class AnswerEchoTests: XCTestCase {
    // MARK: - The answer beside the figure

    func dayOf(_ ts: Int) -> String {
        ts < 1_000 ? "2026-12-05" : ts < 2_000 ? "2026-12-12" : "2026-12-16"
    }

    func testARatingFeedsTheSessionLoadOnlyWhenItsSessionIsInTheWindow() {
        let old = AnswerEffects.Effect(id: "workoutMoment.500", place: .trainingLoad, answer: 6, answeredDay: "2026-12-16")
        let recent = AnswerEffects.Effect(id: "workoutMoment.2500", place: .trainingLoad, answer: 8,
                                          answeredDay: "2026-12-16")
        XCTAssertEqual(old.sessionStart, 500)
        // A session rated yesterday but trained twelve days ago is not in this week's load.
        XCTAssertNil(AnswerEffects.feeding(.trainingLoad, effects: [old], sinceDay: "2026-12-11", dayOf: dayOf))
        XCTAssertEqual(AnswerEffects.feeding(.trainingLoad, effects: [old, recent], sinceDay: "2026-12-11",
                                             dayOf: dayOf), recent)
    }

    func testAMorningAnswerFeedsOnlyTheSleepComparison() {
        let morning = AnswerEffects.Effect(id: "morningTalk.2026-12-16", place: .sleepComparison, answer: 2,
                                           answeredDay: "2026-12-16")
        XCTAssertNil(morning.sessionStart)
        XCTAssertNil(AnswerEffects.feeding(.trainingLoad, effects: [morning], sinceDay: "2026-12-11", dayOf: dayOf))
        XCTAssertEqual(AnswerEffects.feeding(.sleepComparison, effects: [morning], dayOf: dayOf), morning)
    }

    // MARK: - Before and after a correction

    func testOnlyAScoreThatMovedIsSaid() {
        typealias E = SleepCorrectionEcho
        XCTAssertEqual(E.changes(before: .init(rest: 71.2, charge: 55), now: .init(rest: 78.4, charge: 55.3)),
                       [E.Change(score: .rest, before: 71, after: 78)])
        XCTAssertEqual(E.changes(before: .init(rest: 71, charge: 40), now: .init(rest: 70, charge: 44)).map(\.score),
                       [.rest, .charge])
        // A score the night had on one side only says nothing: there is no "instead of".
        XCTAssertEqual(E.changes(before: .init(rest: nil, charge: 40), now: .init(rest: 70, charge: nil)), [])
    }

    func testTheFirstCorrectionsFiguresAreSaidOnceAfterTheNightWasScoredAgain() async throws {
        typealias E = SleepCorrectionEcho
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "A", registeredWhoopIds: ["A"])
        let computed = try XCTUnwrap(reader.computedReadIds.first)
        let day = "2026-12-16"
        func score(rest: Double, charge: Double) async throws {
            _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: "sleep_performance", value: rest),
                                                    MetricPoint(day: day, key: "recovery", value: charge)],
                                                   deviceId: computed)
        }
        try await score(rest: 71, charge: 50)
        let first = await E.capture(reader: reader, days: [day])
        XCTAssertEqual(first[day], E.Scores(rest: 71, charge: 50))
        await E.hold(first, store: store, now: 1_000)
        // Not scored again yet: nothing to say, and the figures wait.
        var said = await E.pending(reader: reader, day: day, now: 1_100)
        XCTAssertEqual(said, [])
        // A second correction before the line was said keeps the first one's figures.
        try await score(rest: 74, charge: 50)
        await E.hold(await E.capture(reader: reader, days: [day]), store: store, now: 1_200)
        try await score(rest: 78, charge: 52)
        said = await E.pending(reader: reader, day: day, now: 1_300)
        XCTAssertEqual(said, [E.Change(score: .rest, before: 71, after: 78), E.Change(score: .charge, before: 50, after: 52)])
        await E.settle(store: store, day: day)
        said = await E.pending(reader: reader, day: day, now: 1_400)
        XCTAssertEqual(said, [])
    }

    func testAnUnsaidCorrectionGoesQuietlyAfterTwoDays() async throws {
        typealias E = SleepCorrectionEcho
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "A", registeredWhoopIds: ["A"])
        let day = "2026-12-16"
        await E.hold([day: E.Scores(rest: 60, charge: nil)], store: store, now: 0)
        let said = await E.pending(reader: reader, day: day, now: E.keepSeconds + 1)
        XCTAssertEqual(said, [])
        let prefs = try await store.conversationPreferences()
        XCTAssertEqual(prefs, [:])
    }
}
