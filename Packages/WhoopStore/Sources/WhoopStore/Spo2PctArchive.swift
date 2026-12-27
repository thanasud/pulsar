import Foundation
import GRDB

/// `spo2PctSample` (v133): the in-band `@82` SpO2 percentages, copied out of `v18AuxSample` as its rows arrive
/// and never pruned. See `Spo2PctSample` for why the copy exists.
///
/// THE COPY IS A TRIGGER, NOT A WRITER. `v18AuxSample` is written by `StreamStore.insert` (Apple, and Android's
/// connected sync through the core), by Android's own SQL through `CoreSql` (`CoreWhoopDao.insertV18Aux`, used by
/// capture import and archive replay), and by store adoption. An `AFTER INSERT` trigger on `v18AuxSample` covers
/// every one of them, and a writer added later cannot forget it: the same reasoning `CompactSampleLayout` gives
/// for `rawStreamCounter`. An insert ignored as a duplicate inserts no row and fires nothing.
///
/// THE DECODE IS SQL OVER THE `V18AuxCodec` BLOB. The blob is a presence-bitmap format: byte 1 is the format
/// version, bytes 2 to 5 the u32 bitmap (little-endian), then each present slot's bytes in slot order. `@82` is
/// slot 11, so its position is 6 (1-based) plus the widths of the present slots 0 to 10, all of which sit in the
/// two low bitmap bytes. A fixed offset into the blob would be right only when every earlier slot is present.
/// SQLite has no byte-to-integer function, so a byte's value is read with `instr` against a blob holding every
/// byte value in order (`instr` compares BLOB against BLOB byte by byte). The band lookup does the same against
/// the bytes 70 to 100 only, so the in-band gate and the decode are one step: a byte outside the band is not
/// found. `Spo2PctDurableTests` checks the SQL against `V18AuxCodec.unpack` over every presence pattern of the
/// slots ahead of `@82`.
///
/// A WHOOP 4.0 PUTS NOTHING IN. Its v24 `@86` byte sits in the same slot as an unconfirmed candidate and is written with
/// no other slot, while every 5.0/MG record carries more of them. Once stored here nobody could tell the two apart, so
/// a blob whose only slot is `@82` is left out; the 4.0 byte stays in `whoop4AuxSample`.
///
/// Frozen for this migration. A new `V18AuxCodec.formatVersion` or a change to the slots ahead of `auxByte82`
/// needs a new migration that replaces the trigger; the tests fail until it exists.
enum Spo2PctArchive {
    static let table = "spo2PctSample"
    static let triggerName = "spo2PctSample_fromV18Aux"

    /// The `V18AuxCodec` format version this decode reads.
    static let codecFormatVersion = 2
    /// The bitmap position of `V18AuxSlot.auxByte82`.
    static let auxByte82Slot = 11
    /// The widths of `V18AuxSlot` 0 to 10, the slots ahead of `auxByte82`, in slot order.
    static let widthsAhead = [4, 1, 1, 1, 1, 2, 1, 1, 2, 2, 2]
    /// The bitmap of a blob that carries `@82` alone: a 4.0 record's unconfirmed candidate.
    static let candidateOnlyBitmap = "X'" + (0..<4).map { byte in
        String(format: "%02X", byte == auxByte82Slot / 8 ? 1 << (auxByte82Slot % 8) : 0)
    }.joined() + "'"
    /// The in-band window, as stored. The same values as `spo2CandidateInBand`.
    static let band = 70...100

    private static func hexBlob(_ values: ClosedRange<Int>) -> String {
        "X'" + values.map { String(format: "%02X", $0) }.joined() + "'"
    }

    /// The value of the one-byte blob at 1-based `position` of `column`.
    private static func byte(_ column: String, _ position: Int) -> String {
        "(instr(\(hexBlob(0...255)), substr(\(column), \(position), 1)) - 1)"
    }

    /// `SELECT deviceId, ts, pct` for every row of `source` whose blob carries an in-band `@82`. `source` has the
    /// columns `deviceId`, `ts` and `fields`: `v18AuxSample` for the backfill, a one-row subquery over `NEW` in
    /// the trigger.
    static func inBandSelect(from source: String) -> String {
        let bandBlob = hexBlob(band)
        // Slot k is bit (k % 8) of byte b1 (k < 8) or b2 (k >= 8).
        let ahead = widthsAhead.enumerated().map { slot, width in
            "((\(slot < 8 ? "b1" : "b2") >> \(slot % 8)) & 1) * \(width)"
        }.joined(separator: " + ")
        let slotBit = 1 << (auxByte82Slot - 8)
        return """
            SELECT deviceId, ts, instr(\(bandBlob), substr(fields, pos, 1)) + \(band.lowerBound - 1) AS pct
            FROM (
              SELECT deviceId, ts, fields, b2, 6 + \(ahead) AS pos
              FROM (
                SELECT deviceId, ts, fields, \(byte("fields", 2)) AS b1, \(byte("fields", 3)) AS b2
                FROM \(source)
                WHERE typeof(fields) = 'blob' AND length(fields) >= 5
                  AND substr(fields, 1, 1) = X'\(String(format: "%02X", codecFormatVersion))'
                  AND substr(fields, 2, 4) <> \(candidateOnlyBitmap)
              )
            )
            WHERE (b2 & \(slotBit)) != 0 AND length(fields) >= pos
              AND instr(\(bandBlob), substr(fields, pos, 1)) > 0
            """
    }

    /// The v133 body: the table (kept if a build from another lineage already made it), its compact layout and
    /// insert counter, the trigger, and a backfill from the aux rows still stored.
    static func migrate(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS \(table) (
              deviceId TEXT NOT NULL,
              ts INTEGER NOT NULL,
              pct INTEGER NOT NULL,
              PRIMARY KEY (deviceId, ts)
            ) WITHOUT ROWID
            """)
        // Counter before the backfill, so the backfilled rows count as inserted. A table made earlier in the rowid
        // layout is rebuilt when the volume has room and otherwise on a later open, as for every other stream.
        try CompactSampleLayout.migrate(db, table: table, freeBytes: CompactSampleLayout.freeBytes(db))
        try db.execute(sql: """
            CREATE TRIGGER IF NOT EXISTS \(triggerName) AFTER INSERT ON v18AuxSample
            BEGIN
              INSERT OR IGNORE INTO \(table) (deviceId, ts, pct)
              \(inBandSelect(from: "(SELECT NEW.deviceId AS deviceId, NEW.ts AS ts, NEW.fields AS fields)"));
            END
            """)
        try db.execute(sql: "INSERT OR IGNORE INTO \(table) (deviceId, ts, pct) \(inBandSelect(from: "v18AuxSample"))")
    }
}
