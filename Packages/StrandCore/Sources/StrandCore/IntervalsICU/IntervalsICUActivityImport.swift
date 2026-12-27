import Foundation
import Crypto
import StrandImport
import WhoopStore

// Directions 2 and 3 of the intervals.icu lane share the ledger seam and the summary below. Plan:
// docs/fork/intervals-icu/PLAN.md.
//
// Analysis migration required: no. An activity fetched from intervals.icu is written by the existing activity-file
// import; nothing derived changes meaning.

/// One row of the intervals.icu ledger as directions 2 and 3 read and write it. The `WhoopStore` ledger
/// (`intervals_icu_link`) is keyed by (kind, localKey):
/// - `upload`: localKey is the Forge workout id (`IntervalsICUWorkoutExport.stableID`), remoteID the intervals.icu
///   activity id the upload created.
/// - `download`: localKey and remoteID are both the intervals.icu activity id.
public struct IntervalsICULedgerLink: Equatable, Sendable {
    public static let uploadKind = "upload"
    public static let downloadKind = "download"

    public var kind: String
    public var localKey: String
    public var remoteID: String
    /// The local day (`yyyy-MM-dd`) the workout belongs to.
    public var day: String?
    /// SHA-256 of the bytes sent or fetched, lowercase hex.
    public var payloadHash: String?
    /// Unix seconds.
    public var updatedAt: Int

    public init(kind: String, localKey: String, remoteID: String, day: String?, payloadHash: String?, updatedAt: Int) {
        self.kind = kind; self.localKey = localKey; self.remoteID = remoteID; self.day = day
        self.payloadHash = payloadHash; self.updatedAt = updatedAt
    }
}

/// The ledger the two directions need. `WhoopStore` conforms in the wiring step by forwarding to its
/// `intervalsICULink(kind:localKey:)`, `intervalsICULinks(kind:)` and `upsertIntervalsICULink(...)`; tests use an
/// in-memory fake.
public protocol IntervalsICULinkLedger: Sendable {
    func ledgerLink(kind: String, localKey: String) async throws -> IntervalsICULedgerLink?
    func ledgerLinks(kind: String) async throws -> [IntervalsICULedgerLink]
    func recordLedgerLink(_ link: IntervalsICULedgerLink) async throws
}

/// What one run of a direction did. Skipped and failed items carry their reason so the settings page and the
/// "what was sent" list can say why.
public struct IntervalsICUTransferSummary: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// The Forge workout id (upload) or the intervals.icu activity id (download).
        public var id: String
        public var reason: String
        public init(id: String, reason: String) { self.id = id; self.reason = reason }
    }

    /// Forge workout ids that went up.
    public var uploaded: [String] = []
    /// intervals.icu activity ids that came down.
    public var imported: [String] = []
    /// Left out on purpose (own upload, Strava, already linked, nothing to send, ...).
    public var skipped: [Item] = []
    /// Tried and did not work; tried again on a later run when the cause can pass.
    public var failed: [Item] = []

    public init() {}

    public func skipCount(_ reason: String) -> Int { skipped.filter { $0.reason == reason }.count }
}

/// Direction 3, activities down: the wearer's intervals.icu activities into the store through the existing
/// activity-file import (FIT, TCX, GPX). Each lands in the activity-file namespace with
/// `source = WorkoutSource.intervalsICUSource`, so the workout union, the read-time cross-source dedup
/// (`WorkoutSource.dedupCrossSource`) and the canonical-session fusion (`TrainingSessionResolver`) treat it like any
/// imported file: a run that Apple Health or the strap already holds is collapsed into one session, not doubled.
public enum IntervalsICUActivityImport {

    /// Why a listed activity is not fetched.
    public enum SkipReason: String, Sendable {
        /// `external_id` starts with `forge-`: Forge uploaded it.
        case ownUpload
        /// intervals.icu cannot hand out Strava files (its API terms).
        case strava
        /// The ledger already holds it.
        case alreadyLinked
        /// Entered by hand on intervals.icu; there is no file.
        case manual
        /// Synced from Hevy, which Forge reads from Hevy itself.
        case hevy
        /// No file type and no start: nothing a file import can read.
        case noFile
    }

