import Foundation
import GRDB
import StrandAnalytics
import WhoopStore

/// Correcting a night's bed and wake times, retiring a night, and putting a retired one back: one
/// implementation for both platforms.
///
/// This used to be the Apple app's alone (`Repository.editSleepGroupTimes`), with a thinner Kotlin
/// version beside it. The two did not differ in taste, they differed in what they could do: the Apple
/// side resolved which namespace owns each row, re-staged a night that GREW from the raw streams, and
/// named why a correction was refused, while Android did none of that and, worse, looked for the night's
/// rows in the imported lane alone. A night NOOP had computed itself was therefore unchangeable on
/// Android, in silence, which is how a tester lost every correction he made (2026-11-21).
///
/// Three properties this file exists to keep:
///
/// 1. **The caller names the rows.** Nothing here searches for "the night around this time". The group
///    comes from the screen that drew it (`CoreRead.Night.blocks`), so the rows written are the rows
///    seen. Which namespace owns each one is resolved here, by key, against the same owner list the
///    reads use.
/// 2. **Every outcome is named.** No path returns an indistinguishable nil. A refusal says whether the
///    window was impossible, whether it overlapped nothing, whether a row had no owner, or whether the
///    write failed, and the caller can say so.
/// 3. **Where a marker is kept stays the caller's.** The Apple apps hold "the wearer deleted this"
///    spans in defaults, Android in the store's own table. This decides WHETHER one belongs and hands
///    the caller the rows; it never reaches into either home.
public enum SleepNightEdit {

    /// One row taken out of a night, with everything needed to put it back exactly as it was.
    public struct Retired: Equatable, Sendable {
        public let session: CachedSleepSession
        /// The namespace the row was read from and must be restored into.
        public let ownerDeviceId: String
        /// The night's wake instant, which a deletion marker records alongside the onset.
        public let endTs: Int
        /// The per-epoch motion series, which `CachedSleepSession` does not carry. Deleting the row drops
        /// the column, so a restore must write it back or a hand-edited night loses its timeline.
        public var motion: [Double]?
        /// The per-epoch banked sleep-state series, kept for the same reason as `motion`.
        public var sleepState: [Int]?
        /// Whether a durable "the wearer deleted this" marker belongs with this row. A detected night
        /// needs one or the next analysis pass re-creates it; a hand-made or hand-corrected one is never
        /// re-detected, so a marker would only block a real future night overlapping its window.
        public let writesTombstone: Bool

        public init(session: CachedSleepSession, ownerDeviceId: String, endTs: Int,
                    motion: [Double]? = nil, sleepState: [Int]? = nil, writesTombstone: Bool) {
            self.session = session
            self.ownerDeviceId = ownerDeviceId
            self.endTs = endTs
            self.motion = motion
            self.sleepState = sleepState
            self.writesTombstone = writesTombstone
        }
    }

    /// What one applied correction changed.
    public struct EditSuccess: Sendable {
        /// Fragments that fell outside the new window and were taken out; the caller offers these as one undo.
        public let retired: [Retired]
        /// The local wake days whose figures the correction can have moved.
        public let affectedWakeDays: Set<String>
        /// True when a row NOOP computed itself was touched, so the day must be scored again locally.
        public let requiresLocalRescore: Bool
        /// How many rows were rewritten.
        public let edited: Int
    }

    /// Why a correction did not reach the database. Every one of these was an indistinguishable "nothing
    /// happened" on Android, which is the report this type exists to answer.
    public enum Failure: String, Error, Equatable, Sendable {
        /// The night named no rows at all, so there is nothing this correction could be about.
        case noBlocks
        /// The window was inverted, longer than a day, or wholly in the future.
        case invalidWindow
        /// The window overlaps no fragment of the night and the caller did not allow a move.
        case noOverlap
        /// A fragment has no row in any namespace this install can write.
        case ownerUnresolved
        /// The transaction failed, or matched a different number of rows than planned; nothing was written.
        case writeFailed
        /// The database file was replaced under the open store, as a backup restore does until the app is
        /// relaunched. Nothing was written: a write would have gone to the old file and been lost.
        case storeReplaced
    }

