import Foundation
import GRDB
import WhoopStore

/// The push's read-only view of the core database, for both phones (Android's `PushDao` until 2026-12-16).
/// SQL identifiers come only from the fixed registry; everything else is a bind argument. Every read finishes
/// before the call returns, and a SQL-side size estimate runs before any unbounded text is materialised.
public struct WhoopStorePushSource: PushSnapshotSource {
    /// The day scores of `fromDay...toDay` (`foodScore`), worked out by the host from the food log with the
    /// wearer's profile and diet form (StrandCore's `FoodQuality`, which this package does not depend on).
    public typealias FoodScoreProvider = @Sendable (_ fromDay: String, _ toDay: String) async throws -> [PushFoodDayScore]

    private let store: WhoopStore
    private let foodScores: FoodScoreProvider?
    private var reader: any DatabaseReader { store.registryWriter }

    /// Without `foodScores` the `foodScore` stream sends empty days.
    public init(store: WhoopStore, foodScores: FoodScoreProvider? = nil) {
        self.store = store
        self.foodScores = foodScores
    }

    /// 4 KiB per row covers the boxed values and JSON syntax; text counts at 6 times its UTF-8 length, the
    /// most JSON escaping can grow it; a blob is never sent.
    static let fixedRowOverheadBytes: Int64 = 4 * 1024
    static let maxEstimatedSnapshotBytes: Int64 = 48 * 1024 * 1024

    static func rowEstimateExpression(_ columns: [String]) -> String {
        var sql = String(fixedRowOverheadBytes)
        for column in columns {
            let c = "\"\(column)\""
            sql += " + (CASE WHEN \(c) IS NULL THEN 4 WHEN typeof(\(c)) = 'text' THEN length(CAST(\(c) AS BLOB)) * 6 + 2 "
                + "WHEN typeof(\(c)) = 'blob' THEN \(maxEstimatedSnapshotBytes + 1) ELSE 32 END)"
        }
        return sql
    }

    // MARK: - Devices

