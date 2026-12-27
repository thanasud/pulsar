import Foundation
import StrandCore
import StrandPush
import WhoopStore

/// The self-hosted push for Android (`docs/AGENT_BRIDGE.md`): the run and the inbox live in `StrandPush`, and
/// Kotlin only performs the HTTP requests these operations describe, schedules the worker and keeps the token.
/// The token never enters the core: Kotlin adds the `Authorization` header to the headers given here.
///
/// A run: `push.capabilitiesRequest`, the GET, `push.start` with its answer, then `push.next` / POST /
/// `push.deliver` until `push.next` answers `finished`, which also settles the cycle. Bodies cross as base64.
enum CorePush {
    /// Progress, cycle state and the inbox memory, in the core's UserDefaults (persisted by `CoreDefaults`).
    static let store = UserDefaultsPushStore()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var sessions: [String: PushSession] = [:]

    static func run(_ op: String, _ args: [String: Any], store dbStore: WhoopStore?) async -> String? {
        switch op {
        case "push.validate": return validate(args)
        case "push.capabilitiesRequest":
            guard let endpoint = endpoint(args) else { return #"{"error":"endpoint"}"# }
            return json(["url": endpoint.url, "headers": withoutAuthorization(PushRequests.capabilitiesHeaders(token: ""))])
        case "push.capabilities":
            // The connection test and the worker's first step: the capability answer read, no database needed.
            switch PushSession.parseCapabilities(answer(args)) {
            case .success(let caps):
                return json(["ok": true, "streams": caps.wireNames, "protocolVersion": caps.version.rawValue,
                             "receiverStateId": caps.receiverStateId, "offered": caps.version.streams.count])
            case .failure(let failure):
                return json(["ok": false, "failure": failureJSON(failure)])
            }
        case "push.start": return start(args, dbStore: dbStore)
        case "push.next": return await next(args)
        case "push.deliver": return await deliver(args)
        case "push.cancel":
            if let id = args["session"] as? String { remove(id) }
            return #"{"ok":true}"#
        case "push.adoptLegacy": return adoptLegacy(args)
        case "push.inboxRequest":
            guard let endpoint = endpoint(args) else { return #"{"error":"endpoint"}"# }
            return json(["url": PushInbox.inboxURL(endpoint), "headers": withoutAuthorization(PushInbox.headers(token: "")),
                         "ackUrl": PushInbox.ackURL(endpoint), "ackHeaders": withoutAuthorization(PushInbox.ackHeaders(token: ""))])
        case "push.inboxProcess": return inboxProcess(args)
        case "push.inboxTake": return json(["texts": PushFoodInbox.shared.takeQueued()])
        case "push.inboxPeek": return json(["texts": PushFoodInbox.shared.peekQueued()])
        case "push.inboxDone":
            PushFoodInbox.shared.remove(args["text"] as? String ?? "")
            return json(["ok": true])
        default: return nil
        }
    }

    // MARK: - Pieces

    private static func validate(_ args: [String: Any]) -> String {
        switch PushEndpointPolicy.validate(args["url"] as? String ?? "") {
        case .valid(let endpoint): return json(["valid": true, "url": endpoint.url, "cleartext": endpoint.isCleartext])
        case .invalid(let problem): return json(["valid": false, "problem": problem.rawValue])
        }
    }

    private static func endpoint(_ args: [String: Any]) -> PushEndpointPolicy.ValidEndpoint? {
        PushEndpointPolicy.validate(args["url"] as? String ?? "").endpoint
    }

    private static func withoutAuthorization(_ headers: [String: String]) -> [String: String] {
        headers.filter { $0.key != "Authorization" }
    }

    /// `{"status":…,"body":"<base64>"}` or `{"failure":"DNS_LOOKUP"}` from Kotlin.
    static func answer(_ args: [String: Any]) -> PushDeliveryOutcome {
        if let code = args["failure"] as? String {
            return .failed(PushFailure.restore(code: code, httpStatus: nil, receiverCode: nil) ?? PushFailure(.networkIO))
        }
        let status = (args["status"] as? NSNumber)?.intValue ?? 0
        let body = (args["body"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
        return .response(status: status, body: body)
    }

    private static func start(_ args: [String: Any], dbStore: WhoopStore?) -> String {
        guard let endpoint = endpoint(args) else { return #"{"error":"endpoint"}"# }
        guard let sourceId = args["sourceId"] as? String else { return #"{"error":"sourceId"}"# }
        let timeZone = (args["timeZone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .current
        let today = (args["today"] as? String).flatMap { PushDay.isValid($0) ? $0 : nil }
            ?? PushDay.key(Date(), timeZone: timeZone)
        let maxDevices = max(1, (args["maxDevices"] as? NSNumber)?.intValue ?? 1)
        let answer = answer(args)
        var capabilities: PushCapabilities?
        if case .success(let parsed) = PushSession.parseCapabilities(answer) { capabilities = parsed }
        // The database is needed only when the receiver advertised a stream.
        if let capabilities, !capabilities.isEmpty, dbStore == nil { return #"{"error":"store"}"# }
        let source: PushSnapshotSource = dbStore.map {
            WhoopStorePushSource(store: $0, foodScores: foodScores(args["food"] as? [String: Any], store: $0,
                                                                   today: today, timeZone: timeZone))
        } ?? EmptySource()
        switch PushSession.start(capabilitiesAnswer: answer, endpoint: endpoint, sourceId: sourceId, store: store,
                                 source: source, today: today, timeZone: timeZone, maxDevices: maxDevices) {
        case .settled(let outcome):
            return json(["settled": outcomeJSON(outcome), "streams": capabilities?.wireNames ?? [],
                         "protocolVersion": capabilities?.version.rawValue ?? NSNull()])
        case .session(let session):
            let id = UUID().uuidString
            lock.lock(); sessions[id] = session; lock.unlock()
            return json(["session": id, "streams": session.capabilities.wireNames,
                         "protocolVersion": session.capabilities.version.rawValue,
                         "offered": session.capabilities.version.streams.count])
        }
    }

    /// The `foodScore` stream's day notes (D6): `food` carries the profile the Food page uses (`sex`,
    /// `dietForm`, optional `goalKcal`, else the core's `CalorieGoal`); the core works the notes out from the log as
    /// the page does.
    static func foodScores(_ food: [String: Any]?, store: WhoopStore, today: String,
                           timeZone: TimeZone) -> WhoopStorePushSource.FoodScoreProvider {
        let sex = (food?["sex"] as? String ?? "").lowercased()
        let male: Bool? = sex == "male" ? true : sex == "female" ? false : nil
        let options = FoodScore.Options.forDiet((food?["dietForm"] as? String).flatMap(DietForm.init(rawValue:)))
        let passedKcal = (food?["goalKcal"] as? NSNumber)?.doubleValue
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return { from, to in
            var goalKcal = passedKcal
            if goalKcal == nil { goalKcal = await CalorieGoal.kcal(store: store) }
            return try await FoodDayScores.notes(store: store, fromDay: from, toDay: to, today: today, male: male,
                                                 options: options, goalKcal: goalKcal, calendar: calendar)
                .map(PushFoodDayScore.init)
        }
    }

    private static func session(_ args: [String: Any]) -> PushSession? {
        guard let id = args["session"] as? String else { return nil }
        lock.lock(); defer { lock.unlock() }
        return sessions[id]
    }

    private static func remove(_ id: String) { lock.lock(); sessions[id] = nil; lock.unlock() }

    private static func next(_ args: [String: Any]) async -> String {
        guard let session = session(args), let run = session.run, let id = args["session"] as? String else {
            return #"{"error":"session"}"#
        }
        switch await run.next() {
        case .send(let batch):
            return json(["batch": [
                "body": batch.body.base64EncodedString(), "stream": batch.stream.wireName, "deviceId": batch.deviceId,
                "batchId": batch.batchId, "recordCount": batch.recordCount,
                "headers": withoutAuthorization(PushRequests.batchHeaders(token: "", contentEncoding: nil)),
            ]])
        case .finished(let result):
            remove(id)
            let outcome = session.settle(result)
            return json(["finished": [
                "outcome": outcomeJSON(outcome), "acceptedBatches": result.acceptedBatches,
                "acceptedRecords": result.acceptedRecords, "rejectedBatches": result.rejectedBatches,
            ]])
        }
    }

    private static func deliver(_ args: [String: Any]) async -> String {
        guard let run = session(args)?.run else { return #"{"error":"session"}"# }
        await run.deliver(answer(args))
        return #"{"ok":true}"#
    }

    /// `{"entries":{…}}`: Android's encrypted progress preferences as they are, once per install.
    private static func adoptLegacy(_ args: [String: Any]) -> String {
        var entries: [String: PushValue] = [:]
        for (key, value) in args["entries"] as? [String: Any] ?? [:] {
            if let s = value as? String { entries[key] = .string(s) }
            else if let list = value as? [String] { entries[key] = .array(list.map(PushValue.string)) }
            // Progress values are strings and longs; no recognised key holds a boolean.
            else if let n = value as? NSNumber { entries[key] = .int(n.int64Value) }
        }
        return json(["adopted": PushLegacyProgress.adopt(entries, into: store)])
    }

    private static func inboxProcess(_ args: [String: Any]) -> String {
        guard let endpoint = endpoint(args) else { return #"{"error":"endpoint"}"# }
        let report = PushInbox.process(answer(args), endpoint: endpoint, inbox: PushFoodInbox.shared, store: store)
        let outcome: String
        var failure: Any = NSNull()
        switch report.outcome {
        case .disabled: outcome = "disabled"
        case .unavailable: outcome = "unavailable"
        case .received: outcome = "received"
        case .failed(let f): outcome = "failed"; failure = failureJSON(f)
        }
        return json(["outcome": outcome, "failure": failure, "handedOver": report.handedOver, "discarded": report.discarded,
                     "repeated": report.repeated, "deferred": report.deferred,
                     "ack": report.ack.map { $0.base64EncodedString() } ?? NSNull(), "log": report.log])
    }

    // MARK: - Wire

    static func outcomeJSON(_ outcome: PushCycleOutcome) -> [String: Any] {
        switch outcome {
        case .complete: return ["state": "complete"]
        case .continuing: return ["state": "continuing"]
        case .retry(let f): return ["state": "retry", "failure": failureJSON(f)]
        case .terminal(let f): return ["state": "terminal", "failure": failureJSON(f)]
        }
    }

    static func failureJSON(_ f: PushFailure) -> [String: Any] {
        ["code": f.code.rawValue, "httpStatus": f.httpStatus ?? NSNull(), "receiverCode": f.receiverCode ?? NSNull(),
         "safeCode": f.safeCode, "retryable": f.retryable]
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Stands in when the capability answer ends the run before the database is needed.
    private struct EmptySource: PushSnapshotSource {
        func knownDeviceIds(streams: Set<PushStream>) async throws -> [String] { [] }
        func sweepIsValid(_ stream: PushStream, deviceId: String, sweep: PushSweep) async throws -> Bool { true }
        func appendPage(_ stream: PushStream, deviceId: String, sweep: PushSweep, afterPosition: Int64,
                        limit: Int) async throws -> PushAppendPage { PushAppendPage(records: [], sweep: sweep) }
        func mutableRows(_ stream: PushStream, deviceId: String, window: PushWindow, limit: Int) async throws -> [PushMutableRecord] { [] }
    }
}

extension PushFoodDayScore {
    /// The Food page's day note as a `foodScore` record (the iPhone maps it the same way, `SelfHostedPushRunner`).
    init(_ note: FoodQuality.Note) {
        self.init(day: note.day, score: note.score, provisional: note.provisional, uncertain: note.uncertain,
                  placedShare: note.placedShare, processedShare: note.processedShare)
    }
}
