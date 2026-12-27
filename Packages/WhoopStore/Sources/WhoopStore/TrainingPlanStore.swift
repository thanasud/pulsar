import Foundation
import GRDB
import StrandTraining

// MARK: - Training Studio plans (migration v115)
//
// One row per `StudioPlan`: the whole plan as JSON, its status beside it. The store keeps the JSON as it was given
// and reads the status column only, so the plan's shape belongs to `StrandTraining` alone. At most one plan is active:
// making one active sets every other active plan resting in the same write.
//
// Analysis migration required: no. Plans are the wearer's input.

/// Where a Studio plan stands.
public enum StudioPlanStatus: String, Codable, CaseIterable, Sendable {
    /// Being built or edited, not followed.
    case draft
    /// The plan being followed. At most one.
    case active
    /// Followed before and put aside; can be taken up again.
    case resting
    /// Finished or retired; kept for the history.
    case archived
}

/// One stored Studio plan: the raw JSON and the columns beside it.
public struct StoredStudioPlan: Equatable, Sendable, Identifiable {
    public let id: String
    public var json: String
    public var status: StudioPlanStatus
    public var createdAt: Int
    public var updatedAt: Int

    public init(id: String, json: String, status: StudioPlanStatus, createdAt: Int, updatedAt: Int) {
        self.id = id; self.json = json; self.status = status; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    /// The plan the JSON holds, nil when it does not decode (a newer schema, a damaged row).
    public var plan: StudioPlan? { StudioPlan.decode(json) }
}

extension WhoopStore {

    /// Writes a plan row, replacing the stored row with the same id. Making it active rests every other active plan.
    public func upsertStudioPlan(_ row: StoredStudioPlan) async throws {
        try syncWrite { db in try Self.writeStudioPlan(row, in: db) }
    }

    /// Saves a plan. `status` nil keeps the stored status, or `draft` for a plan not stored yet; the stored
    /// `createdAt` is kept. False when the plan does not encode.
    @discardableResult
    public func saveStudioPlan(_ plan: StudioPlan, status: StudioPlanStatus? = nil) async throws -> Bool {
        guard let json = plan.encoded() else { return false }
        try syncWrite { db in
            let old = try Row.fetchOne(db, sql: "SELECT * FROM trainingPlan WHERE id = ?", arguments: [plan.id])
                .flatMap(Self.storedStudioPlan)
            try Self.writeStudioPlan(StoredStudioPlan(id: plan.id, json: json, status: status ?? old?.status ?? .draft,
                                                      createdAt: old?.createdAt ?? plan.createdAt,
                                                      updatedAt: plan.updatedAt), in: db)
        }
        return true
    }

    public func studioPlan(id: String) async throws -> StoredStudioPlan? {
        try syncRead { db in try Self.studioPlan(id: id, in: db) }
    }

    static func studioPlan(id: String, in db: Database) throws -> StoredStudioPlan? {
        try Row.fetchOne(db, sql: "SELECT * FROM trainingPlan WHERE id = ?", arguments: [id]).flatMap(storedStudioPlan)
    }

    /// Every plan, or those of one status, most recently changed first.
    public func studioPlans(status: StudioPlanStatus? = nil) async throws -> [StoredStudioPlan] {
        try syncRead { db in
            let filter = status == nil ? "" : " WHERE status = ?"
            let arguments: StatementArguments = status.map { [$0.rawValue] } ?? []
            return try Row.fetchAll(db, sql: "SELECT * FROM trainingPlan\(filter) ORDER BY updatedAt DESC, id",
                                    arguments: arguments).compactMap(Self.storedStudioPlan)
        }
    }

    /// The plan being followed. Should stored data hold two, the most recently changed one wins.
    public func activeStudioPlan() async throws -> StoredStudioPlan? {
        try await studioPlans(status: .active).first
    }

    /// Sets a plan's status. Making it active rests every other active plan in the same write. False when no plan
    /// has that id.
    @discardableResult
    public func setStudioPlanStatus(id: String, _ status: StudioPlanStatus, now: Int) async throws -> Bool {
        try syncWrite { db in
            guard var row = try Row.fetchOne(db, sql: "SELECT * FROM trainingPlan WHERE id = ?", arguments: [id])
                .flatMap(Self.storedStudioPlan) else { return false }
            guard row.status != status else { return true }
            row.status = status
            row.updatedAt = now
            try Self.writeStudioPlan(row, in: db)
            return true
        }
    }

    /// Deletes a plan that is still a draft. A plan that was ever followed is rested or archived instead, so its
    /// history keeps its plan. False when there was no draft with that id.
    @discardableResult
    public func deleteStudioPlanDraft(id: String) async throws -> Bool {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM trainingPlan WHERE id = ? AND status = ?",
                           arguments: [id, StudioPlanStatus.draft.rawValue])
            return db.changesCount > 0
        }
    }

    static func writeStudioPlan(_ row: StoredStudioPlan, in db: Database) throws {
        if row.status == .active {
            try db.execute(sql: "UPDATE trainingPlan SET status = ?, updatedAt = ? WHERE status = ? AND id != ?",
                           arguments: [StudioPlanStatus.resting.rawValue, row.updatedAt,
                                       StudioPlanStatus.active.rawValue, row.id])
        }
        try db.execute(sql: """
            INSERT OR REPLACE INTO trainingPlan (id, json, status, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)
            """, arguments: [row.id, row.json, row.status.rawValue, row.createdAt, row.updatedAt])
    }

    static func storedStudioPlan(_ row: Row) -> StoredStudioPlan? {
        guard let status = StudioPlanStatus(rawValue: row["status"]) else { return nil }
        return StoredStudioPlan(id: row["id"], json: row["json"], status: status, createdAt: row["createdAt"],
                                updatedAt: row["updatedAt"])
    }
}
