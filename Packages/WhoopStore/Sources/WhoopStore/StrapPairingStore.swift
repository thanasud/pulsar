import Foundation
import GRDB
import WhoopProtocol

/// When a WHOOP was paired with this app, and the records on it that are older than that.
///
/// A strap that was worn before it was paired here still holds up to about two weeks of records. They may be the
/// wearer's own (a new phone, a reinstall) or someone else's (a used strap), and no byte of a record tells which. So
/// they are neither scored nor thrown away: they go into `olderStrapRecord`, a table of their own that no reader of
/// the sample tables can reach, until the wearer says Keep or Delete. The strap hands its history over oldest first
/// and only moves on once a chunk is acknowledged, so an older chunk that was left unacknowledged would hold back
/// every newer night behind it.
///
/// The columns are named `strapId`, not `deviceId`, on purpose: everything that walks "every table with a device id"
/// (exports, the merge of two WHOOP entries, the self-hosted push) passes them by.
public struct StrapPairing: Equatable, Sendable {
    public let id: Int64
    public let strapId: String
    public let peripheralId: String
    /// Unix seconds. A record dated before this is older than the pairing. 0 for a strap that was already in use
    /// here before this rule existed: nothing on it is ever set aside.
    public let pairedAt: Int
    /// When a chunk recorded after the pairing arrived, so everything older has come. Nil while it has not.
    public let passedAt: Int?
    /// When the last older records were set aside.
    public let lastHeldAt: Int?
    /// Set while the wearer's Keep is being carried out, so an interrupted one goes on.
    public let keepSince: Int?
    /// The first moment that was filled in and has not been scored yet.
    public let scoreFrom: Int?

    public init(id: Int64, strapId: String, peripheralId: String, pairedAt: Int, passedAt: Int? = nil,
                lastHeldAt: Int? = nil, keepSince: Int? = nil, scoreFrom: Int? = nil) {
        self.id = id; self.strapId = strapId; self.peripheralId = peripheralId; self.pairedAt = pairedAt
        self.passedAt = passedAt; self.lastHeldAt = lastHeldAt; self.keepSince = keepSince; self.scoreFrom = scoreFrom
    }
}

/// The records of one history chunk that fall into one quarter of an hour, as the strap sent them, with the clock
/// they have to be read with. A quarter of an hour, because every time zone's midnight falls on one: a whole number
/// of these is always a day.
public struct HeldStrapRecords: Equatable, Sendable {
    public static let bucketSeconds = 900

    public let bucket: Int
    public let firstTs: Int
    public let lastTs: Int
    public let family: String
    public let deviceClockRef: Int
    public let wallClockRef: Int
    public let frames: [[UInt8]]

    public init(firstTs: Int, lastTs: Int, family: String, deviceClockRef: Int, wallClockRef: Int, frames: [[UInt8]]) {
        self.bucket = Self.bucket(of: firstTs)
        self.firstTs = firstTs; self.lastTs = lastTs; self.family = family
        self.deviceClockRef = deviceClockRef; self.wallClockRef = wallClockRef; self.frames = frames
    }

    public static func bucket(of ts: Int) -> Int { Int((Double(ts) / Double(bucketSeconds)).rounded(.down)) * bucketSeconds }

    /// Frames as one blob: each preceded by its length (little-endian UInt32).
    static func pack(_ frames: [[UInt8]]) -> Data {
        var out = Data(capacity: frames.reduce(0) { $0 + $1.count + 4 })
        for frame in frames {
            withUnsafeBytes(of: UInt32(frame.count).littleEndian) { out.append(contentsOf: $0) }
            out.append(contentsOf: frame)
        }
        return out
    }

    static func unpack(_ data: Data) -> [[UInt8]] {
        let bytes = [UInt8](data)
        var out: [[UInt8]] = []
        var at = 0
        while at + 4 <= bytes.count {
            let length = Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
            guard length <= bytes.count - at - 4 else { break }
            out.append(Array(bytes[(at + 4)..<(at + 4 + length)]))
            at += 4 + length
        }
        return out
    }

    /// FNV-1a over the packed bytes: the same records sent again are the same row.
    static func digest(_ data: Data) -> Int64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return Int64(bitPattern: hash)
    }
}

