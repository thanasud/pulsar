import Foundation

/// Bounded snapshots of the local database. Every call finishes its read before returning, so no database
/// transaction is open while a batch travels. A `PushProtocolError` marks local data that cannot be sent as is
/// (permanent); any other error a database problem worth retrying.
public protocol PushSnapshotSource: Sendable {
    func knownDeviceIds(streams: Set<PushStream>) async throws -> [String]
    /// Whether a saved sweep still describes this database (`RawPushCursor.isValid`).
    func sweepIsValid(_ stream: PushStream, deviceId: String, sweep: PushSweep) async throws -> Bool
    /// The next keyset page from `sweep`, records numbered from `afterPosition + 1`.
    func appendPage(_ stream: PushStream, deviceId: String, sweep: PushSweep, afterPosition: Int64,
                    limit: Int) async throws -> PushAppendPage
    /// The rows of `deviceId` whose selector falls in `window`, sorted by natural key, at most `limit`.
    func mutableRows(_ stream: PushStream, deviceId: String, window: PushWindow, limit: Int) async throws -> [PushMutableRecord]
}

/// What the host does next.
public enum PushStep: Sendable {
    /// POST these bytes, then hand the outcome to `deliver`.
    case send(PushBatch)
    case finished(PushRunResult)
}

/// One push run as a step machine: the host asks for the next batch, sends it over its own HTTP stack and hands
/// back what came of it. The same machine runs on iOS (URLSession) and Android (OkHttp through `NoopCoreJNI`),
/// so the order of streams, the cursor rules and the acknowledgement checks cannot drift apart.
///
/// Per device, every advertised append stream sends at most one page and every advertised replace-window stream
/// one checksum-minimised replacement (possibly in parts). A rejected table never stops the others. Progress
/// moves only after an exact acknowledgement.
public actor PushRun {
    public struct WorkItem: Equatable, Sendable {
        public let deviceId: String
        public let stream: PushStream
        public init(deviceId: String, stream: PushStream) { self.deviceId = deviceId; self.stream = stream }
    }

    private let source: PushSnapshotSource
    private let progress: PushProgressStore
    private let sourceId: String
    private let capabilities: PushCapabilities
    private let today: String
    private let timeZone: TimeZone
    private let startDeviceIndex: Int
    private let maxDevices: Int

    private var items: [WorkItem]?
    private var pending: Pending?
    private var result = PushRunResult()
    private var retryableSeen = false
    /// Each work item's outcome, in order (tests and diagnostics).
    public private(set) var results: [(item: WorkItem, result: PushResult)] = []

    private enum Pending {
        case append(item: WorkItem, batch: PushBatch, page: PushAppendPage)
        case mutable(item: WorkItem, batches: [PushBatch], index: Int, fullWindow: PushWindow,
                     hashes: [String: String], records: Int)

        var batch: PushBatch {
            switch self {
            case .append(_, let batch, _): return batch
            case .mutable(_, let batches, let index, _, _, _): return batches[index]
            }
        }
    }

    /// - Parameters:
    ///   - today: the local calendar day (`YYYY-MM-DD`) the rolling windows end on; the host's clock, passed in.
    ///   - startDeviceIndex, maxDevices: the bounded device rotation; one device per run on Android.
    public init(source: PushSnapshotSource, progress: PushProgressStore, sourceId: String,
                capabilities: PushCapabilities, today: String, timeZone: TimeZone,
                startDeviceIndex: Int = 0, maxDevices: Int = .max) {
        self.init(source: source, progress: progress, sourceId: sourceId, capabilities: capabilities, items: nil,
                  today: today, timeZone: timeZone, startDeviceIndex: startDeviceIndex, maxDevices: maxDevices)
    }

    /// A run over exactly these items, skipping device discovery (single-table use and tests).
    public init(source: PushSnapshotSource, progress: PushProgressStore, sourceId: String, version: PushVersion,
                items: [WorkItem], today: String, timeZone: TimeZone) {
        self.init(source: source, progress: progress, sourceId: sourceId,
                  capabilities: PushCapabilities(version: version, streams: Set(items.map(\.stream))), items: items,
                  today: today, timeZone: timeZone, startDeviceIndex: 0, maxDevices: .max)
    }

    private init(source: PushSnapshotSource, progress: PushProgressStore, sourceId: String,
                 capabilities: PushCapabilities, items: [WorkItem]?, today: String, timeZone: TimeZone,
                 startDeviceIndex: Int, maxDevices: Int) {
        precondition(startDeviceIndex >= 0 && maxDevices > 0)
        self.source = source; self.progress = progress; self.sourceId = sourceId
        self.capabilities = capabilities; self.today = today; self.timeZone = timeZone
        self.startDeviceIndex = startDeviceIndex; self.maxDevices = maxDevices
        self.items = items
    }

    public func next() async -> PushStep {
        if let pending { return .send(pending.batch) }
        if items == nil, let early = await discover() { return .finished(early) }
        while var queue = items, !queue.isEmpty {
            let item = queue.removeFirst()
            items = queue
            switch item.stream.delivery {
            case .append:
                if let batch = await prepareAppend(item) { return .send(batch) }
            case .replaceWindow:
                if let batch = await prepareMutable(item) { return .send(batch) }
            }
        }
        return .finished(result)
    }

    public func deliver(_ outcome: PushDeliveryOutcome) async {
        guard let pending else { return }
        self.pending = nil
        let checked = check(outcome, pending.batch)
        switch pending {
        case .append(let item, let batch, let page):
            guard case .accepted = checked else { return record(item, checked) }
            guard let end = batch.endCursor else { return record(item, .rejected(PushFailure(.localData))) }
            do {
                try progress.saveProgress(item.stream, deviceId: item.deviceId, cursor: end,
                                          sweep: page.sweepAfter(batch.recordCount))
                record(item, .accepted(batchId: batch.batchId, recordCount: batch.recordCount,
                                       hasMore: page.records.count > batch.recordCount, batchCount: 1))
            } catch {
                // The receiver may have applied the bytes; the old progress repeats the same upserts safely.
                record(item, .rejected(PushFailure(.localDatabase)))
            }
        case .mutable(let item, let batches, let index, let fullWindow, let hashes, let records):
            guard case .accepted = checked else { return record(item, checked) }
            if index + 1 < batches.count {
                self.pending = .mutable(item: item, batches: batches, index: index + 1, fullWindow: fullWindow,
                                        hashes: hashes, records: records)
                return
            }
            let replacementId = batches[0].replacementId ?? batches[0].batchId
            do {
                try progress.saveWindow(item.stream, deviceId: item.deviceId,
                                        PushWindowProgress(window: fullWindow, batchId: replacementId, dayHashes: hashes))
                record(item, .accepted(batchId: replacementId, recordCount: records, hasMore: false, batchCount: batches.count))
            } catch {
                record(item, .rejected(PushFailure(.localDatabase)))
            }
        }
    }

    /// Validates one POST outcome against the batch: an exact acknowledgement or a structured failure.
    static func check(_ outcome: PushDeliveryOutcome, _ batch: PushBatch) -> PushResult {
        switch outcome {
        case .failed(let failure): return .rejected(failure)
        case .response(let status, let body):
            guard body.count <= PushProtocol.maxAckBytes else { return .rejected(PushFailure(.ackInvalid)) }
            guard (200...299).contains(status) else {
                return .rejected(.http(status, receiverCode: PushError.parseCode(body, expectedVersion: batch.protocolVersion)))
            }
            guard let ack = try? PushAck.parse(body), ack.exactlyMatches(batch) else {
                return .rejected(PushFailure(.ackInvalid))
            }
            return .accepted(batchId: batch.batchId, recordCount: batch.recordCount, hasMore: false, batchCount: 1)
        }
    }

    private func check(_ outcome: PushDeliveryOutcome, _ batch: PushBatch) -> PushResult { Self.check(outcome, batch) }

    // MARK: - Discovery

    /// Builds the work list; returns a finished result when there is nothing to do or discovery failed.
    private func discover() async -> PushRunResult? {
        if capabilities.isEmpty { items = []; return PushRunResult() }
        let devices: [String]
        do {
            let live = try await source.knownDeviceIds(streams: capabilities.streams).filter { !$0.isEmpty }
            live.forEach(progress.rememberDeviceId)
            devices = Array(Set(live).union(progress.knownDeviceIds()).filter { !$0.isEmpty }).sorted()
        } catch {
            var failed = PushRunResult()
            failed.rejectedBatches = 1
            failed.hasRetryableFailure = true
            failed.failure = PushFailure(.localDatabase)
            items = []
            result = failed
            return failed
        }
        guard !devices.isEmpty else { items = []; return PushRunResult() }
        let start = startDeviceIndex % devices.count
        let count = min(maxDevices, devices.count)
        let selected = (0..<count).map { devices[(start + $0) % devices.count] }
        result.nextDeviceIndex = (start + count) % devices.count
        result.hasMoreDevices = devices.count > count
        let streams = capabilities.orderedStreams
        // The food log is its own scope: food goes only with `foodDeviceId`, and that scope carries nothing else.
        items = selected.flatMap { device in
            let own = streams.filter { $0.isFoodLog == (device == PushStreams.foodDeviceId) }
            return own.filter { $0.delivery == .append }.map { WorkItem(deviceId: device, stream: $0) }
                + own.filter { $0.delivery == .replaceWindow }.map { WorkItem(deviceId: device, stream: $0) }
        }
        return nil
    }

    // MARK: - Append

    private func prepareAppend(_ item: WorkItem) async -> PushBatch? {
        var cursor = progress.cursor(item.stream, deviceId: item.deviceId)
        // Without a delivered cursor there is nothing a sweep could stand on: start from nothing.
        var sweep = cursor == nil ? PushSweep.start : (progress.sweep(item.stream, deviceId: item.deviceId) ?? .start)
        let page: PushAppendPage
        do {
            // A sweep the store no longer matches (restored, replaced, the last row gone) starts over;
            // receivers upsert the replay.
            if !(try await source.sweepIsValid(item.stream, deviceId: item.deviceId, sweep: sweep)) {
                cursor = nil
                sweep = .start
            }
            page = try await source.appendPage(item.stream, deviceId: item.deviceId, sweep: sweep,
                                               afterPosition: cursor?.rowId ?? 0, limit: PushProtocol.maxRecords + 1)
        } catch is PushProtocolError {
            record(item, .rejected(PushFailure(.localData))); return nil
        } catch {
            record(item, .rejected(PushFailure(.localDatabase))); return nil
        }
        if page.records.isEmpty {
            let completed = page.sweepAfter(0)
            if completed != sweep, let cursor {
                // Harmless when it fails: the next run completes the same sweep again.
                try? progress.saveProgress(item.stream, deviceId: item.deviceId, cursor: cursor, sweep: completed)
            }
            record(item, .noData)
            return nil
        }
        do {
            let batch = try PushProtocol.appendBatch(version: capabilities.version, stream: item.stream, sourceId: sourceId,
                                                     deviceId: item.deviceId, startCursor: cursor, records: page.records)
            pending = .append(item: item, batch: batch, page: page)
            return batch
        } catch {
            record(item, .rejected(PushFailure(.localData)))
            return nil
        }
    }

    // MARK: - Replace window

    private func prepareMutable(_ item: WorkItem) async -> PushBatch? {
        guard let fullWindow = PushWindow.ending(today: today, timeZone: timeZone) else {
            record(item, .rejected(PushFailure(.localData))); return nil
        }
        let limits = item.stream.snapshotLimits
        let rows: [PushMutableRecord]
        do {
            rows = try await source.mutableRows(item.stream, deviceId: item.deviceId, window: fullWindow,
                                                limit: limits.records + 1)
        } catch is PushProtocolError {
            record(item, .rejected(PushFailure(.localData))); return nil
        } catch {
            record(item, .rejected(PushFailure(.localDatabase))); return nil
        }
        guard rows.count <= limits.records else {
            record(item, .rejected(PushFailure(.localData))); return nil
        }
        let days = PushDay.range(fullWindow.fromDay, fullWindow.toDay)
        var byDay: [String: [PushMutableRecord]] = Dictionary(uniqueKeysWithValues: days.map { ($0, []) })
        var encoded = 0
        for row in rows {
            guard let size = try? PushProtocol.mutableRecordEncodedSize(item.stream, row) else {
                record(item, .rejected(PushFailure(.localData))); return nil
            }
            encoded += size
            guard encoded <= limits.bytes, let day = recordDay(item.stream, row),
                  byDay[day] != nil else {
                record(item, .rejected(PushFailure(.localData))); return nil
            }
            byDay[day]?.append(row)
        }
        if let perDay = limits.recordsPerDay, days.contains(where: { (byDay[$0]?.count ?? 0) > perDay }) {
            record(item, .rejected(PushFailure(.localDayTooLarge))); return nil
        }
        var hashes: [String: String] = [:]
        for day in days {
            guard let hash = try? PushProtocol.mutableSnapshotHash(version: capabilities.version, stream: item.stream,
                                                                     records: byDay[day] ?? []) else {
                record(item, .rejected(PushFailure(.localData))); return nil
            }
            hashes[day] = hash
        }
        let previous = progress.window(item.stream, deviceId: item.deviceId)?.dayHashes ?? [:]
        let changed = days.filter { previous[$0] != hashes[$0] }
        guard let first = changed.first, let last = changed.last else { record(item, .noData); return nil }
        guard let window = PushWindow.days(from: first, to: last, timeZone: timeZone) else {
            record(item, .rejected(PushFailure(.localData))); return nil
        }
        let changedRows = days.filter { $0 >= first && $0 <= last }.flatMap { byDay[$0] ?? [] }
        do {
            let batches = try PushProtocol.mutableBatches(version: capabilities.version, stream: item.stream,
                                                          sourceId: sourceId, deviceId: item.deviceId,
                                                          window: window, records: changedRows)
            pending = .mutable(item: item, batches: batches, index: 0, fullWindow: fullWindow, hashes: hashes,
                               records: changedRows.count)
            return batches[0]
        } catch {
            record(item, .rejected(PushFailure(.localData)))
            return nil
        }
    }

    private func recordDay(_ stream: PushStream, _ record: PushMutableRecord) -> String? {
        switch stream.selector ?? .day {
        case .day:
            guard let day = record.key["day"]?.stringValue, PushDay.isValid(day) else { return nil }
            return day
        case .startTs:
            guard case .int(let ts)? = record.key["startTs"] else { return nil }
            return PushDay.key(Date(timeIntervalSince1970: TimeInterval(ts)), timeZone: timeZone)
        }
    }

    // MARK: - Aggregation

    private func record(_ item: WorkItem, _ outcome: PushResult) {
        results.append((item, outcome))
        switch outcome {
        case .accepted(_, let records, let hasMore, let batchCount):
            result.acceptedBatches += batchCount
            result.acceptedRecords += records
            if item.stream.delivery == .append { result.hasMoreAppendRows = result.hasMoreAppendRows || hasMore }
        case .rejected(let failure):
            result.rejectedBatches += 1
            if result.failure == nil || (failure.retryable && !retryableSeen) { result.failure = failure }
            retryableSeen = retryableSeen || failure.retryable
            result.hasRetryableFailure = retryableSeen
        case .noData:
            break
        }
    }

    public func outcome(of item: WorkItem) -> PushResult? { results.last { $0.item == item }?.result }
}

/// One POST over the host's HTTP stack, for hosts that run the whole loop in Swift (iOS, tests).
public protocol PushTransport: Sendable {
    func post(_ batch: PushBatch) async -> PushDeliveryOutcome
}

public enum PushRunner {
    /// Drives `run` to the end. Before each POST it checks the destination is still the one the run was made
    /// for: an endpoint changed mid-run ends it with `CancellationError` before another byte leaves.
    public static func drive(_ run: PushRun, transport: PushTransport,
                             destinationStillCurrent: @Sendable () -> Bool = { true }) async throws -> PushRunResult {
        while true {
            switch await run.next() {
            case .finished(let result): return result
            case .send(let batch):
                try Task.checkCancellation()
                guard destinationStillCurrent() else { throw CancellationError() }
                await run.deliver(await transport.post(batch))
            }
        }
    }
}
