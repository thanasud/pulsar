import Crypto
import Foundation

/// The deterministic, bounded NDJSON encoder and the acknowledgement checks of `docs/PUSH_PROTOCOL.md`.
/// Protocol 1.0 was written in Kotlin (`com.noop.push.PushProtocol`, until 2026-12-16); this is the same
/// contract, now shared by both phones.
public enum PushProtocol {
    public static let maxRecords = 5_000
    /// Hard limit of the decoded UTF-8 NDJSON entity, before any content coding.
    public static let maxBodyBytes = 4 * 1024 * 1024
    public static let maxWireBodyBytes = maxBodyBytes + 64 * 1024
    public static let maxAckBytes = 16 * 1024
    /// One rolling-window snapshot stays bounded in memory however large the database is.
    public static let maxMutableSnapshotRecords = 1_000
    public static let maxMutableSnapshotEncodedBytes = 2 * 1024 * 1024
    /// Members a receiver document must never carry: the receiver cannot steer NOOP.
    public static let forbiddenRemoteControlMembers: Set<String> = ["command", "commands", "endpoint", "url",
                                                                    "cadence", "schema", "fields"]
    static let uuidPlaceholder = "00000000-0000-0000-0000-000000000000"

    // MARK: - Append

    public static func appendBatch(version: PushVersion, stream: PushStream, sourceId: String, deviceId: String,
                                   startCursor: PushCursor?, records: [PushAppendRecord]) throws -> PushBatch {
        try validateUUID(sourceId, "sourceId")
        try checkCarried(stream, by: version)
        guard stream.delivery == .append else { throw PushProtocolError("\(stream) is not an append stream") }
        guard !records.isEmpty else { throw PushProtocolError("append batch must contain a record") }
        guard zip(records, records.dropFirst()).allSatisfy({ $0.position < $1.position }) else {
            throw PushProtocolError("append records must be strictly ordered by position")
        }
        for record in records { try validate(stream, key: record.key, data: record.data) }
        var selected: [PushAppendRecord] = []
        var lines: [Data] = []
        var rowBytes = 0
        for candidate in records.prefix(maxRecords) {
            // One row at a time, so rows past the decoded bound never build a second page in memory.
            let line = try recordLine(key: candidate.key, data: candidate.data)
            let end = try cursor(stream, deviceId, candidate)
            let headerSize = try appendHeader(version, sourceId, stream, deviceId, startCursor, end,
                                              selected.count + 1, uuidPlaceholder).count
            if headerSize + rowBytes + line.count > maxBodyBytes { break }
            selected.append(candidate)
            lines.append(line)
            rowBytes += line.count
        }
        guard let last = selected.last else {
            throw PushProtocolError("first append record exceeds the 4 MiB decoded batch limit")
        }
        let endCursor = try cursor(stream, deviceId, last)
        let identity = try appendIdentity(version, sourceId, stream, deviceId, startCursor, endCursor, selected.count)
        let batchId = try stableUUID(identity, lines)
        var body = try appendHeader(version, sourceId, stream, deviceId, startCursor, endCursor, selected.count, batchId)
        lines.forEach { body.append($0) }
        precondition(body.count <= maxBodyBytes)
        return PushBatch(protocolVersion: version, batchId: batchId, sourceId: sourceId, stream: stream,
                         deviceId: deviceId, delivery: .append, startCursor: startCursor, endCursor: endCursor,
                         recordCount: selected.count, window: nil, replacementId: nil, part: nil, parts: nil, body: body)
    }

    // MARK: - Replace window

