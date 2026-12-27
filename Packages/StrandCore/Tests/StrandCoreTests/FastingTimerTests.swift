import XCTest
@testable import StrandCore
import WhoopStore

/// The fasting timer (Forge wave 2): one clock at a time, the time left only with a chosen length, a slip of the
/// finger is not kept, a meal during a fast asks once, and the timeline line names the length as "16 h 10".
final class FastingTimerTests: XCTestCase {
    private let start = 1_766_000_000

    func testTheDurationReadsAsHoursAndTwoDigitMinutes() {
        XCTAssertEqual(FastingTimer.durationText(seconds: 16 * 3600 + 10 * 60 + 59), "16 h 10")
        XCTAssertEqual(FastingTimer.durationText(seconds: 45 * 60), "0 h 45")
        XCTAssertEqual(FastingTimer.durationText(seconds: 5 * 3600 + 5 * 60), "5 h 05")
        XCTAssertEqual(FastingTimer.durationText(seconds: -10), "0 h 00")
    }

    func testTimeLeftOnlyWithALengthAndZeroOnceReached() {
        let plain = FastingWindow(id: "a", startTs: start, createdTs: start)
        let s = FastingTimer.status(plain, now: start + 3600)
        XCTAssertEqual(s.elapsedSeconds, 3600)
        XCTAssertNil(s.remainingSeconds)
        XCTAssertNil(s.remainingText)
        XCTAssertFalse(s.targetReached)

        let aimed = FastingWindow(id: "b", startTs: start, targetMinutes: 16 * 60, createdTs: start)
        let early = FastingTimer.status(aimed, now: start + 12 * 3600)
        XCTAssertEqual(early.remainingSeconds, 4 * 3600)
        XCTAssertEqual(early.remainingText, "4 h 00")
        XCTAssertEqual(early.targetEndTs, start + 16 * 3600)
        let late = FastingTimer.status(aimed, now: start + 17 * 3600)
        XCTAssertEqual(late.remainingSeconds, 0)
        XCTAssertTrue(late.targetReached)
        XCTAssertNil(late.remainingText)
        XCTAssertEqual(late.elapsedText, "17 h 00")
    }

    func testOneClockAtATime() async throws {
        let store = try await WhoopStore.inMemory()
        let first = try await FastingTimer.start(store: store, now: start, targetMinutes: 960)
        let again = try await FastingTimer.start(store: store, now: start + 100, targetMinutes: nil)
        XCTAssertEqual(first, again)
        let changed = try await FastingTimer.setTarget(store: store, minutes: 18 * 60)
        XCTAssertEqual(changed?.targetMinutes, 1080)
        let last = await FastingTimer.lastTargetMinutes(store: store)
        XCTAssertEqual(last, 1080)
    }

    func testStoppingKeepsTheFastAndASlipIsDropped() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        let slip = try await FastingTimer.stop(store: store, at: start + 30)
        XCTAssertEqual(slip, .dropped)
        let running = try await store.runningFast()
        let latest = try await store.latestFast()
        XCTAssertNil(running)
        XCTAssertNil(latest)
        let nothing = try await FastingTimer.stop(store: store, at: start + 30)
        XCTAssertEqual(nothing, .none)

        try await FastingTimer.start(store: store, now: start, targetMinutes: 960)
        guard case .kept(let kept) = try await FastingTimer.stop(store: store, at: start + 16 * 3600 + 600) else {
            return XCTFail("kept")
        }
        XCTAssertEqual(FastingTimer.line(kept)?.durationText, "16 h 10")
        let ended = await FastingTimer.ended(store: store, now: start + 17 * 3600, days: 2)
        XCTAssertEqual(ended.map(\.id), [kept.id])
        let deleted = await FastingTimer.delete(store: store, id: kept.id)
        XCTAssertTrue(deleted)
        let after = await FastingTimer.ended(store: store, now: start + 17 * 3600, days: 2)
        XCTAssertTrue(after.isEmpty)
    }

    func testAMealDuringAFastAsksOnceAndEndsItWhenEaten() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        // A meal from before the fast asks nothing.
        await FastingTimer.noteMeal(store: store, loggedAt: [start - 600], now: start + 3600)
        let before = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(before)
        // A meal during it asks.
        await FastingTimer.noteMeal(store: store, loggedAt: [start + 14 * 3600, start + 14 * 3600 + 60],
                                    now: start + 14 * 3600 + 120)
        let pending = await FastingTimer.pendingQuestion(store: store)
        XCTAssertEqual(pending?.mealAt, start + 14 * 3600)
        // Ending it ends at the meal, not at the answer.
        guard case .kept(let ended) = try await FastingTimer.answer(store: store, endFast: true, now: start + 15 * 3600) else {
            return XCTFail("ended")
        }
        XCTAssertEqual(ended.endTs, start + 14 * 3600)
        let after = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(after)
    }

    func testKeepingTheFastIsNotAskedAgain() async throws {
        let store = try await WhoopStore.inMemory()
        try await FastingTimer.start(store: store, now: start, targetMinutes: nil)
        await FastingTimer.noteMeal(store: store, loggedAt: [start + 3600], now: start + 3600)
        guard case .kept(let kept) = try await FastingTimer.answer(store: store, endFast: false, now: start + 3700) else {
            return XCTFail("kept")
        }
        XCTAssertNil(kept.endTs)
        XCTAssertTrue(kept.endAsked)
        await FastingTimer.noteMeal(store: store, loggedAt: [start + 7200], now: start + 7200)
        let pending = await FastingTimer.pendingQuestion(store: store)
        XCTAssertNil(pending)
        let running = try await store.runningFast()
        XCTAssertNotNil(running)
    }

    func testSavingFoodNotesTheMeal() async throws {
        let store = try await WhoopStore.inMemory()
        let now = Int(Date().timeIntervalSince1970)
        try await FastingTimer.start(store: store, now: now - 3600, targetMinutes: nil)
        let entry = FoodLogEntry(id: "e", loggedAt: now - 60, day: StoreReader.localDayKey(Date()), meal: "lunch",
                                 foodId: nil, name: "Soup", grams: nil, per100g: nil,
                                 totals: NutrientAmounts([.energyKcal: 200]).stored, origin: .quick,
                                 createdAt: now, updatedAt: now)
        let saved = await FoodLog.save(store: store, [entry])
        XCTAssertTrue(saved)
        let pending = await FastingTimer.pendingQuestion(store: store)
        XCTAssertEqual(pending?.mealAt, now - 60)
    }

    func testAFastIsNotAVoiceTheDialSilences() {
        XCTAssertTrue(NotificationExemption.allCases.contains(.fastingTimer))
        XCTAssertFalse(UndoDelete.needsConfirmation(.fast, count: 1))
    }
}
