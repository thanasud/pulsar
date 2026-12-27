import Foundation
import GRDB

/// One workout row to write inside `WhoopStore.replaceWorkoutParts`, along with the side-table updates
/// required when its times or entered energy change.
public struct WorkoutPartWrite: Sendable {
    public enum EnergyAction: Sendable, Equatable {
        case keep
        case clear
        case set(kind: String, updatedAtTs: Int)
    }

    public let deviceId: String
    public let row: WorkoutRow
    public let clearHeartRateFill: Bool
    public let energyAction: EnergyAction

    public init(deviceId: String, row: WorkoutRow, clearHeartRateFill: Bool = false,
                energyAction: EnergyAction = .keep) {
        self.deviceId = deviceId
        self.row = row
        self.clearHeartRateFill = clearHeartRateFill
        self.energyAction = energyAction
    }
}

extension WhoopStore {
    public static let workoutPartsSessionPrefix = "parts|"

    public static func workoutPartsSessionId(groupId: String) -> String {
        "\(workoutPartsSessionPrefix)\(groupId)"
    }

    /// Side tables deleted alongside a `workout` row (matches `deleteWorkouts`).
    static let workoutChildTables = [
        "workoutElevation", "workoutHeartRateFill", "workoutEnergySource", "workoutLap", "workoutPart",
        "sessionSeries", "sessionPoolLength",
    ]

    /// Returns the group id for each linked workout key in `keys`.
    public func workoutParts(keys: [WorkoutKey]) async throws -> [WorkoutKey: String] {
        guard !keys.isEmpty else { return [:] }
        return try syncRead { db in
            var out: [WorkoutKey: String] = [:]
            for key in keys {
                if let groupId = try String.fetchOne(db, sql: """
                    SELECT groupId FROM workoutPart
                    WHERE deviceId = ? AND startTs = ? AND sport = ?
                    """, arguments: [key.deviceId, key.startTs, key.sport]) {
                    out[key] = groupId
                }
            }
            return out
        }
    }

