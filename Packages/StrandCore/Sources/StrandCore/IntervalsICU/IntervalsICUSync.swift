import Foundation
import StrandImport
import WhoopStore

/// What one call to intervals.icu needs: the host's transport, the wearer's credentials, the store and the clock.
/// Also the one place a transport answer becomes an `IntervalsICUError`, so every direction maps errors alike.
public struct IntervalsICUContext: Sendable {
    public let transport: any IntervalsICUTransport
    public let credentials: IntervalsICUCredentials
    public let reader: StoreReader
    public let settings: IntervalsICUSettings
    public let now: Date

    public init(transport: any IntervalsICUTransport, credentials: IntervalsICUCredentials, reader: StoreReader,
                settings: IntervalsICUSettings, now: Date) {
        self.transport = transport; self.credentials = credentials; self.reader = reader; self.settings = settings
        self.now = now
    }

    /// Sends `request` once and returns the body of a 2xx. 401/403 are `.unauthorized`, 429 `.rateLimited` (no retry
    /// here: the next run tries again), any other status `.server`, a transport failure `.network`.
    public func send(_ request: IntervalsICURequest) async throws -> Data {
        let response: IntervalsICUResponse
        do { response = try await transport.send(request) }
        catch let error as IntervalsICUError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw IntervalsICUError.network }
        return try IntervalsICU.checked(response)
    }
}

/// The extension point for the other three directions (workouts up, activities down, plan down): one runner per
/// direction (`IntervalsICUUploadRunner`, `IntervalsICUDownloadRunner`, `IntervalsICUPlanRunner`), handed to
/// `IntervalsICUSync` (`IntervalsICUSync.standard` registers all three); `run(_:automatic:)` then calls it and keeps
/// the direction's status. A runner returns how many things it moved.
public protocol IntervalsICUDirectionRunner: Sendable {
    var direction: IntervalsICUDirection { get }
    func run(_ context: IntervalsICUContext, automatic: Bool) async throws -> Int
    /// The run with what it left out and why, for a runner that moves single items; the status keeps the reasons.
    /// The default answers `run`'s count without a summary.
    func runReporting(_ context: IntervalsICUContext,
                      automatic: Bool) async throws -> (count: Int, summary: IntervalsICUTransferSummary?)
}

extension IntervalsICUDirectionRunner {
    public func runReporting(_ context: IntervalsICUContext,
                             automatic: Bool) async throws -> (count: Int, summary: IntervalsICUTransferSummary?) {
        (try await run(context, automatic: automatic), nil)
    }
}

/// The ledger's view of a sent wellness day. `payload_hash` holds a hash of exactly what went and, after a
/// semicolon, the wire names of the fields that went, so "What was sent" can list day and fields without a column
/// of its own. The hash is FNV-1a 64 over `IntervalsICUWellness.canonicalText`, platform-neutral by construction.
public enum IntervalsICUWellnessLedger {
    public static func payloadHash(_ record: IntervalsICUWellness) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in record.canonicalText.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex + ";"
            + record.presentFields.map(\.rawValue).joined(separator: ",")
    }

    /// The fields a ledger row says were sent, in wire order; empty for a row without them.
    public static func fields(fromPayloadHash hash: String?) -> [IntervalsICUWellnessField] {
        guard let hash, let split = hash.firstIndex(of: ";") else { return [] }
        let names = Set(hash[hash.index(after: split)...].split(separator: ",").map(String.init))
        return IntervalsICUWellnessField.allCases.filter { names.contains($0.rawValue) }
    }
}

