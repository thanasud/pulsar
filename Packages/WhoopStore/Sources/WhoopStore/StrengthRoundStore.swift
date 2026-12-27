import Foundation
import GRDB
import StrandTraining

// MARK: - Muscle feedback and changes that can be taken back (migration v129)
//
// Analysis migration required: no. Answers and edits of the wearer; nothing derived is stored.

extension WhoopStore {

    /// Stores what the wearer said about a muscle after a session; an answer with nothing in it removes the row. False
    /// when the workout does not exist.
    @discardableResult
    public func saveMuscleFeedback(_ feedback: MuscleSessionFeedback) async throws -> Bool {
        try syncWrite { db in
            guard !feedback.isEmpty else {
                try db.execute(sql: "DELETE FROM trainingMuscleFeedback WHERE workoutId = ? AND muscleId = ?",
                               arguments: [feedback.workoutId.uuidString, feedback.muscleId])
                return true
            }
            guard try Bool.fetchOne(db, sql: "SELECT 1 FROM trainingWorkoutNative WHERE id = ?",
                                    arguments: [feedback.workoutId.uuidString]) == true else { return false }
            try db.execute(sql: """
                INSERT OR REPLACE INTO trainingMuscleFeedback
                  (workoutId, muscleId, day, performance, jointPain, load, pump, soreness)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [feedback.workoutId.uuidString, feedback.muscleId, feedback.day,
                                 feedback.performance?.rawValue, feedback.jointPain?.rawValue, feedback.load?.rawValue,
                                 feedback.pump, feedback.soreness])
            return true
        }
    }

    /// Every answer from `since` (yyyy-MM-dd) on, oldest day first; nil for all of them.
    public func muscleFeedback(since: String? = nil) async throws -> [MuscleSessionFeedback] {
        try syncRead { db in
            try Row.fetchAll(db, sql: "SELECT * FROM trainingMuscleFeedback WHERE day >= ? ORDER BY day, workoutId, muscleId",
                             arguments: [since ?? ""]).compactMap { row in
                guard let id = UUID(uuidString: row["workoutId"]) else { return nil }
                return MuscleSessionFeedback(
                    workoutId: id, day: row["day"], muscleId: row["muscleId"],
                    performance: (row["performance"] as String?).flatMap(MuscleFeedback.Performance.init(rawValue:)),
                    jointPain: (row["jointPain"] as String?).flatMap(MuscleSessionFeedback.JointPain.init(rawValue:)),
                    load: (row["load"] as String?).flatMap(MuscleSessionFeedback.FeltLoad.init(rawValue:)),
                    pump: row["pump"], soreness: row["soreness"])
            }
        }
    }

    /// How many changes are kept, those taken back included.
    public static let keptTrainingChanges = 20

    /// What was changed, newest first; one that was taken back says so (`TrainingChange.undoneAt`).
    public func trainingChanges() async throws -> [TrainingChange] {
        try syncRead { db in
            try String.fetchAll(db, sql: "SELECT json FROM trainingChange ORDER BY atTs DESC, rowid DESC")
                .compactMap { try? Self.decode(TrainingChange.self, $0) }
        }
    }

    public func recordTrainingChange(_ change: TrainingChange) async throws {
        try syncWrite { db in try Self.recordTrainingChange(change, in: db) }
    }

    /// Writes the changed routines and the record that takes them back in one transaction.
    public func applyTrainingChange(_ change: TrainingChange) async throws {
        try syncWrite { db in
            for routine in change.routinesAfter { try Self.writeTrainingRoutine(routine, in: db) }
            try Self.recordTrainingChange(change, in: db)
        }
    }

    static func recordTrainingChange(_ change: TrainingChange, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO trainingChange (id, atTs, source, json) VALUES (?, ?, ?, ?)",
                       arguments: [change.id.uuidString, change.at, change.source.rawValue, try json(change)])
        try db.execute(sql: """
            DELETE FROM trainingChange WHERE id NOT IN
              (SELECT id FROM trainingChange ORDER BY atTs DESC, rowid DESC LIMIT ?)
            """, arguments: [keptTrainingChanges])
    }

    /// Takes a change back. False when something was edited, deleted or started since, or when the change is unknown or
    /// was taken back before; nothing is written then. Read, checked and written in one transaction, so an edit saved at
    /// the same moment is either seen by the check or comes after the undo.
    public func undoTrainingChange(id: UUID, now: Int) async throws -> Bool {
        try syncWrite { db in
            guard let change = try String.fetchOne(db, sql: "SELECT json FROM trainingChange WHERE id = ?",
                                                   arguments: [id.uuidString])
                .flatMap({ try? Self.decode(TrainingChange.self, $0) }) else { return false }
            let plan = try change.planId.flatMap { try Self.studioPlan(id: $0, in: db) }
            guard case .restore(let back, let delete, let restore) = change.undo(
                routines: try Self.trainingRoutines(in: db), plan: plan?.json, planIsDraft: plan?.status == .draft,
                now: now) else { return false }
            var undone = change
            undone.undoneAt = now
            for routine in back { try Self.writeTrainingRoutine(routine, in: db) }
            for id in delete {
                try db.execute(sql: "DELETE FROM trainingRoutineNative WHERE id = ?", arguments: [id.uuidString])
            }
            switch restore {
            case .write(let id, let json)?:
                try db.execute(sql: "UPDATE trainingPlan SET json = ?, updatedAt = ? WHERE id = ?", arguments: [json, now, id])
            case .delete(let id)?:
                try db.execute(sql: "DELETE FROM trainingPlan WHERE id = ? AND status = ?",
                               arguments: [id, StudioPlanStatus.draft.rawValue])
            case nil:
                break
            }
            try db.execute(sql: "UPDATE trainingChange SET json = ? WHERE id = ?",
                           arguments: [try Self.json(undone), undone.id.uuidString])
            return true
        }
    }
}
