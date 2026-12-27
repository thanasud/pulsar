import Foundation
import StrandTraining
import WhoopStore

// MARK: - Training Studio: the active plan in the one plan
//
// Keeps the active Studio plan's coming weeks in `plannedDay` (source `.studio`) and its strength sessions as
// routines the logger runs, on both platforms, the way `LadderPlanSync` keeps the walking and running plans. The
// rows and routines come from `StudioMaterialize`, so a refresh with nothing new writes nothing, and a row the wearer
// answered is never written over.
//
// The routines belong to one resting `TrainingProgram` per plan (`StudioMaterialize.programId`), because every
// routine belongs to a program; it is resting so `TrainingPlan` never places them by weekday. Screens listing
// programs leave it out (`isCarrier`).
//
// Analysis migration required: no. Plans are input.

public enum StudioPlanSync {
    /// How many weeks ahead, the current one included, are kept materialised.
    /// Four weeks from the current week's start, so the diet's 21 days ahead (`DietTrainingPlan.daysAhead`) are
    /// covered even on the last day of a week (S29).
    public static let weeksAhead = 4

    public struct Result: Equatable, Sendable, Encodable {
        public let planId: String
        /// Rows written or replaced, and open rows removed because the plan no longer holds them.
        public let written: Int
        public let removed: Int
        /// Routines written, and routines of the plan no row points at any more, removed.
        public let routinesWritten: Int
        public let routinesRemoved: Int
    }

    public struct Activation: Equatable, Sendable, Encodable {
        public let planId: String
        /// Studio plans that were active and now rest.
        public let rested: [String]
        public let refresh: Result?
    }

    /// Whether a program is the resting holder of a Studio plan's routines, which program lists leave out.
    public static func isCarrier(_ program: TrainingProgram) -> Bool {
        program.origin.name?.hasPrefix(carrierPrefix) ?? false
    }

    private static let carrierPrefix = "studio:"

    /// Takes a stored plan up: it becomes active, the Studio plan active before rests and loses its open days, and the
    /// coming weeks are written. Programmes the wearer follows besides it (strength, conditioning, mobility) and
    /// the walking and running plans carry on: a Studio plan lives beside them, and the wearer answers for the
    /// overlap (owner 2026-12-21, which reverses "a Studio plan stands down every other plan", S1). Nil when no plan
    /// with that id decodes.
    public static func activate(store: WhoopStore, planId: String, today: String,
                                now: Int = Int(Date().timeIntervalSince1970)) async throws -> Activation? {
        guard let row = try await store.studioPlan(id: planId), row.plan != nil else { return nil }
        let rested = try await store.studioPlans(status: .active).map(\.id).filter { $0 != planId }
        for id in rested { try await removeOpenDays(store: store, planId: id, today: today) }
        try await store.setStudioPlanStatus(id: planId, .active, now: now)
        return Activation(planId: planId, rested: rested, refresh: try await refresh(store: store, today: today, now: now))
    }

    /// Puts a plan aside (`resting`, or `archived` when it is done with): its open days from today on go; done and
    /// skipped days, and the routines they ran, stay.
    public static func standDown(store: WhoopStore, planId: String, to status: StudioPlanStatus = .resting,
                                 today: String, now: Int = Int(Date().timeIntervalSince1970)) async throws {
        try await removeOpenDays(store: store, planId: planId, today: today)
        try await store.setStudioPlanStatus(id: planId, status, now: now)
    }

