import Crypto
import Foundation

/// Where push progress is kept: plain strings under keys the push chooses. The apps hand in UserDefaults
/// (`UserDefaultsPushStore`); on Android the core's UserDefaults persist through `CoreDefaults`. Progress holds
/// no endpoint URL and no token: only hashed device scopes, cursors, sweeps and day hashes.
public protocol PushKeyValueStore: AnyObject, Sendable {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
    /// Every key that starts with `prefix`, for clearing a namespace.
    func keys(withPrefix prefix: String) -> [String]
}

/// An in-memory store, for tests and for the connection test, which keeps nothing.
public final class MemoryPushStore: PushKeyValueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public func string(forKey key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }
    public func set(_ value: String?, forKey key: String) { lock.lock(); values[key] = value; lock.unlock() }
    public func keys(withPrefix prefix: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return values.keys.filter { $0.hasPrefix(prefix) }.sorted()
    }
    public var snapshot: [String: String] { lock.lock(); defer { lock.unlock() }; return values }
}

/// UserDefaults under one prefix.
public final class UserDefaultsPushStore: PushKeyValueStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String
    public init(defaults: UserDefaults = .standard, prefix: String = "push.store.") {
        self.defaults = defaults; self.prefix = prefix
    }
    public func string(forKey key: String) -> String? { defaults.string(forKey: prefix + key) }
    public func set(_ value: String?, forKey key: String) {
        if let value { defaults.set(value, forKey: prefix + key) } else { defaults.removeObject(forKey: prefix + key) }
    }
    public func keys(withPrefix p: String) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix + p) }
            .map { String($0.dropFirst(prefix.count)) }.sorted()
    }
}

/// Per-stream progress the run reads and writes, scoped to one destination namespace.
public protocol PushProgressStore: AnyObject {
    func knownDeviceIds() -> Set<String>
    func rememberDeviceId(_ deviceId: String)
    func cursor(_ stream: PushStream, deviceId: String) -> PushCursor?
    func sweep(_ stream: PushStream, deviceId: String) -> PushSweep?
    /// Saves the delivery cursor (unchanged when nil) and its sweep together.
    func saveProgress(_ stream: PushStream, deviceId: String, cursor: PushCursor?, sweep: PushSweep) throws
    func window(_ stream: PushStream, deviceId: String) -> PushWindowProgress?
    func saveWindow(_ stream: PushStream, deviceId: String, _ progress: PushWindowProgress) throws
}

public struct PushWindowProgress: Equatable, Sendable {
    public let window: PushWindow
    public let batchId: String
    /// Canonical SHA-256 per local day; empty for progress saved before day hashes existed.
    public let dayHashes: [String: String]

    public init(window: PushWindow, batchId: String, dayHashes: [String: String] = [:]) {
        self.window = window; self.batchId = batchId; self.dayHashes = dayHashes
    }
}

/// Progress for one destination namespace, under the key scheme protocol 1.0's Android client used in its
/// encrypted preferences (`SharedPrefsPushProgressStore` scoped by `EndpointScopedProgressStore`), so the
/// adopted values (`adoptLegacy`) are read back unchanged:
/// `known_devices` (JSON array of `namespace:device`), `append.<stream>.<sha256(namespace:device)>.row|key|
/// sweepDone|sweepTarget|sweepLast` and `window.<stream>.<sha>.batch|from|to|start|end|dayHashes`.
public final class PushNamespaceProgress: PushProgressStore {
    let store: PushKeyValueStore
    public let namespace: String

    public init(store: PushKeyValueStore, namespace: String) { self.store = store; self.namespace = namespace }

    static let devicesKey = "known_devices"

    private func scoped(_ device: String) -> String { "\(namespace):\(device)" }
    private func key(_ kind: String, _ stream: PushStream, _ device: String) -> String {
        "\(kind).\(stream.wireName).\(PushProtocol.hex(SHA256.hash(data: Data(scoped(device).utf8))))"
    }

    private func allDevices() -> [String] {
        guard let json = store.string(forKey: Self.devicesKey), case .array(let items)? = try? PushJSON.parse(Data(json.utf8))
        else { return [] }
        return items.compactMap(\.stringValue)
    }

