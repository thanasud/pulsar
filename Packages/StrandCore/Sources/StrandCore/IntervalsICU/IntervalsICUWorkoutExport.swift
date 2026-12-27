import Foundation
import StrandAnalytics
import StrandImport
import StrandTraining
import WhoopProtocol
import WhoopStore

/// Direction 2, workouts up: one Forge workout as a FIT file for the wearer's intervals.icu account, with the
/// strap heart-rate trace of its window, and the run that sends it. The FIT bytes are `RouteExporter.buildFit`'s,
/// the same file the workout's share button makes. Plan: `docs/fork/intervals-icu/PLAN.md`.
///
/// What goes in the file: the window, the sport, the heart rate the strap measured, the route and pauses when the
/// host hands them over, the distance the row stored, and the average and peak heart rate. What stays out: Forge
/// Strain (not intervals.icu's training load) and energy (an estimate, which a FIT session would present as the
/// device's own figure).
public enum IntervalsICUWorkoutExport {

    /// Every upload's `external_id` starts with this, so the download direction recognises its own uploads.
    public static let externalIDPrefix = "forge-"
    /// Shorter than this is not a workout worth a file.
    public static let minimumDurationS = 60
    /// Longer than this is not one session (and more heart rate than one read returns).
    public static let maximumDurationS = 86_400

    /// Why a workout does not go up.
    public enum Refusal: String, Error, Sendable {
        /// No stored workout has this id.
        case notFound
        /// It came from intervals.icu; it is never sent back.
        case fromIntervals
        /// Its window is empty, inverted, shorter than a minute or longer than a day.
        case noTimeWindow
        /// Neither a heart-rate trace nor a route: the file would hold nothing.
        case noData
        /// The ledger already holds an upload of it. intervals.icu keeps the first; another would be a duplicate.
        case alreadySent
        /// The wearer switched workouts up off (`IntervalsICUSync.uploadWorkout`).
        case disabled
    }

    /// One workout ready to send.
    public struct Export: Equatable, Sendable {
        /// The Forge workout id (`stableID`), the ledger's local key.
        public var workoutID: String
        /// `forge-<workoutID>`.
        public var externalID: String
        public var name: String
        public var filename: String
        public var fit: Data
        /// The local day the workout started on (`yyyy-MM-dd`).
        public var day: String
    }

    /// What the host can add to a workout: Apple keeps a route in files outside the store, so the core cannot read
    /// it itself. Everything defaults to nothing, which gives a heart-rate-only file.
    public struct Track: Sendable {
        public var route: [RoutePoint]
        public var recordedTimes: [Int]?
        public var elevations: [Double?]?
        public var pauses: [RouteExporter.Pause]
        public var activeDurationS: Double?

        public init(route: [RoutePoint] = [], recordedTimes: [Int]? = nil, elevations: [Double?]? = nil,
                    pauses: [RouteExporter.Pause] = [], activeDurationS: Double? = nil) {
            self.route = route; self.recordedTimes = recordedTimes; self.elevations = elevations
            self.pauses = pauses; self.activeDurationS = activeDurationS
        }

        public static let none = Track()
    }

    // MARK: - Identity

    /// The Forge workout id: `<source>|<start>|<sport key>`, the natural key the canonical-session fusion gives a
    /// component (`TrainingSessionResolver`), with a native session's tracker suffix dropped. It depends only on
    /// the stored row, so both phones and a restored backup derive the same id, and it does not change when a
    /// twin from another source later joins the session (the fused session id can). The ledger is matched on its
    /// `sessionKey`, without the sport, so giving a sent workout another sport does not send it again; editing its
    /// start makes it another workout, as it does for the store's own key.
    public static func stableID(for row: WorkoutRow) -> String {
        let source = row.source.hasPrefix("native-training") ? "native-training" : row.source
        return "\(source)|\(row.startTs)|\(WorkoutSource.sportKey(row.sport))"
    }

    public static func externalID(for row: WorkoutRow) -> String { externalIDPrefix + stableID(for: row) }

