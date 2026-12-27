import Foundation
import StrandAnalytics
import StrandImport
import WhoopStore

// The three runners `IntervalsICUSync.run(_:automatic:)` calls for workouts up, activities down and plan down
// (docs/fork/intervals-icu/PLAN.md). Each wraps the direction's own code; the store is the ledger
// (`IntervalsICULedgerStore.swift`). A host does not build them one by one: `IntervalsICUSync.standard` registers all
// three.
//
// Analysis migration required: no. Workouts that come down are written by the existing activity-file import;
// nothing derived changes meaning.

/// Direction 2, workouts up: the wearer's own recordings (`IntervalsICUWorkoutExport.isOwnRecording`) the ledger has
/// no upload of, from a window that starts at the last run, as FIT files. A button press runs the same window.
public struct IntervalsICUUploadRunner: IntervalsICUDirectionRunner {
    /// The store cursor holding the last run (unix seconds).
    public static let lastRunCursor = "intervalsICU:uploadLastRun"
    /// How far back a run looks at most, in days: the whole window of the first run, and the limit of every later
    /// one, so switching automatic upload on after months does not send a season of workouts at once.
    public static let maximumDays = 14
    /// How far before the last run a later run looks again, in days: a strap session the wearer confirms days late
    /// still started before the last run. As far as a run looks at all; the ledger keeps the overlap from sending
    /// anything twice.
    public static let overlapDays = 14

    public let direction = IntervalsICUDirection.upload
    /// The route and pauses the host keeps outside the store (Apple's route files); none gives a heart-rate file.
    public let track: @Sendable (WorkoutRow) async -> IntervalsICUWorkoutExport.Track
    public let calendar: Calendar

    public init(track: @escaping @Sendable (WorkoutRow) async -> IntervalsICUWorkoutExport.Track = { _ in .none },
                calendar: Calendar = .current) {
        self.track = track
        self.calendar = calendar
    }

    /// The start times (unix seconds, both inclusive) a run sends from: `maximumDays` back on the first run,
    /// otherwise from `overlapDays` before the last run, never further back than `maximumDays`.
    public static func window(lastRun: Int?, now: Int) -> (from: Int, to: Int) {
        let floor = now - maximumDays * 86_400
        guard let lastRun else { return (floor, now) }
        return (max(floor, min(lastRun, now) - overlapDays * 86_400), now)
    }

    public func run(_ context: IntervalsICUContext, automatic: Bool) async throws -> Int {
        try await runReporting(context, automatic: automatic).count
    }

    public func runReporting(_ context: IntervalsICUContext,
                             automatic: Bool) async throws -> (count: Int, summary: IntervalsICUTransferSummary?) {
        let store = context.reader.store
        let now = Int(context.now.timeIntervalSince1970)
        let lastRun = (try? await store.cursor(Self.lastRunCursor)) ?? nil
        let window = Self.window(lastRun: lastRun, now: now)
        let pending = try await IntervalsICUWorkoutExport.pendingWorkoutIDs(reader: context.reader, ledger: store,
                                                                            from: window.from, to: window.to)
        let summary = try await IntervalsICUWorkoutExport.upload(
            workoutIDs: pending, transport: context.transport, credentials: context.credentials, ledger: store,
            reader: context.reader, track: track, now: context.now, calendar: calendar)
        // A workout intervals.icu turned down is tried again: the cursor stays where the next window reaches it.
        let retry = summary.failed.compactMap { Self.startTs(ofWorkoutID: $0.id) }.min()
        try? await store.setCursor(Self.lastRunCursor,
                                   retry.map { min($0 + Self.overlapDays * 86_400, now) } ?? now)
        return (summary.uploaded.count, summary)
    }

    /// The start of a Forge workout id (`source|start|sport`).
    static func startTs(ofWorkoutID id: String) -> Int? {
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count == 3 ? Int(parts[1]) : nil
    }
}

/// Direction 3, activities down, through `IntervalsICUActivityImport.run` with the store as the ledger.
public struct IntervalsICUDownloadRunner: IntervalsICUDirectionRunner {
    public let direction = IntervalsICUDirection.download
    public let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func run(_ context: IntervalsICUContext, automatic: Bool) async throws -> Int {
        try await runReporting(context, automatic: automatic).count
    }

    public func runReporting(_ context: IntervalsICUContext,
                             automatic: Bool) async throws -> (count: Int, summary: IntervalsICUTransferSummary?) {
        let store = context.reader.store
        let summary = try await IntervalsICUActivityImport.run(transport: context.transport,
                                                               credentials: context.credentials, ledger: store,
                                                               store: store, now: context.now, calendar: calendar)
        return (summary.imported.count, summary)
    }
}

/// Direction 4, plan down: the planned workouts of the next `days` into the plan cache the start sheet reads
/// (`IntervalLibrary.all(store:planCache:zones:)`). Counts the planned workouts read, guided or listed.
public struct IntervalsICUPlanRunner: IntervalsICUDirectionRunner {
    public let direction = IntervalsICUDirection.plan
    public let cache: IntervalsICUPlanCache
    /// The wearer's zone set; only the count depends on it here, the cache keeps the raw events.
    public let zones: HRZoneSet?
    public let days: Int
    public let calendar: Calendar

    public init(cache: IntervalsICUPlanCache, zones: HRZoneSet?, days: Int = IntervalsICUPlan.defaultDays,
                calendar: Calendar = .current) {
        self.cache = cache; self.zones = zones; self.days = days; self.calendar = calendar
    }

    public func run(_ context: IntervalsICUContext, automatic: Bool) async throws -> Int {
        try await IntervalsICUPlan.fetchPlan(transport: context.transport, credentials: context.credentials,
                                             today: context.now, days: days, zones: zones, cache: cache,
                                             calendar: calendar).count
    }
}

extension IntervalsICUPlanCache {
    /// The one cache for `directory` in this process, so the plan runner that writes it and the start sheet that
    /// reads it share the same memory copy.
    public static func shared(directory: URL) -> IntervalsICUPlanCache {
        IntervalsICUPlanCacheRegistry.shared.cache(for: directory)
    }
}

/// The process-wide caches by directory, behind a lock.
private final class IntervalsICUPlanCacheRegistry: @unchecked Sendable {
    static let shared = IntervalsICUPlanCacheRegistry()
    private let lock = NSLock()
    private var caches: [String: IntervalsICUPlanCache] = [:]

    func cache(for directory: URL) -> IntervalsICUPlanCache {
        let key = directory.standardizedFileURL.path
        return lock.withLock {
            if let known = caches[key] { return known }
            let made = IntervalsICUPlanCache(directory: directory)
            caches[key] = made
            return made
        }
    }
}