    /// Every bounded part of one authoritative replacement. An empty snapshot is one zero-record part.
    public static func mutableBatches(version: PushVersion, stream: PushStream, sourceId: String, deviceId: String,
                                      window: PushWindow, records: [PushMutableRecord]) throws -> [PushBatch] {
        try validateUUID(sourceId, "sourceId")
        try checkCarried(stream, by: version)
        guard stream.delivery == .replaceWindow else { throw PushProtocolError("\(stream) is not a replace_window stream") }
        for record in records { try validate(stream, key: record.key, data: record.data) }
        var seenKeys = Set<String>()
        for record in records where !seenKeys.insert(try PushJSON.ordered(record.key)).inserted {
            throw PushProtocolError("replace_window contains a duplicate key")
        }
        let lines = try records.map { try recordLine(key: $0.key, data: $0.data) }
        let replacementIdentity: PushFields = [
            "deviceId": .string(deviceId),
            "delivery": "replace_window",
            "protocolVersion": .string(version.rawValue),
            "sourceId": .string(sourceId),
            "stream": .string(stream.wireName),
            "window": .object(selectorBounds(stream, window)),
        ]
        let replacementId = try stableUUID(replacementIdentity, lines)

        var chunks: [[Data]] = []
        var current: [Data] = []
        var currentBytes = 0
        let oneHeader = try mutableHeader(version, sourceId, stream, deviceId, window, replacementId,
                                          Int(Int32.max), Int(Int32.max), 1, uuidPlaceholder).count
        for line in lines {
            let nextCount = current.count + 1
            let conservative = try mutableHeader(version, sourceId, stream, deviceId, window, replacementId,
                                                 Int(Int32.max), Int(Int32.max), nextCount, uuidPlaceholder).count
            if nextCount > maxRecords || conservative + currentBytes + line.count > maxBodyBytes {
                if current.isEmpty { throw PushProtocolError("first replace_window record exceeds the 4 MiB decoded batch limit") }
                chunks.append(current)
                current = []
                currentBytes = 0
            }
            if oneHeader + line.count > maxBodyBytes {
                throw PushProtocolError("replace_window record exceeds the 4 MiB decoded batch limit")
            }
            current.append(line)
            currentBytes += line.count
        }
        if !current.isEmpty || chunks.isEmpty { chunks.append(current) }

        let parts = chunks.count
        return try chunks.enumerated().map { index, partLines in
            let part = index + 1
            let identity = try mutableIdentity(version, sourceId, stream, deviceId, window, replacementId,
                                               part, parts, partLines.count)
            let batchId = try stableUUID(identity, partLines)
            var body = try mutableHeader(version, sourceId, stream, deviceId, window, replacementId, part, parts,
                                         partLines.count, batchId)
            partLines.forEach { body.append($0) }
            precondition(partLines.count <= maxRecords && body.count <= maxBodyBytes)
            return PushBatch(protocolVersion: version, batchId: batchId, sourceId: sourceId, stream: stream,
                             deviceId: deviceId, delivery: .replaceWindow, startCursor: nil, endCursor: nil,
                             recordCount: partLines.count, window: window, replacementId: replacementId, part: part,
                             parts: parts, body: body)
        }
    }

    // MARK: - Fingerprints and hashes

    /// SHA-256 of `stream LF device LF compact-natural-key` (members in registry order), lowercase hex.
    public static func keyFingerprint(_ stream: PushStream, deviceId: String, key: PushFields) throws -> String {
        guard key.names == stream.keyColumns else { throw PushProtocolError("\(stream) key does not match registry") }
        return hex(SHA256.hash(data: Data("\(stream.wireName)\n\(deviceId)\n\(try PushJSON.ordered(key))".utf8)))
    }

    static func mutableRecordEncodedSize(_ stream: PushStream, _ record: PushMutableRecord) throws -> Int {
        try validate(stream, key: record.key, data: record.data)
        return try recordLine(key: record.key, data: record.data).count
    }

    /// The canonical content hash of one local day of a stream: local progress metadata, never sent.
    public static func mutableSnapshotHash(version: PushVersion, stream: PushStream,
                                           records: [PushMutableRecord]) throws -> String {
        let lines = try records.map { record -> Data in
            try validate(stream, key: record.key, data: record.data)
            return try recordLine(key: record.key, data: record.data)
        }.sorted { $0.lexicographicallyPrecedes($1) }
        var hasher = SHA256()
        hasher.update(data: Data("noop-push-day-hash\n\(version.rawValue)\n\(stream.wireName)\n".utf8))
        lines.forEach { hasher.update(data: $0) }
        return hex(hasher.finalize())
    }

