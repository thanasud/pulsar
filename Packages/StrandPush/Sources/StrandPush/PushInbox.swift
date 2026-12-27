import Crypto
import Foundation

/// Where a food block from the agent inbox goes: the food block preview (agent bridge plan 1), never the diary.
/// The core does not read the block: the installed receiver decides whether it is one. While no receiver is
/// installed, accepted texts wait in a bounded queue; installing one hands it what waited, and the apps can take
/// the queue themselves (`takeQueued()`, the `push.inboxTake` op on Android).
public final class PushFoodInbox: @unchecked Sendable {
    public enum Delivery: Equatable, Sendable {
        /// Handed to the preview (or queued for it): acknowledge as accepted.
        case accepted
        /// The receiver refused it (not a food block, unreadable): acknowledge as discarded with this reason.
        case rejected(reason: String)
        /// No room now: no acknowledgement, so the receiver offers it again later.
        case deferred
    }

    public typealias Receiver = @Sendable (String) -> Delivery

    /// The inbox the apps use, kept in UserDefaults (Android persists them through `CoreDefaults`).
    public static let shared = PushFoodInbox(store: UserDefaultsPushStore(prefix: "pushFoodInbox."))

    static let queueKey = "queue"
    public static let maxQueued = 20
    public static let maxQueuedBytes = 256 * 1024

    private let store: PushKeyValueStore
    private let lock = NSLock()
    private var receiver: Receiver?

    public init(store: PushKeyValueStore) { self.store = store }

    /// The preview installs itself here. Blocks acknowledged while none listened are handed to it now, oldest
    /// first; a block it answers `deferred` stays queued for the next install or `takeQueued()`.
    public func install(_ receiver: Receiver?) {
        lock.lock()
        self.receiver = receiver
        let waiting = receiver == nil ? [] : queued()
        lock.unlock()
        guard let receiver, !waiting.isEmpty else { return }
        var kept: [String] = []
        for text in waiting where receiver(text) == .deferred { kept.append(text) }
        lock.lock(); defer { lock.unlock() }
        // Anything queued meanwhile (a concurrent round with no receiver yet) stays behind what is kept.
        let arrived = Array(queued().dropFirst(waiting.count))
        save(kept + arrived)
    }

    public func deliver(_ text: String) -> Delivery {
        lock.lock()
        let receiver = self.receiver
        lock.unlock()
        if let receiver { return receiver(text) }
        lock.lock(); defer { lock.unlock() }
        var queue = queued()
        guard queue.count < Self.maxQueued,
              queue.reduce(text.utf8.count, { $0 + $1.utf8.count }) <= Self.maxQueuedBytes else { return .deferred }
        queue.append(text)
        save(queue)
        return .accepted
    }

    /// The texts waiting for the preview, oldest first, removed from the queue.
    public func takeQueued() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let queue = queued()
        store.set(nil, forKey: Self.queueKey)
        return queue
    }

    /// The texts waiting for the preview, oldest first, left on the queue: a preview that keeps only memory (Android)
    /// reads them here and calls `remove(_:)` when the wearer closed a block, so a block outlives the app's process.
    public func peekQueued() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return queued()
    }

    /// Takes the first copy of `text` off the queue, once its preview closed; nothing when it is not queued.
    public func remove(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        var queue = queued()
        guard let index = queue.firstIndex(of: text) else { return }
        queue.remove(at: index)
        save(queue)
    }

    public var queuedCount: Int { lock.lock(); defer { lock.unlock() }; return queued().count }

    private func save(_ queue: [String]) {
        store.set(queue.isEmpty ? nil : try? PushJSON.canonical(.array(queue.map(PushValue.string))), forKey: Self.queueKey)
    }

    private func queued() -> [String] {
        guard let json = store.string(forKey: Self.queueKey),
              case .array(let items)? = try? PushJSON.parse(Data(json.utf8)) else { return [] }
        return items.compactMap(\.stringValue)
    }
}

/// The agent inbox (`docs/AGENT_BRIDGE.md`): NOOP asks the wearer's own push endpoint for food blocks an agent
/// left there, hands each to `PushFoodInbox` and then acknowledges it. It reads nothing else and runs nothing:
/// an item of any other kind is discarded, acknowledged as such and logged without its content.
public enum PushInbox {
    public static let maxResponseBytes = 256 * 1024
    public static let maxItems = 50
    public static let maxTextBytes = 32 * 1024
    public static let maxRemembered = 500
    public static let foodBlockKind = "foodBlock"