    /// Returns all `workoutPart` rows for every group that has at least one member starting in `[from, to]`.
    public nonisolated func workoutParts(from: Int, to: Int) async throws -> [WorkoutKey: String] {
        try await asyncRead { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport, groupId FROM workoutPart
                WHERE groupId IN (
                    SELECT DISTINCT groupId FROM workoutPart WHERE startTs >= ? AND startTs <= ?
                )
                ORDER BY startTs, sport, deviceId
                """, arguments: [from, to])
            var out: [WorkoutKey: String] = [:]
            for row in rows {
                let key = WorkoutKey(deviceId: row["deviceId"], startTs: row["startTs"], sport: row["sport"])
                out[key] = row["groupId"]
            }
            return out
        }
    }

    /// Returns all `workoutPart` rows whose `groupId` is in `groupIds`.
    public func workoutParts(groupIds: [String]) async throws -> [WorkoutKey: String] {
        guard !groupIds.isEmpty else { return [:] }
        return try syncRead { db in
            let placeholders = Array(repeating: "?", count: groupIds.count).joined(separator: ",")
            let rows = try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport, groupId FROM workoutPart
                WHERE groupId IN (\(placeholders))
                ORDER BY startTs, sport, deviceId
                """, arguments: StatementArguments(groupIds))
            var out: [WorkoutKey: String] = [:]
            for row in rows {
                let key = WorkoutKey(deviceId: row["deviceId"], startTs: row["startTs"], sport: row["sport"])
                out[key] = row["groupId"]
            }
            return out
        }
    }

    /// Returns every member key belonging to `groupId`, ordered by `startTs`, `sport`, `deviceId`.
    public func workoutPartKeys(groupId: String) async throws -> [WorkoutKey] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport FROM workoutPart
                WHERE groupId = ?
                ORDER BY startTs, sport, deviceId
                """, arguments: [groupId]).map {
                WorkoutKey(deviceId: $0["deviceId"], startTs: $0["startTs"], sport: $0["sport"])
            }
        }
    }

    /// Atomically applies multi-part workout changes in one transaction:
    /// removes old links, deletes removed/re-keyed workouts and their child rows, upserts new/changed rows
    /// (clearing `workoutHeartRateFill` and clearing/updating `workoutEnergySource` as requested),
    /// and writes the resulting `workoutPart` links when `groupKeys.count > 1` (or clears the group otherwise).
    public func replaceWorkoutParts(
        upserts: [WorkoutPartWrite],
        groupId: String,
        groupKeys: [WorkoutKey],
        removeLinkKeys: [WorkoutKey],
        deleteWorkouts: [WorkoutKey]
    ) async throws {
        try syncWrite { db in
            for key in removeLinkKeys {
                try db.execute(sql: """
                    DELETE FROM workoutPart WHERE deviceId = ? AND startTs = ? AND sport = ?
                    """, arguments: [key.deviceId, key.startTs, key.sport])
            }
            for key in deleteWorkouts {
                try Self.deleteWorkoutAndChildren(key: key, in: db)
            }
            for write in upserts {
                try Self.writeWorkout(write.row, deviceId: write.deviceId, in: db)
                if write.clearHeartRateFill {
                    try db.execute(sql: """
                        DELETE FROM workoutHeartRateFill WHERE deviceId = ? AND startTs = ? AND sport = ?
                        """, arguments: [write.deviceId, write.row.startTs, write.row.sport])
                }
                switch write.energyAction {
                case .keep:
                    break
                case .clear:
                    try db.execute(sql: """
                        DELETE FROM workoutEnergySource WHERE deviceId = ? AND startTs = ? AND sport = ?
                        """, arguments: [write.deviceId, write.row.startTs, write.row.sport])
                case .set(let kind, let updatedAtTs):
                    try db.execute(sql: """
                        INSERT INTO workoutEnergySource (deviceId, startTs, sport, kind, updatedAtTs)
                        VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(deviceId, startTs, sport) DO UPDATE SET
                            kind = excluded.kind, updatedAtTs = excluded.updatedAtTs
                        """, arguments: [write.deviceId, write.row.startTs, write.row.sport, kind, updatedAtTs])
                }
            }
            try db.execute(sql: "DELETE FROM workoutPart WHERE groupId = ?", arguments: [groupId])
            if groupKeys.count > 1 {
                for key in groupKeys {
                    try db.execute(sql: """
                        INSERT INTO workoutPart (deviceId, startTs, sport, groupId)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT(deviceId, startTs, sport) DO UPDATE SET groupId = excluded.groupId
                        """, arguments: [key.deviceId, key.startTs, key.sport, groupId])
                }
            }
        }
    }

    /// Removes every workout belonging to `groupId`, all of its child rows, and its `workoutPart` links
    /// in one transaction. Returns the deleted keys.
    @discardableResult
    public func deleteWorkoutPartGroup(_ groupId: String) async throws -> [WorkoutKey] {
        try syncWrite { db in
            let keys = try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport FROM workoutPart
                WHERE groupId = ?
                ORDER BY startTs, sport, deviceId
                """, arguments: [groupId]).map {
                WorkoutKey(deviceId: $0["deviceId"], startTs: $0["startTs"], sport: $0["sport"])
            }
            for key in keys {
                try Self.deleteWorkoutAndChildren(key: key, in: db)
            }
            try db.execute(sql: "DELETE FROM workoutPart WHERE groupId = ?", arguments: [groupId])
            return keys
        }
    }

    static func deleteWorkoutAndChildren(key: WorkoutKey, in db: Database) throws {
        try db.execute(sql: """
            DELETE FROM workout WHERE deviceId = ? AND startTs = ? AND sport = ?
            """, arguments: [key.deviceId, key.startTs, key.sport])
        for table in workoutChildTables {
            try db.execute(sql: """
                DELETE FROM \(table) WHERE deviceId = ? AND startTs = ? AND sport = ?
                """, arguments: [key.deviceId, key.startTs, key.sport])
        }
    }
}