    public func knownDeviceIds(streams: Set<PushStream>) async throws -> [String] {
        let append = PushStreams.append.filter(streams.contains).map(\.wireName)
        let mutable = PushStreams.replaceWindow.filter { streams.contains($0) && !$0.isFoodLog }.map(\.wireName)
        let wantsFood = streams.contains(where: \.isFoodLog)
        return try await reader.read { db in
            // The bucket log names every device with append rows without scanning the raw tables.
            var sql = "SELECT id AS deviceId FROM device WHERE id <> ''"
            if !append.isEmpty {
                let list = append.map { "'\($0)'" }.joined(separator: ", ")
                sql += " UNION SELECT deviceId FROM rawStreamBucket WHERE tableName IN (\(list)) AND deviceId <> ''"
            }
            for table in mutable { sql += " UNION SELECT deviceId FROM \(table) WHERE deviceId <> ''" }
            sql += " ORDER BY deviceId"
            var devices = try String.fetchAll(db, sql: sql)
            if wantsFood, try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM foodLogEntry)") == true {
                devices.append(PushStreams.foodDeviceId)
            }
            return devices
        }
    }

    // MARK: - Append

    private func spec(_ stream: PushStream) throws -> RawPushCursor.Spec {
        guard stream.delivery == .append, let spec = RawPushCursor.spec(for: stream.wireName),
              spec.keyColumns == stream.keyColumns, spec.dataColumns == stream.dataColumns else {
            throw PushProtocolError("\(stream) has no raw push cursor")
        }
        return spec
    }

    static func cursorSweep(_ sweep: PushSweep, spec: RawPushCursor.Spec) throws -> RawPushCursor.Sweep {
        var lastKey: [DatabaseValue]?
        if let key = sweep.lastKey {
            guard key.names == spec.keyColumns else { throw PushProtocolError("saved sweep key does not match registry") }
            lastKey = try key.entries.map { entry in
                switch entry.value {
                case .int(let i): return i.databaseValue
                case .string(let s): return s.databaseValue
                case .null: return .null
                default: throw PushProtocolError("unsupported sweep key value")
                }
            }
        }
        return RawPushCursor.Sweep(doneSeq: sweep.doneSeq, targetSeq: sweep.targetSeq, lastKey: lastKey)
    }

    public func sweepIsValid(_ stream: PushStream, deviceId: String, sweep: PushSweep) async throws -> Bool {
        let spec = try spec(stream)
        guard let cursor = try? Self.cursorSweep(sweep, spec: spec) else { return false }
        return try await reader.read { db in try RawPushCursor.isValid(db, spec: spec, deviceId: deviceId, sweep: cursor) }
    }

    public func appendPage(_ stream: PushStream, deviceId: String, sweep: PushSweep, afterPosition: Int64,
                           limit: Int) async throws -> PushAppendPage {
        precondition((1...PushProtocol.maxRecords + 1).contains(limit) && afterPosition >= 0)
        let spec = try spec(stream)
        var current = try Self.cursorSweep(sweep, spec: spec)
        return try await reader.read { db in
            // `RawPushCursor.page`, with the size estimate before each page is materialised.
            for _ in 0..<2 {
                if current.targetSeq == nil {
                    let frontier = try Int64.fetchOne(db, sql: RawPushCursor.frontierSQL, arguments: [spec.table]) ?? 0
                    guard frontier > current.doneSeq else { return try Self.page([], stream, current, afterPosition) }
                    current = RawPushCursor.Sweep(doneSeq: current.doneSeq, targetSeq: frontier, lastKey: nil)
                }
                let sql = RawPushCursor.pageSQL(spec: spec, afterKey: current.lastKey != nil)
                let arguments = StatementArguments(RawPushCursor.pageArguments(spec: spec, deviceId: deviceId,
                                                                               sweep: current, limit: limit))
                try Self.ensureBounded(db, sql: "SELECT COALESCE(SUM(\(Self.rowEstimateExpression(spec.columns))), 0) FROM (\(sql))",
                                       arguments: arguments)
                let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
                if !rows.isEmpty { return try Self.page(rows, stream, current, afterPosition) }
                current = RawPushCursor.Sweep(doneSeq: current.targetSeq ?? current.doneSeq, targetSeq: nil, lastKey: nil)
            }
            return try Self.page([], stream, current, afterPosition)
        }
    }

    private static func page(_ rows: [Row], _ stream: PushStream, _ sweep: RawPushCursor.Sweep,
                             _ afterPosition: Int64) throws -> PushAppendPage {
        let records = try rows.enumerated().map { index, row -> PushAppendRecord in
            let values = try Self.values(row, stream)
            return PushAppendRecord(position: afterPosition + Int64(index) + 1, key: values.key, data: values.data)
        }
        var lastKey: PushFields?
        if let key = sweep.lastKey {
            lastKey = PushFields(try zip(stream.keyColumns, key).map { name, value in (name, try Self.value(value, boolean: false)) })
        }
        return PushAppendPage(records: records, sweep: PushSweep(doneSeq: sweep.doneSeq, targetSeq: sweep.targetSeq, lastKey: lastKey))
    }

    // MARK: - Replace window

    public func mutableRows(_ stream: PushStream, deviceId: String, window: PushWindow, limit: Int) async throws -> [PushMutableRecord] {
        precondition((1...stream.snapshotLimits.records + 1).contains(limit))
        guard stream.delivery == .replaceWindow else { throw PushProtocolError("\(stream) is not a replace_window stream") }
        if stream.isFoodLog {
            guard deviceId == PushStreams.foodDeviceId else { return [] }
            if stream == PushStreams.foodScore { return try await scoreRows(window: window, limit: limit) }
            return try await foodRows(window: window, limit: limit)
        }
        let columns = stream.columns.map { "\"\($0)\"" }.joined(separator: ", ")
        let order = stream.keyColumns.map { "\"\($0)\"" }.joined(separator: ", ")
        let predicate: String
        let bounds: [DatabaseValueConvertible?]
        switch stream.selector ?? .day {
        case .day: predicate = "day >= ? AND day <= ?"; bounds = [window.fromDay, window.toDay]
        case .startTs: predicate = "startTs >= ? AND startTs < ?"; bounds = [window.startTsInclusive, window.endTsExclusive]
        }
        let arguments = StatementArguments([deviceId as DatabaseValueConvertible?] + bounds + [limit])
        let sql = "SELECT \(columns) FROM \(stream.wireName) WHERE deviceId = ? AND \(predicate) ORDER BY \(order) ASC LIMIT ?"
        return try await reader.read { db in
            try Self.ensureBounded(db, sql: "SELECT COALESCE(SUM(\(Self.rowEstimateExpression(stream.columns))), 0) FROM (\(sql))",
                                   arguments: arguments)
            return try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
                let values = try Self.values(row, stream)
                return PushMutableRecord(key: values.key, data: values.data)
            }
        }
    }

    private func scoreRows(window: PushWindow, limit: Int) async throws -> [PushMutableRecord] {
        guard let foodScores else { return [] }
        let scores = try await foodScores(window.fromDay, window.toDay)
            .filter { $0.day >= window.fromDay && $0.day <= window.toDay }
        guard scores.count < limit else { throw PushProtocolError("food score snapshot exceeds the window limit") }
        return try scores.sorted { $0.day < $1.day }.map { try $0.record() }
    }

    /// The food log of the window through `WhoopStore`'s own reader, one record per entry. `portionId` comes
    /// from the column of the same name once the pot feature adds it; until then it is null.
    private func foodRows(window: PushWindow, limit: Int) async throws -> [PushMutableRecord] {
        let entries = try await store.foodLogEntries(from: window.fromDay, to: window.toDay)
        guard entries.count < limit else { throw PushProtocolError("food snapshot exceeds the window limit") }
        let portions: [String: String] = try await reader.read { db in
            guard try db.columns(in: "foodLogEntry").contains(where: { $0.name == "portionId" }) else { return [:] }
            let rows = try Row.fetchAll(db, sql: "SELECT id, portionId FROM foodLogEntry WHERE day >= ? AND day <= ? AND portionId IS NOT NULL",
                                        arguments: [window.fromDay, window.toDay])
            return Dictionary(rows.map { ($0["id"] as String, $0["portionId"] as String) }, uniquingKeysWith: { a, _ in a })
        }
        return try entries.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
            .map { try PushFoodRecord.record($0, portionId: portions[$0.id]) }
    }

    // MARK: - Values

    private static func ensureBounded(_ db: Database, sql: String, arguments: StatementArguments) throws {
        let estimate = try Int64.fetchOne(db, sql: sql, arguments: arguments) ?? 0
        if estimate > maxEstimatedSnapshotBytes { throw PushProtocolError("snapshot exceeds local memory limit") }
    }

    static func values(_ row: Row, _ stream: PushStream) throws -> (key: PushFields, data: PushFields) {
        func field(_ name: String) throws -> (String, PushValue) {
            guard row.hasColumn(name) else { throw PushProtocolError("missing column \(stream).\(name)") }
            return (name, try value(row[name] as DatabaseValue, boolean: stream.booleanColumns.contains(name)))
        }
        return (PushFields(try stream.keyColumns.map(field)), PushFields(try stream.dataColumns.map(field)))
    }

    static func value(_ value: DatabaseValue, boolean: Bool) throws -> PushValue {
        switch value.storage {
        case .null: return .null
        case .int64(let i): return boolean ? .bool(i != 0) : .int(i)
        case .double(let d): return .double(d)
        case .string(let s): return .string(s)
        case .blob: throw PushProtocolError("unsupported SQLite type")
        }
    }
}