    /// The key a stored sleep row is identified by: its immutable detected onset, and the namespace it
    /// was read from when the reader knew it.
    public struct BlockKey: Equatable, Sendable {
        public let deviceId: String?
        public let startTs: Int
        /// The window the row was drawn with, when the caller knows it. With it a row that has been replaced
        /// since (an analysis pass re-detects a night with an onset a few seconds off) is found again.
        public let window: Range<Int>?
        public init(deviceId: String?, startTs: Int, window: Range<Int>? = nil) {
            self.deviceId = deviceId
            self.startTs = startTs
            self.window = window
        }

        init(_ session: CachedSleepSession) {
            self.init(deviceId: session.deviceId, startTs: session.startTs,
                      window: session.effectiveStartTs < session.endTs ? session.effectiveStartTs..<session.endTs : nil)
        }
    }

    // MARK: - Finding the night's own rows

    /// The stored rows for [keys], oldest first, skipping any key no namespace holds.
    ///
    /// A key that names its window and whose own row has gone is answered by the row that took its place: one
    /// of the same lane covering most of the same hours. Refusing there told a wearer that their night could
    /// not be found while it stood on the screen (tester report 2026-12-24).
    ///
    /// For a caller that holds keys rather than rows (Android, across the bridge). The Apple apps already
    /// hold the sessions the night was drawn from and pass those straight to [editTimes].
    public static func rows(store: WhoopStore, ownerIds: [String],
                            keys: [BlockKey]) async -> [CachedSleepSession] {
        var found: [CachedSleepSession] = []
        // A row already found for one key is not found again for another: two keys sharing an onset name
        // two rows, so the second is looked for in the other lanes.
        var claimed: [Int: Set<String>] = [:]
        var replaced: [BlockKey] = []
        for key in keys {
            // The same key twice is the same row, not a second one to look for elsewhere.
            if let lane = key.deviceId, claimed[key.startTs]?.contains(lane) == true { continue }
            if let owned = await ownedRow(store: store, ownerIds: ownerIds,
                                          detectedStartTs: key.startTs, preferring: key.deviceId,
                                          excluding: claimed[key.startTs] ?? []) {
                claimed[key.startTs, default: []].insert(owned.owner)
                found.append(owned.session)
            } else {
                replaced.append(key)
            }
        }
        // Only after every key that still has its own row took it, so no fragment is claimed by its neighbour.
        for key in replaced {
            guard let window = key.window else { continue }
            let lanes = key.deviceId.map { [$0] } ?? ownerIds
            for lane in lanes {
                guard let row = await successor(store: store, lane: lane, of: window, taken: claimed) else { continue }
                claimed[row.startTs, default: []].insert(lane)
                found.append(row)
                break
            }
        }
        return found.sorted { $0.effectiveStartTs < $1.effectiveStartTs }
    }

    /// The row of `lane` that covers most of `window`: the overlap is more than half of the shorter of the two,
    /// so a nap beside the night or a neighbouring fragment that only touches it is never taken for it.
    private static func successor(store: WhoopStore, lane: String, of window: Range<Int>,
                                  taken: [Int: Set<String>]) async -> CachedSleepSession? {
        let rows = (try? await store.sleepSessions(deviceId: lane, from: window.lowerBound - 86_400,
                                                   to: window.upperBound, limit: 200)) ?? []
        func overlap(_ row: CachedSleepSession) -> Int {
            min(row.endTs, window.upperBound) - max(row.effectiveStartTs, window.lowerBound)
        }
        return rows.filter { row in
            guard taken[row.startTs]?.contains(lane) != true else { return false }
            return 2 * overlap(row) > min(row.endTs - row.effectiveStartTs, window.count)
        }.max { overlap($0) < overlap($1) }
    }

