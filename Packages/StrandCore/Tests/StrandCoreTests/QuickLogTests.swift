import XCTest
@testable import StrandCore
import WhoopStore

final class QuickLogTests: XCTestCase {
    /// 7 December 2026, 08:12 local time.
    private let morning = Calendar.current.gregorianForDayKeys.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 8, minute: 12))!
    private let day = "2026-12-07"

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
    }

    func testOneTapDeliveredTwiceIsOneCoffee() async throws {
        let store = try await WhoopStore.inMemory()
        for expected in [true, false] {
            let r = try await QuickLog.log(store: store, id: QuickLog.coffee, token: "A", amount: 80, unit: "mg", at: morning)
            XCTAssertEqual(r.logged, expected)
        }
        let events = try await store.journalEvents(from: day, to: day, behaviourId: "caffeine")
        XCTAssertEqual(events.map(\.id), ["intake:caffeine-log:A"], "under the coffee log's own key, so removing it there removes it here")
        XCTAssertEqual(events.first?.amount, 80)
        XCTAssertEqual(events.first?.ts, Int(morning.timeIntervalSince1970))
    }

    func testTheNextTileIsASecondCoffee() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await QuickLog.log(store: store, id: QuickLog.coffee, token: "A", amount: 80, unit: "mg", at: morning)
        _ = try await QuickLog.log(store: store, id: QuickLog.coffee, token: "B", amount: 80, unit: "mg", at: morning.addingTimeInterval(3_600))
        let board = await QuickLog.board(reader: reader(store), languageTag: "en", water: nil, now: morning.addingTimeInterval(3_700))
        let coffee = board.items.first
        XCTAssertEqual(coffee?.name, "Cup of coffee")
        XCTAssertEqual(coffee?.detail, "80 mg")
        XCTAssertEqual(coffee?.tally, "2×")
        XCTAssertEqual(coffee?.loggedAt, Int(morning.timeIntervalSince1970) + 3_600)
    }

    func testWaterIsAddedOncePerToken() async throws {
        let store = try await WhoopStore.inMemory()
        for token in ["A", "A", "B"] {
            _ = try await QuickLog.log(store: store, id: QuickLog.water, token: token, amount: 250, at: morning)
        }
        let points = try await store.metricSeries(deviceId: "hydration", key: "hydration", from: day, to: day)
        XCTAssertEqual(points.map(\.value), [500])
        let board = await QuickLog.board(reader: reader(store), languageTag: "en", water: .init(ml: 250, name: "Water"), now: morning)
        XCTAssertEqual(board.items.first { $0.id == "water" }?.tally, "0.5 l")
        let hidden = await QuickLog.board(reader: reader(store), languageTag: "en", water: nil, now: morning)
        XCTAssertFalse(hidden.items.contains { $0.id == "water" }, "water is only offered while it is tracked")
    }

    func testMoodReplacesTheEarlierOneAndUndoBringsItBack() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await QuickLog.log(store: store, id: QuickLog.mood, token: "A", scale: 2, at: morning)
        let second = try await QuickLog.log(store: store, id: QuickLog.mood, token: "B", scale: 4, at: morning)
        let same = try await QuickLog.log(store: store, id: QuickLog.mood, token: "C", scale: 4, at: morning)
        XCTAssertFalse(same.logged)
        var moods = try await store.journalEvents(from: day, to: day, behaviourId: "mood")
        XCTAssertEqual(moods.map(\.scale), [4])
        let series = try await store.metricSeries(deviceId: JournalAdoption.moodSource, key: JournalAdoption.moodKey, from: day, to: day)
        XCTAssertEqual(series.map(\.value), [4])
        let undone = try await JournalBook.undo(second.change, store: store)
        XCTAssertTrue(undone)
        moods = try await store.journalEvents(from: day, to: day, behaviourId: "mood")
        XCTAssertEqual(moods.map(\.scale), [2])
    }

    func testAMedicationIsOfferedWithTheAmountTakenLastAndUndoRemovesOnlyTheTap() async throws {
        let store = try await WhoopStore.inMemory()
        try await JournalBook.add(store: store, day: "2026-12-05", id: "adhd_medication", amount: 30, unit: "mg", minuteOfDay: 480)
        try await JournalBook.answer(store: store, day: day, id: "adhd_medication", answer: false)
        let offered = await QuickLog.board(reader: reader(store), languageTag: "en", water: nil, now: morning).items
            .filter(\.medication)
        XCTAssertEqual(offered.first?.id, "adhd_medication", "the one in use comes before those nobody chose")
        XCTAssertEqual(offered.first?.detail, "30 mg")
        XCTAssertEqual(offered.first?.logged, false)
        XCTAssertEqual(Set(offered.map(\.id)), ["adhd_medication", "pain_relief", "sleep_medication"])
        let r = try await QuickLog.log(store: store, id: "adhd_medication", token: "A", amount: 30, unit: "mg", at: morning)
        var today = try await store.journalEvents(from: day, to: day, behaviourId: "adhd_medication")
        XCTAssertEqual(today.map(\.answer), [true], "the earlier no is gone")
        let undone = try await JournalBook.undo(r.change, store: store)
        XCTAssertTrue(undone)
        today = try await store.journalEvents(from: day, to: day, behaviourId: "adhd_medication")
        XCTAssertEqual(today.map(\.answer), [false])
    }

    func testAPlainYesStaysOneYes() async throws {
        let store = try await WhoopStore.inMemory()
        let id = try await JournalBook.create(store: store, own: .init(name: "Balcony", category: "other", captures: [], unit: nil,
                                                                       section: "daily", askWhen: "morning"), languageTag: "en")
        let first = try await QuickLog.log(store: store, id: id, token: "A", at: morning)
        let second = try await QuickLog.log(store: store, id: id, token: "B", at: morning)
        XCTAssertTrue(first.logged)
        XCTAssertFalse(second.logged)
    }

    func testAnEntryAfterMidnightBelongsToTheEveningBefore() async throws {
        let store = try await WhoopStore.inMemory()
        let late = Calendar.current.gregorianForDayKeys.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 1, minute: 30))!
        let r = try await QuickLog.log(store: store, id: "pain_relief", token: "A", at: late)
        XCTAssertEqual(r.day, day)
        XCTAssertEqual(QuickLog.turn(after: late), Int(late.timeIntervalSince1970) + 9_000)
    }

    func testATapOnAnOldTileOrRightAfterTheLastDoesNotCount() {
        let at = Int(morning.timeIntervalSince1970)
        XCTAssertTrue(QuickLog.counts(token: "A", current: "A", loggedAt: nil, now: morning))
        XCTAssertFalse(QuickLog.counts(token: "A", current: "B", loggedAt: at - 60, now: morning))
        XCTAssertFalse(QuickLog.counts(token: "B", current: "B", loggedAt: at - 1, now: morning))
        XCTAssertTrue(QuickLog.counts(token: "B", current: "B", loggedAt: at - 2, now: morning))
    }
}
