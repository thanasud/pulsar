import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// v100 to v103 rebuild the per-second streams without a rowid (`CompactSampleLayout`). The fixture is a
/// store at v99 holding rows in all four tables, inserted OUT of key order (so the rowid order the old
/// layout kept differs from the key order the new one keeps), under two device ids, with NULLs in every
/// nullable column, a REAL and a BLOB column, and an ignored duplicate. Everything that must not change is
/// compared value by value across the migration; what must change (no rowid, no autoindex) is checked too.
final class CompactSampleLayoutTests: XCTestCase {
    private let lastOldMigration = "v99-workout-recording-follows-key"
    private static let tables = Array(CompactSampleLayout.tables.prefix(4))

    private func tempPath() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("compact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("whoop.sqlite").path
    }

    /// A v99 store with the fixture rows. Returns nothing; the file is closed when the queue goes away.
    private func makeV99Store(at path: String) throws {
        let queue = try DatabaseQueue(path: path)
        try WhoopStore.makeMigrator().migrate(queue, upTo: lastOldMigration)
        try queue.write { db in
            for (device, ts) in [("my-whoop", 30), ("my-whoop", 10), ("whoop-OTHER", 20), ("my-whoop", 20),
                                 ("whoop-OTHER", 5), ("my-whoop", 40)] {
                try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter, activityClass) VALUES (?, ?, ?, ?)",
                               arguments: [device, ts, ts * 3, ts == 20 ? nil : ts % 3])
                try db.execute(sql: "INSERT INTO sleepStateSample (deviceId, ts, state, rawByte) VALUES (?, ?, ?, ?)",
                               arguments: [device, ts, ts % 4, ts == 10 ? nil : ts + 128])
                try db.execute(sql: "INSERT INTO ppgHrSample (deviceId, ts, bpm, conf) VALUES (?, ?, ?, ?)",
                               arguments: [device, ts, 50.5 + Double(ts), 0.25])
                try db.execute(sql: "INSERT INTO v18AuxSample (deviceId, ts, fields) VALUES (?, ?, ?)",
                               arguments: [device, ts, Data([UInt8(ts), 0, 255, UInt8(ts % 7)])])
                try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, ?)",
                               arguments: [device, ts, 60])
            }
            // A duplicate key is ignored before the migration and keeps the first row.
            try db.execute(sql: "INSERT OR IGNORE INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 10, 999)")
            XCTAssertEqual(db.changesCount, 0)
            // A deleted row leaves the highest rowid above the row count, as on a real store.
            try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 5, 1)")
            try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 50, 1)")
            try db.execute(sql: "DELETE FROM stepSample WHERE deviceId = 'my-whoop' AND ts = 5")
        }
    }

    private static func snapshot(_ db: Database, _ table: String) throws -> [[DatabaseValue]] {
        try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY deviceId, ts").map { Array($0.databaseValues) }
    }

    private static func columns(_ db: Database, _ table: String) throws -> [[DatabaseValue]] {
        try Row.fetchAll(db, sql: "SELECT cid, name, type, \"notnull\", dflt_value, pk FROM pragma_table_info(?)",
                         arguments: [table]).map { Array($0.databaseValues) }
    }

    func testMigrationKeepsEveryRowColumnAndKeyAndDropsTheRowidAndAutoindex() async throws {
        let path = try tempPath()
        try makeV99Store(at: path)
        typealias Captured = (rows: [String: [[DatabaseValue]]], columns: [String: [[DatabaseValue]]],
                              frontier: [String: Int])
        let captured: Captured = try await DatabaseQueue(path: path).read { db in
            var out: Captured = ([:], [:], [:])
            for table in Self.tables {
                out.rows[table] = try Self.snapshot(db, table)
                out.columns[table] = try Self.columns(db, table)
                out.frontier[table] = try Int.fetchOne(db, sql: "SELECT MAX(rowid) FROM \(table)")
                XCTAssertFalse(try CompactSampleLayout.isWithoutRowid(db, table: table))
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE tbl_name = ? AND rootpage > 0",
                                                arguments: [table]), 2, "\(table): the table and its autoindex")
            }
            return out
        }
        let (before, columnsBefore, frontierBefore) = captured
        XCTAssertEqual(frontierBefore["stepSample"], 8, "seven rows, one ignored duplicate, one deleted row")

        let store = try await WhoopStore(path: path)   // what a launch or a restored older backup does
        try await store.registryWriter.read { db in
            for table in Self.tables {
                XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: table), table)
                XCTAssertEqual(try Self.snapshot(db, table), before[table], "\(table): rows changed")
                XCTAssertEqual(try Self.columns(db, table), columnsBefore[table], "\(table): columns changed")
                XCTAssertEqual(try db.primaryKey(table).columns, ["deviceId", "ts"])
                // One B-tree per table: the key index IS the table (`index_list` still names the PRIMARY KEY,
                // but `sqlite_master` holds no separate index for it).
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE tbl_name = ? AND rootpage > 0",
                                                arguments: [table]), 1, "\(table): a second B-tree is left")
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = ?",
                                                arguments: [table]), frontierBefore[table])
                XCTAssertThrowsError(try Int.fetchOne(db, sql: "SELECT rowid FROM \(table)"))
            }
            // The push-paged streams follow in v106 to v113 (`CompactPushedStreamsTests`).
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations WHERE identifier LIKE 'v10_-compact-%' AND identifier < 'v104' ORDER BY identifier"),
                           ["v100-compact-ppgHrSample", "v101-compact-v18AuxSample",
                            "v102-compact-sleepStateSample", "v103-compact-stepSample"])
            XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA integrity_check"), "ok")
        }
        // The fingerprint reads the counter, seeded with the old rowid frontier: same value as before.
        let fingerprint = try await store.analysisFingerprint()
        XCTAssertTrue(fingerprint.contains("|p\(frontierBefore["ppgHrSample"]!)|"), fingerprint)
        XCTAssertTrue(fingerprint.contains("|s\(frontierBefore["sleepStateSample"]!)|"), fingerprint)
        XCTAssertTrue(fingerprint.contains("|z\(frontierBefore["stepSample"]!)|"), fingerprint)
        let estimates = try await store.storageRowEstimates()
        XCTAssertEqual(estimates["steps"], 8)
        XCTAssertEqual(estimates["sleepState"], 6)
        XCTAssertEqual(estimates["v18Aux"], 6)
        XCTAssertEqual(estimates["hr"], 6)
    }

    /// Dedupe is the same after the migration: the same conflict target, the first row kept, the counter
    /// (and so the fingerprint) moved only by a row that was really inserted.
    func testDedupeAndCounterAfterMigration() async throws {
        let path = try tempPath()
        try makeV99Store(at: path)
        let store = try await WhoopStore(path: path)
        let start = try await store.analysisFingerprint()

        // StreamStore's path: ON CONFLICT(deviceId, ts) DO NOTHING.
        try await store.insert(Streams(steps: [StepSample(ts: 10, counter: 12345, activityClass: 2)],
                                       sleepState: [SleepStateSample(ts: 10, state: 3, rawByte: 1)],
                                       ppgHr: [PpgHrSample(ts: 10, bpm: 200, conf: 1)]),
                               deviceId: "my-whoop")
        let afterDuplicates = try await store.analysisFingerprint()
        XCTAssertEqual(afterDuplicates, start, "an ignored duplicate moved the fingerprint")
        try await store.registryWriter.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT counter FROM stepSample WHERE deviceId = 'my-whoop' AND ts = 10"), 30)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT state FROM sleepStateSample WHERE deviceId = 'my-whoop' AND ts = 10"), 2)
            XCTAssertEqual(try Double.fetchOne(db, sql: "SELECT bpm FROM ppgHrSample WHERE deviceId = 'my-whoop' AND ts = 10"), 60.5)
        }

        try await store.insert(Streams(steps: [StepSample(ts: 60, counter: 1, activityClass: nil)],
                                       sleepState: [SleepStateSample(ts: 60, state: 1)]),
                               deviceId: "my-whoop")
        let afterNew = try await store.analysisFingerprint()
        XCTAssertNotEqual(afterNew, start)
        XCTAssertTrue(afterNew.contains("|z9"), afterNew)
        XCTAssertTrue(afterNew.contains("|s7|"), afterNew)

        // Android's path (CoreWhoopDao through CoreSql): INSERT OR IGNORE, one statement per row.
        try await store.registryWriter.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO stepSample (deviceId, ts, counter, activityClass) VALUES ('my-whoop', 60, 2, 1)")
            XCTAssertEqual(db.changesCount, 0)
            try db.execute(sql: "INSERT OR IGNORE INTO stepSample (deviceId, ts, counter, activityClass) VALUES ('my-whoop', 70, 2, 1)")
            XCTAssertEqual(db.changesCount, 1, "the counting trigger must not add to the statement's changes")
            XCTAssertThrowsError(try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 70, 3)"),
                                 "a plain INSERT of a taken key still fails on the PRIMARY KEY")
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 10)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT counter FROM stepSample WHERE deviceId = 'my-whoop' AND ts = 70"), 2)
        }
    }

    /// Each table converts in its own migration. One that fails (the app killed, the disk full) rolls back
    /// whole: the table keeps its old layout and every row, and the next open converts it.
    func testAnInterruptedConversionLeavesTheTableAsItWasAndTheNextOpenFinishes() async throws {
        let path = try tempPath()
        try makeV99Store(at: path)
        do {
            let queue = try DatabaseQueue(path: path)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v101-compact-v18AuxSample")
            let stepsBefore = try await queue.read { try Self.snapshot($0, "stepSample") }
            struct Killed: Error {}
            XCTAssertThrowsError(try queue.inTransaction { db in
                try CompactSampleLayout.migrate(db, table: "stepSample", freeBytes: nil)
                throw Killed()
            })
            try await queue.read { db in
                XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: "ppgHrSample"))
                XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: "v18AuxSample"))
                XCTAssertFalse(try CompactSampleLayout.isWithoutRowid(db, table: "sleepStateSample"))
                XCTAssertFalse(try CompactSampleLayout.isWithoutRowid(db, table: "stepSample"))
                XCTAssertEqual(try Self.snapshot(db, "stepSample"), stepsBefore)
                XCTAssertNil(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"))
                XCTAssertFalse(try db.tableExists("stepSample_compact"))
            }
        }
        let store = try await WhoopStore(path: path)
        try await store.registryWriter.read { db in
            for table in Self.tables { XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: table), table) }
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM stepSample"), 7)
        }
    }

    /// Running a table's conversion again (a resumed or repeated migration) changes nothing and leaves
    /// one counting trigger, so an insert still counts once.
    func testConversionIsIdempotent() throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 1, 1), ('my-whoop', 2, 2)")
            try CompactSampleLayout.migrate(db, table: "stepSample", freeBytes: nil)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 2)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = 'stepSample'"), 1)
            try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 3, 3)")
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 3)
        }
    }

    /// A phone without room for the copy: the migration converts nothing (so the store still opens), the
    /// counter is kept on the old layout, and a later open with room finishes the conversion without
    /// touching the counter, so the fingerprint does not jump.
    func testWithoutRoomTheTableKeepsItsLayoutAndALaterOpenConvertsIt() throws {
        let path = try tempPath()
        try makeV99Store(at: path)
        do {
            let queue = try DatabaseQueue(path: path)
            try queue.write { db in
                for table in Self.tables { try CompactSampleLayout.migrate(db, table: table, freeBytes: 1_000) }
            }
            try queue.read { db in
                for table in Self.tables {
                    XCTAssertFalse(try CompactSampleLayout.isWithoutRowid(db, table: table), table)
                    XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = ?",
                                                    arguments: [table]), 1, table)
                }
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 8)
            }
            try queue.write { db in
                try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 61, 1)")
            }
            XCTAssertEqual(try CompactSampleLayout.compactRemaining(queue, freeBytes: { _ in 1_000 }), [],
                           "still no room: nothing converts")
            // Every listed stream still in the old layout converts, the push-paged ones of v106 to v113 included.
            // A v99 store has no `whoop4AuxSample` or `spo2PctSample` yet: v114 and v133 create them, already compact.
            XCTAssertEqual(try CompactSampleLayout.compactRemaining(queue, freeBytes: { _ in nil }),
                           CompactSampleLayout.tables.filter { $0 != "whoop4AuxSample" && $0 != "spo2PctSample" })
            XCTAssertEqual(try CompactSampleLayout.compactRemaining(queue, freeBytes: { _ in nil }), [],
                           "a compact store has nothing left to convert")
            try queue.read { db in
                for table in Self.tables {
                    XCTAssertTrue(try CompactSampleLayout.isWithoutRowid(db, table: table), table)
                    XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = ?",
                                                    arguments: [table]), 1, table)
                }
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 9)
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM stepSample"), 8)
            }
            try queue.write { db in
                try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES ('my-whoop', 62, 1)")
                XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT inserted FROM rawStreamCounter WHERE tableName = 'stepSample'"), 10)
            }
        }
    }

    /// The room estimate grows with the table: 64 bytes a row plus a fixed reserve.
    func testRoomEstimate() throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v103-compact-stepSample")   // hrSample still has its rowid
        try queue.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 60), ('my-whoop', 2, 60)")
            XCTAssertEqual(try CompactSampleLayout.bytesNeeded(db, table: "hrSample"), 2 * 64 + 256 * 1_048_576)
            XCTAssertTrue(try CompactSampleLayout.hasRoom(db, table: "hrSample", freeBytes: nil))
            XCTAssertFalse(try CompactSampleLayout.hasRoom(db, table: "hrSample", freeBytes: 256 * 1_048_576))
            XCTAssertNil(CompactSampleLayout.freeBytes(db), "an in-memory store has no volume")
        }
    }

    /// The one-WHOOP fold moves rows in chunks; a table without a rowid is chunked by its key instead and
    /// keeps the canonical row on a clash, exactly as the rowid path does.
    func testFoldMovesACompactTableInKeyChunksAndKeepsTheCanonicalRow() throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue)
        try queue.write { db in
            for (device, ts, counter) in [("my-whoop", 2, 61), ("whoop-OLD", 1, 1), ("whoop-OLD", 2, 99),
                                          ("whoop-OLD", 3, 3), ("whoop-OLD", 4, 4), ("whoop-OLD", 5, 5)] {
                try db.execute(sql: "INSERT INTO stepSample (deviceId, ts, counter) VALUES (?, ?, ?)",
                               arguments: [device, ts, counter])
            }
        }
        var moved: [Int] = []
        while true {
            let n = try WhoopRowFold.moveChunk(writer: queue, table: "stepSample", from: "whoop-OLD",
                                               to: "my-whoop", chunkSize: 2)
            if n == 0 { break }
            moved.append(n)
        }
        XCTAssertEqual(moved, [2, 2, 1])
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT deviceId, ts, counter FROM stepSample ORDER BY ts")
            XCTAssertEqual(rows.map { $0["deviceId"] as String }, Array(repeating: "my-whoop", count: 5))
            XCTAssertEqual(rows.map { $0["counter"] as Int }, [1, 61, 3, 4, 5])
        }
    }

    /// The conversion copies whole tables in one transaction each, so the WAL grows to about the largest
    /// table copied (536 MB for stepSample on a real store) and nothing else truncates it until a backup.
    /// An open that migrated must hand the space back at once: a nearly full phone is who needs it.
    func testAnOpenThatMigratedLeavesNoWriteAheadLog() async throws {
        let path = try tempPath()
        try makeV99Store(at: path)
        let store = try await WhoopStore(path: path)
        let walBytes = (try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? Int) ?? 0
        XCTAssertEqual(walBytes, 0, "the open's migration WAL must be checkpointed and truncated")
        _ = store
    }
}
