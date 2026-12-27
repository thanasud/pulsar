import Foundation
import StrandAnalytics
import StrandImport
import WhoopStore

// The one facade the app shells call for intervals.icu (reference: docs/fork/intervals-icu/FACADE.md): the factory
// that registers all four directions, the automatic run after the daily analysis, the per-workout button and its
// state, and the disconnect.
//
// Analysis migration required: no.

extension IntervalsICUSync {

    // MARK: - Factory

    /// A sync with all four directions: wellness up (built in), workouts up, activities down and plan down. The host
    /// passes what it keeps (credentials, settings, status) and the caches directory the plan file goes into
    /// (`IntervalsICUPlanCache.shared(directory:)`, so the start sheet reads the same copy); nil keeps the plan in
    /// memory only. `zones` is the wearer's current zone set, `track` adds a route the host keeps outside the store.
    public static func standard(transport: any IntervalsICUTransport, credentials: IntervalsICUCredentials?,
                                reader: StoreReader, settings: IntervalsICUSettings,
                                status: IntervalsICUStatus = IntervalsICUStatus(), planCacheDirectory: URL?,
                                zones: HRZoneSet?,
                                track: @escaping @Sendable (WorkoutRow) async -> IntervalsICUWorkoutExport.Track
                                    = { _ in .none },
                                suppressedSleepWakeDays: Set<String> = [], stepsSource: StepsSource = .current,
                                calendar: Calendar = .current,
                                clock: @escaping @Sendable () -> Date = { Date() }) -> IntervalsICUSync {
        standard(transport: transport, credentials: credentials, reader: reader, settings: settings, status: status,
                 planCache: planCacheDirectory.map(IntervalsICUPlanCache.shared(directory:)) ?? IntervalsICUPlanCache(),
                 zones: zones, track: track, suppressedSleepWakeDays: suppressedSleepWakeDays,
                 stepsSource: stepsSource, calendar: calendar, clock: clock)
    }

    /// The same with a plan cache the host already holds.
    public static func standard(transport: any IntervalsICUTransport, credentials: IntervalsICUCredentials?,
                                reader: StoreReader, settings: IntervalsICUSettings,
                                status: IntervalsICUStatus = IntervalsICUStatus(), planCache: IntervalsICUPlanCache,
                                zones: HRZoneSet?,
                                track: @escaping @Sendable (WorkoutRow) async -> IntervalsICUWorkoutExport.Track
                                    = { _ in .none },
                                suppressedSleepWakeDays: Set<String> = [], stepsSource: StepsSource = .current,
                                calendar: Calendar = .current,
                                clock: @escaping @Sendable () -> Date = { Date() }) -> IntervalsICUSync {
        IntervalsICUSync(
            transport: transport, credentials: credentials, reader: reader, settings: settings, status: status,
            suppressedSleepWakeDays: suppressedSleepWakeDays, stepsSource: stepsSource,
            runners: [IntervalsICUUploadRunner(track: track, calendar: calendar),
                      IntervalsICUDownloadRunner(calendar: calendar),
                      IntervalsICUPlanRunner(cache: planCache, zones: zones, calendar: calendar)],
            planCache: planCache, clock: clock)
    }

    // MARK: - The automatic run

    /// What one `automaticRun(now:)` did.
    public struct AutomaticRunResult: Codable, Equatable, Sendable {
        /// The wellness send, nil when wellness did not run.
        public var wellness: WellnessResult?
        /// What each direction that ran moved, by `IntervalsICUDirection` raw value (wellness: days sent).
        public var counts: [String: Int] = [:]
        /// How each direction that failed ended, by raw value: an `IntervalsICUError` raw value, `storeFailed` or
        /// `cancelled`. Each is also in that direction's status (except `storeFailed` and `cancelled`).
        public var errors: [String: String] = [:]
        /// The error that stopped the directions after it (`unauthorized`, `rateLimited`, `cancelled`); nil when
        /// every direction had its turn.
        public var stoppedBy: String?

        public init() {}
    }

    /// Every direction that is switched on AND set to automatic, wellness first, then workouts up, activities down
    /// and plan down. The host calls it once its daily analysis pass finished (Apple after `DailyAnalysis`, Android
    /// after the core's analysis run). Each failure lands in its own direction's status and never keeps the next
    /// direction from running, except a wrong key (`unauthorized`) or a request to back off (`rateLimited`), which
    /// stop the rest: the same key or the same server would answer them alike. Nothing runs before a key is
    /// connected, and no status changes then.
    @discardableResult
    public func automaticRun(now: Date) async -> AutomaticRunResult {
        var result = AutomaticRunResult()
        guard (try? context(now: now)) != nil else { return result }

        /// Records `error` for `direction`; true when it stops the rest.
        func failed(_ direction: IntervalsICUDirection, _ error: Error) -> Bool {
            let code: String
            if let error = error as? IntervalsICUError { code = error.rawValue }
            else if error is CancellationError { code = "cancelled" }
            else { code = "storeFailed" }
            result.errors[direction.rawValue] = code
            guard code == IntervalsICUError.unauthorized.rawValue || code == IntervalsICUError.rateLimited.rawValue
                    || code == "cancelled" else { return false }
            result.stoppedBy = code
            return true
        }

        do {
            if let wellness = try await automaticMorningRun(now: now) {
                result.wellness = wellness
                result.counts[IntervalsICUDirection.wellness.rawValue] = wellness.sentDays.count
            }
        } catch {
            if failed(.wellness, error) { return result }
        }
        for direction in IntervalsICUDirection.allCases where direction != .wellness {
            do {
                if let count = try await run(direction, automatic: true, now: now) {
                    result.counts[direction.rawValue] = count
                }
            } catch {
                if failed(direction, error) { return result }
            }
        }
        return result
    }