    // MARK: - Lines and headers

    static func recordLine(key: PushFields, data: PushFields) throws -> Data {
        try line(["data": .object(data), "key": .object(key), "type": "record"])
    }

    static func line(_ fields: PushFields) throws -> Data {
        Data((try PushJSON.canonical(.object(fields)) + "\n").utf8)
    }

    static func cursorJSON(_ c: PushCursor) -> PushValue {
        .object(["keySha256": .string(c.keySha256), "rowId": .int(c.rowId)])
    }

    private static func appendIdentity(_ version: PushVersion, _ sourceId: String, _ stream: PushStream,
                                       _ deviceId: String, _ start: PushCursor?, _ end: PushCursor,
                                       _ count: Int) throws -> PushFields {
        [
            "delivery": "append",
            "deviceId": .string(deviceId),
            "endCursor": cursorJSON(end),
            "protocolVersion": .string(version.rawValue),
            "recordCount": .int(Int64(count)),
            "sourceId": .string(sourceId),
            "startCursor": start.map(cursorJSON) ?? .null,
            "stream": .string(stream.wireName),
            "type": "batch",
        ]
    }

    private static func appendHeader(_ version: PushVersion, _ sourceId: String, _ stream: PushStream,
                                     _ deviceId: String, _ start: PushCursor?, _ end: PushCursor, _ count: Int,
                                     _ batchId: String) throws -> Data {
        var fields = try appendIdentity(version, sourceId, stream, deviceId, start, end, count)
        fields.append("batchId", .string(batchId))
        return try line(fields)
    }

    private static func mutableIdentity(_ version: PushVersion, _ sourceId: String, _ stream: PushStream,
                                        _ deviceId: String, _ window: PushWindow, _ replacementId: String,
                                        _ part: Int, _ parts: Int, _ count: Int) throws -> PushFields {
        var bounds = selectorBounds(stream, window)
        bounds.append("part", .int(Int64(part)))
        bounds.append("parts", .int(Int64(parts)))
        bounds.append("replacementId", .string(replacementId))
        return [
            "delivery": "replace_window",
            "deviceId": .string(deviceId),
            "endCursor": .null,
            "protocolVersion": .string(version.rawValue),
            "recordCount": .int(Int64(count)),
            "sourceId": .string(sourceId),
            "startCursor": .null,
            "stream": .string(stream.wireName),
            "type": "batch",
            "window": .object(bounds),
        ]
    }

    private static func mutableHeader(_ version: PushVersion, _ sourceId: String, _ stream: PushStream,
                                      _ deviceId: String, _ window: PushWindow, _ replacementId: String,
                                      _ part: Int, _ parts: Int, _ count: Int, _ batchId: String) throws -> Data {
        var fields = try mutableIdentity(version, sourceId, stream, deviceId, window, replacementId, part, parts, count)
        fields.append("batchId", .string(batchId))
        return try line(fields)
    }

    static func selectorBounds(_ stream: PushStream, _ window: PushWindow) -> PushFields {
        switch stream.selector ?? .day {
        case .day:
            return [
                "endExclusive": .string(PushDay.adding(1, to: window.toDay) ?? window.toDay),
                "selector": "day",
                "startInclusive": .string(window.fromDay),
            ]
        case .startTs:
            return [
                "endExclusive": .int(window.endTsExclusive),
                "selector": "startTs",
                "startInclusive": .int(window.startTsInclusive),
            ]
        }
    }

    private static func cursor(_ stream: PushStream, _ deviceId: String, _ record: PushAppendRecord) throws -> PushCursor {
        PushCursor(rowId: record.position, keySha256: try keyFingerprint(stream, deviceId: deviceId, key: record.key))
    }

