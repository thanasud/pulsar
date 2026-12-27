import Foundation
import GRDB

// MARK: - Races: courses, shoes, sweat tests and weather (migration v131)
//
// One JSON document per row. The types live in StrandCore (`RaceLibrary`); the store only keeps them apart by kind.
// Everything but the weather is the wearer's input and part of a backup; weather is fetched again when it is old.
//
// Analysis migration required: no.

public enum RaceRecordKind: String, CaseIterable, Sendable {
    /// A course read from a GPX file (`StoredCourse`).
    case course
    case shoe
    /// Which pair one run was in, the id being the run's start time.
    case shoeUse
    case sweatTest
    /// The last answers of the weather service for one race or for the usual training place.
    case weather
}

public struct RaceRecord: Equatable, Sendable {
    public let id: String
    public let json: String
    public let updatedAt: Int

    public init(id: String, json: String, updatedAt: Int) {
        self.id = id; self.json = json; self.updatedAt = updatedAt
    }
}

extension WhoopStore {

    public func raceRecord(_ kind: RaceRecordKind, id: String) async throws -> RaceRecord? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT id, json, updatedAt FROM raceRecord WHERE kind = ? AND id = ?",
                             arguments: [kind.rawValue, id]).map(Self.raceRecord)
        }
    }

    /// Every document of a kind, the oldest first.
    public func raceRecords(_ kind: RaceRecordKind) async throws -> [RaceRecord] {
        try syncRead { db in
            try Row.fetchAll(db, sql: "SELECT id, json, updatedAt FROM raceRecord WHERE kind = ? ORDER BY updatedAt, id",
                             arguments: [kind.rawValue]).map(Self.raceRecord)
        }
    }

    public func upsertRaceRecord(_ kind: RaceRecordKind, _ record: RaceRecord) async throws {
        try syncWrite { db in
            try db.execute(sql: "INSERT OR REPLACE INTO raceRecord (kind, id, json, updatedAt) VALUES (?, ?, ?, ?)",
                           arguments: [kind.rawValue, record.id, record.json, record.updatedAt])
        }
    }

    public func deleteRaceRecord(_ kind: RaceRecordKind, id: String) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM raceRecord WHERE kind = ? AND id = ?", arguments: [kind.rawValue, id])
        }
    }

    public func deleteRaceRecords(_ kind: RaceRecordKind) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM raceRecord WHERE kind = ?", arguments: [kind.rawValue])
        }
    }

    private static func raceRecord(_ row: Row) -> RaceRecord {
        RaceRecord(id: row["id"], json: row["json"], updatedAt: row["updatedAt"])
    }
}