    // MARK: - One workout

    /// What the per-workout button did.
    public enum WorkoutUploadOutcome: Equatable, Sendable {
        /// It went up; intervals.icu filed it under this activity id.
        case sent(remoteID: String)
        /// The ledger already holds it; nothing was sent.
        case alreadySent
        /// It does not go up, for this reason (never `alreadySent`).
        case refused(IntervalsICUWorkoutExport.Refusal)
    }

    /// Sends one workout now, whatever the mode: the "Send to intervals.icu" button on a workout. The route comes
    /// from the registered upload runner's `track`. Records the result in the upload status. Throws
    /// `IntervalsICUError` when the key is missing or wrong, intervals.icu asks to back off or turns the file down.
    public func uploadWorkout(id: String) async throws -> WorkoutUploadOutcome {
        guard settings.isEnabled(.upload) else { return .refused(.disabled) }
        let now = clock()
        let at = Int(now.timeIntervalSince1970)
        let runner = runners[.upload] as? IntervalsICUUploadRunner
        let none: @Sendable (WorkoutRow) async -> IntervalsICUWorkoutExport.Track = { _ in .none }
        let track = runner?.track ?? none
        let summary: IntervalsICUTransferSummary
        do {
            let context = try context(now: now)
            summary = try await IntervalsICUWorkoutExport.upload(
                workoutIDs: [id], transport: context.transport, credentials: context.credentials,
                ledger: reader.store, reader: reader, track: track, now: now,
                calendar: runner?.calendar ?? .current)
        } catch let error as IntervalsICUError {
            recordFailure(.upload, error: error, now: at)
            throw error
        }
        if let failure = summary.failed.first {
            let error = IntervalsICUError(rawValue: failure.reason) ?? .server
            recordFailure(.upload, error: error, now: at)
            throw error
        }
        if summary.uploaded.contains(id) {
            recordSuccess(.upload, count: 1, now: at)
            let link = try? await IntervalsICUWorkoutExport.uploadLink(for: id, ledger: reader.store)
            return .sent(remoteID: link?.remoteID ?? "")
        }
        let reason = summary.skipped.first.flatMap { IntervalsICUWorkoutExport.Refusal(rawValue: $0.reason) } ?? .notFound
        return reason == .alreadySent ? .alreadySent : .refused(reason)
    }

    /// Whether a workout went up, for the button's state.
    public enum WorkoutUploadState: Equatable, Sendable {
        /// Sent at `at` (unix seconds), filed under `remoteID`.
        case sent(at: Int, remoteID: String)
        /// Not sent yet, and it can go.
        case notSent
        /// It cannot go: not found, from intervals.icu, or no usable time window. (A workout with neither heart
        /// rate nor route reads as `notSent` here; the send itself answers `noData`.)
        case unavailable(IntervalsICUWorkoutExport.Refusal)
    }

    public func workoutUploadState(id: String) async -> WorkoutUploadState {
        if let link = try? await IntervalsICUWorkoutExport.uploadLink(for: id, ledger: reader.store) {
            return .sent(at: link.updatedAt, remoteID: link.remoteID)
        }
        guard let row = await IntervalsICUWorkoutExport.resolve(workoutID: id, reader: reader) else {
            return .unavailable(.notFound)
        }
        if let refusal = IntervalsICUWorkoutExport.refusal(for: row) { return .unavailable(refusal) }
        return .notSent
    }

    // MARK: - Disconnect

    /// Forgets everything the core keeps for the account: the ledger, the two run cursors and the kept plan. The
    /// host clears the key, the settings and the status on its side (`IntervalsICUStatus.reset`).
    public static func forget(store: WhoopStore, planCache: IntervalsICUPlanCache?) async throws {
        try await store.deleteAllIntervalsICULinks()
        for name in [IntervalsICUUploadRunner.lastRunCursor, IntervalsICUActivityImport.lastRunCursor] {
            if let value = try await store.cursor(name) { try await store.removeCursor(name, ifEqualTo: value) }
        }
        await planCache?.clear()
    }
}