/// One food log entry as a `food` record (`docs/AGENT_BRIDGE.md`).
public enum PushFoodRecord {
    public static func record(_ entry: FoodLogEntry, portionId: String?) throws -> PushMutableRecord {
        func nutrients(_ values: FoodNutrientValues) throws -> PushValue {
            let sorted = values.sorted { $0.key < $1.key }
            guard sorted.allSatisfy({ $0.value.isFinite }) else { throw PushProtocolError("food nutrient is not finite") }
            return .object(PushFields(sorted.map { ($0.key, PushValue.double($0.value)) }))
        }
        return PushMutableRecord(key: ["day": .string(entry.day), "id": .string(entry.id)], data: [
            "loggedAt": .int(Int64(entry.loggedAt)),
            "meal": entry.meal.map(PushValue.string) ?? .null,
            "name": .string(entry.name),
            "brand": entry.brand.map(PushValue.string) ?? .null,
            "foodId": entry.foodId.map(PushValue.string) ?? .null,
            "grams": entry.grams.map(PushValue.double) ?? .null,
            "portionLabel": entry.portionLabel.map(PushValue.string) ?? .null,
            "origin": .string(entry.origin.rawValue),
            "recipeId": entry.recipeId.map(PushValue.string) ?? .null,
            "portionId": portionId.map(PushValue.string) ?? .null,
            "nutrients": try nutrients(entry.totals),
            "per100g": try entry.per100g.map(nutrients) ?? .null,
            "estimatedNutrients": .array(Set(entry.estimatedKeys).sorted().map(PushValue.string)),
            "updatedAt": .int(Int64(entry.updatedAt)),
        ])
    }
}

/// One day's nutrition score for the `foodScore` stream, as the host's `FoodScoreProvider` worked it out.
public struct PushFoodDayScore: Equatable, Sendable {
    public var day: String
    /// 0 to 10, the Food page's day note.
    public var score: Double
    /// A day still being eaten (today).
    public var provisional: Bool
    /// Too much of the energy came from foods the log cannot place.
    public var uncertain: Bool
    /// Share of the energy from foods whose group is known, 0 to 1.
    public var placedShare: Double
    /// Share of the energy from highly processed foods, when any food knew its class.
    public var processedShare: Double?

    public init(day: String, score: Double, provisional: Bool, uncertain: Bool, placedShare: Double,
                processedShare: Double?) {
        self.day = day; self.score = score; self.provisional = provisional; self.uncertain = uncertain
        self.placedShare = placedShare; self.processedShare = processedShare
    }

    func record() throws -> PushMutableRecord {
        guard PushDay.isValid(day), score.isFinite, placedShare.isFinite, processedShare?.isFinite ?? true else {
            throw PushProtocolError("food score is not a finite day value")
        }
        return PushMutableRecord(key: ["day": .string(day)], data: [
            "score": .double(score), "provisional": .bool(provisional), "uncertain": .bool(uncertain),
            "placedShare": .double(placedShare), "processedShare": processedShare.map(PushValue.double) ?? .null,
        ])
    }
}
