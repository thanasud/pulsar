import XCTest
@testable import StrandCore
import WhoopStore

/// What a tap shows at once is what the page reads back after the write.
final class JournalPageChangeTests: XCTestCase {

    private let today = "2026-12-07"
    private let yesterday = "2026-12-06"
    private typealias Shown = (page: JournalBook.DayPage, intakes: [String: [JournalBook.Intake]])

    private func store(asking ids: String...) async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.upsertJournalBehaviourSettings(ids.map { JournalBehaviourSetting(id: $0, active: true, updatedTs: 1) })
        return store
    }

    private func read(_ store: WhoopStore, day: String? = nil) async throws -> Shown {
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let page = await JournalBook.dayPage(reader: reader, day: day ?? today, today: today, languageTag: "en")
        return (page, try await JournalBook.intakes(store: store, day: day ?? today))
    }

    private func row(_ shown: Shown, _ id: String) -> JournalBook.Row? { shown.page.rows.first { $0.id == id } }

    /// Applies `change` on the page as read, stores it, and expects the page read back to be the same.
    @discardableResult
    private func check(_ change: JournalBook.PageChange, _ store: WhoopStore, remembered: [String: JournalBook.Row] = [:],
                       file: StaticString = #filePath, line: UInt = #line) async throws -> Shown {
        let before = try await read(store)
        let shown = JournalBook.applying(change, to: before.page, intakes: before.intakes, remembered: remembered)
        try await JournalBook.write(change, store: store, page: before.page)
        let after = try await read(store)
        XCTAssertEqual(shown.page, after.page, file: file, line: line)
        XCTAssertEqual(shown.intakes, after.intakes, file: file, line: line)
        return shown
    }

    func testAnswersMatchThePageReadBack() async throws {
        let store = try await store(asking: "magnesium", "sauna", "caffeine")
        var shown = try await check(.answer(id: "magnesium", yes: true, amount: 300, unit: "mg", minuteOfDay: 21 * 60), store)
        XCTAssertEqual(row(shown, "magnesium")?.amount, 300)
        XCTAssertEqual(shown.page.answered, 1)
        shown = try await check(.answer(id: "magnesium", yes: false, amount: 300, unit: "mg", minuteOfDay: 60), store)
        XCTAssertEqual(row(shown, "magnesium")?.answer, false)
        XCTAssertNil(row(shown, "magnesium")?.amount, "a no carries no amount")
        shown = try await check(.answer(id: "sauna", yes: true, minuteOfDay: 18 * 60, durationMinutes: 20), store)
        XCTAssertEqual(row(shown, "sauna")?.durationMinutes, 20)
        shown = try await check(.answer(id: "sauna", yes: true, durationMinutes: 20), store)
        XCTAssertNil(row(shown, "sauna")?.durationMinutes, "minutes without a start are not stored")
        shown = try await check(.answer(id: "caffeine", yes: true, unit: "mg"), store)
        XCTAssertNil(row(shown, "caffeine")?.unit, "no unit without an amount")
        try await check(.answer(id: "caffeine", yes: true, amount: 80, unit: "mg", minuteOfDay: 24 * 60 + 30), store)
    }

    func testAStepMatchesAndHasNoYes() async throws {
        let store = try await store(asking: "sleep_quality_felt")
        var shown = try await check(.scale(id: "mood", step: 4), store)
        XCTAssertNil(row(shown, "mood")?.answer)
        XCTAssertEqual(row(shown, "mood")?.scale, 4)
        shown = try await check(.scale(id: "mood", step: 2), store)
        try await check(.scale(id: "sleep_quality_felt", step: 5), store)
        shown = try await check(.clear(id: "mood"), store)
        XCTAssertEqual(row(shown, "mood")?.state, "open")
    }

    func testIntakesAddChangeAndLeaveOneByOne() async throws {
        let store = try await store(asking: "magnesium")
        try await check(.addIntake(id: "magnesium", amount: 300, unit: "mg", minuteOfDay: 21 * 60, event: "a"), store)
        var shown = try await check(.addIntake(id: "magnesium", amount: 200, unit: "mg", minuteOfDay: 8 * 60, event: "b"), store)
        XCTAssertEqual(shown.intakes["magnesium"]?.map(\.id), ["b", "a"], "in the order of the day")
        XCTAssertEqual(row(shown, "magnesium")?.amount, 500)
        XCTAssertEqual(row(shown, "magnesium")?.count, 2)
        shown = try await check(.updateIntake(id: "magnesium", event: "b", amount: 100, unit: "mg", minuteOfDay: nil,
                                              durationMinutes: nil), store)
        XCTAssertEqual(row(shown, "magnesium")?.amount, 400)
        try await check(.removeIntake(id: "magnesium", event: "a"), store)
        shown = try await check(.removeIntake(id: "magnesium", event: "b"), store)
        XCTAssertEqual(row(shown, "magnesium")?.state, "open")
        XCTAssertNil(shown.intakes["magnesium"])
    }

    func testConfirmAllAndRestNoMatchAndLeaveTheFeelings() async throws {
        let store = try await store(asking: "magnesium", "single", "sauna", "sleep_quality_felt", "alcohol")
        try await JournalBook.updateSetting(store: store, id: "alcohol") { $0.autoMissingIsNo = true }
        try await JournalBook.answer(store: store, day: yesterday, id: "magnesium", answer: true, amount: 300, unit: "mg",
                                     minuteOfDay: 21 * 60)
        try await JournalBook.answer(store: store, day: yesterday, id: "single", answer: false)
        var shown = try await read(store)
        XCTAssertEqual(row(shown, "alcohol")?.basis, "usual")
        shown = try await check(.confirmAll(batch: "tap"), store)
        XCTAssertEqual(row(shown, "magnesium")?.basis, "yesterday")
        XCTAssertEqual(row(shown, "alcohol")?.basis, "new", "the wearer's own default is a new answer")
        XCTAssertEqual(row(shown, "sauna")?.state, "open")

        shown = try await check(.restNo, store)
        XCTAssertEqual(row(shown, "sauna")?.answer, false)
        XCTAssertEqual(row(shown, "sleep_quality_felt")?.state, "open", "a felt scale has no no")
        let events = try await store.journalEvents(from: today, to: today)
        XCTAssertFalse(events.contains { $0.behaviourId == "sleep_quality_felt" }, "and nothing empty is stored for it")
    }

    /// A source measured it as well: the confirmed answer is the wearer's, and the source's row stays beside it.
    func testAConfirmedMeasurementBecomesTheWearers() async throws {
        let store = try await store(asking: "caffeine")
        let ts = Int(StoreReader.localDay(fromKey: today)!.timeIntervalSince1970) + 9 * 3600
        try await store.upsertJournalEvents([
            JournalEvent(id: "hk", behaviourId: "caffeine", day: today, ts: ts, amount: 80, unit: "mg",
                         source: JournalEvent.Source.appleHealth, createdTs: ts, updatedTs: ts),
        ])
        let before = try await read(store)
        XCTAssertEqual(row(before, "caffeine")?.basis, "measured")
        let shown = try await check(.confirmAll(batch: "tap"), store)
        XCTAssertEqual(row(shown, "caffeine")?.basis, "data")
        XCTAssertEqual(row(shown, "caffeine")?.amount, 80, "the same cup is counted once")
        XCTAssertEqual(row(shown, "caffeine")?.count, 1)
    }

    /// Taking an answer back restores what the row offered before it.
    func testClearGoesBackToTheRememberedRow() async throws {
        let store = try await store(asking: "magnesium")
        try await JournalBook.answer(store: store, day: yesterday, id: "magnesium", answer: true, amount: 300, unit: "mg",
                                     minuteOfDay: 21 * 60)
        let before = try await read(store)
        let offered = try XCTUnwrap(row(before, "magnesium"))
        XCTAssertEqual(offered.state, "suggested")
        try await check(.answer(id: "magnesium", yes: false), store)
        let shown = try await check(.clear(id: "magnesium"), store, remembered: ["magnesium": offered])
        XCTAssertEqual(row(shown, "magnesium"), offered)
        // Unknown: open, until the next read says otherwise.
        try await check(.answer(id: "magnesium", yes: false), store)
        let now = try await read(store)
        XCTAssertEqual(row(JournalBook.applying(.clear(id: "magnesium"), to: now.page), "magnesium")?.state, "open")
    }

    /// The morning window asks about the felt sleep even when it is not switched on; answering lists it, as the
    /// stored page does, and clearing takes it off again.
    func testAnAnswerToAnEntryNotOnThePageJoinsIt() async throws {
        let store = try await store(asking: "sauna")
        let before = try await read(store)
        XCTAssertNil(row(before, "sleep_quality_felt"))
        let shown = try await check(.scale(id: "sleep_quality_felt", step: 4), store)
        XCTAssertEqual(row(shown, "sleep_quality_felt")?.scale, 4)
        let cleared = try await check(.clear(id: "sleep_quality_felt"), store)
        XCTAssertNil(row(cleared, "sleep_quality_felt"))
        XCTAssertNil(row(JournalBook.applying(.scale(id: "no_such_entry", step: 3), to: cleared.page), "no_such_entry"))
    }
}

