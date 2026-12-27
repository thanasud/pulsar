import Foundation
import WhoopStore

/// An answer the coach wrote, taken back exactly (forge rounds 2026-12-17, package D item 1): the coach's journal entry
/// carries a receipt with "Undo", and undo removes what that write added and puts back what it replaced, nothing else.
/// `JournalBook.answer` replaces the wearer's earlier answer for the behaviour on that day, so the write is captured
/// as the difference of the day's own entries before and after it. Analysis migration required: no.
extension JournalBook {
    /// What one write changed on a day.
    public struct WriteChange: Codable, Equatable, Sendable {
        /// The entries the write added (ids).
        public let added: [String]
        /// The wearer's entries it replaced, as they were.
        public let replaced: [JournalEvent]
        /// The entries the write added, as it left them: undo goes ahead only while they are still so. Nil in a
        /// receipt written before it was kept, which then only checks that they are still there.
        public let addedEvents: [JournalEvent]?

        public init(added: [String], replaced: [JournalEvent], addedEvents: [JournalEvent]? = nil) {
            self.added = added; self.replaced = replaced; self.addedEvents = addedEvents
        }

        public var isEmpty: Bool { added.isEmpty && replaced.isEmpty }
    }

    /// The wearer's own entries of a day, the part a write by name can change.
    public static func ownEvents(store: WhoopStore, day: String) async -> [JournalEvent] {
        ((try? await store.journalEvents(from: day, to: day)) ?? []).filter { $0.source == JournalEvent.Source.manual }
    }

    /// The change between the day's own entries before and after a write. An entry kept under its id but rewritten
    /// counts as added and replaced, so undo restores it as it was.
    public static func change(before: [JournalEvent], after: [JournalEvent]) -> WriteChange {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let new = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let added = after.filter { old[$0.id] != $0 }.sorted { $0.id < $1.id }
        let replaced = before.filter { new[$0.id] != $0 }
        return WriteChange(added: added.map(\.id), replaced: replaced.sorted { $0.id < $1.id }, addedEvents: added)
    }

    /// Whether a write can still be taken back: every entry it added is still there as it left it. Once the wearer
    /// changed or removed one (answered the behaviour again, edited the answer), putting back what the write
    /// replaced would overwrite their newer answer, so undo refuses.
    public static func mayUndo(_ change: WriteChange, current: [JournalEvent]) -> Bool {
        let now = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard change.added.allSatisfy({ now[$0] != nil }) else { return false }
        return change.addedEvents?.allSatisfy { now[$0.id] == $0 } ?? true
    }

    /// Takes a write back: what it added goes, what it replaced comes back, the mood series following both. Returns
    /// false, changing nothing, when the day changed since the write (`mayUndo`).
    @discardableResult
    public static func undo(_ change: WriteChange, store: WhoopStore) async throws -> Bool {
        guard mayUndo(change, current: try await store.journalEvents(ids: change.added)) else { return false }
        try await remove(store: store, eventIds: change.added)
        guard !change.replaced.isEmpty else { return true }
        try await store.upsertJournalEvents(change.replaced)
        for event in change.replaced where event.behaviourId == "mood" {
            try await mirrorMood(store: store, day: event.day, id: "mood", scale: event.answer ? event.scale : nil)
        }
        return true
    }
}