    public enum Decision: Equatable, Sendable {
        case fetch
        case skip(SkipReason)
    }

    /// The window of the first run, in days.
    public static let firstRunDays = 90
    /// How far before the last run a later run looks again, in days: an activity a watch synced to intervals.icu
    /// days late still starts before the last run. The ledger keeps the overlap from importing anything twice.
    public static let overlapDays = 14
    /// The store cursor holding the last complete run (unix seconds).
    public static let lastRunCursor = "intervalsICU:activitiesLastRun"

    /// What happens to one listed activity, in this order: own upload, Strava, already linked, Hevy, hand-entered,
    /// no file.
    public static func decide(_ activity: IntervalsICUActivities.Activity, linkedIDs: Set<String>) -> Decision {
        if let external = activity.externalID, external.hasPrefix(IntervalsICUWorkoutExport.externalIDPrefix) {
            return .skip(.ownUpload)
        }
        if activity.source == .strava { return .skip(.strava) }
        if linkedIDs.contains(activity.id) { return .skip(.alreadyLinked) }
        if activity.source == .hevy { return .skip(.hevy) }
        if activity.source == .manual { return .skip(.manual) }
        if activity.startDateLocal == nil && (activity.fileType ?? "").isEmpty { return .skip(.noFile) }
        return .fetch
    }

    /// The local dates the list asks for: `firstRunDays` back on the first run, otherwise from `overlapDays` before
    /// the last run, through today.
    public static func window(lastRun: Int?, now: Date, calendar: Calendar) -> (oldest: String, newest: String) {
        let from: Date
        if let lastRun {
            from = Date(timeIntervalSince1970: TimeInterval(lastRun)).addingTimeInterval(-Double(overlapDays) * 86_400)
        } else {
            from = calendar.date(byAdding: .day, value: -firstRunDays, to: now) ?? now
        }
        return (dayKey(min(from, now), calendar: calendar), dayKey(now, calendar: calendar))
    }

    /// `yyyy-MM-dd` in the calendar's time zone, Gregorian digits whatever the calendar.
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// The name the activity-file importer detects the format from: `intervals-<id>.<type>` for a known type,
    /// otherwise no extension, so the importer sniffs the content.
    static func filename(for activity: IntervalsICUActivities.Activity) -> String {
        let base = "intervals-" + activity.id.filter { $0.isLetter || $0.isNumber }
        let type = (activity.fileType ?? "").lowercased()
        return ["fit", "tcx", "gpx"].contains(type) ? "\(base).\(type)" : base
    }

