import Foundation
import GRDB

// MARK: - Fasting timer (migration v126)
//
// One row per fast the wearer started. A fast that runs has no `endTs`; there is at most one. The store keeps rows
// only: when a fast may start, how it ends after a meal and what is shown are StrandCore's `FastingTimer`.
//
// Analysis migration required: no. The rows are the wearer's own input and nothing is derived from them.

/// One fast: when it started, when it ended (nil while it runs) and the length the wearer aimed for, if any.
public struct FastingWindow: Equatable, Codable, Sendable, Identifiable {
    public let id: String
    public var startTs: Int
    public var endTs: Int?
    /// The length aimed for, in minutes; nil for a fast without one.
    public var targetMinutes: Int?
    /// The first meal logged during the fast while its question is unanswered.
    public var mealAt: Int?
    /// Whether the wearer was asked if the meal ends the fast. Asked once per fast.
    public var endAsked: Bool
    public var createdTs: Int

    public init(id: String = UUID().uuidString, startTs: Int, endTs: Int? = nil, targetMinutes: Int? = nil,
                mealAt: Int? = nil, endAsked: Bool = false, createdTs: Int) {
        self.id = id
        self.startTs = startTs
        self.endTs = endTs
        self.targetMinutes = targetMinutes
        self.mealAt = mealAt
        self.endAsked = endAsked
        self.createdTs = createdTs
    }

    public var isRunning: Bool { endTs == nil }
}

extension WhoopStore {

    /// The fast that runs now, if any: the latest one without an end.
    public func runningFast() async throws -> FastingWindow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM fastingWindow WHERE endTs IS NULL ORDER BY startTs DESC LIMIT 1")
                .map(Self.fastingWindow)
        }
    }

    /// Fasts that ended from `from` through `to` (unix seconds), newest first. A running fast is not among them.
    public func endedFasts(from: Int, to: Int) async throws -> [FastingWindow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM fastingWindow WHERE endTs IS NOT NULL AND endTs >= ? AND endTs <= ?
                ORDER BY endTs DESC
                """, arguments: [from, to]).map(Self.fastingWindow)
        }
    }

    /// The fast most recently started, running or ended: what the next fast offers as its length.
    public func latestFast() async throws -> FastingWindow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM fastingWindow ORDER BY startTs DESC LIMIT 1").map(Self.fastingWindow)
        }
    }

    public func fastingWindow(id: String) async throws -> FastingWindow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM fastingWindow WHERE id = ?", arguments: [id]).map(Self.fastingWindow)
        }
    }

    /// Writes `window`, replacing the row with the same id.
    public func saveFastingWindow(_ window: FastingWindow) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO fastingWindow (id, startTs, endTs, targetMinutes, mealAt, endAsked, createdTs)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [window.id, window.startTs, window.endTs, window.targetMinutes, window.mealAt,
                                 window.endAsked ? 1 : 0, window.createdTs])
        }
    }

    /// Removes the fast with `id`. True when a row went.
    @discardableResult
    public func deleteFastingWindow(id: String) async throws -> Bool {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM fastingWindow WHERE id = ?", arguments: [id])
            return db.changesCount > 0
        }
    }

    static func fastingWindow(_ row: Row) -> FastingWindow {
        FastingWindow(id: row["id"], startTs: row["startTs"], endTs: row["endTs"], targetMinutes: row["targetMinutes"],
                      mealAt: row["mealAt"], endAsked: (row["endAsked"] as Int?) == 1, createdTs: row["createdTs"])
    }
}
