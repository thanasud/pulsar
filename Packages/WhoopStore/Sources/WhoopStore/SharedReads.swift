import Foundation
import GRDB

/// The answers one operation already has from the store, so its parts do not ask for the same rows again.
///
/// A screen's answer is put together from readers that know nothing of each other: the goals ask for the sessions of
/// a year, of 400 days and of the whole history, and each of those reads every logged set once more. Inside
/// `WhoopStore.sharingReads` the first question is asked and the others take its rows: the same question word for
/// word, or a range that lies inside one already read in full.
///
/// It cannot serve a stale row. Every entry carries the number of commits the store had seen when its read began
/// (`DataRevisionObserver.commits`, every write of any table, the raw streams included), and it answers only while
/// that number still stands. So a read after a write goes to the database, also after the operation's own write.
/// Nothing outlives the operation: outside `sharingReads` every read is the plain one.
final class SharedReads: @unchecked Sendable {
    @TaskLocal static var current: SharedReads?
    /// For the tests that hold an operation's answer against the one its plain reads give.
    @TaskLocal static var isOff = false

    struct Key: Hashable, Sendable {
        let store: ObjectIdentifier
        let query: String
        let arguments: [String]
    }

    /// Rows of a range, and whether they are all of it (a limited or paged read may have stopped short).
    struct Covered<Element: Sendable>: Sendable {
        let rows: [Element]
        let complete: Bool
    }

    private struct Entry { let commits: Int; let task: Any }
    private struct RangeEntry<Bound> { let commits: Int; let from: Bound; let to: Bound; let task: Any }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var ranges: [Key: [Any]] = [:]

    /// The running or finished read for `key`, started now when there is none as fresh as `commits`.
    func task<T: Sendable>(for key: Key, commits: Int,
                           _ fetch: @escaping @Sendable () async throws -> T) -> Task<T, Error> {
        lock.lock(); defer { lock.unlock() }
        if let entry = entries[key], entry.commits == commits, let task = entry.task as? Task<T, Error> { return task }
        let task = Task { try await fetch() }
        entries[key] = Entry(commits: commits, task: task)
        return task
    }

    func forget(_ key: Key) {
        lock.lock(); defer { lock.unlock() }
        entries[key] = nil
    }

    /// The reads of `key` as fresh as `commits` whose range holds `from ... to`.
    func covering<Bound: Comparable, Element: Sendable>(_ key: Key, commits: Int, from: Bound, to: Bound,
                                                        of: Element.Type) -> [Task<Covered<Element>, Error>] {
        lock.lock(); defer { lock.unlock() }
        return (ranges[key] ?? []).compactMap { any in
            guard let entry = any as? RangeEntry<Bound>, entry.commits == commits, entry.from <= from, entry.to >= to
            else { return nil }
            return entry.task as? Task<Covered<Element>, Error>
        }
    }

    func remember<Bound: Comparable, Element: Sendable>(_ key: Key, commits: Int, from: Bound, to: Bound,
                                                        task: Task<Covered<Element>, Error>) {
        lock.lock(); defer { lock.unlock() }
        // An entry from before the latest write never answers again; its rows need not stay in memory.
        var kept = (ranges[key] ?? []).filter { ($0 as? RangeEntry<Bound>)?.commits == commits }
        kept.append(RangeEntry(commits: commits, from: from, to: to, task: task))
        ranges[key] = kept
    }
}

extension WhoopStore {
    /// Runs `body` with one set of store answers: a question its parts ask twice reaches the database once, unless
    /// something was written in between (`SharedReads`). Inside another `sharingReads` it joins that one.
    public static func sharingReads<T>(isolation: isolated (any Actor)? = #isolation,
                                       _ body: () async throws -> T) async rethrows -> T {
        if SharedReads.current != nil || SharedReads.isOff { return try await body() }
        return try await SharedReads.$current.withValue(SharedReads()) { try await body() }
    }

    /// `asyncRead`, answered from the operation's shared reads when the same `query` and `arguments` were already
    /// asked. The two must name everything the block's result depends on besides the rows.
    nonisolated func sharedRead<T: Sendable>(_ query: String, _ arguments: [String] = [],
                                             _ block: @escaping @Sendable (Database) throws -> T) async throws -> T {
        guard let shared = SharedReads.current else { return try await asyncRead(block) }
        try Task.checkCancellation() // The shared read is its own task; a cancelled operation still asks nothing more.
        let key = SharedReads.Key(store: ObjectIdentifier(self), query: query, arguments: arguments)
        do {
            return try await shared.task(for: key, commits: revisionObserver.commits) { try await self.asyncRead(block) }.value
        } catch {
            // A failed read is not an answer: the next one asks again.
            shared.forget(key)
            throw error
        }
    }

    /// A read of the rows between two bounds, in the order the query gives them. Inside `sharingReads` a range that
    /// lies in one already read is cut out of it: the same rows in the same order, since both come from one query
    /// that differs only in its bounds.
    ///
    /// `position` is the column the bounds compare. `block` says whether it returned the whole range: only then may a
    /// narrower one be cut from it. `limit` and `offset` page through the cut as the query would.
    nonisolated func sharedRange<Bound: Comparable & Sendable, Element: Sendable>(
        _ query: String, _ arguments: [String] = [], from: Bound, to: Bound,
        limit: Int? = nil, offset: Int = 0, position: @Sendable (Element) -> Bound,
        _ block: @escaping @Sendable (Database) throws -> SharedReads.Covered<Element>) async throws -> [Element] {
        guard let shared = SharedReads.current else { return try await asyncRead(block).rows }
        try Task.checkCancellation()
        let key = SharedReads.Key(store: ObjectIdentifier(self), query: query, arguments: arguments)
        let commits = revisionObserver.commits
        for task in shared.covering(key, commits: commits, from: from, to: to, of: Element.self) {
            guard let covered = try? await task.value, covered.complete else { continue }
            let inside = covered.rows.filter { position($0) >= from && position($0) <= to }
            guard limit != nil || offset > 0 else { return inside }
            return Array(inside.dropFirst(max(0, offset)).prefix(limit ?? .max))
        }
        let task = Task { try await self.asyncRead(block) }
        shared.remember(key, commits: commits, from: from, to: to, task: task)
        return try await task.value.rows
    }
}

extension Row {
    /// Every row of a query, decoded straight from the running statement.
    ///
    /// `Row.fetchAll(...).map` copies each row first, and a copied row finds a column by lowercasing and comparing
    /// every name in turn: for the eighteen columns of a logged set that search cost more than the query, the copy
    /// and the decoding together. The statement's own row looks the name up in a table built once per statement.
    static func decodeAll<T>(_ db: Database, sql: String, arguments: StatementArguments = StatementArguments(),
                             _ transform: (Row) throws -> T) throws -> [T] {
        var out: [T] = []
        let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        while let row = try rows.next() { out.append(try transform(row)) }
        return out
    }
}
