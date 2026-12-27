import GRDB
import WhoopStore
import XCTest
@testable import StrandPush

/// The database side against a real, migrated core store: the raw keyset pages, the replace-window
/// snapshots, the food log as the `food` stream and the size guard (Android's `PushDaoPreflightTest`).
final class WhoopStorePushSourceTests: XCTestCase {
    private func store() async throws -> WhoopStore { try await WhoopStore.inMemory() }

    private func insertHR(_ store: WhoopStore, device: String, _ ts: [Int64]) async throws {
        try await store.registryWriter.write { db in
            for t in ts {
                try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, ?)", arguments: [device, t, 60])
            }
        }
    }

    private func entry(_ id: String, day: String = "2026-08-18", at: Int = 1_755_500_000,
                       totals: FoodNutrientValues = ["energy_kcal": 190, "protein_g": 6.5, "iron_mg": 1.2],
                       estimated: [String] = []) -> FoodLogEntry {
        FoodLogEntry(id: id, loggedAt: at, day: day, meal: "breakfast", foodId: "bls:C133000", name: "Haferflocken",
                     brand: nil, grams: 50, portionLabel: "1 Portion", per100g: ["energy_kcal": 380, "protein_g": 13],
                     totals: totals, origin: .search, recipeId: "recipe-1", createdAt: at, updatedAt: at + 5,
                     estimatedKeys: estimated)
    }

    private let window = PushWindow.days(from: "2026-08-05", to: "2026-08-18", timeZone: TimeZone(identifier: "UTC")!)!

    func testAppendPagesDeliverEveryRowInKeyOrderAndResumeAfterTheLastKey() async throws {
        let store = try await store()
        try await insertHR(store, device: "strap", [300, 100, 200, 9_000])
        let source = WhoopStorePushSource(store: store)
        let first = try await source.appendPage(PushStreams.hrSample, deviceId: "strap", sweep: .start, afterPosition: 0, limit: 3)
        XCTAssertEqual(first.records.map { $0.key["ts"] }, [100, 200, 300])
        XCTAssertEqual(first.records.map(\.position), [1, 2, 3])
        XCTAssertEqual(first.records[0].data, ["bpm": 60])
        let sweep = first.sweepAfter(3)
        XCTAssertEqual(sweep.lastKey, ["ts": 300])
        let valid = try await source.sweepIsValid(PushStreams.hrSample, deviceId: "strap", sweep: sweep)
        XCTAssertTrue(valid)
        let second = try await source.appendPage(PushStreams.hrSample, deviceId: "strap", sweep: sweep, afterPosition: 3, limit: 3)
        XCTAssertEqual(second.records.map { $0.key["ts"] }, [9_000])
        XCTAssertEqual(second.records.map(\.position), [4])
        let done = try await source.appendPage(PushStreams.hrSample, deviceId: "strap", sweep: second.sweepAfter(1),
                                               afterPosition: 4, limit: 3)
        XCTAssertTrue(done.records.isEmpty)
        XCTAssertNil(done.sweepAfter(0).targetSeq)
        XCTAssertGreaterThan(done.sweepAfter(0).doneSeq, 0)
    }

    func testDiscoveryFindsStrapsThroughTheBucketLogAndTheFoodLogOnlyWhenAsked() async throws {
        let store = try await store()
        try await insertHR(store, device: "strap", [100])
        _ = try await store.saveFoodLogEntries([entry("e1")])
        let source = WhoopStorePushSource(store: store)
        let without = try await source.knownDeviceIds(streams: Set(PushVersion.v1_0.streams))
        XCTAssertEqual(without, ["strap"])
        let with = try await source.knownDeviceIds(streams: Set(PushVersion.v1_1.streams))
        XCTAssertEqual(with, ["strap", "food-log"])
    }

    func testMutableRowsReadTheWindowWithBooleansAsBooleans() async throws {
        let store = try await store()
        try await store.registryWriter.write { db in
            for (day, q) in [("2026-08-04", "old"), ("2026-08-10", "coffee"), ("2026-08-18", "alcohol")] {
                try db.execute(sql: "INSERT INTO journal (deviceId, day, question, answeredYes, notes, numericValue) VALUES (?, ?, ?, 1, NULL, NULL)",
                               arguments: ["strap", day, q])
            }
        }
        let rows = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.journal, deviceId: "strap", window: window, limit: 10)
        XCTAssertEqual(rows.map { $0.key["question"] }, ["coffee", "alcohol"])
        XCTAssertEqual(rows[0].data["answeredYes"], true)
        XCTAssertEqual(rows[0].data.names, ["answeredYes", "notes", "numericValue"])
    }

    func testTheSizeGuardRefusesASnapshotBeforeMaterialisingIt() async throws {
        let store = try await store()
        let huge = String(repeating: "x", count: 9 * 1024 * 1024)
        try await store.registryWriter.write { db in
            try db.execute(sql: "INSERT INTO journal (deviceId, day, question, answeredYes, notes, numericValue) VALUES ('strap', '2026-08-10', 'q', 1, ?, NULL)",
                           arguments: [huge])
        }
        do {
            _ = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.journal, deviceId: "strap", window: window, limit: 10)
            XCTFail("expected the size guard")
        } catch is PushProtocolError {}
    }

    // MARK: - Food

    func testAFoodEntryCarriesEveryNutrientWithItsUnitAndTheEstimatedOnesMarked() async throws {
        let store = try await store()
        _ = try await store.saveFoodLogEntries([entry("e1", estimated: ["iron_mg", "iodine_ug"]).withTotals(["energy_kcal": 190, "protein_g": 6.5, "iron_mg": 1.2, "iodine_ug": 3])])
        let rows = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.food, deviceId: "food-log", window: window, limit: 10)
        XCTAssertEqual(rows.count, 1)
        let data = rows[0].data
        XCTAssertEqual(rows[0].key, ["day": "2026-08-18", "id": "e1"])
        XCTAssertEqual(data.names, PushStreams.food.dataColumns)
        XCTAssertEqual(data["nutrients"], .object(["energy_kcal": 190.0, "iodine_ug": 3.0, "iron_mg": 1.2, "protein_g": 6.5]))
        XCTAssertEqual(data["per100g"], .object(["energy_kcal": 380.0, "protein_g": 13.0]))
        XCTAssertEqual(data["estimatedNutrients"], .array(["iodine_ug", "iron_mg"]))
        XCTAssertEqual(data["grams"], 50.0)
        XCTAssertEqual(data["recipeId"], "recipe-1")
        XCTAssertEqual(data["portionId"], .null)
        XCTAssertEqual(data["origin"], "search")
        XCTAssertEqual(data["loggedAt"], 1_755_500_000)
        // And it encodes as a 1.1 batch.
        XCTAssertNoThrow(try PushProtocol.mutableBatches(version: .v1_1, stream: PushStreams.food, sourceId: sourceA,
                                                         deviceId: "food-log", window: window, records: rows))
    }

    /// The store has the column since the pot feature's migration (v122); a pot portion's id reaches the receiver.
    func testAPortionIdIsReadWhenTheEntryHasOne() async throws {
        let store = try await store()
        _ = try await store.saveFoodLogEntries([entry("e1"), entry("e2")])
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE foodLogEntry SET portionId = 'pot-7#1' WHERE id = 'e2'")
        }
        let rows = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.food, deviceId: "food-log", window: window, limit: 10)
        XCTAssertEqual(rows.map { $0.data["portionId"] }, [.null, "pot-7#1"])
    }

    func testFifteenHundredEntriesOverFourteenDaysAreReadWithoutRefusal() async throws {
        let store = try await store()
        let days = PushDay.range(window.fromDay, window.toDay)
        _ = try await store.saveFoodLogEntries((0..<1_500).map { entry("e\($0)", day: days[$0 % days.count]) })
        let limit = PushStreams.food.snapshotLimits.records + 1
        let rows = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.food, deviceId: "food-log",
                                                                           window: window, limit: limit)
        XCTAssertEqual(rows.count, 1_500)
    }

    /// D6 (owner, 2026-12-16): the day's nutrition score, as the Food page shows it, computed by the host.
    func testTheFoodScoreComesFromTheHostsProviderForTheWindow() async throws {
        let store = try await store()
        _ = try await store.saveFoodLogEntries([entry("e1")])
        let asked = Box<[String]>([])
        let source = WhoopStorePushSource(store: store) { from, to in
            asked.value = [from, to]
            return [PushFoodDayScore(day: "2026-08-18", score: 7.4, provisional: false, uncertain: true,
                                     placedShare: 0.6, processedShare: 0.25)]
        }
        let rows = try await source.mutableRows(PushStreams.foodScore, deviceId: "food-log", window: window, limit: 20)
        XCTAssertEqual(asked.value, ["2026-08-05", "2026-08-18"])
        XCTAssertEqual(rows.map(\.key), [["day": "2026-08-18"]])
        XCTAssertEqual(rows[0].data.names, PushStreams.foodScore.dataColumns)
        XCTAssertEqual(rows[0].data["score"], 7.4)
        XCTAssertEqual(rows[0].data["uncertain"], true)
        XCTAssertEqual(rows[0].data["processedShare"], 0.25)
        XCTAssertNoThrow(try PushProtocol.mutableBatches(version: .v1_1, stream: PushStreams.foodScore, sourceId: sourceA,
                                                         deviceId: "food-log", window: window, records: rows))
        let none = try await WhoopStorePushSource(store: store)
            .mutableRows(PushStreams.foodScore, deviceId: "food-log", window: window, limit: 20)
        XCTAssertTrue(none.isEmpty, "without a provider there is no score to send")
        let devices = try await source.knownDeviceIds(streams: [PushStreams.foodScore])
        XCTAssertEqual(devices, ["food-log"])
    }

    func testFoodOnlyBelongsToTheFoodLogScope() async throws {
        let store = try await store()
        _ = try await store.saveFoodLogEntries([entry("e1")])
        let rows = try await WhoopStorePushSource(store: store).mutableRows(PushStreams.food, deviceId: "strap", window: window, limit: 10)
        XCTAssertTrue(rows.isEmpty)
    }

    /// A deleted entry is no longer in the day, so the next replacement of that day leaves it out and the
    /// receiver drops it (absence means deletion).
    func testADeletedEntryLeavesItsDaysReplacement() async throws {
        let store = try await store()
        _ = try await store.saveFoodLogEntries([entry("e1"), entry("e2")])
        let source = WhoopStorePushSource(store: store)
        let receiver = FakeReceiver(version: "1.1", streams: ["food"])
        let kv = MemoryPushStore()
        let endpoint = PushEndpointPolicy.validate("https://receiver.example/push").endpoint!
        _ = try await PushClient.push(endpoint: endpoint, token: "t", sourceId: sourceA, store: kv, source: source,
                                      http: receiver, today: "2026-08-18", timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(receiver.posts.count, 1)
        XCTAssertEqual(lines(receiver.posts[0].2).count, 3)
        _ = try await store.deleteFoodLogEntries(ids: ["e2"])
        _ = try await PushClient.push(endpoint: endpoint, token: "t", sourceId: sourceA, store: kv, source: source,
                                      http: receiver, today: "2026-08-18", timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(receiver.posts.count, 2)
        let replacement = lines(receiver.posts[1].2)
        XCTAssertEqual(replacement[0]["window"]?.objectValue?["startInclusive"], "2026-08-18")
        XCTAssertEqual(replacement.dropFirst().map { $0["key"]?.objectValue?["id"] }, ["e1"])
    }
}

private extension FoodLogEntry {
    func withTotals(_ totals: FoodNutrientValues) -> FoodLogEntry {
        var copy = self
        copy.totals = totals
        return copy
    }
}