    public struct Item: Equatable, Sendable {
        public let id: String
        public let status: String
        public let reason: String?
    }

    public enum Outcome: Equatable, Sendable {
        /// The switch is off or push is not set up: nothing was asked.
        case disabled
        /// The endpoint has no inbox (404): nothing to do.
        case unavailable
        case received
        case failed(PushFailure)
    }

    public struct Report: Equatable, Sendable {
        public var outcome: Outcome
        public var handedOver = 0
        public var discarded = 0
        /// Items already handled earlier that came back (their acknowledgement was lost): acknowledged again,
        /// never handed over twice.
        public var repeated = 0
        public var deferred = 0
        /// What to acknowledge; nil when there is nothing.
        public var ack: Data?
        /// Safe log lines: ids and reasons, never a text.
        public var log: [String] = []

        public init(outcome: Outcome) { self.outcome = outcome }
    }

    // MARK: - Requests

    /// `<endpoint path>/inbox`, the query kept.
    public static func inboxURL(_ endpoint: PushEndpointPolicy.ValidEndpoint) -> String { suffixed(endpoint.url, "inbox") }
    public static func ackURL(_ endpoint: PushEndpointPolicy.ValidEndpoint) -> String { suffixed(endpoint.url, "inbox/ack") }

    static func suffixed(_ url: String, _ suffix: String) -> String {
        let (base, query) = url.firstIndex(of: "?").map { (String(url[..<$0]), String(url[$0...])) } ?? (url, "")
        return (base.hasSuffix("/") ? base : base + "/") + suffix + query
    }

    public static func headers(token: String) -> [String: String] {
        ["Authorization": "Bearer \(token)", "Accept": "application/json",
         PushRequests.acceptVersionHeader: PushVersion.v1_1.rawValue]
    }

    public static func ackHeaders(token: String) -> [String: String] {
        ["Authorization": "Bearer \(token)", "Accept": "application/json", "Content-Type": "application/json"]
    }

    // MARK: - Processing

    /// Reads one inbox answer, hands every new food block over and returns what to acknowledge. Handing over
    /// happens before the acknowledgement is built, so an item is acknowledged only once the preview has it.
    public static func process(_ answer: PushDeliveryOutcome, endpoint: PushEndpointPolicy.ValidEndpoint,
                               inbox: PushFoodInbox, store: PushKeyValueStore) -> Report {
        let body: Data
        switch answer {
        case .failed(let failure): return Report(outcome: .failed(failure))
        case .response(let status, let data):
            if status == 204 { return Report(outcome: .received) }
            if status == 404 { return Report(outcome: .unavailable) }
            guard (200...299).contains(status) else { return Report(outcome: .failed(.http(status))) }
            body = data
        }
        if body.isEmpty { return Report(outcome: .received) }
        guard body.count <= maxResponseBytes, case .object(let doc)? = try? PushJSON.parse(body),
              doc["type"] == .string("inbox"), doc["protocolVersion"] == .string(PushVersion.v1_1.rawValue),
              Set(doc.names).isDisjoint(with: PushProtocol.forbiddenRemoteControlMembers),
              let items = doc["items"]?.arrayValue else {
            var report = Report(outcome: .failed(PushFailure(.inboxInvalid)))
            report.log = ["inbox: unreadable answer ignored"]
            return report
        }
        var report = Report(outcome: .received)
        let seenKey = "inbox.seen.\(PushProtocol.hex(SHA256.hash(data: Data(endpoint.url.utf8)).prefix(12)))"
        var seen = remembered(store, seenKey)
        var acks: [Item] = []
        if items.count > maxItems { report.log.append("inbox: \(items.count - maxItems) items left for later") }
        for raw in items.prefix(maxItems) {
            guard case .object(let item) = raw, let id = item["id"]?.stringValue, isValidId(id) else {
                report.log.append("inbox: item without a valid id ignored")
                continue
            }
            if let earlier = seen.first(where: { $0.id == id }) {
                acks.append(earlier)
                report.repeated += 1
                continue
            }
            let verdict: Item
            if !Set(item.names).isDisjoint(with: PushProtocol.forbiddenRemoteControlMembers) {
                verdict = Item(id: id, status: "discarded", reason: "forbidden_member")
            } else if item["kind"] != .string(foodBlockKind) {
                verdict = Item(id: id, status: "discarded", reason: "unsupported_kind")
            } else if let text = item["text"]?.stringValue, isValidText(text) {
                switch inbox.deliver(text) {
                case .accepted: verdict = Item(id: id, status: "accepted", reason: nil)
                case .rejected(let reason):
                    verdict = Item(id: id, status: "discarded", reason: PushError.isSafeCode(reason) ? reason : "rejected")
                case .deferred:
                    report.deferred += 1
                    report.log.append("inbox: \(id) deferred, the preview queue is full")
                    continue
                }
            } else {
                verdict = Item(id: id, status: "discarded", reason: "invalid_text")
            }
            if verdict.status == "accepted" { report.handedOver += 1 } else {
                report.discarded += 1
                report.log.append("inbox: \(id) discarded (\(verdict.reason ?? "rejected"))")
            }
            acks.append(verdict)
            seen.append(verdict)
        }
        save(seen.suffix(maxRemembered), store, seenKey)
        if !acks.isEmpty { report.ack = ackBody(acks) }
        return report
    }

