import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// v133: the in-band `@82` SpO2 percentages kept in `spo2PctSample`.
///
/// `v18AuxSample` keeps only its newest 604,800 rows per device (about seven days), so every SpO2 reading
/// older than that was deleted. These tests pin what the fix rests on: the right values get in and only
/// those, every writer of `v18AuxSample` fills the table, the aux sweep cannot reach it, and the SQL decode
/// agrees with `V18AuxCodec`.
final class Spo2PctDurableTests: XCTestCase {

    private func store() async throws -> WhoopStore {
        let s = try await WhoopStore.inMemory()
        try await s.upsertDevice(id: "dev1", mac: nil, name: nil)
        return s
    }

    /// One v18 aux sample carrying `@82` = `v` at `ts` beside its record index, as a 5.0/MG writes it.
    private func aux(_ ts: Int, _ v: Int?) -> V18AuxSample { V18AuxSample(ts: ts, recordIndex: ts, auxByte82: v) }

    // MARK: - Migration shape

    func testV133CreatesTheTable() async throws {
        let s = try await store()
        let tables = try await s.tableNames()
        XCTAssertTrue(tables.contains("spo2PctSample"))
        let pk = try await s.primaryKeyColumns("spo2PctSample")
        let cols = try await s.columnNamesForTest(table: "spo2PctSample")
        XCTAssertEqual(pk, ["deviceId", "ts"])
        XCTAssertEqual(cols, ["deviceId", "ts", "pct"])
    }

