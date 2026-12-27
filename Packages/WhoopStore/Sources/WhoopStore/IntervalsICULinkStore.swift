import Foundation
import GRDB

// MARK: - intervals.icu ledger (migration v127)
//
// One row per thing Forge exchanged with the wearer's own intervals.icu account, keyed by (kind, local_key):
//   wellness  local_key = the local day sent, remote_id = the same day (intervals.icu files wellness by date)
//   upload    local_key = the Forge workout id, remote_id = the intervals.icu activity id
//   download  local_key = the intervals.icu activity id, remote_id = the same id
//   planOut   local_key = the calendar uid of a session Forge planned, remote_id = the intervals.icu event id
//   event     local_key = the intervals.icu event id, remote_id = the same id
// `payload_hash` lets a sender skip what it already sent unchanged. The store keeps rows only; what a kind means and
// when a row is written is StrandCore's `IntervalsICUSync`. Plan: docs/fork/intervals-icu/PLAN.md.
//
// Analysis migration required: no. A ledger of exchanges, nothing derived from it.

/// What a ledger row records. A string underneath so a later direction needs no migration; the four the plan names
/// are the static members, and a string literal works where a kind is asked for.
public struct IntervalsICULinkKind: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public static let wellness: IntervalsICULinkKind = "wellness"
    public static let upload: IntervalsICULinkKind = "upload"
    public static let download: IntervalsICULinkKind = "download"
    public static let event: IntervalsICULinkKind = "event"
    public static let planOut: IntervalsICULinkKind = "planOut"
}

/// One ledger row.
public struct IntervalsICULinkRow: Equatable, Codable, Sendable {
    public var kind: IntervalsICULinkKind
    public var localKey: String
    public var remoteID: String
    /// The local day the row belongs to (`yyyy-MM-dd`), when it has one.
    public var day: String?
    public var payloadHash: String?
    /// When the row was last written, unix seconds.
    public var updatedAt: Int

    public init(kind: IntervalsICULinkKind, localKey: String, remoteID: String, day: String?, payloadHash: String?,
                updatedAt: Int) {
        self.kind = kind; self.localKey = localKey; self.remoteID = remoteID; self.day = day
        self.payloadHash = payloadHash; self.updatedAt = updatedAt
    }
}

extension WhoopStore {

    /// Writes the row for (`kind`, `localKey`), replacing an earlier one.
    public func upsertIntervalsICULink(kind: IntervalsICULinkKind, localKey: String, remoteID: String, day: String?,
                                       payloadHash: String?, updatedAt: Int) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO intervals_icu_link (kind, local_key, remote_id, day, payload_hash, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                """, arguments: [kind.rawValue, localKey, remoteID, day, payloadHash, updatedAt])
        }
    }

    /// The row for (`kind`, `localKey`), nil when nothing was recorded.
    public func intervalsICULink(kind: IntervalsICULinkKind, localKey: String) async throws -> IntervalsICULinkRow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM intervals_icu_link WHERE kind = ? AND local_key = ?",
                             arguments: [kind.rawValue, localKey]).map(Self.intervalsICULinkRow)
        }
    }

    /// Every row of `kind`, newest day first, then newest write first.
    public func intervalsICULinks(kind: IntervalsICULinkKind) async throws -> [IntervalsICULinkRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM intervals_icu_link WHERE kind = ?
                ORDER BY day DESC, updated_at DESC, local_key ASC
                """, arguments: [kind.rawValue]).map(Self.intervalsICULinkRow)
        }
    }

    /// The rows of `kind` that belong to `day`, newest write first.
    public func intervalsICULinks(kind: IntervalsICULinkKind, day: String) async throws -> [IntervalsICULinkRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM intervals_icu_link WHERE kind = ? AND day = ?
                ORDER BY updated_at DESC, local_key ASC
                """, arguments: [kind.rawValue, day]).map(Self.intervalsICULinkRow)
        }
    }

    /// Forgets one row, for a thing that no longer exists on the other side.
    public func deleteIntervalsICULink(kind: IntervalsICULinkKind, localKey: String) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM intervals_icu_link WHERE kind = ? AND local_key = ?",
                           arguments: [kind.rawValue, localKey])
        }
    }

    /// Forgets the whole ledger ("Trennen"). Returns how many rows went.
    @discardableResult
    public func deleteAllIntervalsICULinks() async throws -> Int {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM intervals_icu_link")
            return db.changesCount
        }
    }

    static func intervalsICULinkRow(_ row: Row) -> IntervalsICULinkRow {
        IntervalsICULinkRow(kind: IntervalsICULinkKind(rawValue: row["kind"]), localKey: row["local_key"],
                            remoteID: row["remote_id"], day: row["day"], payloadHash: row["payload_hash"],
                            updatedAt: row["updated_at"])
    }
}
