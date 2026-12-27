import Foundation

/// One change to routines or to a Studio plan that can be taken back, with what was there before (plan S2.4, S5.6).
///
/// Whoever writes for the wearer leaves one: the coach, an offer after a workout. The store keeps the newest
/// (`WhoopStore.trainingChanges`), so a change can be taken back after the app was closed too. It is taken back only
/// while things are still as the change left them; anything edited since is the wearer's own work and is not thrown
/// away by an undo of something older.
public struct TrainingChange: Identifiable, Codable, Equatable, Sendable {
    public enum Source: String, Codable, CaseIterable, Sendable { case workout, coach, offer }

    public let id: UUID
    public let at: Int
    public let source: Source
    /// Routines as they were. One the change created is missing here.
    public var routinesBefore: [TrainingRoutine]
    public var routinesAfter: [TrainingRoutine]
    /// A Studio plan's row, as stored JSON so that a later version's fields survive. Nil before: the change made it.
    public var planId: String?
    public var planBefore: String?
    public var planAfter: String?
    /// When it was taken back. It stays in the list then, so that the wearer sees what became of it.
    public var undoneAt: Int?

    public init(id: UUID = UUID(), at: Int, source: Source, routinesBefore: [TrainingRoutine] = [],
                routinesAfter: [TrainingRoutine] = [], planId: String? = nil, planBefore: String? = nil,
                planAfter: String? = nil, undoneAt: Int? = nil) {
        self.id = id; self.at = at; self.source = source
        self.routinesBefore = routinesBefore; self.routinesAfter = routinesAfter
        self.planId = planId; self.planBefore = planBefore; self.planAfter = planAfter
        self.undoneAt = undoneAt
    }

    public enum Undo: Equatable, Sendable {
        case restore(routines: [TrainingRoutine], delete: [UUID], plan: PlanRestore?)
        /// Something was edited, deleted or started since, or the change was taken back already.
        case changedSince
    }

    public enum PlanRestore: Equatable, Sendable {
        case write(id: String, json: String)
        case delete(id: String)
    }

    /// What taking the change back does to the present routines and the present plan row. `planIsDraft` false means the
    /// wearer has started the plan, which is a decision of its own.
    public func undo(routines: [TrainingRoutine], plan: String?, planIsDraft: Bool, now: Int) -> Undo {
        guard undoneAt == nil else { return .changedSince }
        let present = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for after in routinesAfter {
            guard let current = present[after.id], Self.same(current, after) else { return .changedSince }
        }
        let made = routinesAfter.map(\.id).filter { id in !routinesBefore.contains { $0.id == id } }
        var restore: PlanRestore?
        if let planId {
            guard let plan, planIsDraft, plan == planAfter else { return .changedSince }
            restore = planBefore.map { .write(id: planId, json: $0) } ?? .delete(id: planId)
        }
        return .restore(routines: routinesBefore.map { routine in
            var value = routine
            value.updatedAt = now
            return value
        }, delete: made, plan: restore)
    }

    /// Equal but for when it was written and which plan the store filed it under.
    static func same(_ a: TrainingRoutine, _ b: TrainingRoutine) -> Bool {
        var x = a, y = b
        x.updatedAt = 0; y.updatedAt = 0; x.createdAt = 0; y.createdAt = 0
        if x.programId == nil || y.programId == nil { x.programId = nil; y.programId = nil }
        return x == y
    }
}