    func testTheTableIsWithoutRowidWithAnInsertCounter() throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue)
        try queue.read { db in
            XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: "spo2PctSample"))
            XCTAssertTrue(CompactSampleLayout.tables.contains("spo2PctSample"))
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'spo2PctSample'"), 0)
        }
    }

    /// The WHOOP 4.0 raw table keeps its own shape: `red` and `ir` are raw ADC channels, and a percentage
    /// never shares a table with them.
    func testTheWhoop4RawTableIsUntouched() async throws {
        let s = try await store()
        let cols = try await s.columnNamesForTest(table: "spo2Sample")
        XCTAssertEqual(Set(cols), ["deviceId", "ts", "red", "ir", "synced"])
    }

    /// The SQL decode is frozen in the migration. A change to the codec or the slots ahead of `@82` must
    /// fail here, so that a new migration replaces the trigger.
    func testTheFrozenDecodeMatchesTheCodecContract() {
        XCTAssertEqual(V18AuxCodec.formatVersion, Spo2PctArchive.codecFormatVersion,
                       "a new V18AuxCodec format needs a migration that replaces spo2PctSample_fromV18Aux")
        XCTAssertEqual(V18AuxCodec.headerBytes, 5)
        XCTAssertEqual(V18AuxSlot.auxByte82.rawValue, Spo2PctArchive.auxByte82Slot)
        let ahead = V18AuxSlot.allCases.filter { $0.rawValue < V18AuxSlot.auxByte82.rawValue }.map(\.width)
        XCTAssertEqual(ahead, Spo2PctArchive.widthsAhead)
        XCTAssertEqual(Spo2PctArchive.band, spo2CandidateInBand)
    }

    // MARK: - In-band values persist

    func testInBandValuesPersistVerbatim() async throws {
        let s = try await store()
        _ = try await s.insert(Streams(v18Aux: [aux(100, 97), aux(101, 94), aux(102, 88)]), deviceId: "dev1")
        let rows = try await s.spo2PctSamples(deviceId: "dev1", from: 0, to: 1_000)
        XCTAssertEqual(rows.map(\.ts), [100, 101, 102])
        XCTAssertEqual(rows.map(\.pct), [97, 94, 88])
    }

    func testBandBoundariesAreInclusive() async throws {
        let s = try await store()
        _ = try await s.insert(Streams(v18Aux: [aux(200, 70), aux(201, 100)]), deviceId: "dev1")
        let rows = try await s.spo2PctSamples(deviceId: "dev1", from: 0, to: 1_000)
        XCTAssertEqual(rows.map(\.pct), [70, 100])
    }

    // MARK: - Out-of-band values are rejected

    /// Status sentinels, diagnostic codes, 0 and the empty band above 100 are not percentages. They stay in
    /// the aux table: the gate separates, it does not discard.
    func testSentinelsCodesAndTheEmptyBandAreRejected() async throws {
        let s = try await store()
        let rejected = [0x00, 0x01, 0x08, 0x45, 0x80, 0x88, 0x90, 0xA0, 0xA8, 0xFF] + Array(101...127)
        let samples = rejected.enumerated().map { aux(300 + $0.offset, $0.element) }
        _ = try await s.insert(Streams(v18Aux: samples), deviceId: "dev1")
        let banked = try await s.spo2PctCountForTest()
        let auxRows = try await s.v18AuxCountForTest()
        XCTAssertEqual(banked, 0)
        XCTAssertEqual(auxRows, rejected.count)
    }

    func testAbsentSlotBanksNothing() async throws {
        let s = try await store()
        _ = try await s.insert(Streams(v18Aux: [V18AuxSample(ts: 500, statusWord: 7)]), deviceId: "dev1")
        let banked = try await s.spo2PctCountForTest()
        XCTAssertEqual(banked, 0)
    }

    /// A 4.0 banks its unconfirmed `@86` byte in this slot and nothing else; it must never pass for a measured
    /// percentage in a table that is kept for good.
    func testAWhoop4CandidateIsNotKeptAsAPercentage() async throws {
        let s = try await store()
        let candidates = (0..<20).map { V18AuxSample(ts: 550 + $0, slotValues: V18AuxSlot.allCases.map { slot in
            slot == .auxByte82 ? 95 : nil }) }
        _ = try await s.insert(Streams(v18Aux: candidates), deviceId: "dev1")
        let banked = try await s.spo2PctCountForTest()
        let auxRows = try await s.v18AuxCountForTest()
        XCTAssertEqual(banked, 0)
        XCTAssertEqual(auxRows, 20)
    }

    // MARK: - Idempotence and scoping

    /// A re-offload keeps the first value banked for a second, as every per-second stream does.
    func testReInsertIsIdempotentAndKeepsTheFirstValue() async throws {
        let s = try await store()
        _ = try await s.insert(Streams(v18Aux: [aux(600, 96), aux(601, 95)]), deviceId: "dev1")
        _ = try await s.insert(Streams(v18Aux: [aux(600, 96), aux(601, 95)]), deviceId: "dev1")
        _ = try await s.insert(Streams(v18Aux: [aux(600, 71), aux(601, 99)]), deviceId: "dev1")
        let rows = try await s.spo2PctSamples(deviceId: "dev1", from: 0, to: 1_000)
        XCTAssertEqual(rows.map(\.ts), [600, 601])
        XCTAssertEqual(rows.map(\.pct), [96, 95])
    }

    func testPerDeviceScoping() async throws {
        let s = try await store()
        try await s.upsertDevice(id: "dev2", mac: nil, name: nil)
        _ = try await s.insert(Streams(v18Aux: [aux(700, 97)]), deviceId: "dev1")
        _ = try await s.insert(Streams(v18Aux: [aux(700, 92)]), deviceId: "dev2")
        let d1 = try await s.spo2PctSamples(deviceId: "dev1", from: 0, to: 1_000)
        let d2 = try await s.spo2PctSamples(deviceId: "dev2", from: 0, to: 1_000)
        XCTAssertEqual(d1.map(\.pct), [97])
        XCTAssertEqual(d2.map(\.pct), [92])
    }

    // MARK: - Retention

    /// The aux sweep cuts the aux table to its cap and every percentage survives it.
    func testSpo2SurvivesTheAuxPrune() async throws {
        let s = try await store()
        let samples = (0..<40).map { aux(1_000 + $0, 90 + ($0 % 8)) }
        _ = try await s.insert(Streams(v18Aux: samples), deviceId: "dev1",
                               v18AuxRetentionRows: 1, v18AuxPruneEveryRows: 1)
        let auxRows = try await s.v18AuxCountForTest()
        XCTAssertEqual(auxRows, 1)
        let rows = try await s.spo2PctSamples(deviceId: "dev1", from: 0, to: 10_000)
        XCTAssertEqual(rows.map(\.ts), Array(1_000..<1_040))
        XCTAssertEqual(rows.map(\.pct), (0..<40).map { 90 + ($0 % 8) })
    }

    func testRepeatedPrunesNeverErodeTheRows() async throws {
        let s = try await store()
        for batch in 0..<5 {
            let samples = (0..<10).map { aux(2_000 + batch * 10 + $0, 95) }
            _ = try await s.insert(Streams(v18Aux: samples), deviceId: "dev1",
                                   v18AuxRetentionRows: 2, v18AuxPruneEveryRows: 1)
        }
        let banked = try await s.spo2PctCountForTest()
        let auxRows = try await s.v18AuxCountForTest()
        XCTAssertEqual(banked, 50)
        XCTAssertLessThanOrEqual(auxRows, 12)
    }

    // MARK: - Privacy

    /// A table that is never pruned makes "delete this device's data" matter more, not less.
    func testDeleteAllDataClearsTheRows() async throws {
        let s = try await store()
        _ = try await s.insert(Streams(v18Aux: [aux(3_000, 96)]), deviceId: "dev1")
        let before = try await s.spo2PctCountForTest()
        XCTAssertEqual(before, 1)
        XCTAssertTrue(DeviceRegistryStore.deviceScopedTables.contains("spo2PctSample"))
        try await s.deleteAllData(deviceId: "dev1")
        let after = try await s.spo2PctCountForTest()
        XCTAssertEqual(after, 0)
    }

    // MARK: - Every writer, the backfill and other lineages

    private func migrated() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue)
        return queue
    }

    private func pcts(_ db: Database) throws -> [Int] {
        try Int.fetchAll(db, sql: "SELECT pct FROM spo2PctSample ORDER BY deviceId, ts")
    }

    /// Android stores v18 aux rows with its own SQL through the core (`CoreWhoopDao.insertV18Aux`), not
    /// through `StreamStore.insert`. The trigger fills the table for that writer too.
    func testAHostSqlInsertFillsTheTable() throws {
        let queue = try migrated()
        try queue.write { db in
            for (ts, v) in [(10, 97), (11, 0x88), (12, 70)] {
                try db.execute(sql: "INSERT OR IGNORE INTO `v18AuxSample` (`deviceId`, `ts`, `fields`) VALUES (?, ?, ?)",
                               arguments: ["dev1", ts, V18AuxCodec.pack(V18AuxSample(ts: ts, recordIndex: ts, auxByte82: v))])
            }
            // A duplicate the host ignores inserts no row and fires nothing.
            try db.execute(sql: "INSERT OR IGNORE INTO `v18AuxSample` (`deviceId`, `ts`, `fields`) VALUES (?, ?, ?)",
                           arguments: ["dev1", 10, V18AuxCodec.pack(V18AuxSample(ts: 10, recordIndex: 10, auxByte82: 80))])
            XCTAssertEqual(try self.pcts(db), [97, 70])
            // The insert counter the compact layout keeps moves with the rows.
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'spo2PctSample'"), 2)
        }
    }

    /// The SQL decode against `V18AuxCodec.unpack` over every presence pattern of the eleven slots ahead of
    /// `@82`, with and without the slots after it, for in-band, edge and out-of-band values. A fixed blob
    /// offset would pass only the all-present pattern.
    func testTheTriggerDecodeAgreesWithTheCodecForEveryPresencePattern() throws {
        let queue = try migrated()
        let values = [0, 1, 69, 70, 71, 97, 100, 101, 127, 0x80, 0xA8, 0xFF]
        var expected: [Int] = []
        try queue.write { db in
            var ts = 0
            for pattern in 0..<(1 << 11) {
                for (i, v) in values.enumerated() {
                    ts += 1
                    var slots = [Int?](repeating: nil, count: V18AuxSlot.allCases.count)
                    for slot in 0..<11 where pattern & (1 << slot) != 0 {
                        // Values that would read as in-band if the decode landed on the wrong byte.
                        slots[slot] = 80 + slot
                    }
                    slots[V18AuxSlot.auxByte82.rawValue] = v
                    if i % 2 == 0 {
                        for slot in 12..<slots.count { slots[slot] = 90 + slot }
                    }
                    let sample = V18AuxSample(ts: ts, slotValues: slots)
                    let blob = V18AuxCodec.pack(sample)
                    try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', ?, ?)",
                                   arguments: [ts, blob])
                    // `@82` alone is a 4.0's unconfirmed candidate and is left out.
                    let alone = pattern == 0 && i % 2 != 0
                    if !alone, let decoded = V18AuxCodec.unpack(blob, ts: ts).auxByte82, spo2CandidateInBand.contains(decoded) {
                        expected.append(decoded)
                    }
                }
            }
            XCTAssertEqual(try self.pcts(db), expected)
        }
        XCTAssertEqual(expected.count, (1 << 11) * 4 - 2)   // 70, 71, 97, 100; 70 and 97 alone are a 4.0 blob
    }

    /// A truncated blob, an unknown format version and a text value bank nothing, as `unpack` reads them.
    func testMalformedBlobsBankNothing() throws {
        let queue = try migrated()
        let good = V18AuxCodec.pack(V18AuxSample(ts: 1, recordIndex: 7, auxByte82: 97))
        var wrongVersion = good
        wrongVersion[0] = 3
        let truncated = good.prefix(good.count - 1)
        try queue.write { db in
            for (ts, value) in [(1, Data(truncated).databaseValue), (2, wrongVersion.databaseValue),
                                (3, Data([2]).databaseValue), (4, "x".databaseValue)] {
                try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', ?, ?)",
                               arguments: [ts, value])
            }
            XCTAssertEqual(try self.pcts(db), [])
        }
        XCTAssertNil(V18AuxCodec.unpack(Data(truncated), ts: 1).auxByte82)
        XCTAssertNil(V18AuxCodec.unpack(wrongVersion, ts: 2).auxByte82)
    }

    /// The aux rows a store already holds when v133 runs are copied in, so the last week is kept too.
    func testV133BackfillsFromTheStoredAuxRows() throws {
        let queue = try DatabaseQueue()
        let migrator = WhoopStore.makeMigrator()
        try migrator.migrate(queue, upTo: "v132-older-strap-records")
        try queue.write { db in
            let rows: [(String, Int, Int?)] = [("dev1", 100, 96), ("dev1", 101, 0x88), ("dev2", 100, 91),
                                               ("dev1", 102, nil)]
            for (device, ts, v) in rows {
                let sample = V18AuxSample(ts: ts, recordIndex: ts, statusWord: 3, auxByte82: v)
                try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES (?, ?, ?)",
                               arguments: [device, ts, V18AuxCodec.pack(sample)])
            }
        }
        try migrator.migrate(queue)
        try queue.read { db in
            XCTAssertEqual(try self.pcts(db), [96, 91])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'spo2PctSample'"), 2)
        }
    }

    /// A store from the vishk23 lineage already has `spo2PctSample` (rowid layout, `v34-spo2-pct-durable`),
    /// holding readings older than any aux row. v133 keeps them, converts the table and adds the backfill
    /// without replacing a reading it already has.
    func testAStoreThatAlreadyHasTheTableConverges() throws {
        let queue = try DatabaseQueue()
        let migrator = WhoopStore.makeMigrator()
        try migrator.migrate(queue, upTo: "v132-older-strap-records")
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE spo2PctSample (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, pct INTEGER NOT NULL,
                                            PRIMARY KEY (deviceId, ts))
                """)
            try db.execute(sql: "INSERT INTO spo2PctSample (deviceId, ts, pct) VALUES ('dev1', 10, 95), ('dev1', 100, 93)")
            for (ts, v) in [(100, 96), (101, 94)] {
                try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', ?, ?)",
                               arguments: [ts, V18AuxCodec.pack(V18AuxSample(ts: ts, recordIndex: ts, auxByte82: v))])
            }
        }
        try migrator.migrate(queue)
        try queue.read { db in
            XCTAssertEqual(try Row.fetchAll(db, sql: "SELECT ts, pct FROM spo2PctSample ORDER BY ts")
                            .map { [$0["ts"] as Int, $0["pct"] as Int] }, [[10, 95], [100, 93], [101, 94]])
            XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: "spo2PctSample"))
        }
        try queue.write { db in
            try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', 200, ?)",
                           arguments: [V18AuxCodec.pack(V18AuxSample(ts: 200, recordIndex: 200, auxByte82: 98))])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT pct FROM spo2PctSample WHERE ts = 200"), 98)
        }
    }

    /// A conversion deferred for want of room happens on a later open while the trigger exists. The rebuild
    /// keeps the rows and the trigger keeps working on the rebuilt table.
    ///
    /// Apple's SQLite ships with `legacy_alter_table` on, the one built for Android and Linux with it off, where a
    /// rename checks every trigger in the schema. Off here, so this Mac tests what Android runs.
    func testADeferredConversionKeepsTheTrigger() throws {
        let queue = try migrated()
        try queue.inDatabase { try $0.execute(sql: "PRAGMA legacy_alter_table = OFF") }
        try queue.write { db in
            try db.execute(sql: "DROP TABLE spo2PctSample")
            try db.execute(sql: """
                CREATE TABLE spo2PctSample (deviceId TEXT NOT NULL, ts INTEGER NOT NULL, pct INTEGER NOT NULL,
                                            PRIMARY KEY (deviceId, ts))
                """)
            try db.execute(sql: "INSERT INTO spo2PctSample (deviceId, ts, pct) VALUES ('dev1', 10, 95)")
        }
        let converted = try CompactSampleLayout.compactRemaining(queue, freeBytes: { _ in nil })
        XCTAssertEqual(converted, ["spo2PctSample"])
        try queue.write { db in
            XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: "spo2PctSample"))
            try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', 20, ?)",
                           arguments: [V18AuxCodec.pack(V18AuxSample(ts: 20, recordIndex: 20, auxByte82: 97))])
            XCTAssertEqual(try self.pcts(db), [95, 97])
            XCTAssertEqual(try Int.fetchOne(db, sql: "PRAGMA legacy_alter_table"), 0, "the connection is left as it was")
        }
    }

    /// The aux table's own deferred conversion (v101 without room) drops and rebuilds `v18AuxSample`; the
    /// trigger on it is recreated with it.
    func testTheAuxTablesOwnRebuildKeepsTheTrigger() throws {
        let queue = try migrated()
        try queue.write { db in
            try CompactSampleLayout.rebuildWithoutRowid(db, table: "v18AuxSample")
            try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES ('dev1', 30, ?)",
                           arguments: [V18AuxCodec.pack(V18AuxSample(ts: 30, recordIndex: 30, auxByte82: 99))])
            XCTAssertEqual(try self.pcts(db), [99])
        }
    }
}
