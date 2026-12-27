#if os(iOS)
import SwiftUI
import StrandCore
import StrandAnalytics
import WhoopStore

/// The visible "•••" on a workout (owner, 2026-11-21): the shipped list showed one on every row, the redesign
/// only answered a long press, so removing a workout looked impossible. The same choices as the shipped list:
/// a detected bout is re-labelled, edited or dismissed, a manual one edited or deleted, imported history
/// copied, or removed when it came from Apple Health or Health Connect. Used on the Workouts page, the Training tab and a workout's own page.
struct ForgeWorkoutActionsButton: View {
    let row: WorkoutRow
    /// Called after the workout was deleted or dismissed, so a page showing only this workout can close.
    var onRemoved: () -> Void = {}
    /// Called after an edit was saved, with the workout's first part.
    var onSaved: (WorkoutRow) -> Void = { _ in }
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @State private var editor: ForgeWorkoutEditor.Target?
    @State private var removal: WorkoutRemoval?

    var body: some View {
        Menu {
            ForgeWorkoutMenuItems(row: row, edit: { editor = $0 }, ask: { removal = $0 }, removed: onRemoved)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(ForgeColor.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Workout actions"))
        .sheet(item: $editor) { ForgeWorkoutEditor(target: $0, onSaved: onSaved) }
        .workoutRemovalDialog($removal)
    }
}

/// A list that shows the shared undo bar hands its delete in here (decision 7, 2026-12-17): the menu then leaves the
/// delete to the list, which hides the row and writes it when the bar goes. Without one, the menu deletes at once,
/// as on a workout's own page, which closes after it.
private struct ForgeWorkoutDeleteKey: EnvironmentKey {
    static let defaultValue: (@MainActor (WorkoutRow) -> Void)? = nil
}

extension EnvironmentValues {
    var forgeWorkoutDelete: (@MainActor (WorkoutRow) -> Void)? {
        get { self[ForgeWorkoutDeleteKey.self] }
        set { self[ForgeWorkoutDeleteKey.self] = newValue }
    }
}

/// The menu's entries, shared by the "•••" button and a row's long press.
struct ForgeWorkoutMenuItems: View {
    let row: WorkoutRow
    let edit: (ForgeWorkoutEditor.Target) -> Void
    /// Shows the question before a workout with several parts goes; the menu itself is closed by then.
    let ask: (WorkoutRemoval) -> Void
    var removed: () -> Void = {}
    @Environment(\.forgeWorkoutDelete) private var deleteWithUndo
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine

    var body: some View {
        switch WorkoutSource.classify(row.source) {
        case .detected:
            Menu("Re-label as") {
                ForEach(WorkoutsView.relabelSports, id: \.self) { sport in
                    Button(sport) { Task { await repo.relabelDetected(row, sport: sport); await repo.refresh() } }
                }
            }
            Button("Edit details…") { edit(.init(editing: row)) }
            Divider()
            Button("Dismiss (not a workout)", role: .destructive) {
                WorkoutRemoval.run([row], repo: repo, ask: ask) {
                    Task { await repo.deleteWorkout(row); await repo.refresh(); removed() }
                }
            }
        case .manual, .confirmed:
            Button("Edit…") { edit(.init(editing: row)) }
            Divider()
            Button("Delete", role: .destructive, action: delete)
        case .whoop, .apple, .lifting, .activityFile, .hevy, .oura:
            Button("Duplicate as manual…") { edit(.init(editing: WorkoutsView.manualCopy(of: row), isCopy: true)) }
            ImportedWorkoutDeleteMenu(row: row, remove: removeImport)
        }
    }

    private func removeImport() {
        Task {
            guard await repo.removeImportedWorkout(row) else { return }
            await repo.refresh()
            removed()
            await intelligence.analyzeRecent(allowDayReuse: false)
            await repo.refresh()
        }
    }

    private func delete() {
<<<<<<< HEAD
        WorkoutRemoval.run([row], repo: repo, ask: ask, remove: deleteNow)
    }

    private func deleteNow() {
        RouteStore.remove(startTs: row.startTs, sport: row.sport)
        Task {
            await repo.deleteWorkout(row)
            await repo.refresh()
            removed()
=======
        if let deleteWithUndo { deleteWithUndo(row); return }
        Task {
            // The row first, its GPS route only once the row is gone: a failed delete keeps its route.
            if await repo.deleteWorkout(row) { RouteStore.remove(startTs: row.startTs, sport: row.sport) }
>>>>>>> v13.2.0-dx
            // A workout mutation is invisible to the per-day fingerprint, so the day is re-derived by saying so.
            await intelligence.analyzeRecent(editedWorkouts: [row])
            await repo.refresh()
        }
    }
}
#endif
