import SwiftUI
import StrandDesign
import StrandCore
#if canImport(UIKit)
import UIKit
#endif

/// The one undo bar every delete shows (decision 7, 2026-12-17): "Deleted: Oats, 80 g · Undo" at the bottom of the
/// screen for about five seconds (`UndoDelete.duration`). Nothing is deleted while the bar stands. The screen hides
/// the item at once, and the delete is written when the bar goes: after its time, when another delete takes its
/// place, when the screen goes away, or when the app goes to the background. Undo shows the item again, exactly as
/// it was, since nothing was ever removed (an Apple Health record included). A delete that fails shows the item
/// again and says so ("Not deleted. Your entry is still there.").
///
/// Adopting it on a screen takes three steps:
///
/// ```swift
/// @StateObject private var undo = ForgeUndoQueue()          // or a model's own queue
/// ...
/// content.forgeUndoBar(undo)                                 // hosts the bar and commits on leave
/// ...
/// hidden.insert(row.id)                                      // the screen hides the row itself
/// undo.offer(String(localized: "Deleted: \(row.name)"),
///            failure: String(localized: "Not deleted. Your entry is still there."),
///            undo: { hidden.remove(row.id) },
///            commit: { await store.delete(row.id) })          // true when the delete was written
/// ```
///
/// A confirmation dialog comes before the bar only where `UndoDelete.needsConfirmation` says so (a whole meal of
/// several dishes, several workouts). A sheet that deletes and closes hands its delete to its host's queue, so the
/// bar shows on the screen the sheet returns to.
@MainActor
final class ForgeUndoQueue: ObservableObject {
    /// What the bar shows: a delete waiting on its undo, or a failed one's notice (`canUndo` false).
    struct Notice: Identifiable, Equatable {
        let id: UUID
        let message: String
        let canUndo: Bool
    }

    @Published private(set) var notice: Notice?

    private struct Pending {
        let id: UUID
        let message: String
        let undo: @MainActor () -> Void
        let commit: @MainActor () async -> Bool
        let failure: String
    }

    private var pending: Pending?
    private var timer: Task<Void, Never>?

    /// Shows the bar for a delete the screen has already hidden. `commit` writes the delete and answers whether it
    /// was written; `undo` shows the item again, on Undo and after a failed write. A delete still waiting is
    /// written first, so two deletes never wait at once.
    func offer(_ message: String,
               failure: String = String(localized: "Not deleted. It is still there."),
               undo: @escaping @MainActor () -> Void,
               commit: @escaping @MainActor () async -> Bool) {
        commitNow()
        let id = UUID()
        let waiting = Pending(id: id, message: message, undo: undo, commit: commit, failure: failure)
        pending = waiting
        showPending(waiting)
    }

    private func showPending(_ waiting: Pending) {
        show(Notice(id: waiting.id, message: waiting.message, canUndo: true),
             for: UndoDelete.duration(screenReader: Self.screenReader), commitsOnExpiry: true)
    }

    /// Takes the waiting delete back.
    func undo() {
        guard let pending else { return }
        timer?.cancel()
        self.pending = nil
        notice = nil
        pending.undo()
    }

    /// Writes the waiting delete now: the bar's time ran out, another delete came, or the screen went away.
    func commitNow() {
        guard let pending else { return }
        self.pending = nil
        // A failure notice standing over the waiting delete keeps its own time.
        if notice?.id == pending.id {
            timer?.cancel()
            notice = nil
        }
        Task { await self.write(pending) }
    }

    /// A failed write says so for a moment. When a later delete is already waiting, its bar and its time come back
    /// after the notice, so the failure never writes or drops the delete that came after it.
    private func write(_ written: Pending) async {
        guard await written.commit() == false else { return }
        written.undo()
        show(Notice(id: UUID(), message: written.failure, canUndo: false), for: UndoDelete.failureSeconds,
             commitsOnExpiry: false)
    }

    private func show(_ next: Notice, for seconds: Double, commitsOnExpiry: Bool) {
        timer?.cancel()
        notice = next
        Self.announce(next.message)
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.notice?.id == next.id else { return }
            if commitsOnExpiry {
                self.commitNow()
            } else if let waiting = self.pending {
                self.showPending(waiting)
            } else {
                self.notice = nil
            }
        }
    }

    private static var screenReader: Bool {
        #if canImport(UIKit)
        UIAccessibility.isVoiceOverRunning
        #else
        false
        #endif
    }

    private static func announce(_ message: String) {
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: message)
        #endif
    }
}

/// The bar itself: what was deleted and Undo, or a failed delete's notice. Calm chrome: a raised surface, no glow.
struct ForgeUndoBar: View {
    @ObservedObject var queue: ForgeUndoQueue

    var body: some View {
        if let notice = queue.notice {
            HStack(spacing: 12) {
                Text(notice.message)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if notice.canUndo {
                    Button { queue.undo() } label: {
                        Text("Undo")
                            .font(StrandFont.subhead.weight(.semibold))
                            .foregroundStyle(StrandPalette.accent)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
            .frame(minHeight: 52)
            .background(StrandPalette.surfaceOverlay,
                        in: RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous)
                .strokeBorder(StrandPalette.hairline, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(notice.id)
            .accessibilityElement(children: .contain)
        }
    }
}

/// Hosts the bar at the bottom of a screen and writes a waiting delete when the screen goes away or the app leaves
/// the foreground. A sheet over a screen that hosts the same queue passes `commitsOnLeave: false`: closing the sheet
/// then leaves the bar standing on the screen below instead of writing the delete.
struct ForgeUndoBarHost: ViewModifier {
    @ObservedObject var queue: ForgeUndoQueue
    var commitsOnLeave = true
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { ForgeUndoBar(queue: queue) }
            .animation(.easeOut(duration: 0.2), value: queue.notice)
            .onDisappear { if commitsOnLeave { queue.commitNow() } }
            .onChange(of: scenePhase) { phase in
                if phase == .background { queue.commitNow() }
            }
    }
}

extension View {
    /// The shared undo bar of `queue` at the bottom of this screen (see `ForgeUndoQueue`).
    func forgeUndoBar(_ queue: ForgeUndoQueue, commitsOnLeave: Bool = true) -> some View {
        modifier(ForgeUndoBarHost(queue: queue, commitsOnLeave: commitsOnLeave))
    }
}