/// What is set aside for one quarter of an hour: enough to count days without reading a single record.
public struct HeldStrapSpan: Equatable, Sendable {
    public let bucket: Int
    public let firstTs: Int
    public let lastTs: Int
    public let records: Int
    /// Keep left it out, because its day already holds something.
    public let skipped: Bool

    public init(bucket: Int, firstTs: Int, lastTs: Int, records: Int, skipped: Bool) {
        self.bucket = bucket; self.firstTs = firstTs; self.lastTs = lastTs
        self.records = records; self.skipped = skipped
    }
}

/// The schema and the rows a pairing opens by itself.
enum StrapPairingSchema {
    /// `IF NOT EXISTS` throughout: a restore lays these tables into a backup from before them, and the migration
    /// then finds them there.
    static let tablesSQL = """
        CREATE TABLE IF NOT EXISTS strapPairing (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          strapId TEXT NOT NULL,
          peripheralId TEXT NOT NULL,
          pairedAt INTEGER NOT NULL,
          passedAt INTEGER,
          lastHeldAt INTEGER,
          keepSince INTEGER,
          scoreFrom INTEGER
        );
        CREATE TABLE IF NOT EXISTS olderStrapRecord (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          pairingId INTEGER NOT NULL REFERENCES strapPairing(id) ON DELETE CASCADE,
          bucket INTEGER NOT NULL,
          digest INTEGER NOT NULL,
          firstTs INTEGER NOT NULL,
          lastTs INTEGER NOT NULL,
          records INTEGER NOT NULL,
          family TEXT NOT NULL,
          deviceClockRef INTEGER NOT NULL,
          wallClockRef INTEGER NOT NULL,
          skipped INTEGER NOT NULL DEFAULT 0,
          frames BLOB NOT NULL
        );
        CREATE UNIQUE INDEX IF NOT EXISTS olderStrapRecord_bucket ON olderStrapRecord(pairingId, bucket, digest);
        """

    /// A WHOOP row that gains a strap opens a pairing: a row written with one, or a row that had none so far (the
    /// seeded WHOOP entry adopting the strap that connected). Triggers, because both apps write this table from
    /// several places and every one of them has to count.
    ///
    /// Not a new pairing: a row that already holds heart rate (an install from before this rule, a restored backup)
    /// and a strap another row names (the row is being renamed or merged). A strap taking over the WHOOP entry from
    /// another one is `noteTakeOver`.
    static let triggersSQL: String = {
        let conditions = """
            WHEN NEW.peripheralId IS NOT NULL AND NEW.peripheralId != ''
              AND (NEW.id = 'my-whoop' OR NEW.id LIKE 'whoop-%')
              AND NOT EXISTS (SELECT 1 FROM hrSample WHERE deviceId = NEW.id)
              AND NOT EXISTS (SELECT 1 FROM pairedDevice o
                              WHERE o.id != NEW.id AND lower(o.peripheralId) = lower(NEW.peripheralId))
              AND NOT EXISTS (SELECT 1 FROM strapPairing p
                              WHERE lower(p.peripheralId) = lower(NEW.peripheralId))
            """
        let open = """
            BEGIN
              INSERT INTO strapPairing (strapId, peripheralId, pairedAt)
              VALUES (NEW.id, NEW.peripheralId, CAST(strftime('%s', 'now') AS INTEGER));
            END;
            """
        return """
            CREATE TRIGGER IF NOT EXISTS strapPairing_newRow AFTER INSERT ON pairedDevice
            \(conditions)
            \(open)
            CREATE TRIGGER IF NOT EXISTS strapPairing_adopted AFTER UPDATE OF peripheralId ON pairedDevice
            \(conditions) AND (OLD.peripheralId IS NULL OR OLD.peripheralId = '')
            \(open)
            """
    }()

    static func create(_ db: Database) throws {
        try db.execute(sql: tablesSQL)
        try db.execute(sql: triggersSQL)
    }
}

extension StrapPairing {
    init(row: Row) {
        self.init(id: row["id"], strapId: row["strapId"], peripheralId: row["peripheralId"], pairedAt: row["pairedAt"],
                  passedAt: row["passedAt"], lastHeldAt: row["lastHeldAt"], keepSince: row["keepSince"],
                  scoreFrom: row["scoreFrom"])
    }