    /// Keeps the active plan's current week and the next ones (`weeksAhead`) materialised. Nil when no plan is active.
    @discardableResult
    public static func refresh(store: WhoopStore, today: String,
                               now: Int = Int(Date().timeIntervalSince1970)) async throws -> Result? {
        guard let plan = try await store.activeStudioPlan()?.plan,
              let sinceStart = StudioDay.days(from: plan.startDay, to: today) else { return nil }
        let mine = try await store.plannedDays(source: .studio).filter { StudioMaterialize.belongs($0, to: plan.id) }
        let (upsert, deleteIds) = StudioMaterialize.plannedDays(plan: plan, fromWeek: max(0, sinceStart) / 7,
                                                                weeks: weeksAhead, existing: mine, today: today, now: now)

        // The rows as they will stand, and the routines they point at.
        var final = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in upsert { final[row.id] = row }
        for id in deleteIds { final[id] = nil }
        let programId = StudioMaterialize.programId(planId: plan.id)
        let storedRoutines = Set(try await store.trainingRoutines(programId: programId).map(\.id))
        let written = Set(upsert.map(\.id))
        // Changed rows rewrite their routine; an unchanged open row gets its routine back if it went missing.
        let needRoutine = upsert + final.values.filter {
            !written.contains($0.id) && $0.status.isOpen && $0.day >= today
                && $0.routineId.map { !storedRoutines.contains($0) } ?? false
        }
        let routines = StudioMaterialize.routines(for: needRoutine.sorted { $0.id < $1.id }, planId: plan.id, now: now)
        if !routines.isEmpty, !(try await store.trainingPrograms()).contains(where: { $0.id == programId }) {
            try await store.upsertTrainingProgram(TrainingProgram(
                id: programId, title: plan.title, kind: .strength, isActive: false,
                origin: TrainingProgramOrigin(kind: .builder, name: carrierPrefix + plan.id), createdAt: now, updatedAt: now))
        }
        for routine in routines { try await store.upsertTrainingRoutine(routine) }
        try await store.upsertPlannedDays(upsert)
        try await store.deletePlannedDays(ids: deleteIds)

        let referenced = Set(final.values.compactMap(\.routineId))
        let orphans = storedRoutines.subtracting(referenced)
        for id in orphans.sorted(by: { $0.uuidString < $1.uuidString }) { try await store.deleteTrainingRoutine(id: id) }
        return Result(planId: plan.id, written: upsert.count, removed: deleteIds.count,
                      routinesWritten: routines.count, routinesRemoved: orphans.count)
    }

    /// Today's open strength routines of the active plan, in the order of its rows: what a Studio start looks its own
    /// session up in (`StudioMaterialize.routine(of:planId:week:among:)`). The carrier rests, so `TrainingPlan` never
    /// holds these routines and the followed programme's open routines cannot answer for them. Left out: a row the
    /// wearer answered, a routine a saved workout of today ran (`PlannedToday`) and one marked as not happening today
    /// (`PlanSkipping`). `now` bounds the workouts read around today.
    public static func todayRoutines(store: WhoopStore, today: String,
                                     now: Int = Int(Date().timeIntervalSince1970)) async -> [TrainingRoutine] {
        guard let plan = try? await store.activeStudioPlan()?.plan else { return [] }
        let rows = ((try? await store.plannedDays(from: today, to: today, source: .studio)) ?? [])
            .filter { StudioMaterialize.belongs($0, to: plan.id) && $0.status.isOpen }
            .sorted { $0.id < $1.id }
        let planned = rows.compactMap(\.routineId)
        guard !planned.isEmpty else { return [] }
        let workouts = (try? await store.nativeWorkouts(from: now - 2 * 86_400, to: now + 86_400)) ?? []
        let open = Set(PlannedToday.openRoutineIds(planned, day: today, workouts: workouts))
        let skipped = await PlanSkipping.skipped(store: store, day: today)
        let stored = (try? await store.trainingRoutines(programId: StudioMaterialize.programId(planId: plan.id))) ?? []
        let byId = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return planned.filter { open.contains($0) && !skipped.contains($0) }.compactMap { byId[$0] }
    }

    /// Removes a plan's open days from today on (as `LadderPlanSync.end` does for a ladder plan).
    static func removeOpenDays(store: WhoopStore, planId: String, today: String) async throws {
        let open = try await store.plannedDays(from: today, to: "9999-12-31", source: .studio)
            .filter { StudioMaterialize.belongs($0, to: planId) && $0.status.isOpen }
        try await store.deletePlannedDays(ids: open.map(\.id))
    }
}