/// The intervals.icu lane's orchestration in the shared core (docs/fork/intervals-icu/PLAN.md). The host builds one
/// per run with its transport, the credentials it keeps (Keychain, Android's encrypted store), the settings and the
/// last status, and stores `status` again afterwards. Wellness up is built here; the other directions come in
/// through `IntervalsICUDirectionRunner`, and `IntervalsICUSync.standard` builds one with all four
/// (`IntervalsICUSyncFacade.swift`, reference in docs/fork/intervals-icu/FACADE.md).
public actor IntervalsICUSync {
    /// What a wellness send did, by day.
    public struct WellnessResult: Codable, Equatable, Sendable {
        /// Days that went in the request.
        public var sentDays: [String] = []
        /// Days held back because the ledger shows the same payload already sent (automatic runs only).
        public var unchangedDays: [String] = []
        /// Days Forge has nothing to send for.
        public var emptyDays: [String] = []

        public init(sentDays: [String] = [], unchangedDays: [String] = [], emptyDays: [String] = []) {
            self.sentDays = sentDays; self.unchangedDays = unchangedDays; self.emptyDays = emptyDays
        }
    }

    let transport: any IntervalsICUTransport
    let credentials: IntervalsICUCredentials?
    let reader: StoreReader
    private let builder: IntervalsICUWellnessBuilder
    let runners: [IntervalsICUDirection: any IntervalsICUDirectionRunner]
    let clock: @Sendable () -> Date
    public let settings: IntervalsICUSettings
    /// The kept plan the plan runner writes and the start sheet reads; nil when no plan runner was set up.
    public nonisolated let planCache: IntervalsICUPlanCache?
    /// The status after this actor's runs. A host that may run two syncs at once saves `statusChanges` instead
    /// (`IntervalsICUStatus.saveChanges`), so one run's save never undoes another direction's.
    public internal(set) var status: IntervalsICUStatus
    /// The directions this actor's runs recorded an outcome for.
    public private(set) var touchedDirections: Set<IntervalsICUDirection> = []
    /// What the last run of workouts up or activities down on this actor left out and why, by direction.
    public internal(set) var lastSummaries: [IntervalsICUDirection: IntervalsICUTransferSummary] = [:]

    public init(transport: any IntervalsICUTransport, credentials: IntervalsICUCredentials?, reader: StoreReader,
                settings: IntervalsICUSettings, status: IntervalsICUStatus = IntervalsICUStatus(),
                suppressedSleepWakeDays: Set<String> = [], stepsSource: StepsSource = .current,
                runners: [any IntervalsICUDirectionRunner] = [], planCache: IntervalsICUPlanCache? = nil,
                clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.credentials = credentials
        self.reader = reader
        self.settings = settings
        self.status = status
        self.builder = IntervalsICUWellnessBuilder(reader: reader, suppressedSleepWakeDays: suppressedSleepWakeDays,
                                                   stepsSource: stepsSource)
        self.runners = Dictionary(runners.map { ($0.direction, $0) }, uniquingKeysWith: { first, _ in first })
        self.planCache = planCache
        self.clock = clock
    }

    /// Credentials with both parts filled in, or `.notConnected`.
    func context(now: Date) throws -> IntervalsICUContext {
        guard let credentials,
              !credentials.athleteID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw IntervalsICUError.notConnected }
        return IntervalsICUContext(transport: transport, credentials: credentials, reader: reader, settings: settings,
                                   now: now)
    }

    /// What this actor's runs changed in the status: each direction they recorded, as it stands now. Merged into
    /// the stored status by direction, it leaves the directions another run recorded meanwhile as that run left
    /// them.
    public var statusChanges: [IntervalsICUDirection: IntervalsICUDirectionStatus] {
        Dictionary(uniqueKeysWithValues: touchedDirections.map { ($0, status[$0]) })
    }

    func recordSuccess(_ direction: IntervalsICUDirection, count: Int, now: Int,
                       summary: IntervalsICUTransferSummary? = nil) {
        status.recordSuccess(direction, count: count, now: now, summary: summary)
        touchedDirections.insert(direction)
    }

    func recordFailure(_ direction: IntervalsICUDirection, error: IntervalsICUError, now: Int) {
        status.recordFailure(direction, error: error, now: now)
        touchedDirections.insert(direction)
    }

    // MARK: - Connection

    /// Asks intervals.icu who the key belongs to, for "Connected as ...". Changes no direction's status.
    public func testConnection() async throws -> IntervalsICUAthlete {
        let context = try context(now: clock())
        let body = try await context.send(IntervalsICU.athleteCheck(credentials: context.credentials))
        guard let athlete = IntervalsICU.parseAthlete(body) else { throw IntervalsICUError.decode }
        return athlete
    }

    // MARK: - Wellness up

    /// The records that would go for `days` now, with the switches and the day convention applied.
    public func wellnessRecords(days: [String]) async -> [IntervalsICUWellness] {
        let now = clock()
        return await builder.records(days: days, today: IntervalsICUWellnessBuilder.dayKey(now), settings: settings)
    }

    /// The button mode's preview of `days`.
    public func previewWellness(days: [String], pounds: Bool = false) async -> [IntervalsICUWellnessPreview.Day] {
        IntervalsICUWellnessPreview.days(await wellnessRecords(days: days), pounds: pounds)
    }

    /// Sends `days` in one bulk request and records each sent day in the ledger. A button press sends what it
    /// previewed; `skipUnchanged` (the automatic run) holds back a day whose payload the ledger already has.
    /// Days with nothing to send never go. Throws `IntervalsICUError`; the status is kept either way.
    @discardableResult
    public func sendWellness(days: [String], skipUnchanged: Bool = false) async throws -> WellnessResult {
        let now = clock()
        let at = Int(now.timeIntervalSince1970)
        let context: IntervalsICUContext
        do { context = try self.context(now: now) }
        catch let error as IntervalsICUError { recordFailure(.wellness, error: error, now: at); throw error }

        let records = await builder.records(days: days, today: IntervalsICUWellnessBuilder.dayKey(now),
                                            settings: settings)
        var result = WellnessResult()
        let filled = Set(records.map(\.id))
        result.emptyDays = Set(days).subtracting(filled).sorted()
        var outgoing: [(record: IntervalsICUWellness, hash: String)] = []
        for record in records {
            let hash = IntervalsICUWellnessLedger.payloadHash(record)
            if skipUnchanged,
               let known = try? await reader.store.intervalsICULink(kind: .wellness, localKey: record.id),
               known.payloadHash == hash {
                result.unchangedDays.append(record.id)
                continue
            }
            outgoing.append((record, hash))
        }
        guard !outgoing.isEmpty else {
            recordSuccess(.wellness, count: 0, now: at)
            return result
        }

        do {
            _ = try await context.send(IntervalsICU.wellnessBulk(credentials: context.credentials,
                                                                  records: outgoing.map(\.record)))
        } catch let error as IntervalsICUError {
            recordFailure(.wellness, error: error, now: at)
            throw error
        }
        for item in outgoing {
            // The request went through: a ledger row that cannot be written only means the day may go once more.
            try? await reader.store.upsertIntervalsICULink(kind: .wellness, localKey: item.record.id,
                                                           remoteID: item.record.id, day: item.record.id,
                                                           payloadHash: item.hash, updatedAt: at)
        }
        result.sentDays = outgoing.map(\.record.id)
        recordSuccess(.wellness, count: result.sentDays.count, now: at)
        return result
    }

    /// The morning run: yesterday (its night, now complete with the day's steps, weigh-in and food) and today (last
    /// night). Runs only when wellness is on, set to automatic and connected; returns nil otherwise.
    ///
    /// The core has no signal of its own that the day's analysis is done, so the HOST calls this right after its
    /// daily analysis pass finished (Apple after `DailyAnalysis`, Android after the core's analysis run). A call
    /// before last night is scored is harmless: today's record is sent when it changes, on a later call, because
    /// unchanged days are skipped against the ledger.
    @discardableResult
    public func automaticMorningRun(now: Date) async throws -> WellnessResult? {
        guard settings.isEnabled(.wellness), settings.mode(.wellness) == .automatic,
              (try? context(now: now)) != nil else { return nil }
        let today = IntervalsICUWellnessBuilder.dayKey(now)
        return try await sendWellness(days: IntervalsICUWellnessBuilder.recentDays(count: 2, today: today),
                                      skipUnchanged: true)
    }

    /// The days sent so far, newest first, with the fields each carried, for "What was sent".
    public func wellnessLedger() async -> [IntervalsICULinkRow] {
        (try? await reader.store.intervalsICULinks(kind: .wellness)) ?? []
    }

    // MARK: - The other directions

    /// Runs `direction` through its runner and keeps its status. Nil when no runner is registered for it yet, the
    /// direction is switched off, or an automatic call meets a direction set to the button.
    @discardableResult
    public func run(_ direction: IntervalsICUDirection, automatic: Bool) async throws -> Int? {
        try await run(direction, automatic: automatic, now: clock())
    }

    func run(_ direction: IntervalsICUDirection, automatic: Bool, now: Date) async throws -> Int? {
        guard direction != .wellness, let runner = runners[direction], settings.isEnabled(direction) else { return nil }
        if automatic && settings.mode(direction) != .automatic { return nil }
        let at = Int(now.timeIntervalSince1970)
        do {
            let outcome = try await runner.runReporting(try context(now: now), automatic: automatic)
            recordSuccess(direction, count: outcome.count, now: at, summary: outcome.summary)
            lastSummaries[direction] = outcome.summary
            return outcome.count
        } catch let error as IntervalsICUError {
            recordFailure(direction, error: error, now: at)
            throw error
        }
    }
}