    /// The pairing in force for a strap's rows: the one of the strap its row names now, whatever id that strap had
    /// before. A row without a strap (a restored backup that has not connected yet) keeps its newest one.
    static func current(_ db: Database, strapId: String) throws -> StrapPairing? {
        let named = try String.fetchOne(db, sql: """
            SELECT peripheralId FROM pairedDevice WHERE id = ? AND peripheralId IS NOT NULL AND peripheralId != ''
            """, arguments: [strapId])
        let row = try named.map {
            try Row.fetchOne(db, sql: """
                SELECT * FROM strapPairing WHERE lower(peripheralId) = lower(?) ORDER BY pairedAt DESC, id DESC LIMIT 1
                """, arguments: [$0])
        } ?? Row.fetchOne(db, sql: """
            SELECT * FROM strapPairing WHERE strapId = ? ORDER BY pairedAt DESC, id DESC LIMIT 1
            """, arguments: [strapId])
        return row.map(StrapPairing.init(row:))
    }

    /// The WHOOP entry is about to name another strap. A strap that never was here opens a pairing. One that was
    /// comes back with the moment it was first paired: what it recorded since belongs to the wearer. Called before
    /// the row changes.
    static func noteTakeOver(_ db: Database, strapId: String, peripheralId: String, now: Int) throws {
        guard !peripheralId.isEmpty else { return }
        let old = try String.fetchOne(db, sql: "SELECT peripheralId FROM pairedDevice WHERE id = ?", arguments: [strapId])
        if let old, old.lowercased() == peripheralId.lowercased() { return }
        func isKnown(_ peripheral: String) throws -> Bool {
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM strapPairing WHERE lower(peripheralId) = lower(?))",
                              arguments: [peripheral]) ?? false
        }
        func note(_ peripheral: String, pairedAt: Int, passedAt: Int?) throws {
            try db.execute(sql: "INSERT INTO strapPairing (strapId, peripheralId, pairedAt, passedAt) VALUES (?, ?, ?, ?)",
                           arguments: [strapId, peripheral, pairedAt, passedAt])
        }
        // The strap that leaves was in use here before this rule: remember it, or it would come back as a new one.
        if let old, !old.isEmpty, try !isKnown(old) { try note(old, pairedAt: 0, passedAt: now) }
        if try isKnown(peripheralId) { return }
        let recordedElsewhere = try Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM pairedDevice d WHERE d.id != ? AND lower(d.peripheralId) = lower(?)
                           AND EXISTS (SELECT 1 FROM hrSample h WHERE h.deviceId = d.id))
            """, arguments: [strapId, peripheralId]) ?? false
        try note(peripheralId, pairedAt: recordedElsewhere ? 0 : now, passedAt: recordedElsewhere ? now : nil)
    }

    /// The same strap under another id (its serial became known, two WHOOP entries became one): the open question
    /// goes with it.
    static func reKey(_ db: Database, from: String, to: String) throws {
        try db.execute(sql: "UPDATE strapPairing SET strapId = ? WHERE strapId = ?", arguments: [to, from])
    }
}

extension WhoopStore {
    /// The pairing in force for this strap, or nil for one that was paired before the rule existed.
    public func strapPairing(strapId: String) async throws -> StrapPairing? {
        try syncRead { try StrapPairing.current($0, strapId: strapId) }
    }

    /// Every pairing that still has something to ask, to carry on or to score, oldest first. Whatever became of the
    /// strap: a removed or replaced one keeps its question.
    public func strapPairingsWithWork() async throws -> [StrapPairing] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM strapPairing p
                WHERE p.keepSince IS NOT NULL OR p.scoreFrom IS NOT NULL
                   OR EXISTS (SELECT 1 FROM olderStrapRecord r WHERE r.pairingId = p.id)
                ORDER BY p.pairedAt, p.id
                """).map(StrapPairing.init(row:))
        }
    }

    /// Set older records aside, all of them or none. Only after this returned may their chunk be acknowledged.
    /// Returns how many frames were new: a chunk the strap sends again adds nothing.
    @discardableResult
    public func holdOlderStrapRecords(_ groups: [HeldStrapRecords], pairingId: Int64, now: Int) async throws -> Int {
        guard !groups.isEmpty else { return 0 }
        return try syncWrite { db in
            var added = 0
            for group in groups {
                let packed = HeldStrapRecords.pack(group.frames)
                try db.execute(sql: """
                    INSERT INTO olderStrapRecord (pairingId, bucket, digest, firstTs, lastTs, records, family,
                                                  deviceClockRef, wallClockRef, frames)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(pairingId, bucket, digest) DO NOTHING
                    """, arguments: [pairingId, group.bucket, HeldStrapRecords.digest(packed), group.firstTs,
                                     group.lastTs, group.frames.count, group.family, group.deviceClockRef,
                                     group.wallClockRef, packed])
                if db.changesCount > 0 { added += group.frames.count }
            }
            // Older records are still coming, whatever an earlier chunk said.
            try db.execute(sql: "UPDATE strapPairing SET lastHeldAt = ?, passedAt = NULL WHERE id = ?",
                           arguments: [now, pairingId])
            return added
        }
    }

    /// A chunk recorded after the pairing arrived: the older part is complete.
    public func noteStrapPairingPassed(_ pairingId: Int64, now: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: "UPDATE strapPairing SET passedAt = ? WHERE id = ? AND passedAt IS NULL",
                           arguments: [now, pairingId])
        }
    }

    public func heldStrapSpans(pairingId: Int64) async throws -> [HeldStrapSpan] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT bucket, MIN(firstTs) AS firstTs, MAX(lastTs) AS lastTs, SUM(records) AS records,
                       MIN(skipped) AS skipped
                FROM olderStrapRecord WHERE pairingId = ? GROUP BY bucket ORDER BY bucket
                """, arguments: [pairingId]).map {
                    HeldStrapSpan(bucket: $0["bucket"], firstTs: $0["firstTs"], lastTs: $0["lastTs"],
                                  records: $0["records"], skipped: ($0["skipped"] as Int) == 1)
                }
        }
    }

    /// The set-aside records of `[from, to)`, in the order they arrived.
    public func heldStrapRecords(pairingId: Int64, from: Int, to: Int) async throws -> [HeldStrapRecords] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM olderStrapRecord WHERE pairingId = ? AND bucket >= ? AND bucket < ? ORDER BY id
                """, arguments: [pairingId, from, to]).map {
                    HeldStrapRecords(firstTs: $0["firstTs"], lastTs: $0["lastTs"], family: $0["family"],
                                     deviceClockRef: $0["deviceClockRef"], wallClockRef: $0["wallClockRef"],
                                     frames: HeldStrapRecords.unpack($0["frames"]))
                }
        }
    }

    /// Which of `frames` are set aside now, byte for byte: for one pairing, or for any when `pairingId` is nil. The host's
    /// archive of undecodable records asks, since it holds copies of its own.
    public func heldFrames(among frames: Set<[UInt8]>, pairingId: Int64? = nil) async throws -> Set<[UInt8]> {
        guard !frames.isEmpty else { return [] }
        return try syncRead { db in
            var found = Set<[UInt8]>()
            let rows = try Data.fetchCursor(db, sql: "SELECT frames FROM olderStrapRecord WHERE ? IS NULL OR pairingId = ?",
                                            arguments: [pairingId, pairingId])
            while let packed = try rows.next() {
                for frame in HeldStrapRecords.unpack(packed) where frames.contains(frame) { found.insert(frame) }
            }
            return found
        }
    }

    /// The wearer said Keep. From here on it is carried to the end, also after the app was closed in between.
    public func beginKeepingHeldRecords(pairingId: Int64, now: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: "UPDATE strapPairing SET keepSince = COALESCE(keepSince, ?) WHERE id = ?",
                           arguments: [now, pairingId])
        }
    }

    public func endKeepingHeldRecords(pairingId: Int64) async throws {
        try syncWrite { db in
            try db.execute(sql: "UPDATE strapPairing SET keepSince = NULL WHERE id = ?", arguments: [pairingId])
        }
    }

    /// Move one day in: its rows are written and its set-aside records removed in one transaction, so a day is
    /// always in exactly one place. The day is noted for scoring in the same step.
    public func keepHeldDay(pairingId: Int64, from: Int, to: Int, streams: [Streams], strapId: String) async throws {
        try syncWrite { db in
            for part in streams { _ = try insertRows(db, part, deviceId: strapId) }
            try db.execute(sql: "DELETE FROM olderStrapRecord WHERE pairingId = ? AND bucket >= ? AND bucket < ?",
                           arguments: [pairingId, from, to])
            try db.execute(sql: "UPDATE strapPairing SET scoreFrom = MIN(COALESCE(scoreFrom, ?), ?) WHERE id = ?",
                           arguments: [from, from, pairingId])
        }
    }

    /// Leave one day where it is, because it already holds something. Nothing is removed.
    public func skipHeldDay(pairingId: Int64, from: Int, to: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                UPDATE olderStrapRecord SET skipped = 1 WHERE pairingId = ? AND bucket >= ? AND bucket < ?
                """, arguments: [pairingId, from, to])
        }
    }

    /// Remove what is set aside for a pairing, for good. The freed pages are overwritten too.
    @discardableResult
    public func deleteHeldRecords(pairingId: Int64) async throws -> Int {
        try syncWrite { db in
            let secure = try Int.fetchOne(db, sql: "PRAGMA secure_delete") ?? 0
            _ = try Int.fetchOne(db, sql: "PRAGMA secure_delete = 1")
            defer { _ = try? Int.fetchOne(db, sql: "PRAGMA secure_delete = \(secure)") }
            try db.execute(sql: "DELETE FROM olderStrapRecord WHERE pairingId = ?", arguments: [pairingId])
            let removed = db.changesCount
            try db.execute(sql: "UPDATE strapPairing SET keepSince = NULL WHERE id = ?", arguments: [pairingId])
            return removed
        }
    }

    /// The days filled in from `from` on are scored. Only then is the note removed.
    public func noteKeptDaysScored(pairingId: Int64, from: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: "UPDATE strapPairing SET scoreFrom = NULL WHERE id = ? AND scoreFrom >= ?",
                           arguments: [pairingId, from])
        }
    }

    /// Which id a kept day is written under: the entry that names the strap now, else the one it was paired as,
    /// else the one WHOOP when that entry is gone.
    public func keptDayStrapId(_ pairing: StrapPairing) async throws -> String {
        try syncRead { db in
            if let naming = try String.fetchOne(db, sql: "SELECT id FROM pairedDevice WHERE lower(peripheralId) = lower(?)",
                                                arguments: [pairing.peripheralId]) { return naming }
            let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM pairedDevice WHERE id = ?)",
                                           arguments: [pairing.strapId]) ?? false
            return exists ? pairing.strapId : WhoopRowFold.canonicalId
        }
    }

    /// Whether anything the wearer already has lies in `[from, to)`: a strap's or watch's samples, a night, or a
    /// scored or imported day. What Apple Health and Health Connect deliver per day does not count, since it sits
    /// beside a strap's data on every ordinary day. `day` is nil where only the span itself is asked about (the day
    /// of the pairing has a scored row by now, from what came after).
    public func holdsData(from: Int, to: Int, day: String?) async throws -> Bool {
        guard to > from else { return false }
        return try syncRead { db in
            for table in ["hrSample", "gravitySample"] {
                for id in try Self.distinctDeviceIds(db, table: table) where !Self.isHealthImport(id) {
                    if try Bool.fetchOne(db, sql: """
                        SELECT EXISTS (SELECT 1 FROM \(table) WHERE deviceId = ? AND ts >= ? AND ts < ?)
                        """, arguments: [id, from, to]) == true { return true }
                }
            }
            for id in try Self.distinctDeviceIds(db, table: "sleepSession") where !Self.isHealthImport(id) {
                if try Bool.fetchOne(db, sql: """
                    SELECT EXISTS (SELECT 1 FROM sleepSession WHERE deviceId = ? AND startTs < ? AND endTs > ?)
                    """, arguments: [id, to, from]) == true { return true }
            }
            guard let day else { return false }
            // A row with none of these is a day the pass visited and found nothing on.
            return try String.fetchAll(db, sql: """
                SELECT deviceId FROM dailyMetric
                WHERE day = ? AND COALESCE(totalSleepMin, restingHr, avgHrv, recovery, strain) IS NOT NULL
                """, arguments: [day]).contains { !Self.isHealthImport($0) }
        }
    }

    private static func isHealthImport(_ id: String) -> Bool {
        let base = id.hasSuffix(DeviceRegistryStore.computedSuffix)
            ? String(id.dropLast(DeviceRegistryStore.computedSuffix.count)) : id
        return base == "apple-health" || base == "health-connect"
    }

    /// Distinct ids of one table by skipping through its key, one lookup per id.
    private static func distinctDeviceIds(_ db: Database, table: String) throws -> [String] {
        var found: [String] = []
        var after = ""
        while let next = try String.fetchOne(db, sql: "SELECT MIN(deviceId) FROM \(table) WHERE deviceId > ?",
                                             arguments: [after]) {
            found.append(next)
            after = next
        }
        return found
    }
}

/// Backups and restores of a store with set-aside records.
///
/// A backup leaves them out: they may be another person's, and a backup is the file that leaves the phone. A restore
/// on the phone that holds them carries them over into the restored store, since the strap has already been told they
/// are safe here: "pair on the new phone, then restore the backup" would otherwise lose the last nights.
public enum StrapPairingBackup {
    /// Empty the set-aside records out of a finished copy. The pages are overwritten, so the file does not carry them
    /// as free space either.
    public static func strip(copyAt path: String) throws {
        let queue = try DatabaseQueue(path: path)
        defer { try? queue.close() }
        try queue.writeWithoutTransaction { db in
            guard try db.tableExists("olderStrapRecord"),
                  try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM olderStrapRecord)") == true else { return }
            _ = try Int.fetchOne(db, sql: "PRAGMA secure_delete = 1")
            try db.inTransaction {
                try db.execute(sql: "DELETE FROM olderStrapRecord")
                // A Keep that was under way when the backup was made has nothing left to carry on with there.
                try db.execute(sql: "UPDATE strapPairing SET keepSince = NULL")
                return .commit
            }
            // A copy in WAL mode keeps the old pages in its file until this ran.
            _ = try Row.fetchOne(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    /// Copy the pairings and set-aside records of the live store into the store that is about to replace it. A no-op
    /// when there are none. The restored store may come from before these tables, or hold pairings of its own.
    @discardableResult
    public static func carryOver(fromLive livePath: String, into restoredPath: String) throws -> Int {
        guard FileManager.default.fileExists(atPath: livePath) else { return 0 }
        let queue = try DatabaseQueue(path: restoredPath)
        defer { try? queue.close() }
        return try queue.writeWithoutTransaction { db in
            try ReusedPages.clear(db)
            try db.execute(sql: "ATTACH DATABASE ? AS live", arguments: [livePath])
            defer { try? db.execute(sql: "DETACH DATABASE live") }
            let liveHas = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM live.sqlite_master WHERE type = 'table' AND name IN ('strapPairing', 'olderStrapRecord')
                """) ?? 0
            guard liveHas == 2 else { return 0 }
            let pairings = try Row.fetchAll(db, sql: "SELECT * FROM live.strapPairing ORDER BY id")
            guard !pairings.isEmpty else { return 0 }
            var carried = 0
            try db.inTransaction {
                try db.execute(sql: StrapPairingSchema.tablesSQL)
                for row in pairings {
                    let pairing = StrapPairing(row: row)
                    let same = try Int64.fetchOne(db, sql: """
                        SELECT id FROM main.strapPairing
                        WHERE strapId = ? AND lower(peripheralId) = lower(?) AND pairedAt = ?
                        """, arguments: [pairing.strapId, pairing.peripheralId, pairing.pairedAt])
                    if let same {
                        try db.execute(sql: "UPDATE main.strapPairing SET passedAt = ?, lastHeldAt = ?, keepSince = ? WHERE id = ?",
                                       arguments: [pairing.passedAt, pairing.lastHeldAt, pairing.keepSince, same])
                    } else {
                        try db.execute(sql: """
                            INSERT INTO main.strapPairing (strapId, peripheralId, pairedAt, passedAt, lastHeldAt, keepSince)
                            VALUES (?, ?, ?, ?, ?, ?)
                            """, arguments: [pairing.strapId, pairing.peripheralId, pairing.pairedAt, pairing.passedAt,
                                             pairing.lastHeldAt, pairing.keepSince])
                    }
                    let target = same ?? db.lastInsertedRowID
                    try db.execute(sql: """
                        INSERT OR IGNORE INTO main.olderStrapRecord (pairingId, bucket, digest, firstTs, lastTs, records,
                            family, deviceClockRef, wallClockRef, skipped, frames)
                        SELECT ?, bucket, digest, firstTs, lastTs, records, family, deviceClockRef, wallClockRef, 0, frames
                        FROM live.olderStrapRecord WHERE pairingId = ? ORDER BY id
                        """, arguments: [target, pairing.id])
                    carried += db.changesCount
                }
                return .commit
            }
            // The caller moves the file alone: nothing may be left beside it.
            _ = try? db.checkpoint(.truncate)
            return carried
        }
    }
}
