import SwiftUI

public extension View {
    /// `.task(id:)` for a view that can be empty: a card that loads its own data and draws nothing until it has some.
    ///
    /// SwiftUI hands `.task` on a `Group` to the group's children. While `Group { if let words { … } }` is empty it has
    /// none, so the task never starts, `words` stays nil and the card never appears (measured 2026-12-22 on macOS 27,
    /// iOS 17.5 and iOS 27, in stacks, lazy stacks, lists and sections). A placeholder or a stack around the card runs
    /// the task, but takes a place in the page's stack and leaves a gap where nothing stands.
    ///
    /// Here the load hangs on the view itself instead of on what it draws, so an empty card stays no view at all. It
    /// runs once per `id` and again when the card comes back on screen, as `.task(id:)` does; a new `id` or the page's
    /// end cancels it. Two differences: an empty card does not load again when its page comes back, and loads run while
    /// another page covers this one, so nothing that repeats for ever belongs here.
    ///
    /// `Tools/empty_card_lint.py` fails on the plain modifiers in this place.
    func taskEvenWhileEmpty<ID: Equatable>(id: ID, _ load: @escaping @MainActor () async -> Void) -> some View {
        LoadsWhileEmpty(id: id, load: load, content: self)
    }

    /// The same without an id: once, and again when the card comes back on screen.
    func taskEvenWhileEmpty(_ load: @escaping @MainActor () async -> Void) -> some View {
        taskEvenWhileEmpty(id: 0, load)
    }
}

private struct LoadsWhileEmpty<ID: Equatable, Content: View>: View {
    let id: ID
    let load: @MainActor () async -> Void
    let content: Content
    @StateObject private var run = LoadRun<ID>()

    var body: some View {
        // SwiftUI evaluates this body whether or not it comes out empty. It only starts a task, which writes state
        // after the update, never during it.
        let _ = run.start(id: id, load)
        content
            .onAppear { run.appeared(load) }
            .onDisappear { run.left = true }
    }
}

@MainActor
private final class LoadRun<ID: Equatable>: ObservableObject {
    private var id: ID?
    private var task: Task<Void, Never>?
    /// The content was on screen and went.
    var left = false

    func start(id: ID, _ load: @escaping @MainActor () async -> Void) {
        guard self.id != id else { return }
        self.id = id
        restart(load)
    }

    /// The first appearance is the load's own result; only a return loads again.
    func appeared(_ load: @escaping @MainActor () async -> Void) {
        guard left else { return }
        left = false
        restart(load)
    }

    private func restart(_ load: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task(priority: .userInitiated) { await load() }
    }

    deinit { task?.cancel() }
}
