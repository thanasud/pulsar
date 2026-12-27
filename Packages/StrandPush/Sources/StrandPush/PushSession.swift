import Foundation

/// The request shapes both phones send. The host owns the socket (URLSession, OkHttp) and must not follow
/// redirects, must not log URLs, headers or bodies and must read at most `PushProtocol.maxAckBytes + 1` bytes of
/// any answer.
public enum PushRequests {
    public static let acceptVersionHeader = "NOOP-Push-Accept-Version"
    public static let ndjsonContentType = "application/x-ndjson; charset=utf-8"

    /// GET <endpoint>: the capability document. `NOOP-Push-Accept-Version` lists the versions this build speaks,
    /// preferred first (`1.1,1.0`); a receiver picks one and names it in `protocolVersion`.
    public static func capabilitiesHeaders(token: String) -> [String: String] {
        ["Authorization": "Bearer \(token)", "Accept": "application/json", acceptVersionHeader: PushVersion.acceptHeader]
    }

    /// POST <endpoint> with the batch body. `contentEncoding` is `gzip` (Android, which retries once without it
    /// on 415) or nil (iOS sends identity, which protocol 1.0 always allowed).
    public static func batchHeaders(token: String, contentEncoding: String?) -> [String: String] {
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json", "Content-Type": ndjsonContentType]
        if let contentEncoding { headers["Content-Encoding"] = contentEncoding }
        return headers
    }
}

/// How a cycle of runs stands after one run. A cycle covers every known device once (one device per run on
/// Android); append pagination starts another cycle.
public enum PushCycleOutcome: Equatable, Sendable {
    /// Every device was visited and nothing is left: the push is caught up.
    case complete
    /// Another run should follow at once (more devices, or a full append page).
    case continuing
    /// A transient failure: retry the same device later with backoff.
    case retry(PushFailure)
    /// A permanent failure the wearer has to look at (token, receiver rules, local data).
    case terminal(PushFailure)

    public var failure: PushFailure? {
        switch self {
        case .retry(let f), .terminal(let f): return f
        default: return nil
        }
    }
}

/// Bookkeeping across the runs of one cycle, per destination namespace, under `cycle.<namespace>.*`. Moved from
/// Android's `SelfHostedPushWorker.executeOnce` (until 2026-12-16), so both phones settle a run the same way.
public final class PushCycle {
    private let store: PushKeyValueStore
    private let prefix: String

    public init(store: PushKeyValueStore, namespace: String) {
        self.store = store; self.prefix = "cycle.\(namespace)."
    }

    public var startDeviceIndex: Int { store.string(forKey: prefix + "device").flatMap(Int.init).map { max(0, $0) } ?? 0 }
    var needsAnotherPass: Bool { store.string(forKey: prefix + "again") == "1" }
    var hadRejection: Bool { store.string(forKey: prefix + "rejected") == "1" }
    var failure: PushFailure? {
        guard let parts = store.string(forKey: prefix + "failure")?.components(separatedBy: "|"), parts.count == 3 else { return nil }
        return PushFailure.restore(code: parts[0], httpStatus: Int(parts[1]), receiverCode: parts[2].isEmpty ? nil : parts[2])
    }

    private func save(device: Int, again: Bool, rejected: Bool, failure: PushFailure?) {
        store.set(String(device), forKey: prefix + "device")
        store.set(again ? "1" : nil, forKey: prefix + "again")
        store.set(rejected ? "1" : nil, forKey: prefix + "rejected")
        store.set(failure.map { "\($0.code.rawValue)|\($0.httpStatus.map(String.init) ?? "")|\($0.receiverCode ?? "")" },
                  forKey: prefix + "failure")
    }

    /// An empty capability list is a valid, caught-up receiver.
    public func settleEmptyCapabilities() -> PushCycleOutcome {
        save(device: 0, again: false, rejected: false, failure: nil)
        return .complete
    }

    public func settle(_ run: PushRunResult) -> PushCycleOutcome {
        if run.hasRetryableFailure {
            // Do not rotate away from a failing device; already acknowledged tables repeat idempotently.
            return .retry(run.failure ?? PushFailure(.networkIO))
        }
        let again = needsAnotherPass || run.hasMoreAppendRows
        let terminalRejection = run.rejectedBatches > 0
        let rejected = hadRejection || terminalRejection
        let cycleFailure = failure ?? (terminalRejection ? run.failure : nil)
        let completed = run.nextDeviceIndex == 0
        let settled = completed && !again
        // A pagination pass carries a terminal rejection through the next cycle, so a rejected table beside a
        // full append page is not reported as success later.
        save(device: run.nextDeviceIndex, again: completed ? false : again, rejected: settled ? false : rejected,
             failure: settled ? nil : cycleFailure)
        if !completed || again { return .continuing }
        if rejected { return .terminal(cycleFailure ?? PushFailure(.httpProtocolRejected)) }
        return .complete
    }
}

/// One run against one destination, from the capability answer to the settled cycle. iOS drives it through
/// `PushClient`; Android through `NoopCoreJNI` (`push.start`, `push.next`, `push.deliver`, `push.finish`).
public final class PushSession: @unchecked Sendable {
    public enum Start {
        case session(PushSession)
        /// The capability answer ended the run before any database read.
        case settled(PushCycleOutcome)
    }

    public let capabilities: PushCapabilities
    public let namespace: String
    public let run: PushRun?
    private let cycle: PushCycle