    /// The row with this detected onset and the namespace that owns it, or nil when none does.
    ///
    /// `preferring` is tried first, so a key that already knows its namespace cannot be answered by a
    /// coincidental row with the same onset in the other one.
    ///
    /// `excluding` names namespaces whose row at this onset another fragment of the same edit already
    /// claimed, so two fragments sharing an onset can never be resolved to one stored row.
    static func ownedRow(store: WhoopStore, ownerIds: [String], detectedStartTs: Int,
                         preferring: String? = nil,
                         excluding: Set<String> = []) async -> (session: CachedSleepSession, owner: String)? {
        func row(_ deviceId: String) async -> CachedSleepSession? {
            let rows = (try? await store.sleepSessions(deviceId: deviceId, from: detectedStartTs,
                                                       to: detectedStartTs, limit: 4)) ?? []
            return rows.first { $0.startTs == detectedStartTs }
        }
        var order = ownerIds
        if let preferring, let at = order.firstIndex(of: preferring) {
            order.remove(at: at)
            order.insert(preferring, at: 0)
        } else if let preferring {
            order.insert(preferring, at: 0)
        }
        for owner in order where !excluding.contains(owner) {
            if let session = await row(owner) { return (session, owner) }
        }
        return nil
    }

    /// The row at this detected onset with its sidecar series, ready to be put back.
    ///
    /// `preferring` is the namespace the caller already knows the row came from. Pass it wherever it is
    /// known: without it the search falls back to the owner order, and two rows can share a detected
    /// onset across the lanes.
    public static func snapshot(store: WhoopStore, ownerIds: [String], detectedStartTs: Int,
                                preferring: String? = nil) async -> Retired? {
        guard let owned = await ownedRow(store: store, ownerIds: ownerIds,
                                         detectedStartTs: detectedStartTs,
                                         preferring: preferring) else { return nil }
        let motion = try? await store.sessionMotion(deviceId: owned.owner, sessionStart: detectedStartTs)
        let sleepState = try? await store.sessionSleepState(deviceId: owned.owner, sessionStart: detectedStartTs)
        return Retired(session: owned.session, ownerDeviceId: owned.owner, endTs: owned.session.endTs,
                       motion: motion ?? nil, sleepState: sleepState ?? nil,
                       writesTombstone: DismissedSleepSpans.writesTombstoneOnDelete(
                           userEdited: owned.session.userEdited))
    }

    // MARK: - Correcting a night

    /// Apply a hand-corrected bed/wake window across a night, every fragment of it.
    ///
    /// A split night displays as one group whose bedtime is the first fragment's onset and whose wake is
    /// the group's latest end, so correcting only the longest fragment would leave both drawn bounds
    /// untouched and look like nothing happened. Fragments overlapping the new window are clipped to it
    /// and marked as the wearer's; fragments left wholly outside are retired, so a detected one cannot be
    /// re-detected straight back into the night.
    ///
    /// `restage` is asked for new stages only for a fragment whose window GREW. The planner can reshape
    /// stages that exist but cannot invent the ones for time the old window never covered, and a fabricated
    /// trailing "awake" block would become the night's stored truth. A window that only narrows keeps the
    /// cheap re-clip and is unchanged by this.
    ///
    /// `willRetire` runs with the rows about to be taken out, BEFORE the transaction, so a caller can arm
    /// its deletion markers where no concurrent analysis can slip a re-detected edge in between; `rollback`
    /// runs when the write then fails, so the caller can put its own state back.
    public static func editTimes(
        store: WhoopStore, ownerIds: [String], group: [CachedSleepSession],
        newStartTs: Int, newEndTs: Int, allowRelocation: Bool = false,
        now: Int = Int(Date().timeIntervalSince1970),
        restage: (_ start: Int, _ end: Int) async -> String? = { _, _ in nil },
        willRetire: (_ rows: [Retired]) async -> Void = { _ in },
        rollback: () async -> Void = {}
    ) async -> Result<EditSuccess, Failure> {
        await editTimesExplained(store: store, ownerIds: ownerIds, group: group, newStartTs: newStartTs,
                                 newEndTs: newEndTs, allowRelocation: allowRelocation, now: now,
                                 restage: restage, willRetire: willRetire, rollback: rollback).result
    }

