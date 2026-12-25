import Foundation

/// The journal's writes, one after another, behind a page that already shows them.
///
/// A tap changes the page and asks for its write in the same call. The writes keep the order of the taps, one that
/// fails does not hold up the ones behind it, and the page is read again only when the last one has ended. Every
/// read goes through `read`, which drops a result that is out of date, so a slow read never puts an older answer
/// back over a newer tap.
///
/// Analysis migration required: no.
@MainActor
public final class JournalWriteQueue {
    /// Raised with every write asked for: a read that began before it no longer shows the newest state.
    public private(set) var changes = 0
    /// Writes asked for and not ended yet.
    public private(set) var pending = 0
    private var reads = 0
    private var failed = false
    private var last: Task<Bool, Never>?
    private let settled: @MainActor (_ failed: Bool) async -> Void

    /// `settled` runs each time the last waiting write has ended, with whether one of them failed.
    public init(settled: @escaping @MainActor (_ failed: Bool) async -> Void) {
        self.settled = settled
    }

    /// Puts a write at the end of the line. The task's value says whether it was stored.
    @discardableResult
    public func enqueue(_ write: @escaping @MainActor () async throws -> Void) -> Task<Bool, Never> {
        changes += 1
        pending += 1
        let before = last
        let task = Task { @MainActor in
            _ = await before?.value
            var stored = true
            do { try await write() } catch { stored = false }
            if !stored { self.failed = true }
            self.pending -= 1
            if self.pending == 0 {
                let failed = self.failed
                self.failed = false
                self.last = nil
                // On its own: whoever waits for this write waits for the store, not for the page.
                Task { await self.settled(failed) }
            }
            return stored
        }
        last = task
        return task
    }

    /// Reads once every waiting write has ended. Nil when the result is out of date: the caller was cancelled, a
    /// newer read began, or something was changed while it ran (that change is followed by a read of its own).
    public func read<Value>(_ body: @MainActor () async -> Value?) async -> Value? {
        reads += 1
        let mine = reads
        while pending > 0, let last { _ = await last.value }
        guard !Task.isCancelled, mine == reads else { return nil }
        let seen = changes
        let value = await body()
        guard !Task.isCancelled, mine == reads, seen == changes else { return nil }
        return value
    }
}
