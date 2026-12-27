import Foundation
import GRDB
import StrandTraining

// What sensors measured during a workout (GRDB v130): one blob per kind and source, and the lengths of a pool swim.
//
// Every source keeps its own row beside its own workout row, so removing an import takes exactly what it brought and
// nothing of the ride itself. That a ride from two sources counts once is decided in one place when it is read
// (`SessionMeasures` in StrandCore), from the same rules that already make two workout rows one session.
//
// Analysis migration required: no.

/// Which series a workout has, without reading them.
public struct SessionSeriesInfo: Equatable, Sendable {
    public let key: WorkoutKey
    public let kind: MeasuredKind
    public let source: MeasureSource
    public let measuredSeconds: Int
}

extension WhoopStore {

    // MARK: - Series

    /// Stores the series of a workout. A series of the same kind and source replaces the stored one; the others stay.
    /// The workout row must exist: a measurement without its session is refused by the database.
    public func saveSessionSeries(_ series: [SessionSeries], for key: WorkoutKey, now: Date = Date()) async throws {
        guard !series.isEmpty else { return }
        try syncWrite { db in for s in series { try Self.write(s, key: key, now: now, in: db) } }
    }

    /// Everything one source measured in a workout, series and pool lengths, in place of what it brought before.
    public func replaceSessionMeasures(_ series: [SessionSeries], poolLengths: [PoolLength], source: MeasureSource,
                                       for key: WorkoutKey, now: Date = Date()) async throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM sessionSeries WHERE deviceId = ? AND startTs = ? AND sport = ? AND source = ?",
                           arguments: [key.deviceId, key.startTs, key.sport, source.rawValue])
            for s in series { try Self.write(s, key: key, now: now, in: db) }
            try Self.write(poolLengths, source: source, key: key, in: db)
        }
    }

    private static func write(_ s: SessionSeries, key: WorkoutKey, now: Date, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO sessionSeries (deviceId, startTs, sport, kind, source, firstTs, measuredSeconds, updatedAtTs, samples)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(deviceId, startTs, sport, kind, source) DO UPDATE SET
                firstTs = excluded.firstTs, measuredSeconds = excluded.measuredSeconds,
                updatedAtTs = excluded.updatedAtTs, samples = excluded.samples
            """, arguments: [key.deviceId, key.startTs, key.sport, s.kind.rawValue, s.source.rawValue, s.grid.firstTs,
                             s.grid.measuredSeconds, Int(now.timeIntervalSince1970), s.packed])
    }

    private static func series(_ row: Row) -> SessionSeries? {
        guard let kind = MeasuredKind(rawValue: row["kind"]), let source = MeasureSource(rawValue: row["source"]) else {
            return nil      // written by a newer version
        }
        return SessionSeries(kind: kind, source: source, firstTs: row["firstTs"], packed: row["samples"])
    }

    /// The series stored with one workout; `kinds` nil reads all of them.
    public func sessionSeries(for key: WorkoutKey, kinds: Set<MeasuredKind>? = nil) async throws -> [SessionSeries] {
        try await asyncRead { db in try Self.series(for: key, kinds: kinds, in: db) }
    }

    private static func series(for key: WorkoutKey, kinds: Set<MeasuredKind>?, in db: Database) throws -> [SessionSeries] {
        try Row.fetchAll(db, sql: """
            SELECT kind, source, firstTs, samples FROM sessionSeries
            WHERE deviceId = ? AND startTs = ? AND sport = ? ORDER BY kind, source
            """, arguments: [key.deviceId, key.startTs, key.sport])
            .filter { row in kinds.map { $0.contains { $0.rawValue == row["kind"] as String } } ?? true }
            .compactMap(Self.series)
    }

    /// Which workouts starting in `[from, to]` have which series.
    public func sessionSeriesInfo(from: Int, to: Int) async throws -> [SessionSeriesInfo] {
        try await asyncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport, kind, source, measuredSeconds FROM sessionSeries
                WHERE startTs >= ? AND startTs <= ? ORDER BY startTs, deviceId, sport, kind, source
                """, arguments: [from, to]).compactMap { row in
                guard let kind = MeasuredKind(rawValue: row["kind"]),
                      let source = MeasureSource(rawValue: row["source"]) else { return nil }
                return SessionSeriesInfo(key: WorkoutKey(deviceId: row["deviceId"], startTs: row["startTs"],
                                                         sport: row["sport"]),
                                         kind: kind, source: source, measuredSeconds: row["measuredSeconds"])
            }
        }
    }

    // MARK: - Pool lengths

    /// Stores the lengths one source counted for a swim, in place of the ones it brought before. Lengths nobody can
    /// have swum are left out.
    public func savePoolLengths(_ lengths: [PoolLength], source: MeasureSource, for key: WorkoutKey) async throws {
        try syncWrite { db in try Self.write(lengths, source: source, key: key, in: db) }
    }

    private static func write(_ lengths: [PoolLength], source: MeasureSource, key: WorkoutKey, in db: Database) throws {
        try db.execute(sql: """
            DELETE FROM sessionPoolLength WHERE deviceId = ? AND startTs = ? AND sport = ? AND source = ?
            """, arguments: [key.deviceId, key.startTs, key.sport, source.rawValue])
        for (index, l) in lengths.filter(\.isValid).sorted(by: { $0.startTs < $1.startTs }).enumerated() {
            try db.execute(sql: """
                INSERT INTO sessionPoolLength
                  (deviceId, startTs, sport, source, idx, lengthStartTs, seconds, meters, strokes, style)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [key.deviceId, key.startTs, key.sport, source.rawValue, index, l.startTs, l.seconds,
                                 l.meters, l.strokes, l.style?.rawValue])
        }
    }

    /// The lengths of one swim by the source that counted them, in the order they were swum.
    public func poolLengths(for key: WorkoutKey) async throws -> [MeasureSource: [PoolLength]] {
        try await asyncRead { db in try Self.lengths(for: key, in: db) }
    }

    private static func lengths(for key: WorkoutKey, in db: Database) throws -> [MeasureSource: [PoolLength]] {
        var out: [MeasureSource: [PoolLength]] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT * FROM sessionPoolLength WHERE deviceId = ? AND startTs = ? AND sport = ? ORDER BY source, idx
            """, arguments: [key.deviceId, key.startTs, key.sport]) {
            guard let source = MeasureSource(rawValue: row["source"]) else { continue }
            out[source, default: []].append(PoolLength(
                startTs: row["lengthStartTs"], seconds: row["seconds"], meters: row["meters"], strokes: row["strokes"],
                style: (row["style"] as String?).flatMap(SwimStyle.init(rawValue:))))
        }
        return out
    }

    // MARK: - Routes

    /// The encoded lines of the workouts starting in `[from, to]` (Android keeps them in the row; the iPhone in files).
    public func workoutRoutePolylines(from: Int, to: Int) async throws -> [WorkoutKey: String] {
        try await asyncRead { db in
            var out: [WorkoutKey: String] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT deviceId, startTs, sport, routePolyline FROM workout
                WHERE routePolyline IS NOT NULL AND startTs >= ? AND startTs <= ?
                """, arguments: [from, to]) {
                out[WorkoutKey(deviceId: row["deviceId"], startTs: row["startTs"], sport: row["sport"])] = row["routePolyline"]
            }
            return out
        }
    }

    // MARK: - Editing and merging a workout

    /// Copies what was measured from old workout rows onto the row that takes their place, joining the parts of a merged
    /// session. Called after the new row is written and before the old ones are deleted, whose own copies then go with
    /// them. Nothing happens when there is nothing to carry.
    public func carrySessionMeasures(from old: [WorkoutKey], to new: WorkoutKey, now: Date = Date()) async throws {
        let old = old.filter { $0 != new }
        guard !old.isEmpty else { return }
        try syncWrite { db in
            var series: [String: SessionSeries] = [:]
            var lengths: [MeasureSource: [PoolLength]] = [:]
            for key in [new] + old {
                for s in try Self.series(for: key, kinds: nil, in: db) {
                    let id = s.kind.rawValue + "|" + s.source.rawValue
                    series[id] = series[id].map { $0.joined(with: s) ?? $0 } ?? s
                }
                for (source, part) in try Self.lengths(for: key, in: db) {
                    let known = Set(lengths[source, default: []].map(\.startTs))
                    lengths[source, default: []] += part.filter { !known.contains($0.startTs) }
                }
            }
            for s in series.values { try Self.write(s, key: new, now: now, in: db) }
            for (source, all) in lengths { try Self.write(all, source: source, key: new, in: db) }
        }
    }

    // MARK: - Answers to learned thresholds

    public func saveThresholdDecision(_ d: ThresholdDecision) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT INTO thresholdDecision (kind, decidedAt, answer, value, low, high, method)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(kind, decidedAt) DO UPDATE SET answer = excluded.answer, value = excluded.value,
                    low = excluded.low, high = excluded.high, method = excluded.method
                """, arguments: [d.kind.rawValue, d.decidedAt, d.answer.rawValue, d.value, d.low, d.high,
                                 d.method.rawValue])
        }
    }

    /// Every answer, oldest first.
    public func thresholdDecisions() async throws -> [ThresholdDecision] {
        try await asyncRead { db in
            try Row.fetchAll(db, sql: "SELECT * FROM thresholdDecision ORDER BY decidedAt, kind").compactMap { row in
                guard let kind = ThresholdKind(rawValue: row["kind"]),
                      let answer = ThresholdDecision.Answer(rawValue: row["answer"]),
                      let method = ThresholdMethod(rawValue: row["method"]) else { return nil }
                return ThresholdDecision(kind: kind, answer: answer, value: row["value"], low: row["low"],
                                         high: row["high"], method: method, decidedAt: row["decidedAt"])
            }
        }
    }
}
