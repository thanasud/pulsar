import Foundation
import WhoopStore

/// One append record: its delivery position (consecutive from the previous end cursor), natural key without
/// `deviceId`, and the registry's data members.
public struct PushAppendRecord: Equatable, Sendable {
    public let position: Int64
    public let key: PushFields
    public let data: PushFields

    public init(position: Int64, key: PushFields, data: PushFields) {
        precondition(position > 0, "delivery position must be positive")
        precondition(!key.isEmpty, "natural key must not be empty")
        self.position = position; self.key = key; self.data = data
    }
}

public struct PushMutableRecord: Equatable, Sendable {
    public let key: PushFields
    public let data: PushFields

    public init(key: PushFields, data: PushFields) {
        precondition(!key.isEmpty, "natural key must not be empty")
        self.key = key; self.data = data
    }
}

/// The transmitted append highwater. `rowId` is the v1 member name of the opaque delivery position.
public struct PushCursor: Equatable, Sendable {
    public let rowId: Int64
    public let keySha256: String
    public init(rowId: Int64, keySha256: String) { self.rowId = rowId; self.keySha256 = keySha256 }
}

/// Local position of the keyset sweep behind an append cursor (`RawPushCursor.Sweep`); never transmitted.
public struct PushSweep: Equatable, Sendable {
    public var doneSeq: Int64
    public var targetSeq: Int64?
    public var lastKey: PushFields?

    public init(doneSeq: Int64, targetSeq: Int64?, lastKey: PushFields?) {
        self.doneSeq = doneSeq; self.targetSeq = targetSeq; self.lastKey = lastKey
    }

    public static let start = PushSweep(doneSeq: 0, targetSeq: nil, lastKey: nil)

    /// A cursor saved by the rowid version had delivered every row up to rowid `rowId`.
    public static func carryingOver(rowId: Int64) -> PushSweep { PushSweep(doneSeq: rowId, targetSeq: nil, lastKey: nil) }
}

/// One keyset page and the sweep to resume from.
public struct PushAppendPage: Sendable {
    public let records: [PushAppendRecord]
    let sweep: PushSweep

    public init(records: [PushAppendRecord], sweep: PushSweep) { self.records = records; self.sweep = sweep }

    /// The sweep once the first `count` records are delivered; for an empty page, the completed sweep.
    public func sweepAfter(_ count: Int) -> PushSweep {
        precondition((0...records.count).contains(count))
        guard count > 0 else { return sweep }
        var next = sweep
        next.lastKey = records[count - 1].key
        return next
    }
}

/// A rolling window of local days and the matching half-open timestamp bounds.
public struct PushWindow: Equatable, Sendable {
    public let fromDay: String
    public let toDay: String
    public let startTsInclusive: Int64
    public let endTsExclusive: Int64

    public init(fromDay: String, toDay: String, startTsInclusive: Int64, endTsExclusive: Int64) {
        self.fromDay = fromDay; self.toDay = toDay
        self.startTsInclusive = startTsInclusive; self.endTsExclusive = endTsExclusive
    }

    /// Today and the 13 days before it.
    public static func ending(today: String, timeZone: TimeZone) -> PushWindow? {
        guard let from = PushDay.adding(-13, to: today) else { return nil }
        return days(from: from, to: today, timeZone: timeZone)
    }

    public static func days(from: String, to: String, timeZone: TimeZone) -> PushWindow? {
        guard from <= to, let start = PushDay.startOfDay(from, timeZone: timeZone),
              let next = PushDay.adding(1, to: to), let end = PushDay.startOfDay(next, timeZone: timeZone) else { return nil }
        return PushWindow(fromDay: from, toDay: to, startTsInclusive: start, endTsExclusive: end)
    }
}

/// `YYYY-MM-DD` calendar days, computed on the proleptic Gregorian calendar.
public enum PushDay {
    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    static func components(_ day: String) -> DateComponents? {
        let parts = DayKeyNumbers.of(day)
        guard day.count == 10, parts.count == 3 else { return nil }
        return DateComponents(year: parts[0], month: parts[1], day: parts[2])
    }

    public static func isValid(_ day: String) -> Bool {
        guard let c = components(day), let date = calendar(TimeZone(identifier: "UTC")!).date(from: c) else { return false }
        return key(date, timeZone: TimeZone(identifier: "UTC")!) == day
    }

    public static func key(_ date: Date, timeZone: TimeZone) -> String {
        let c = calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func adding(_ days: Int, to day: String) -> String? {
        let utc = TimeZone(identifier: "UTC")!
        guard isValid(day), let c = components(day), let date = calendar(utc).date(from: c),
              let moved = calendar(utc).date(byAdding: .day, value: days, to: date) else { return nil }
        return key(moved, timeZone: utc)
    }

    /// Local midnight of `day` in `timeZone`, in Unix seconds.
    public static func startOfDay(_ day: String, timeZone: TimeZone) -> Int64? {
        guard isValid(day), let c = components(day), let date = calendar(timeZone).date(from: c) else { return nil }
        return Int64(calendar(timeZone).startOfDay(for: date).timeIntervalSince1970)
    }

    /// Every day from `from` to `to`, both included.
    public static func range(_ from: String, _ to: String) -> [String] {
        var out: [String] = []
        var day = from
        while day <= to, out.count < 400 {
            out.append(day)
            guard let next = adding(1, to: day) else { break }
            day = next
        }
        return out
    }
}

/// A complete, bounded request entity. No database transaction survives into transport.
public struct PushBatch: Equatable, Sendable {
    public let protocolVersion: PushVersion
    public let batchId: String
    public let sourceId: String
    public let stream: PushStream
    public let deviceId: String
    public let delivery: PushDelivery
    public let startCursor: PushCursor?
    public let endCursor: PushCursor?
    public let recordCount: Int
    public let window: PushWindow?
    public let replacementId: String?
    public let part: Int?
    public let parts: Int?
    /// The decoded UTF-8 NDJSON entity: these exact bytes are retried until acknowledged.
    public let body: Data
}

/// What came back for one POST, or why there was no answer.
public enum PushDeliveryOutcome: Sendable {
    case response(status: Int, body: Data)
    case failed(PushFailure)
}

/// One table's result in a run, as protocol 1.0's coordinator reported it.
public enum PushResult: Equatable, Sendable {
    case accepted(batchId: String, recordCount: Int, hasMore: Bool, batchCount: Int)
    case noData
    case rejected(PushFailure)

    public var failure: PushFailure? { if case .rejected(let f) = self { return f }; return nil }
}

public struct PushRunResult: Equatable, Sendable {
    public var acceptedBatches = 0
    public var rejectedBatches = 0
    public var hasMoreAppendRows = false
    public var acceptedRecords = 0
    public var hasRetryableFailure = false
    public var nextDeviceIndex = 0
    public var hasMoreDevices = false
    public var failure: PushFailure?

    public init() {}
}
