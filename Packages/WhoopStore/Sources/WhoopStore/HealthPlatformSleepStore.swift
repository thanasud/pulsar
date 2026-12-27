import Foundation
import GRDB

extension WhoopStore {
    /// Store a health platform's nights for `[from, to)` as the platform now reports them.
    ///
    /// A watch can revise a night after the fact (a late sync moves its first sample), which changes the
    /// night's start and so its key. A plain upsert would then keep both versions, and the analysis would
    /// see two overlapping nights. So every night this device holds in the window that the platform no
    /// longer reports is removed first, unless the wearer corrected it by hand.
    @discardableResult
    public func replaceHealthPlatformSleepSessions(_ sessions: [CachedSleepSession], deviceId: String,
                                                   from: Int, to: Int) async throws -> Int {
        let keep = Set(sessions.map(\.startTs))
        try syncWrite { db in
            let stale = try Int.fetchAll(db, sql: """
                SELECT startTs FROM sleepSession
                WHERE deviceId = ? AND startTs >= ? AND startTs < ? AND userEdited = 0
                """, arguments: [deviceId, from, to]).filter { !keep.contains($0) }
            for ts in stale {
                try db.execute(sql: "DELETE FROM sleepSession WHERE deviceId = ? AND startTs = ?",
                               arguments: [deviceId, ts])
            }
        }
        return try await upsertSleepSessions(sessions, deviceId: deviceId)
    }

    /// Removes a health-platform device's heart rate, respiratory rate and skin temperature in `[from, to)`, for
    /// a wearer who picked another wearable: that window is read again from the new one, so its nights never
    /// hold two sensors, and older readings outside it stay. Refuses any device that is not a health platform,
    /// so a strap's raw samples can never go this way. Returns the rows removed.
    @discardableResult
    public func clearHealthPlatformStreams(deviceId: String, from: Int, to: Int) async throws -> Int {
        guard HealthPlatformDevice.isHealthPlatform(deviceId), from < to else { return 0 }
        return try syncWrite { db in
            var removed = 0
            var touched: [Int] = []
            for table in ["hrSample", "respSample", "skinTempSample"] {
                touched += try Int.fetchAll(db, sql: "SELECT DISTINCT ts / 86400 * 86400 FROM \(table) WHERE deviceId = ? AND ts >= ? AND ts < ?",
                                            arguments: [deviceId, from, to])
                try db.execute(sql: "DELETE FROM \(table) WHERE deviceId = ? AND ts >= ? AND ts < ?",
                               arguments: [deviceId, from, to])
                removed += db.changesCount
            }
            if removed > 0 { try WhoopStore.markAnalysisInputsChanged(db, deviceId: deviceId, timestamps: touched) }
            return removed
        }
    }
}
