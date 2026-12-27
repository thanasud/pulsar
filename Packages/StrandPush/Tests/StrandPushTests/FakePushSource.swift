import Foundation
@testable import StrandPush

/// An in-memory snapshot source. Append rows page by key in a simplified sweep: rows are delivered in list order,
/// `doneSeq` counts the rows a completed sweep covered and `lastKey` resumes inside a running sweep.
final class FakePushSource: PushSnapshotSource, @unchecked Sendable {
    struct Key: Hashable { let stream: String; let device: String }
    private let lock = NSLock()
    var append: [Key: [(key: PushFields, data: PushFields)]] = [:]
    var mutable: [Key: [PushMutableRecord]] = [:]
    var appendStreamsRead: [String] = []
    var mutableStreamsRead: [String] = []
    var discoveryStreams: Set<PushStream>?
    var reading = false
    var appendFailure: Error?
    var mutableFailure: Error?
    var discoveryFailure: Error?
    var sweepValid = true
    var sweepsAsked: [PushSweep] = []

    func setAppend(_ stream: PushStream, _ device: String, _ rows: [(PushFields, PushFields)]) {
        append[Key(stream: stream.wireName, device: device)] = rows.map { (key: $0.0, data: $0.1) }
    }
    func setMutable(_ stream: PushStream, _ device: String, _ rows: [PushMutableRecord]) {
        mutable[Key(stream: stream.wireName, device: device)] = rows
    }

    func knownDeviceIds(streams: Set<PushStream>) async throws -> [String] {
        discoveryStreams = streams
        if let discoveryFailure { throw discoveryFailure }
        let names = Set(streams.map(\.wireName))
        return Array(Set((Array(append.keys) + Array(mutable.keys)).filter { names.contains($0.stream) }.map(\.device))).sorted()
    }

    func sweepIsValid(_ stream: PushStream, deviceId: String, sweep: PushSweep) async throws -> Bool { sweepValid }

    func appendPage(_ stream: PushStream, deviceId: String, sweep: PushSweep, afterPosition: Int64,
                    limit: Int) async throws -> PushAppendPage {
        appendStreamsRead.append(stream.wireName)
        sweepsAsked.append(sweep)
        if let appendFailure { throw appendFailure }
        reading = true
        defer { reading = false }
        let rows = append[Key(stream: stream.wireName, device: deviceId)] ?? []
        var sweep = sweep
        for _ in 0..<2 {
            if sweep.targetSeq == nil {
                guard rows.count > Int(sweep.doneSeq) else { return PushAppendPage(records: [], sweep: sweep) }
                sweep = PushSweep(doneSeq: sweep.doneSeq, targetSeq: Int64(rows.count), lastKey: nil)
            }
            let startIndex: Int
            if let last = sweep.lastKey, let i = rows.firstIndex(where: { $0.key == last }) { startIndex = i + 1 }
            else { startIndex = Int(sweep.doneSeq) }
            let end = min(rows.count, Int(sweep.targetSeq!))
            let slice = startIndex < end ? Array(rows[startIndex..<min(end, startIndex + limit)]) : []
            if !slice.isEmpty {
                let records = slice.enumerated().map { i, row in
                    PushAppendRecord(position: afterPosition + Int64(i) + 1, key: row.key, data: row.data)
                }
                return PushAppendPage(records: records, sweep: sweep)
            }
            sweep = PushSweep(doneSeq: sweep.targetSeq ?? sweep.doneSeq, targetSeq: nil, lastKey: nil)
        }
        return PushAppendPage(records: [], sweep: sweep)
    }

    func mutableRows(_ stream: PushStream, deviceId: String, window: PushWindow, limit: Int) async throws -> [PushMutableRecord] {
        mutableStreamsRead.append(stream.wireName)
        if let mutableFailure { throw mutableFailure }
        return Array((mutable[Key(stream: stream.wireName, device: deviceId)] ?? []).prefix(limit))
    }
}

/// Acknowledges every batch exactly (or as `ack` rewrites it) and keeps what was sent.
final class AckingTransport: PushTransport, @unchecked Sendable {
    private let ack: @Sendable (PushBatch) -> PushAck
    private let lock = NSLock()
    private(set) var batches: [PushBatch] = []
    init(ack: @escaping @Sendable (PushBatch) -> PushAck = { PushAck.from($0) }) { self.ack = ack }
    func post(_ batch: PushBatch) async -> PushDeliveryOutcome {
        lock.lock(); batches.append(batch); lock.unlock()
        return .response(status: 200, body: ack(batch).encode())
    }
}

/// Answers every batch the same way.
final class FixedTransport: PushTransport, @unchecked Sendable {
    let outcome: @Sendable (PushBatch) -> PushDeliveryOutcome
    private let lock = NSLock()
    private(set) var batches: [PushBatch] = []
    init(_ outcome: @escaping @Sendable (PushBatch) -> PushDeliveryOutcome) { self.outcome = outcome }
    func post(_ batch: PushBatch) async -> PushDeliveryOutcome {
        lock.lock(); batches.append(batch); lock.unlock()
        return outcome(batch)
    }
}

let hrKeyA = PushRun.WorkItem(deviceId: "a", stream: PushStreams.hrSample)

func hrRow(_ ts: Int64, bpm: Int64 = 60) -> (PushFields, PushFields) { (["ts": .int(ts)], ["bpm": .int(bpm)]) }

/// One table of one device, as protocol 1.0's `pushAppend` / `pushMutable` ran it.
func pushOne(_ stream: PushStream, _ device: String, source: FakePushSource, transport: PushTransport,
             progress: PushProgressStore, version: PushVersion = .v1_0, today: String = "2026-08-18",
             timeZone: TimeZone = utc) async throws -> PushResult {
    let item = PushRun.WorkItem(deviceId: device, stream: stream)
    let run = PushRun(source: source, progress: progress, sourceId: sourceA, version: version, items: [item],
                      today: today, timeZone: timeZone)
    _ = try await PushRunner.drive(run, transport: transport)
    return await run.outcome(of: item) ?? .noData
}

func memoryProgress(_ namespace: String = "ns") -> PushNamespaceProgress {
    PushNamespaceProgress(store: MemoryPushStore(), namespace: namespace)
}