    /// A version-5-shaped UUID from SHA-256 over the canonical header and the record lines: the same bytes
    /// always give the same batch id, so a retry is recognisably the same batch.
    static func stableUUID(_ header: PushFields, _ lines: [Data]) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(try PushJSON.canonical(.object(header)).utf8))
        hasher.update(data: Data([0x0A]))
        lines.forEach { hasher.update(data: $0) }
        var bytes = Array(hasher.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let h = bytes.map { String(format: "%02x", $0) }.joined()
        let c = Array(h)
        return String(c[0..<8]) + "-" + String(c[8..<12]) + "-" + String(c[12..<16]) + "-" + String(c[16..<20]) + "-" + String(c[20..<32])
    }

    // MARK: - Validation

    static func validate(_ stream: PushStream, key: PushFields, data: PushFields) throws {
        guard key.names == stream.keyColumns else { throw PushProtocolError("\(stream) key does not match registry") }
        guard Set(data.names) == Set(stream.dataColumns), data.count == stream.dataColumns.count else {
            throw PushProtocolError("\(stream) data does not match registry")
        }
        if key.names.contains("deviceId") || data.names.contains("deviceId") || data.names.contains("synced") {
            throw PushProtocolError("batch-scoped or local-only column in record")
        }
    }

    private static func checkCarried(_ stream: PushStream, by version: PushVersion) throws {
        guard stream.since <= version else { throw PushProtocolError("\(stream) is not part of protocol \(version.rawValue)") }
    }

    static func isCanonicalUUID(_ value: String) -> Bool {
        let u = Array(value.utf8)
        guard u.count == 36 else { return false }
        for (i, b) in u.enumerated() {
            if [8, 13, 18, 23].contains(i) { if b != UInt8(ascii: "-") { return false } }
            else if !((0x30...0x39).contains(b) || (0x61...0x66).contains(b)) { return false }
        }
        return true
    }

    static func validateUUID(_ value: String, _ name: String) throws {
        guard isCanonicalUUID(value) else { throw PushProtocolError("\(name) must be a lowercase canonical UUID") }
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Acknowledgement

public struct PushAck: Equatable, Sendable {
    public var protocolVersion: String
    public var batchId: String
    public var stream: String
    public var deviceId: String
    public var endCursor: PushCursor?
    public var acceptedRows: Int
    public var status: String

    public static func from(_ batch: PushBatch) -> PushAck {
        PushAck(protocolVersion: batch.protocolVersion.rawValue, batchId: batch.batchId, stream: batch.stream.wireName,
                deviceId: batch.deviceId, endCursor: batch.endCursor, acceptedRows: batch.recordCount, status: "accepted")
    }

    public func encode() -> Data {
        let fields: PushFields = [
            "acceptedRows": .int(Int64(acceptedRows)),
            "batchId": .string(batchId),
            "deviceId": .string(deviceId),
            "endCursor": endCursor.map(PushProtocol.cursorJSON) ?? .null,
            "protocolVersion": .string(protocolVersion),
            "status": .string(status),
            "stream": .string(stream),
        ]
        return Data(((try? PushJSON.canonical(.object(fields))) ?? "{}").utf8)
    }

    public func exactlyMatches(_ batch: PushBatch) -> Bool {
        protocolVersion == batch.protocolVersion.rawValue && batchId == batch.batchId
            && stream == batch.stream.wireName && deviceId == batch.deviceId && endCursor == batch.endCursor
            && acceptedRows == batch.recordCount && status == "accepted"
    }

    public static func parse(_ body: Data) throws -> PushAck {
        guard body.count <= PushProtocol.maxAckBytes else { throw PushProtocolError("ack exceeds size limit") }
        guard case .object(let obj) = try PushJSON.parse(body) else { throw PushProtocolError("ack is not a JSON object") }
        let required: Set<String> = ["protocolVersion", "batchId", "stream", "deviceId", "endCursor", "acceptedRows", "status"]
        let members = Set(obj.names)
        guard members.isSuperset(of: required) else { throw PushProtocolError("ack is missing required members") }
        guard members.isDisjoint(with: PushProtocol.forbiddenRemoteControlMembers) else {
            throw PushProtocolError("ack contains forbidden remote-control metadata")
        }
        func string(_ name: String) throws -> String {
            guard let s = obj[name]?.stringValue, !s.isEmpty else { throw PushProtocolError("ack.\(name) must be a non-empty string") }
            return s
        }
        guard let rows = obj["acceptedRows"]?.integerValue, let acceptedRows = Int(exactly: rows),
              (Int(Int32.min)...Int(Int32.max)).contains(acceptedRows) else {
            throw PushProtocolError("ack.acceptedRows must be an integer")
        }
        var cursor: PushCursor?
        switch obj["endCursor"] {
        case .null?, nil: cursor = nil
        case .object(let raw)?:
            guard let rowId = raw["rowId"]?.integerValue else { throw PushProtocolError("ack.endCursor.rowId must be an integer") }
            guard let sha = raw["keySha256"]?.stringValue, sha.utf8.count == 64,
                  sha.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }) else {
                throw PushProtocolError("ack.endCursor.keySha256 must be lowercase SHA-256")
            }
            cursor = PushCursor(rowId: rowId, keySha256: sha)
        default:
            throw PushProtocolError("ack.endCursor must be an object or null")
        }
        return PushAck(protocolVersion: try string("protocolVersion"), batchId: try string("batchId"),
                       stream: try string("stream"), deviceId: try string("deviceId"), endCursor: cursor,
                       acceptedRows: acceptedRows, status: try string("status"))
    }
}