    /// [editTimes], with one line saying what the store observed when the answer is a refusal after planning
    /// (`ownerUnresolved`, `writeFailed`, `storeReplaced`); nil otherwise. The line names lanes and steps,
    /// never a device id or a time, so a caller can put it into its log as it is. Without it every one of
    /// those refusals logged the same word, and a database swapped by a restore, a row a concurrent pass had
    /// just replaced and an SQLite error could not be told apart (tester report 2026-12-15).
    public static func editTimesExplained(
        store: WhoopStore, ownerIds: [String], group: [CachedSleepSession],
        newStartTs: Int, newEndTs: Int, allowRelocation: Bool = false,
        now: Int = Int(Date().timeIntervalSince1970),
        restage: (_ start: Int, _ end: Int) async -> String? = { _, _ in nil },
        willRetire: (_ rows: [Retired]) async -> Void = { _ in },
        rollback: () async -> Void = {}
    ) async -> (result: Result<EditSuccess, Failure>, detail: String?) {
        var detail: String?
        let result = await attempt(store: store, ownerIds: ownerIds, group: group, newStartTs: newStartTs,
                                   newEndTs: newEndTs, allowRelocation: allowRelocation, now: now,
                                   restage: restage, willRetire: willRetire, rollback: rollback,
                                   detail: &detail)
        guard case .failure(.ownerUnresolved) = result else { return (result, detail) }
        // The page was drawn from rows that have been replaced or retired since: a pass that re-detected the
        // night, or the wearer's own correction a moment ago. Correct the night as it is stored now, once.
        let current = await rows(store: store, ownerIds: ownerIds, keys: group.map(BlockKey.init))
        guard !current.isEmpty else { return (result, detail) }
        var secondDetail: String?
        let second = await attempt(store: store, ownerIds: ownerIds, group: current, newStartTs: newStartTs,
                                   newEndTs: newEndTs, allowRelocation: allowRelocation, now: now,
                                   restage: restage, willRetire: willRetire, rollback: rollback,
                                   detail: &secondDetail)
        return (second, secondDetail)
    }

