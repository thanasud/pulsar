import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// When a strap was paired, and the records from before that: which rows open a pairing, that existing ones do not,
/// and that the set-aside records are out of every table the readers know.
final class StrapPairingStoreTests: XCTestCase {
    private let canonical = WhoopRowFold.canonicalId
    private let day = 1_780_272_000   // 2026-06-01 00:00 UTC

    private func row(_ id: String, _ peripheral: String?, status: DeviceStatus = .paired) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: "4.0", peripheralId: peripheral, sourceKind: .liveBLE,
                     capabilities: [.hr], status: status, addedAt: 1, lastSeenAt: 1)
    }

    private func registry(_ store: WhoopStore) -> DeviceRegistryStore { DeviceRegistryStore(dbQueue: store.registryWriter) }

    private func group(at ts: Int, bytes: [UInt8] = [1, 2, 3]) -> HeldStrapRecords {
        HeldStrapRecords(firstTs: ts, lastTs: ts + 5, family: "whoop4", deviceClockRef: 7, wallClockRef: 9,
                         frames: [bytes, [4, 5]])
    }

    private func pairings(_ store: WhoopStore) async throws -> Int {
        try await store.registryWriter.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM strapPairing") ?? 0 }
    }

    private func pair(_ store: WhoopStore, _ peripheral: String = "AA:01") async throws -> StrapPairing {
        _ = try WhoopRowFold.takeOver(writer: store.registryWriter, peripheralId: peripheral, model: "4.0",
                                      nickname: nil, makeActive: true)
        let pairing = try await store.strapPairing(strapId: canonical)
        return try XCTUnwrap(pairing)
    }

    // MARK: which rows open a pairing

    func testAStrapPairedBeforeTheUpdateHasNoPairing() async throws {
        // The migration runs over a registry that already names a strap: no row, so the rule never applies.
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v131-race-records")
        try await queue.write { try $0.execute(sql: "UPDATE pairedDevice SET peripheralId = 'AA:01' WHERE id = 'my-whoop'") }
        try WhoopStore.makeMigrator().migrate(queue)
        let count = try await queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM strapPairing") }
        XCTAssertEqual(count, 0)
        // Its row written again, as the apps do on every connect, opens none either: it holds heart rate.
        try await queue.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 60)")
            try db.execute(sql: "UPDATE pairedDevice SET peripheralId = NULL WHERE id = 'my-whoop'")
            try db.execute(sql: "UPDATE pairedDevice SET peripheralId = 'AA:01' WHERE id = 'my-whoop'")
        }
        let after = try await queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM strapPairing") }
        XCTAssertEqual(after, 0)
    }

    func testTheFirstStrapOfANewInstallOpensAPairing() async throws {
        let store = try await WhoopStore.inMemory()
        let before = Int(Date().timeIntervalSince1970)
        try registry(store).setPeripheralId(canonical, peripheralId: "AA:01")
        let found = try await store.strapPairing(strapId: canonical)
        let pairing = try XCTUnwrap(found)
        XCTAssertGreaterThanOrEqual(pairing.pairedAt, before)
        XCTAssertLessThanOrEqual(pairing.pairedAt, before + 60)
        // The phone gives the same strap a new identifier: still the same pairing.
        try registry(store).setPeripheralId(canonical, peripheralId: "BB:02")
        let renamed = try await store.strapPairing(strapId: canonical)
        XCTAssertEqual(renamed?.id, pairing.id)
        let count = try await pairings(store)
        XCTAssertEqual(count, 1)
    }

    func testAStrapWithARowOfItsOwnOpensAPairingAndAWatchDoesNot() async throws {
        let store = try await WhoopStore.inMemory()
        try registry(store).add(row("whoop-AA:01", "AA:01"))
        let own = try await store.strapPairing(strapId: "whoop-AA:01")
        XCTAssertNotNil(own)
        try registry(store).add(PairedDevice(id: "polar-1", brand: "Polar", model: "H10", peripheralId: "CC",
                                             sourceKind: .liveBLE, capabilities: [.hr], status: .paired,
                                             addedAt: 1, lastSeenAt: 1))
        // The strap's serial becomes known and its row is renamed: the same pairing under the new id.
        XCTAssertTrue(try registry(store).adoptSerialIdentity(from: "whoop-AA:01", to: "whoop-SERIAL"))
        let renamed = try await store.strapPairing(strapId: "whoop-SERIAL")
        XCTAssertEqual(renamed?.id, own?.id)
        XCTAssertEqual(renamed?.strapId, "whoop-SERIAL")
        let count = try await pairings(store)
        XCTAssertEqual(count, 1)
    }

    func testAReplacingStrapIsNewAndAReturningOneIsNot() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.registryWriter.write { db in
            // The install from before the update: a strap with history and no pairing.
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 60)")
            try db.execute(sql: "UPDATE pairedDevice SET peripheralId = 'OLD' WHERE id = 'my-whoop'")
        }
        let none = try await store.strapPairing(strapId: canonical)
        XCTAssertNil(none)
        let new = try await pair(store, "NEW")
        XCTAssertGreaterThan(new.pairedAt, 0)
        // Back to the first strap: what it recorded meanwhile is the wearer's, so nothing is ever older.
        let old = try await pair(store, "old")
        XCTAssertEqual(old.pairedAt, 0)
        // And the second one again keeps the moment it was first paired.
        let again = try await pair(store, "new")
        XCTAssertEqual(again.id, new.id)
        XCTAssertEqual(again.pairedAt, new.pairedAt)
    }

    func testPairingTheSameStrapAgainIsNoNewPairing() async throws {
        let store = try await WhoopStore.inMemory()
        let first = try await pair(store)
        let second = try await pair(store, "aa:01")
        XCTAssertEqual(first.id, second.id)
    }

    // MARK: setting aside

    func testARepeatedChunkIsHeldOnceAndEverythingReadsBack() async throws {
        let store = try await WhoopStore.inMemory()
        let pairing = try await pair(store)
        let groups = [group(at: day), group(at: day + 900, bytes: [9])]
        let first = try await store.holdOlderStrapRecords(groups, pairingId: pairing.id, now: 50)
        let second = try await store.holdOlderStrapRecords(groups, pairingId: pairing.id, now: 60)
        XCTAssertEqual(first, 4)
        XCTAssertEqual(second, 0)
        let read = try await store.heldStrapRecords(pairingId: pairing.id, from: day, to: day + 1_800)
        XCTAssertEqual(read, groups)
        let spans = try await store.heldStrapSpans(pairingId: pairing.id)
        XCTAssertEqual(spans.map(\.bucket), [day, day + 900])
        XCTAssertEqual(spans.map(\.records), [2, 2])
    }

    func testOlderRecordsAfterTheBoundaryOpenItAgain() async throws {
        let store = try await WhoopStore.inMemory()
        let pairing = try await pair(store)
        try await store.noteStrapPairingPassed(pairing.id, now: 70)
        let passed = try await store.strapPairing(strapId: canonical)
        XCTAssertEqual(passed?.passedAt, 70)
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: pairing.id, now: 80)
        let reopened = try await store.strapPairing(strapId: canonical)
        XCTAssertNil(reopened?.passedAt)
        XCTAssertEqual(reopened?.lastHeldAt, 80)
    }

    /// The proof behind "no reader sees them": setting records aside leaves every other table exactly as it was, and
    /// no table that holds them carries the column every per-device reader, export and merge selects by.
    func testHeldRecordsTouchNoOtherTable() async throws {
        let store = try await WhoopStore.inMemory()
        let pairing = try await pair(store)
        func counts() async throws -> [String: Int] {
            try await store.registryWriter.read { db in
                var out: [String: Int] = [:]
                for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
                where table != "olderStrapRecord" {
                    out[table] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"\(table)\"")
                }
                return out
            }
        }
        let before = try await counts()
        let seqBefore = try await store.registryWriter.read { try Row.fetchAll($0, sql: "SELECT * FROM cursors ORDER BY name").description }
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: pairing.id, now: 50)
        let after = try await counts()
        XCTAssertEqual(before, after)
        let seqAfter = try await store.registryWriter.read { try Row.fetchAll($0, sql: "SELECT * FROM cursors ORDER BY name").description }
        XCTAssertEqual(seqBefore, seqAfter, "nothing tells the analysis or the screens that data arrived")
        let columns = try await store.registryWriter.read { db in
            try ["strapPairing", "olderStrapRecord"].flatMap { try db.columns(in: $0).map(\.name) }
        }
        XCTAssertFalse(columns.contains("deviceId"))
        XCTAssertNil(DataRevisions.kind(ofTable: "olderStrapRecord"))
        let times = try await store.latestStrapTimes(deviceId: canonical)
        XCTAssertNil(times.history)
        XCTAssertNil(times.live)
    }

    // MARK: deciding

    func testAKeptDayMovesInOneStep() async throws {
        let store = try await WhoopStore.inMemory()
        let pairing = try await pair(store)
        try await store.holdOlderStrapRecords([group(at: day), group(at: day + 86_400)], pairingId: pairing.id, now: 50)
        var streams = Streams()
        streams.hr = [HRSample(ts: day, bpm: 61)]
        try await store.keepHeldDay(pairingId: pairing.id, from: day, to: day + 86_400, streams: [streams], strapId: canonical)
        let left = try await store.heldStrapSpans(pairingId: pairing.id)
        XCTAssertEqual(left.map(\.bucket), [day + 86_400])
        let hr = try await store.hrSamples(deviceId: canonical, from: 0, to: Int(Int32.max), limit: 10)
        XCTAssertEqual(hr.map(\.bpm), [61])
        let noted = try await store.strapPairing(strapId: canonical)
        XCTAssertEqual(noted?.scoreFrom, day)
        try await store.noteKeptDaysScored(pairingId: pairing.id, from: day)
        let scored = try await store.strapPairing(strapId: canonical)
        XCTAssertNil(scored?.scoreFrom)
    }

    func testDeletingTouchesOnlyThisPairing() async throws {
        let store = try await WhoopStore.inMemory()
        let first = try await pair(store, "A")
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: first.id, now: 50)
        let second = try await pair(store, "B")
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: second.id, now: 50)
        try await store.deleteHeldRecords(pairingId: first.id)
        let work = try await store.strapPairingsWithWork()
        XCTAssertEqual(work.map(\.id), [second.id])
    }

    func testForgettingAStrapsDataTakesItsOlderRecordsAlong() async throws {
        let store = try await WhoopStore.inMemory()
        let pairing = try await pair(store)
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: pairing.id, now: 50)
        // Archiving keeps them, and the question.
        try registry(store).archive(canonical)
        let kept = try await store.strapPairingsWithWork()
        XCTAssertEqual(kept.count, 1)
        try await store.deleteAllData(deviceId: canonical)
        let gone = try await store.strapPairingsWithWork()
        XCTAssertTrue(gone.isEmpty)
    }

    func testMergingTwoWhoopEntriesCarriesTheQuestion() async throws {
        let store = try await WhoopStore.inMemory()
        try registry(store).add(row("whoop-AA:01", "AA:01", status: .active))
        let found = try await store.strapPairing(strapId: "whoop-AA:01")
        let pairing = try XCTUnwrap(found)
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: pairing.id, now: 50)
        _ = try WhoopRowFold.fold(writer: store.registryWriter, identityFrom: "whoop-AA:01")
        let folded = try await store.strapPairing(strapId: canonical)
        XCTAssertEqual(folded?.id, pairing.id)
        let count = try await pairings(store)
        XCTAssertEqual(count, 1, "the merge opens no second pairing for the same strap")
        let target = try await store.keptDayStrapId(XCTUnwrap(folded))
        XCTAssertEqual(target, canonical)
    }

    func testWhatCountsAsADayThatHoldsSomething() async throws {
        let store = try await WhoopStore.inMemory()
        func holds(_ day: String? = "2026-06-01") async throws -> Bool {
            try await store.holdsData(from: self.day, to: self.day + 86_400, day: day)
        }
        func metric(_ hr: Int?) -> DailyMetric {
            DailyMetric(day: "2026-06-01", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: hr, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)
        }
        var result = try await holds()
        XCTAssertFalse(result)
        // A day the pass visited and found nothing on, and what Apple Health delivers beside every strap.
        _ = try await store.upsertDailyMetrics([metric(nil)], deviceId: "my-whoop-noop")
        _ = try await store.upsertDailyMetrics([metric(55)], deviceId: "apple-health")
        result = try await holds()
        XCTAssertFalse(result)
        _ = try await store.upsertDailyMetrics([metric(55)], deviceId: "my-whoop")
        result = try await holds()
        XCTAssertTrue(result)
        result = try await holds(nil)
        XCTAssertFalse(result, "on the pairing day only the span itself counts")
        var streams = Streams()
        streams.hr = [HRSample(ts: day + 86_399, bpm: 60)]
        try await store.insert(streams, deviceId: HealthPlatformDevice.appleWatch)
        result = try await holds(nil)
        XCTAssertTrue(result)
        result = try await store.holdsData(from: day, to: day + 86_399, day: nil)
        XCTAssertFalse(result)
    }

    // MARK: backup and restore

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strap-pairing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testABackupCopyHoldsNoneOfThemNotEvenInItsFreePages() async throws {
        let dir = try scratch()
        let store = try await WhoopStore(path: dir.appendingPathComponent("live.sqlite").path)
        let pairing = try await pair(store)
        let mark = Array("older-record-mark".utf8)
        try await store.holdOlderStrapRecords((0..<200).map { group(at: day + $0 * 900, bytes: mark) },
                                              pairingId: pairing.id, now: 50)
        try await store.beginKeepingHeldRecords(pairingId: pairing.id, now: 60)
        let copy = dir.appendingPathComponent("copy.sqlite")
        _ = try await store.writeBackupSnapshot(to: copy.path)
        XCTAssertNil(try Data(contentsOf: copy).range(of: Data(mark)))
        let restored = try await WhoopStore(path: copy.path)
        let work = try await restored.strapPairingsWithWork()
        XCTAssertTrue(work.isEmpty)
        let kept = try await restored.strapPairing(strapId: canonical)
        XCTAssertEqual(kept?.pairedAt, pairing.pairedAt, "when the strap was paired stays known")
        let live = try await store.heldStrapSpans(pairingId: pairing.id)
        XCTAssertEqual(live.count, 200, "the store itself keeps them")
    }

    /// Android's and Linux's SQLite does not clear reused pages by itself, so bytes of one table could sit in pages of
    /// another, where emptying the first never reaches them. Turning the setting off here makes Apple's behave alike.
    func testACopyCarriesNoStrayBytesOfOneTableInAnother() throws {
        let dir = try scratch()
        let mark = Data("older-record-mark".utf8)
        let rows = 400
        let queue = try DatabaseQueue(path: dir.appendingPathComponent("source.sqlite").path)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA secure_delete = OFF")
            try db.execute(sql: "CREATE TABLE held (id INTEGER PRIMARY KEY, bucket INTEGER, frames BLOB)")
            try db.execute(sql: "CREATE UNIQUE INDEX held_bucket ON held(bucket)")
            for i in 0..<rows {
                try db.execute(sql: "INSERT INTO held (bucket, frames) VALUES (?, ?)", arguments: [i * 900, mark])
            }
        }
        let copy = dir.appendingPathComponent("copy.sqlite")
        try LiveDatabaseCopy.copy(from: queue, toPath: copy.path)
        let bytes = try Data(contentsOf: copy)
        var found = 0, from = bytes.startIndex
        while let hit = bytes.range(of: mark, in: from..<bytes.endIndex) { found += 1; from = hit.upperBound }
        XCTAssertEqual(found, rows, "each value once, and nothing left over from building the pages")
    }

    func testTheStoreClearsReusedPagesOnEveryPlatform() async throws {
        let store = try await WhoopStore(path: scratch().appendingPathComponent("live.sqlite").path)
        let reader = try await store.dbWriter.read { try Int.fetchOne($0, sql: "PRAGMA secure_delete") }
        let writer = try await store.dbWriter.writeWithoutTransaction { try Int.fetchOne($0, sql: "PRAGMA secure_delete") }
        XCTAssertEqual(reader, 2)
        XCTAssertEqual(writer, 2)
    }

    func testARestoreCarriesThemIntoAStoreFromBeforeTheTables() async throws {
        let dir = try scratch()
        let live = dir.appendingPathComponent("live.sqlite").path, old = dir.appendingPathComponent("old.sqlite").path
        let store = try await WhoopStore(path: live)
        let pairing = try await pair(store)
        try await store.holdOlderStrapRecords([group(at: day)], pairingId: pairing.id, now: 50)
        let queue = try DatabaseQueue(path: old)
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v131-race-records")
        try queue.close()
        XCTAssertEqual(try StrapPairingBackup.carryOver(fromLive: live, into: old), 1)
        XCTAssertEqual(try StrapPairingBackup.carryOver(fromLive: live, into: old), 0, "twice is once")
        let restored = try await WhoopStore(path: old)
        let work = try await restored.strapPairingsWithWork()
        XCTAssertEqual(work.map(\.pairedAt), [pairing.pairedAt])
        let records = try await restored.heldStrapRecords(pairingId: work[0].id, from: day, to: day + 900)
        XCTAssertEqual(records, [group(at: day)])
        let current = try await restored.strapPairing(strapId: canonical)
        XCTAssertEqual(current?.id, work[0].id, "and the rule goes on for what the strap still holds")
    }
}