    /// `<source>|<start>`: the part of a Forge workout id that relabelling the workout's sport leaves alone. The
    /// upload ledger is matched on it: a workout that went up and was then given another sport is already sent
    /// (another upload would count its load twice on intervals.icu), and it keeps the external id it went with.
    public static func sessionKey(ofWorkoutID id: String) -> String {
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return id }
        return "\(parts[0])|\(parts[1])"
    }

    /// The upload ledger row of `workoutID`: its own, or the one it went up with under another sport.
    public static func uploadLink(for workoutID: String,
                                  ledger: IntervalsICULinkLedger) async throws -> IntervalsICULedgerLink? {
        if let own = try await ledger.ledgerLink(kind: IntervalsICULedgerLink.uploadKind, localKey: workoutID) {
            return own
        }
        let session = sessionKey(ofWorkoutID: workoutID)
        return try await ledger.ledgerLinks(kind: IntervalsICULedgerLink.uploadKind)
            .first { sessionKey(ofWorkoutID: $0.localKey) == session }
    }

    /// Workouts Forge itself recorded, the ones an automatic upload sends: a strap session the wearer logged or
    /// confirmed, and a native session. Imports (Apple Health, files, Hevy, Oura, WHOOP history) belong to the app
    /// that recorded them, which can send them to intervals.icu itself.
    public static func isOwnRecording(_ row: WorkoutRow) -> Bool {
        WorkoutSource.classify(row.source).isWearerLogged
    }

    /// The pure refusals: from intervals.icu, or no usable window.
    public static func refusal(for row: WorkoutRow) -> Refusal? {
        if row.source.lowercased() == WorkoutSource.intervalsICUSource { return .fromIntervals }
        let span = row.endTs.subtractingReportingOverflow(row.startTs)
        guard row.startTs > 0, !span.overflow, span.partialValue >= minimumDurationS,
              span.partialValue <= maximumDurationS else { return .noTimeWindow }
        return nil
    }

    // MARK: - Sport

    /// The sport name handed to `RouteExporter.buildFit`. Its FIT table already knows the catalogue's and WHOOP's
    /// names; a few Forge names it does not know are mapped to one it does, and a strength session the table
    /// does not name goes out as strength training. Anything else stays generic: a wrong sport is worse than none.
    public static func exportSport(_ sport: String) -> String {
        let known = RouteExporter.fitSportPair(sport)
        if known.sport != 0 || known.subSport != 0 { return sport }
        let key = WorkoutSource.sportKey(sport).filter(\.isLetter)
        if let alias = sportAliases[key] { return alias }
        if TrainingActivityClassifier.kind(forStoredName: sport) == .strength { return "Strength" }
        return sport
    }

    /// The FIT `sport` and `sub_sport` the file carries for a stored sport name.
    public static func fitSport(for sport: String) -> (sport: Int, subSport: Int) {
        RouteExporter.fitSportPair(exportSport(sport))
    }

    private static let sportAliases: [String: String] = [
        "spin": "Spinning",
        "functionalfitness": "HIIT",
        "stairmaster": "Stair climber",
        "paddleboarding": "Stand up paddleboard", // i18n: ignore a FIT sport-table key, never shown
    ]

    // MARK: - Building

    /// The file for `row` from the heart rate already read. Pure, so a test pins the bytes.
    public static func build(row: WorkoutRow, heartRate: [HRSample], track: Track = .none, title: String? = nil,
                             calendar: Calendar = .current) -> Result<Export, Refusal> {
        if let refusal = refusal(for: row) { return .failure(refusal) }
        let pulse = heartRate.filter { $0.ts >= row.startTs && $0.ts <= row.endTs }
            .map { ActivityHRSample(ts: $0.ts, bpm: $0.bpm) }
        guard !pulse.isEmpty || track.route.count >= 2 else { return .failure(.noData) }
        let fit = RouteExporter.buildFit(
            route: track.route, startTs: row.startTs, endTs: row.endTs, sport: exportSport(row.sport),
            distanceM: row.distanceM, energyKcal: nil, avgHr: row.avgHr, maxHr: row.maxHr,
            recordedTimes: track.recordedTimes, activeDurationS: track.activeDurationS,
            elevations: track.elevations, heartRate: pulse, pauses: track.pauses)
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (cleanTitle?.isEmpty == false ? cleanTitle : nil) ?? WorkoutSource.editableSport(row.sport)
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        return .success(Export(workoutID: stableID(for: row), externalID: externalID(for: row), name: name,
                               filename: "noop-forge-\(row.startTs).fit", fit: fit,
                               day: IntervalsICUActivityImport.dayKey(start, calendar: calendar)))
    }

    /// The stored workout a Forge workout id names, from the same union the Workouts list reads.
    public static func resolve(workoutID: String, reader: StoreReader) async -> WorkoutRow? {
        let parts = workoutID.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, let startTs = Int(parts[1]) else { return nil }
        let rows = await reader.rawWorkoutRows(from: startTs - 1, to: startTs + 1, dismissedDetectedSpans: [])
        return rows.first { stableID(for: $0) == workoutID }
    }

    /// The file for a Forge workout id: the row from the union, then `build(row:reader:)`.
    public static func build(workoutID: String, reader: StoreReader, track: Track = .none,
                             calendar: Calendar = .current) async -> Result<Export, Refusal> {
        guard let row = await resolve(workoutID: workoutID, reader: reader) else { return .failure(.notFound) }
        return await build(row: row, reader: reader, track: track, calendar: calendar)
    }

    /// The file for a stored workout: its heart rate from the devices its chart reads (`WorkoutPhysiology.samples`)
    /// and a native session's own name.
    public static func build(row: WorkoutRow, reader: StoreReader, track: Track = .none,
                             calendar: Calendar = .current) async -> Result<Export, Refusal> {
        if let refusal = refusal(for: row) { return .failure(refusal) }
        let heartRate = await WorkoutPhysiology.samples(reader: reader, from: row.startTs, to: row.endTs,
                                                        source: row.source)
        return build(row: row, heartRate: heartRate, track: track, title: await nativeTitle(row, reader: reader),
                     calendar: calendar)
    }

    private static func nativeTitle(_ row: WorkoutRow, reader: StoreReader) async -> String? {
        guard row.source.hasPrefix("native-training") else { return nil }
        let native = (try? await reader.store.nativeWorkouts(from: row.startTs, to: row.startTs,
                                                             limit: 10, offset: 0)) ?? []
        return native.first { $0.startedAt == row.startTs }?.title
    }

    // MARK: - The run

    /// Forge's own recordings in `[from, to]` (unix seconds) that the ledger has no upload of, oldest first: what
    /// an automatic run sends.
    public static func pendingWorkoutIDs(reader: StoreReader, ledger: IntervalsICULinkLedger, from: Int,
                                         to: Int) async throws -> [String] {
        let sent = Set(try await ledger.ledgerLinks(kind: IntervalsICULedgerLink.uploadKind)
            .map { sessionKey(ofWorkoutID: $0.localKey) })
        let rows = await reader.rawWorkoutRows(from: from, to: to, dismissedDetectedSpans: [])
        return rows.filter { isOwnRecording($0) && refusal(for: $0) == nil }
            .sorted { $0.startTs < $1.startTs }
            .map(stableID(for:))
            .filter { !sent.contains(sessionKey(ofWorkoutID: $0)) }
    }

    /// Sends each workout and records it in the ledger. A workout that is refused or already sent is skipped
    /// with its reason; one intervals.icu turns down is in `failed`. Throws for what stops the whole run: the key
    /// is wrong (`unauthorized`) or intervals.icu asks to back off (`rateLimited`). `track` lets the host add a
    /// route it keeps outside the store.
    ///
    /// One workout goes up at a time in this process (`IntervalsICUUploadFlight`): an automatic run after a save
    /// and a tap on the workout's button that meet wait for each other, and the second finds the first's ledger
    /// row instead of posting the file again.
    public static func upload(workoutIDs: [String], transport: IntervalsICUTransport,
                              credentials: IntervalsICUCredentials, ledger: IntervalsICULinkLedger,
                              reader: StoreReader, track: @Sendable (WorkoutRow) async -> Track = { _ in .none },
                              now: Date = Date(),
                              calendar: Calendar = .current) async throws -> IntervalsICUTransferSummary {
        guard !credentials.athleteID.isEmpty, !credentials.apiKey.isEmpty else { throw IntervalsICUError.notConnected }
        var summary = IntervalsICUTransferSummary()
        for workoutID in workoutIDs {
            await IntervalsICUUploadFlight.shared.begin(workoutID)
            let step: Result<Step, Error>
            do {
                step = .success(try await uploadOne(workoutID, transport: transport, credentials: credentials,
                                                    ledger: ledger, reader: reader, track: track, now: now,
                                                    calendar: calendar))
            } catch {
                step = .failure(error)
            }
            await IntervalsICUUploadFlight.shared.end(workoutID)
            switch try step.get() {
            case .uploaded: summary.uploaded.append(workoutID)
            case .skipped(let reason): summary.skipped.append(.init(id: workoutID, reason: reason))
            case .failed(let reason): summary.failed.append(.init(id: workoutID, reason: reason))
            }
        }
        return summary
    }

    /// What became of one workout in `upload`.
    private enum Step {
        case uploaded
        case skipped(String)
        case failed(String)
    }

    /// One workout of `upload`, while it holds that workout's flight.
    private static func uploadOne(_ workoutID: String, transport: IntervalsICUTransport,
                                  credentials: IntervalsICUCredentials, ledger: IntervalsICULinkLedger,
                                  reader: StoreReader, track: @Sendable (WorkoutRow) async -> Track, now: Date,
                                  calendar: Calendar) async throws -> Step {
        if try await uploadLink(for: workoutID, ledger: ledger) != nil {
            return .skipped(Refusal.alreadySent.rawValue)
        }
        guard let row = await resolve(workoutID: workoutID, reader: reader) else {
            return .skipped(Refusal.notFound.rawValue)
        }
        let export: Export
        switch await build(row: row, reader: reader, track: await track(row), calendar: calendar) {
        case .failure(let refusal):
            return .skipped(refusal.rawValue)
        case .success(let value):
            export = value
        }
        let request = IntervalsICUActivities.uploadRequest(
            athleteID: credentials.athleteID, fit: export.fit, filename: export.filename, name: export.name,
            externalID: export.externalID)
        let remoteID: String
        do {
            remoteID = try IntervalsICUActivities.parseUploadResponse(
                try await IntervalsICUActivityImport.send(request, transport: transport))
        } catch let error as IntervalsICUError where error == .unauthorized || error == .rateLimited {
            throw error
        } catch {
            return .failed((error as? IntervalsICUError ?? .server).rawValue)
        }
        try await ledger.recordLedgerLink(IntervalsICULedgerLink(
            kind: IntervalsICULedgerLink.uploadKind, localKey: export.workoutID, remoteID: remoteID,
            day: export.day, payloadHash: IntervalsICUActivityImport.sha256Hex(export.fit),
            updatedAt: Int(now.timeIntervalSince1970)))
        return .uploaded
    }
}