    public func knownDeviceIds() -> Set<String> {
        let prefix = "\(namespace):"
        return Set(allDevices().filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    public func rememberDeviceId(_ deviceId: String) {
        var all = Set(allDevices())
        guard all.insert(scoped(deviceId)).inserted else { return }
        let json = (try? PushJSON.canonical(.array(all.sorted().map(PushValue.string)))) ?? "[]"
        store.set(json, forKey: Self.devicesKey)
    }

    public func cursor(_ stream: PushStream, deviceId: String) -> PushCursor? {
        let p = key("append", stream, deviceId)
        guard let row = store.string(forKey: p + ".row").flatMap(Int64.init), row > 0,
              let fp = store.string(forKey: p + ".key") else { return nil }
        return PushCursor(rowId: row, keySha256: fp)
    }

    /// A cursor saved by the rowid version (no sweep yet) carries over as the sweep done up to its rowid.
    public func sweep(_ stream: PushStream, deviceId: String) -> PushSweep? {
        let p = key("append", stream, deviceId)
        if let done = store.string(forKey: p + ".sweepDone").flatMap(Int64.init) {
            return PushSweep(doneSeq: done, targetSeq: store.string(forKey: p + ".sweepTarget").flatMap(Int64.init),
                             lastKey: store.string(forKey: p + ".sweepLast").flatMap(Self.decodeKey))
        }
        if let legacy = store.string(forKey: p + ".row").flatMap(Int64.init), legacy > 0 {
            return .carryingOver(rowId: legacy)
        }
        return nil
    }

    public func saveProgress(_ stream: PushStream, deviceId: String, cursor: PushCursor?, sweep: PushSweep) throws {
        let p = key("append", stream, deviceId)
        if let cursor {
            store.set(String(cursor.rowId), forKey: p + ".row")
            store.set(cursor.keySha256, forKey: p + ".key")
        }
        store.set(String(sweep.doneSeq), forKey: p + ".sweepDone")
        store.set(sweep.targetSeq.map(String.init), forKey: p + ".sweepTarget")
        store.set(try sweep.lastKey.map(Self.encodeKey), forKey: p + ".sweepLast")
    }

    public func window(_ stream: PushStream, deviceId: String) -> PushWindowProgress? {
        let p = key("window", stream, deviceId)
        guard let batch = store.string(forKey: p + ".batch"), let from = store.string(forKey: p + ".from"),
              let to = store.string(forKey: p + ".to") else { return nil }
        return PushWindowProgress(
            window: PushWindow(fromDay: from, toDay: to,
                               startTsInclusive: store.string(forKey: p + ".start").flatMap(Int64.init) ?? 0,
                               endTsExclusive: store.string(forKey: p + ".end").flatMap(Int64.init) ?? 0),
            batchId: batch, dayHashes: Self.parseDayHashes(store.string(forKey: p + ".dayHashes")))
    }

    public func saveWindow(_ stream: PushStream, deviceId: String, _ progress: PushWindowProgress) throws {
        guard progress.dayHashes.allSatisfy({ PushDay.isValid($0.key) && Self.isHash($0.value) }) else {
            throw PushProtocolError("invalid mutable day hash progress")
        }
        let p = key("window", stream, deviceId)
        store.set(progress.batchId, forKey: p + ".batch")
        store.set(progress.window.fromDay, forKey: p + ".from")
        store.set(progress.window.toDay, forKey: p + ".to")
        store.set(String(progress.window.startTsInclusive), forKey: p + ".start")
        store.set(String(progress.window.endTsExclusive), forKey: p + ".end")
        store.set(progress.dayHashes.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","),
                  forKey: p + ".dayHashes")
    }

    static func isHash(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    static func parseDayHashes(_ encoded: String?) -> [String: String] {
        guard let encoded, !encoded.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for item in encoded.split(separator: ",") {
            guard let sep = item.firstIndex(of: ":") else { return [:] }
            let day = String(item[..<sep]), hash = String(item[item.index(after: sep)...])
            guard PushDay.isValid(day), isHash(hash) else { return [:] }
            out[day] = hash
        }
        return out
    }

    /// `[["ts",100],["rrMs",800],["seq",0]]`: names and values in registry order (the Android format).
    static func encodeKey(_ key: PushFields) throws -> String {
        try PushJSON.canonical(.array(key.entries.map { .array([.string($0.name), $0.value]) }))
    }

    static func decodeKey(_ encoded: String) -> PushFields? {
        guard case .array(let pairs)? = try? PushJSON.parse(Data(encoded.utf8)) else { return nil }
        var out = PushFields()
        for pair in pairs {
            guard case .array(let items) = pair, items.count == 2, let name = items[0].stringValue else { return nil }
            switch items[1] {
            case .int, .string, .null: out.append(name, items[1])
            case .double(let d) where d.rounded() == d: out.append(name, .int(Int64(d)))
            default: return nil
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// The destination namespace: progress is scoped by source, normalized endpoint, negotiated version and receiver
/// state, so a changed destination, version or receiver generation starts a fresh baseline while rotating
/// only the token keeps progress. The same 24 hex digits protocol 1.0's Android client derived.
public enum PushNamespace {
    public static func of(sourceId: String, endpointURL: String, version: PushVersion, receiverStateId: String) -> String {
        let digest = SHA256.hash(data: Data("\(sourceId)\u{0}\(endpointURL)\u{0}\(version.rawValue)\u{0}\(receiverStateId)".utf8))
        return PushProtocol.hex(digest.prefix(12))
    }
}

/// Adopts progress protocol 1.0's Android client kept in its own encrypted preferences, so an update does not
/// send every stream again. The values arrive as the preferences held them (numbers, strings, a string set).
public enum PushLegacyProgress {
    public static let adoptedKey = "legacy_adopted"

    /// Copies every recognised entry; returns how many were taken. Runs once per store.
    @discardableResult
    public static func adopt(_ entries: [String: PushValue], into store: PushKeyValueStore) -> Int {
        guard store.string(forKey: adoptedKey) == nil else { return 0 }
        var taken = 0
        for (key, value) in entries {
            if key == PushNamespaceProgress.devicesKey {
                let names = (value.arrayValue ?? []).compactMap(\.stringValue)
                if !names.isEmpty,
                   let json = try? PushJSON.canonical(.array(names.sorted().map(PushValue.string))) {
                    store.set(json, forKey: key); taken += 1
                }
                continue
            }
            guard key.hasPrefix("append.") || key.hasPrefix("window.") else { continue }
            switch value {
            case .string(let s): store.set(s, forKey: key); taken += 1
            case .int(let i): store.set(String(i), forKey: key); taken += 1
            case .double(let d) where d.rounded() == d: store.set(String(Int64(d)), forKey: key); taken += 1
            default: continue
            }
        }
        store.set("1", forKey: adoptedKey)
        return taken
    }
}