    static func ackBody(_ items: [Item]) -> Data {
        let list: [PushValue] = items.map { item in
            var fields: PushFields = ["id": .string(item.id), "status": .string(item.status)]
            if let reason = item.reason { fields.append("reason", .string(reason)) }
            return .object(fields)
        }
        let doc: PushFields = ["type": "inboxAck", "protocolVersion": .string(PushVersion.v1_1.rawValue), "items": .array(list)]
        return Data(((try? PushJSON.canonical(.object(doc))) ?? "{}").utf8)
    }

    static func isValidId(_ id: String) -> Bool {
        (1...128).contains(id.utf8.count) && id.utf8.allSatisfy {
            (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || [0x2E, 0x5F, 0x3A, 0x2D].contains($0)
        }
    }

    static func isValidText(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= maxTextBytes && text.unicodeScalars.allSatisfy {
            $0.value >= 0x20 && $0.value != 0x7F || $0 == "\t" || $0 == "\n" || $0 == "\r"
        }
    }

    private static func remembered(_ store: PushKeyValueStore, _ key: String) -> [Item] {
        guard let json = store.string(forKey: key), case .array(let rows)? = try? PushJSON.parse(Data(json.utf8)) else { return [] }
        return rows.compactMap { row in
            guard case .array(let parts) = row, parts.count == 3, let id = parts[0].stringValue,
                  let status = parts[1].stringValue else { return nil }
            return Item(id: id, status: status, reason: parts[2].stringValue)
        }
    }

    private static func save<S: Sequence>(_ items: S, _ store: PushKeyValueStore, _ key: String) where S.Element == Item {
        let rows: [PushValue] = items.map { .array([.string($0.id), .string($0.status), $0.reason.map(PushValue.string) ?? .null]) }
        store.set(try? PushJSON.canonical(.array(rows)), forKey: key)
    }

    // MARK: - Whole round (iOS)

    /// Fetch, hand over, acknowledge. `enabled` is the inbox switch and holds only while push itself is set up.
    public static func run(enabled: Bool, endpoint: PushEndpointPolicy.ValidEndpoint, token: String, http: PushHTTP,
                           inbox: PushFoodInbox, store: PushKeyValueStore) async -> Report {
        guard enabled else { return Report(outcome: .disabled) }
        let answer = await http.get(inboxURL(endpoint), headers: headers(token: token))
        var report = process(answer, endpoint: endpoint, inbox: inbox, store: store)
        if let ack = report.ack {
            // A lost acknowledgement is harmless: the items come back and are acknowledged again, not handed twice.
            if case .response(let status, _) = await http.post(ackURL(endpoint), headers: ackHeaders(token: token), body: ack),
               !(200...299).contains(status) {
                report.log.append("inbox: acknowledgement refused (http \(status))")
            }
        }
        return report
    }
}