/// The workouts on their way up in this process, by `IntervalsICUWorkoutExport.sessionKey`: one upload of a
/// workout at a time, whichever path starts it (the automatic run after a save, the workout's button, the
/// automatic run after the analysis, on either platform). The ledger row is written only once intervals.icu
/// answered, so without this two paths that start together would both find no row and both post the file.
public actor IntervalsICUUploadFlight {
    public static let shared = IntervalsICUUploadFlight()

    /// The workouts in flight, each with whoever waits for it to land.
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    /// Whether `workoutID` (under any sport) is being sent right now, for the button to say "Sending".
    public func isInFlight(_ workoutID: String) -> Bool {
        waiting[IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: workoutID)] != nil
    }

    /// Returns once `workoutID` is not in flight; at once when it is not.
    public func waitUntilLanded(_ workoutID: String) async {
        let key = IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: workoutID)
        guard waiting[key] != nil else { return }
        await withCheckedContinuation { continuation in waiting[key, default: []].append(continuation) }
    }

    /// Takes `workoutID`'s flight, waiting while another holds it. Every `begin` is followed by one `end`.
    func begin(_ workoutID: String) async {
        let key = IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: workoutID)
        while waiting[key] != nil {
            await withCheckedContinuation { continuation in waiting[key, default: []].append(continuation) }
        }
        waiting[key] = []
    }

    /// Gives `workoutID`'s flight back and wakes whoever waits for it.
    func end(_ workoutID: String) {
        let key = IntervalsICUWorkoutExport.sessionKey(ofWorkoutID: workoutID)
        let waiters = waiting.removeValue(forKey: key) ?? []
        for waiter in waiters { waiter.resume() }
    }
}