    private static func attempt(
        store: WhoopStore, ownerIds: [String], group: [CachedSleepSession],
        newStartTs: Int, newEndTs: Int, allowRelocation: Bool, now: Int,
        restage: (_ start: Int, _ end: Int) async -> String?,
        willRetire: (_ rows: [Retired]) async -> Void,
        rollback: () async -> Void,
        detail: inout String?
    ) async -> Result<EditSuccess, Failure> {
        guard !group.isEmpty else { return .failure(.noBlocks) }
        guard let window = SleepEditGuard.clampedEditWindow(start: newStartTs, end: newEndTs, now: now) else {
            return .failure(.invalidWindow)
        }
        // The same stored row named twice is one row. Without this a repeated block would be planned as
        // two fragments, and the second write to it would find nothing left to change. A block that does
        // not know its lane is kept: two of those sharing an onset can be two rows, which the owner
        // resolution below then gives one lane each.
        var seenRows = Set<SleepGroupEdit.RowKey>()
        let group = group.filter { $0.deviceId == nil || seenRows.insert(SleepGroupEdit.RowKey($0)).inserted }
        var plan = SleepGroupEdit.plan(group, newStartTs: window.start, newEndTs: window.end)
        if plan.clipped.isEmpty, allowRelocation {
            plan = SleepGroupEdit.relocationPlan(group, newStartTs: window.start, newEndTs: window.end)
        }
        guard !plan.clipped.isEmpty else { return .failure(.noOverlap) }

        // A restore that has not been followed by a relaunch swapped the file under the open store: rows
        // read now can come from either file, so resolving owners would already answer at random. Say so
        // before reading anything; the transaction below asks again for the case that starts in between.
        if await store.databaseFileWasReplaced() {
            detail = SleepGroupEditError.storeFileReplaced.description
            return .failure(.storeReplaced)
        }

        // Resolve every immutable key to the namespace that owns it before mutating anything.
        //
        // The planner carries each fragment's namespace, so a fragment is looked up in the lane it was
        // drawn from first. Two lanes can hold a row with the same detected onset, and keying anything here
        // by the onset alone sent both fragments to ONE stored row: two edits of the same row while the
        // other lane kept its old window, or two deletions of it, the second of which found nothing and
        // failed the whole correction. `claimed` keeps every resolved row to one fragment.
        var claimed: [Int: Set<String>] = [:]
        func resolve(_ fragment: CachedSleepSession) async -> (session: CachedSleepSession, owner: String)? {
            guard let owned = await ownedRow(store: store, ownerIds: ownerIds, detectedStartTs: fragment.startTs,
                                             preferring: fragment.deviceId,
                                             excluding: claimed[fragment.startTs] ?? []) else { return nil }
            claimed[fragment.startTs, default: []].insert(owned.owner)
            return owned
        }
        var owners: [String] = []
        owners.reserveCapacity(plan.clipped.count)
        for fragment in plan.clipped {
            guard let owned = await resolve(fragment) else {
                detail = unresolvedDetail(step: "edit", fragment)
                return .failure(.ownerUnresolved)
            }
            owners.append(owned.owner)
        }
        var retired: [Retired] = []
        for fragment in plan.dropped {
            guard let owned = await resolve(fragment),
                  let snapshot = await snapshot(store: store, ownerIds: ownerIds,
                                                detectedStartTs: fragment.startTs,
                                                preferring: owned.owner) else {
                detail = unresolvedDetail(step: "drop", fragment)
                return .failure(.ownerUnresolved)
            }
            retired.append(snapshot)
        }

        let priorBounds = Dictionary(group.map { (SleepGroupEdit.RowKey($0),
                                                  (start: $0.effectiveStartTs, end: $0.endTs)) },
                                     uniquingKeysWith: { first, _ in first })
        var edits: [SleepSessionEditMutation] = []
        edits.reserveCapacity(plan.clipped.count)
        for (fragment, owner) in zip(plan.clipped, owners) {
            let prior = priorBounds[SleepGroupEdit.RowKey(fragment)]
            let grew = prior.map { fragment.effectiveStartTs < $0.start || fragment.endTs > $0.end } ?? true
            let stages = grew
                ? (await restage(fragment.effectiveStartTs, fragment.endTs) ?? fragment.stagesJSON)
                : fragment.stagesJSON
            edits.append(SleepSessionEditMutation(deviceId: owner, detectedStartTs: fragment.startTs,
                                                  newStartTs: fragment.effectiveStartTs,
                                                  newEndTs: fragment.endTs, stagesJSON: stages))
        }
        let drops = retired.map {
            SleepSessionDeleteMutation(deviceId: $0.ownerDeviceId, detectedStartTs: $0.session.startTs)
        }

        await willRetire(retired)
        do {
            let changed = try await store.applySleepGroupEdit(edits: edits, drops: drops)
            guard changed.edited == edits.count, changed.deleted == drops.count else {
                await rollback()
                detail = "store changed \(changed.edited) of \(edits.count) edits and \(changed.deleted) of \(drops.count) drops"
                return .failure(.writeFailed)
            }
        } catch let error as SleepGroupEditError {
            await rollback()
            detail = error.description
            switch error {
            case .storeFileReplaced:
                return .failure(.storeReplaced)
            case .rowMissing(_, let deviceId, let detectedStartTs):
                // A row resolved a moment ago and missing inside the transaction was taken out in between,
                // usually by an analysis pass that re-detected the night with a moved onset. The night the
                // wearer was looking at is no longer stored, which is what `ownerUnresolved` says.
                let stillStored = ((try? await store.sleepSessions(deviceId: deviceId, from: detectedStartTs,
                                                                    to: detectedStartTs, limit: 4)) ?? [])
                    .contains { $0.startTs == detectedStartTs }
                return .failure(stillStored ? .writeFailed : .ownerUnresolved)
            case .duplicateTarget:
                return .failure(.writeFailed)
            }
        } catch {
            await rollback()
            detail = describe(error)
            return .failure(.writeFailed)
        }
        let affectedWakeDays = Set(group.map { StoreReader.sleepEndDayKey($0.endTs) }
            + plan.clipped.map { StoreReader.sleepEndDayKey($0.endTs) })
        let requiresLocalRescore = (edits.map(\.deviceId) + drops.map(\.deviceId))
            .contains { $0.hasSuffix("-noop") }
        return .success(EditSuccess(retired: retired, affectedWakeDays: affectedWakeDays,
                                    requiresLocalRescore: requiresLocalRescore, edited: edits.count))
    }

