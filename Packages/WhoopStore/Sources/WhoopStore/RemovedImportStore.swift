import Foundation
import GRDB

/// Imported workouts the wearer removed from NOOP (DX23876/noop#73). The session stays in Apple Health or Health
/// Connect; NOOP keeps its source and exact start, and the database turns away every later import of it.
extension WhoopStore {
    /// The import namespaces a wearer may remove a session from. Every other import stays read-only.
    ///
    /// `activity-file` (an imported GPX, TCX or FIT) joined the two health stores: a file imported by mistake, or under
    /// the wrong sport, was otherwise stuck in the list for good. The trigger keeps it away if the same file is
    /// imported again; the file itself is never touched. `hevy` and `lifting` (a Hevy account, a Hevy or Liftosaur
    /// file) joined for the same reason: a session logged there as a test could never leave NOOP.
    public static let removableImportSources: Set<String> =
        ["apple-health", "health-connect", activityFileLane, hevyLane, liftingLane]

    static let hevyLane = "hevy", liftingLane = "lifting", activityFileLane = "activity-file"

    /// The two lanes one lifting session can arrive in. A session both hold is listed once, so taking away only the
    /// shown half would bring up the other.
    static let strengthLanes = [hevyLane, liftingLane]

    /// The import lane a set-by-set session belongs to; nil for sessions logged in NOOP.
    static func strengthLane(_ source: StrengthDataSource) -> String? {
        switch source {
        case .hevyAPI: return hevyLane
        case .hevyCSV, .liftosaur, .fitNotes, .strong, .imported: return liftingLane
        case .noopNative, .manual: return nil
        }
    }

    /// Removes the session starting at `startTs` from `deviceId`'s imports and everything derived from it, and marks
    /// it so no import brings it back, whatever sport or end a later import gives it. Sessions with another start, and
    /// every other source, are untouched. False when the source is not an import or nothing was stored there.
    ///
    /// A workout file is the only record of its readings in NOOP, so they go with it: the heart rate, except where
    /// another file's session spans it, and its share of the day's file steps (the day in `calendar`'s zone). The
    /// health stores' own heart rate and steps are separate records and stay. `keepingReadings` leaves the file's too,
    /// for a session that an edited copy replaces: the copy has none of its own.
    @discardableResult
    public func removeImportedWorkout(deviceId: String, startTs: Int, keepingReadings: Bool = false,
                                      calendar: Calendar = .current) async throws -> Bool {
        guard Self.removableImportSources.contains(deviceId) else { return false }
        return try syncWrite { db in
            let sessions = try Row.fetchAll(db, sql: "SELECT endTs, sport FROM workout WHERE deviceId = ? AND startTs = ?",
                                            arguments: [deviceId, startTs])
            guard !sessions.isEmpty else { return false }
            // The mark and the removal are one transaction, so a crash leaves neither without the other.
            let lanes = Self.strengthLanes.contains(deviceId) ? Self.strengthLanes : [deviceId]
            func removeSession() throws {
                for lane in lanes {
                    try db.execute(sql: "INSERT OR IGNORE INTO removedImport (deviceId, startTs) VALUES (?, ?)",
                                   arguments: [lane, startTs])
                    for table in ["workout", "workoutHeartRateFill", "workoutElevation"] {
                        try db.execute(sql: "DELETE FROM \(table) WHERE deviceId = ? AND startTs = ?",
                                       arguments: [lane, startTs])
                    }
                }
            }
            if deviceId == Self.activityFileLane, !keepingReadings {
                let day = calendar.dayKeySpan(containing: Date(timeIntervalSince1970: TimeInterval(startTs)))
                try Self.changingDaySteps(deviceId: deviceId, day: day.key, from: Int(day.start.timeIntervalSince1970),
                                          to: Int(day.end.timeIntervalSince1970), in: db) {
                    try removeSession()
                }
                for s in sessions {
                    try Self.deleteSessionHeartRate(deviceId: deviceId, from: startTs, to: s["endTs"], startTs: startTs,
                                                    sport: s["sport"], in: db)
                }
            } else {
                try removeSession()
            }
            if Self.strengthLanes.contains(deviceId) {
                // Its sets feed the muscle map, the records and the volume; exercises and sets go by cascade.
                for source in StrengthDataSource.allCases where Self.strengthLane(source) != nil {
                    try db.execute(sql: "DELETE FROM hevyWorkout WHERE source = ? AND startTs = ?",
                                   arguments: [source.rawValue, startTs])
                }
                try db.execute(sql: "DELETE FROM workoutSourceMetadata WHERE source = ? AND startTs = ?",
                               arguments: [Self.hevyLane, startTs])
            }
            try db.execute(sql: "DELETE FROM trainingSessionLoad WHERE startTs = ?", arguments: [startTs])
            try Self.markHostWrite(db)
            return true
        }
    }

    static func isRemovedImport(deviceId: DatabaseValue, startTs: DatabaseValue, in db: Database) throws -> Bool {
        try Int.fetchOne(db, sql: "SELECT 1 FROM removedImport WHERE deviceId = ? AND startTs = ?",
                         arguments: [deviceId, startTs]) != nil
    }
}