// MARK: - Capabilities

/// What a receiver accepts: one negotiated version and a subset of that version's registry. A receiver may only
/// narrow the registry, never name new data.
public struct PushCapabilities: Equatable, Sendable {
    public let version: PushVersion
    public let receiverStateId: String
    public let streams: Set<PushStream>

    /// Test and local default; a network capability document always carries a real receiver state id.
    public static let unscopedReceiverStateId = "00000000-0000-4000-8000-000000000000"

    public init(version: PushVersion, receiverStateId: String = unscopedReceiverStateId, streams: Set<PushStream>) {
        self.version = version; self.receiverStateId = receiverStateId; self.streams = streams
    }

    public static func all(_ version: PushVersion = .v1_1) -> PushCapabilities {
        PushCapabilities(version: version, streams: Set(version.streams))
    }

    public var isEmpty: Bool { streams.isEmpty }
    /// Registry order: append streams, then replace-window streams.
    public var orderedStreams: [PushStream] { version.streams.filter(streams.contains) }
    public var wireNames: [String] { orderedStreams.map(\.wireName) }

    public static func parse(_ body: Data, offered: [PushVersion] = PushVersion.offered) throws -> PushCapabilities {
        guard body.count <= PushProtocol.maxAckBytes else { throw PushProtocolError("capabilities exceed size limit") }
        guard case .object(let obj) = try PushJSON.parse(body) else { throw PushProtocolError("capabilities are not a JSON object") }
        let members = Set(obj.names)
        guard members.isSuperset(of: ["type", "protocolVersion", "receiverStateId", "streams"]) else {
            throw PushProtocolError("capabilities are missing required members")
        }
        guard members.isDisjoint(with: PushProtocol.forbiddenRemoteControlMembers) else {
            throw PushProtocolError("capabilities contain forbidden remote-control metadata")
        }
        guard obj["type"] == .string("capabilities"), let raw = obj["protocolVersion"]?.stringValue,
              let version = PushVersion(rawValue: raw), offered.contains(version) else {
            throw PushProtocolError("unsupported capability document")
        }
        guard let state = obj["receiverStateId"]?.stringValue, PushProtocol.isCanonicalUUID(state) else {
            throw PushProtocolError("capabilities.receiverStateId must be a canonical UUID")
        }
        guard let names = obj["streams"]?.arrayValue else { throw PushProtocolError("capabilities.streams must be an array") }
        var streams = Set<PushStream>()
        var seen = Set<String>()
        for item in names {
            guard let name = item.stringValue else { throw PushProtocolError("capability stream names must be strings") }
            guard seen.insert(name).inserted else { throw PushProtocolError("duplicate capability stream") }
            guard let stream = version.stream(named: name) else { throw PushProtocolError("unknown capability stream") }
            streams.insert(stream)
        }
        return PushCapabilities(version: version, receiverStateId: state, streams: streams)
    }
}