    /// The log line for a fragment no writable lane holds a row for.
    static func unresolvedDetail(step: String, _ fragment: CachedSleepSession) -> String {
        "\(step) fragment has no row in any writable lane (drawn from the \(laneName(fragment.deviceId)) lane)"
    }

    /// "computed", "imported" or "unknown": what a log line may say about a namespace.
    static func laneName(_ deviceId: String?) -> String {
        guard let deviceId else { return "unknown" }
        return deviceId.hasSuffix("-noop") ? "computed" : "imported"
    }

    /// One log-safe line for an error the store passed up: SQLite's codes and its own message, which
    /// names tables and constraints but never a bound value; anything else by its type alone.
    static func describe(_ error: Error) -> String {
        if let error = error as? DatabaseError {
            return "SQLite \(error.resultCode.rawValue)/\(error.extendedResultCode.rawValue): "
                + (error.message ?? "no message")
        }
        return "\(type(of: error))"
    }

    // MARK: - Retiring and restoring

    /// Take one night out of the store, from whichever namespace owns it, and hand back what it takes to
    /// put it back. Nil when no namespace holds a row at that onset, which is the only honest answer: the
    /// caller must not report a deletion that did not happen.
    ///
    /// `willRetire` and `rollback` have the same meaning as in [editTimes].
    public static func deleteNight(
        store: WhoopStore, ownerIds: [String], detectedStartTs: Int, preferring: String? = nil,
        willRetire: (_ row: Retired) async -> Void = { _ in },
        rollback: () async -> Void = {}
    ) async -> Retired? {
        guard let snapshot = await snapshot(store: store, ownerIds: ownerIds,
                                            detectedStartTs: detectedStartTs,
                                            preferring: preferring) else { return nil }
        await willRetire(snapshot)
        var didDelete = false
        for owner in [snapshot.ownerDeviceId] + ownerIds where !didDelete {
            let deleted = (try? await store.deleteSleepSession(deviceId: owner,
                                                               startTs: detectedStartTs)) ?? 0
            if deleted > 0 { didDelete = true }
        }
        guard didDelete else {
            await rollback()
            return nil
        }
        return snapshot
    }

    /// Put retired rows back into the namespaces they came from, sidecars included. The caller lifts its
    /// own deletion markers; this only restores what the store lost.
    public static func restore(store: WhoopStore, rows: [Retired]) async {
        guard !rows.isEmpty else { return }
        // After a restore without relaunch the rows would go into the old, unlinked file and be lost.
        let replaced = await store.databaseFileWasReplaced()
        guard !replaced else { return }
        for (owner, owned) in Dictionary(grouping: rows, by: \.ownerDeviceId) {
            // A corrected night leaves no deletion marker, so a pass between the deletion and the undo has put the
            // detected night in its place. The upsert would keep that row as "not edited" and lose the correction, so
            // it goes in the same transaction: a failed write leaves whatever stood there.
            _ = try? await store.upsertSleepSessions(owned.map(\.session), deviceId: owner,
                                                     replacing: Set(owned.filter(\.session.userEdited).map(\.session.startTs)))
        }
        for row in rows {
            // Sidecars are not carried by the session, so they go back after the row.
            _ = try? await store.persistSessionMotion(deviceId: row.ownerDeviceId,
                                                      sessionStart: row.session.startTs,
                                                      motionEpochs: row.motion ?? [])
            _ = try? await store.persistSessionSleepState(deviceId: row.ownerDeviceId,
                                                          sessionStart: row.session.startTs,
                                                          states: row.sleepState ?? [])
        }
    }
}