    /// One run: list the window, fetch every activity `decide` lets through, import it and record it in the
    /// ledger. Throws `IntervalsICUError` for what stops the whole run (the key is wrong, the list cannot be read,
    /// intervals.icu asks to back off); the cursor then stays where it was. A single file that cannot be fetched
    /// or read is reported in `failed`. The cursor moves to `now`, or to the start of the earliest activity whose
    /// fetch failed for a passing reason, so that one is tried again.
    public static func run(transport: IntervalsICUTransport, credentials: IntervalsICUCredentials,
                           ledger: IntervalsICULinkLedger, store: WhoopStore, now: Date = Date(),
                           calendar: Calendar = .current) async throws -> IntervalsICUTransferSummary {
        guard !credentials.athleteID.isEmpty, !credentials.apiKey.isEmpty else { throw IntervalsICUError.notConnected }
        let lastRun = try? await store.cursor(lastRunCursor)
        let window = window(lastRun: lastRun, now: now, calendar: calendar)
        let listed = try IntervalsICUActivities.parseList(
            try await send(IntervalsICUActivities.listRequest(athleteID: credentials.athleteID,
                                                                oldest: window.oldest, newest: window.newest),
                           transport: transport))
        let linked = Set(try await ledger.ledgerLinks(kind: IntervalsICULedgerLink.downloadKind).map(\.localKey))

        var summary = IntervalsICUTransferSummary()
        var retryFrom: Date?
        // Oldest first, so a run cut short by a back-off has imported a contiguous stretch.
        for activity in listed.sorted(by: { ($0.startDateLocal ?? "") < ($1.startDateLocal ?? "") }) {
            switch decide(activity, linkedIDs: linked) {
            case .skip(let reason):
                summary.skipped.append(.init(id: activity.id, reason: reason.rawValue))
                continue
            case .fetch:
                break
            }
            let response: IntervalsICUResponse
            do {
                response = try await transport.send(IntervalsICUActivities.fileRequest(activityID: activity.id))
            } catch {
                summary.failed.append(.init(id: activity.id, reason: IntervalsICUError.network.rawValue))
                retryFrom = earliest(retryFrom, activity, calendar: calendar)
                continue
            }
            if response.status == 404 || response.status == 410 {
                summary.skipped.append(.init(id: activity.id, reason: SkipReason.noFile.rawValue))
                continue
            }
            let body: Data
            do {
                body = try IntervalsICU.checked(response)
            } catch let error as IntervalsICUError where error == .unauthorized || error == .rateLimited {
                throw error
            } catch {
                summary.failed.append(.init(id: activity.id, reason: IntervalsICUError.server.rawValue))
                retryFrom = earliest(retryFrom, activity, calendar: calendar)
                continue
            }
            guard let file = IntervalsICUActivities.originalFile(body) else {
                summary.failed.append(.init(id: activity.id, reason: IntervalsICUError.decode.rawValue))
                continue
            }
            let outcome = await ActivityFileImport.importFile(
                .init(name: filename(for: activity), data: file), store: store, calendar: calendar,
                provenance: WorkoutSource.intervalsICUSource)
            guard case .imported(_, let startTs) = outcome else {
                summary.failed.append(.init(id: activity.id, reason: failureReason(outcome)))
                continue
            }
            let day = activity.localDay
                ?? dayKey(Date(timeIntervalSince1970: TimeInterval(startTs)), calendar: calendar)
            try await ledger.recordLedgerLink(IntervalsICULedgerLink(
                kind: IntervalsICULedgerLink.downloadKind, localKey: activity.id, remoteID: activity.id, day: day,
                payloadHash: sha256Hex(body), updatedAt: Int(now.timeIntervalSince1970)))
            summary.imported.append(activity.id)
        }
        try? await store.setCursor(lastRunCursor, Int(nextCursor(retryDay: retryFrom, now: now).timeIntervalSince1970))
        return summary
    }

    /// The local midnight of the activity's start day, when it is earlier than `current`.
    private static func earliest(_ current: Date?, _ activity: IntervalsICUActivities.Activity,
                                 calendar: Calendar) -> Date? {
        guard let day = activity.localDay else { return current }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.gregorianForDayKeys.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return current
        }
        return current.map { min($0, date) } ?? date
    }

    /// The cursor a run leaves: `now`, or for a day to retry the point `window` reaches that day from again.
    static func nextCursor(retryDay: Date?, now: Date) -> Date {
        guard let retryDay else { return now }
        return min(retryDay.addingTimeInterval(Double(overlapDays) * 86_400), now)
    }

    private static func failureReason(_ outcome: ActivityFileImport.Outcome) -> String {
        switch outcome {
        case .tooLarge: return "tooLarge"
        case .noActivity: return "noActivity"
        case .failed: return "storeFailed"
        case .imported: return ""
        }
    }

    /// Sends one request and returns its body, mapping a transport failure to `.network` and a status through
    /// `IntervalsICU.checked`.
    static func send(_ request: IntervalsICURequest, transport: IntervalsICUTransport) async throws -> Data {
        let response: IntervalsICUResponse
        do {
            response = try await transport.send(request)
        } catch let error as IntervalsICUError {
            throw error
        } catch {
            throw IntervalsICUError.network
        }
        return try IntervalsICU.checked(response)
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