    private init(capabilities: PushCapabilities, namespace: String, run: PushRun?, cycle: PushCycle) {
        self.capabilities = capabilities; self.namespace = namespace; self.run = run; self.cycle = cycle
    }

    /// Reads the capability answer. A failure settles at once (retry when transient); an empty list completes
    /// the cycle without opening the database; otherwise the run is ready.
    public static func start(capabilitiesAnswer: PushDeliveryOutcome, endpoint: PushEndpointPolicy.ValidEndpoint,
                             sourceId: String, store: PushKeyValueStore, source: @autoclosure () -> PushSnapshotSource,
                             today: String, timeZone: TimeZone, maxDevices: Int) -> Start {
        let capabilities: PushCapabilities
        switch parseCapabilities(capabilitiesAnswer) {
        case .failure(let failure):
            return .settled(failure.retryable ? .retry(failure) : .terminal(failure))
        case .success(let parsed):
            capabilities = parsed
        }
        let namespace = PushNamespace.of(sourceId: sourceId, endpointURL: endpoint.url, version: capabilities.version,
                                         receiverStateId: capabilities.receiverStateId)
        let cycle = PushCycle(store: store, namespace: namespace)
        if capabilities.isEmpty { return .settled(cycle.settleEmptyCapabilities()) }
        let run = PushRun(source: source(), progress: PushNamespaceProgress(store: store, namespace: namespace),
                          sourceId: sourceId, capabilities: capabilities, today: today, timeZone: timeZone,
                          startDeviceIndex: cycle.startDeviceIndex, maxDevices: maxDevices)
        return .session(PushSession(capabilities: capabilities, namespace: namespace, run: run, cycle: cycle))
    }

    public static func parseCapabilities(_ answer: PushDeliveryOutcome) -> Result<PushCapabilities, PushFailure> {
        switch answer {
        case .failed(let failure): return .failure(failure)
        case .response(let status, let body):
            guard (200...299).contains(status) else {
                return .failure(.http(status, receiverCode: PushError.parseCode(body, expectedVersion: .v1_0)
                                        ?? PushError.parseCode(body, expectedVersion: .v1_1)))
            }
            guard let parsed = try? PushCapabilities.parse(body) else { return .failure(PushFailure(.capabilitiesInvalid)) }
            return .success(parsed)
        }
    }

    public func settle(_ result: PushRunResult) -> PushCycleOutcome { cycle.settle(result) }
}

/// What one `PushClient.push` call did.
public struct PushReport: Equatable, Sendable {
    public var outcome: PushCycleOutcome
    public var acceptedBatches = 0
    public var acceptedRecords = 0
    /// The stream names the receiver accepted, when it answered the capability request.
    public var capabilities: [String]?
    public var protocolVersion: String?

    public init(outcome: PushCycleOutcome) { self.outcome = outcome }
}

/// The host's HTTP stack. Implementations follow `PushRequests`: no redirects, bounded reads, nothing logged.
public protocol PushHTTP: Sendable {
    func get(_ url: String, headers: [String: String]) async -> PushDeliveryOutcome
    func post(_ url: String, headers: [String: String], body: Data) async -> PushDeliveryOutcome
}

/// The whole push for hosts that run the loop in Swift (iOS, macOS): capabilities, then runs until the cycle
/// settles or `maxRuns` is spent.
public enum PushClient {
    public static func push(endpoint: PushEndpointPolicy.ValidEndpoint, token: String, sourceId: String,
                            store: PushKeyValueStore, source: PushSnapshotSource, http: PushHTTP,
                            today: String, timeZone: TimeZone, maxRuns: Int = 32,
                            destinationStillCurrent: @escaping @Sendable () -> Bool = { true }) async throws -> PushReport {
        var report = PushReport(outcome: .complete)
        for _ in 0..<max(1, maxRuns) {
            try Task.checkCancellation()
            guard destinationStillCurrent() else { throw CancellationError() }
            let answer = await http.get(endpoint.url, headers: PushRequests.capabilitiesHeaders(token: token))
            switch PushSession.start(capabilitiesAnswer: answer, endpoint: endpoint, sourceId: sourceId, store: store,
                                     source: source, today: today, timeZone: timeZone, maxDevices: 1) {
            case .settled(let outcome):
                report.outcome = outcome
                if case .success(let caps) = PushSession.parseCapabilities(answer) {
                    report.capabilities = caps.wireNames; report.protocolVersion = caps.version.rawValue
                }
                return report
            case .session(let session):
                report.capabilities = session.capabilities.wireNames
                report.protocolVersion = session.capabilities.version.rawValue
                guard let run = session.run else { return report }
                let transport = HTTPTransport(http: http, url: endpoint.url, token: token)
                let result = try await PushRunner.drive(run, transport: transport,
                                                        destinationStillCurrent: destinationStillCurrent)
                report.acceptedBatches += result.acceptedBatches
                report.acceptedRecords += result.acceptedRecords
                report.outcome = session.settle(result)
                if report.outcome != .continuing { return report }
            }
        }
        return report
    }

    private struct HTTPTransport: PushTransport {
        let http: PushHTTP
        let url: String
        let token: String
        func post(_ batch: PushBatch) async -> PushDeliveryOutcome {
            await http.post(url, headers: PushRequests.batchHeaders(token: token, contentEncoding: nil), body: batch.body)
        }
    }
}