/// Writes keep their order behind the page, and no read puts an older answer back over a newer tap.
@MainActor
final class JournalWriteQueueTests: XCTestCase {

    private struct Refused: Error {}

    /// Holds a step until the test lets it go on.
    @MainActor private final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        func wait() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
        func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
    }

    private func turns(_ n: Int = 50) async { for _ in 0..<n { await Task.yield() } }

    func testTenFastTapsAreStoredInOrderAndReadOnce() async {
        var stored: [Int] = [], ends: [Bool] = []
        let queue = JournalWriteQueue { ends.append($0) }
        let taps = (0..<10).map { n in
            // The first writes are the slow ones, so only the queue keeps the order.
            queue.enqueue { for _ in 0..<(10 - n) { await Task.yield() }; stored.append(n) }
        }
        XCTAssertEqual(queue.pending, 10)
        XCTAssertEqual(queue.changes, 10)
        for tap in taps { let ok = await tap.value; XCTAssertTrue(ok) }
        await turns()
        XCTAssertEqual(stored, Array(0..<10))
        XCTAssertEqual(ends, [false], "one read, after the last write")
        XCTAssertEqual(queue.pending, 0)
    }

    func testAReadThatEndsAfterANewerTapIsDropped() async {
        let queue = JournalWriteQueue { _ in }
        let gate = Gate()
        let late = Task { await queue.read { await gate.wait(); return "old" } }
        await turns()
        queue.enqueue {}
        gate.open()
        let old = await late.value
        XCTAssertNil(old)
        let fresh = await queue.read { "new" }
        XCTAssertEqual(fresh, "new")
    }

    func testADaySwitchWaitsForTheWritesAndTheNewestDayWins() async {
        var log: [String] = []
        let queue = JournalWriteQueue { _ in }
        let gate = Gate()
        queue.enqueue { await gate.wait(); log.append("write monday") }
        let first = Task { await queue.read { log.append("read tuesday"); return "tuesday" } }
        await turns()
        let second = Task { await queue.read { log.append("read wednesday"); return "wednesday" } }
        await turns()
        XCTAssertEqual(log, [], "nothing is read while a write waits")
        gate.open()
        let tuesday = await first.value, wednesday = await second.value
        XCTAssertNil(tuesday)
        XCTAssertEqual(wednesday, "wednesday")
        XCTAssertEqual(log, ["write monday", "read wednesday"])
    }

    func testACancelledReadGivesNothing() async {
        let queue = JournalWriteQueue { _ in }
        let gate = Gate()
        let read = Task { await queue.read { await gate.wait(); return 1 } }
        await turns()
        read.cancel()
        gate.open()
        let value = await read.value
        XCTAssertNil(value)
    }

    func testAFailureInTheMiddleDoesNotStopTheNextWrites() async {
        var stored: [Int] = [], ends: [Bool] = []
        let queue = JournalWriteQueue { ends.append($0) }
        queue.enqueue { stored.append(1) }
        let bad = queue.enqueue { throw Refused() }
        let good = queue.enqueue { stored.append(3) }
        let badOK = await bad.value, goodOK = await good.value
        XCTAssertFalse(badOK)
        XCTAssertTrue(goodOK)
        await turns()
        XCTAssertEqual(stored, [1, 3])
        XCTAssertEqual(ends, [true], "the page says it once, at the end")
        await queue.enqueue {}.value
        await turns()
        XCTAssertEqual(ends, [true, false], "the next good write clears it")
    }
}
