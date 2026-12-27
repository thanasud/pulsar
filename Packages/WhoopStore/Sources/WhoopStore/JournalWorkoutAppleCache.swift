import Foundation
import GRDB
import WhoopProtocol

// MARK: - v8 cache: journal entries, workouts, and Apple-Health daily aggregates
// Mirrors the MetricsCache pattern: Codable structs, idempotent ON CONFLICT upserts keyed by
// natural key, and range-read accessors. All write/read GRDB work runs via the actor's
// syncWrite/syncRead helpers (off the main thread).

/// One journal answer. Natural key (deviceId, day, question).
public struct JournalEntry: Equatable, Codable {
    public let day: String          // YYYY-MM-DD
    public let question: String
    public let answeredYes: Bool
    public let notes: String?
    /// Optional numeric reading for a numeric journal item (e.g. caffeine mg, alcohol units).
    /// nil for a plain yes/no answer and for every imported WHOOP row (#322). A numeric log writes
    /// answeredYes=true AND numericValue=v, so the BehaviorInsights with/without split is unchanged.
    public let numericValue: Double?
    public init(day: String, question: String, answeredYes: Bool, notes: String?,
                numericValue: Double? = nil) {
        self.day = day; self.question = question
        self.answeredYes = answeredYes; self.notes = notes
        self.numericValue = numericValue
    }
}

/// One workout. Natural key (deviceId, startTs, sport). All metric columns nullable.
/// `zonesJSON` is verbatim JSON of HR-zone percentages, stored as a string so the cache stays
/// schema-agnostic about the zone shape.
public struct WorkoutRow: Equatable, Codable, Sendable {
    public let startTs: Int          // unix seconds
    public let endTs: Int            // unix seconds
    public let sport: String
    public let source: String
    public let durationS: Double?
    public let energyKcal: Double?
    public let avgHr: Int?
    public let maxHr: Int?
    public let strain: Double?
    public let distanceM: Double?
    public let zonesJSON: String?
    public let notes: String?
    public let steps: Int?               // #1058: per-session steps (activity-file foot sports); nil otherwise
    /// NO DEFAULTS HERE, deliberately (#1444). Swift rebuilds a row field by field, so a defaulted
    /// parameter lets an existing call site keep compiling while it silently starts writing nothing.
    /// That is exactly how `steps` was dropped at six sites — two of which persisted the loss — with
    /// nothing in the read path able to tell "never had steps" from "had steps, then lost them".
    /// Requiring every field makes each call site state its intent and turns the next added column into
    /// a compile error instead of silent data loss. Keep it that way: add a field WITHOUT a default and
    /// fix the call sites the compiler points at. (Kotlin needs no equivalent rule because `copy()`
    /// carries unmentioned fields — but note that only protects a rebuild whose receiver IS the stored
    /// row, which is why the Android edit sheet lost `steps` anyway.)
    public init(startTs: Int, endTs: Int, sport: String, source: String, durationS: Double?,
                energyKcal: Double?, avgHr: Int?, maxHr: Int?, strain: Double?, distanceM: Double?,
                zonesJSON: String?, notes: String?, steps: Int?) {
        self.startTs = startTs; self.endTs = endTs; self.sport = sport; self.source = source
        self.durationS = durationS; self.energyKcal = energyKcal; self.avgHr = avgHr
        self.maxHr = maxHr; self.strain = strain; self.distanceM = distanceM
        self.zonesJSON = zonesJSON; self.notes = notes; self.steps = steps
    }
}

/// One Apple-Health daily-aggregate row. Natural key (deviceId, day). All metric columns nullable.
public struct AppleDaily: Equatable, Codable, Sendable {
    public let day: String           // YYYY-MM-DD
    public let steps: Int?
    public let activeKcal: Double?
    public let basalKcal: Double?
    public let vo2max: Double?
    public let avgHr: Int?
    public let maxHr: Int?
    public let walkingHr: Int?
    public let weightKg: Double?
    public init(day: String, steps: Int?, activeKcal: Double?, basalKcal: Double?, vo2max: Double?,
                avgHr: Int?, maxHr: Int?, walkingHr: Int?, weightKg: Double?) {
        self.day = day; self.steps = steps; self.activeKcal = activeKcal; self.basalKcal = basalKcal
        self.vo2max = vo2max; self.avgHr = avgHr; self.maxHr = maxHr
        self.walkingHr = walkingHr; self.weightKg = weightKg
    }
}

extension WhoopStore {

    // MARK: - Upserts (idempotent by natural key; latest value wins on conflict)

    /// Upsert journal entries. Natural key (deviceId, day, question). Returns rows changed.
    @discardableResult
    public func upsertJournal(_ rows: [JournalEntry], deviceId: String) async throws -> Int {
        try syncWrite { db in
            var n = 0
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO journal
                        (deviceId, day, question, answeredYes, notes, numericValue)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(deviceId, day, question) DO UPDATE SET
                        answeredYes = excluded.answeredYes,
                        notes = excluded.notes,
                        numericValue = excluded.numericValue
                    """, arguments: [deviceId, r.day, r.question, r.answeredYes ? 1 : 0, r.notes,
                                     r.numericValue])
                n += db.changesCount
            }
            return n
        }
    }

    /// Delete one journal answer by natural key (the native logging card's "clear"). Source-scoped
    /// by deviceId, so clearing a native ("noop-journal") answer never removes an identical imported
    /// row. Returns rows deleted.
    @discardableResult
    public func deleteJournal(deviceId: String, day: String, question: String) async throws -> Int {
        try syncWrite { db in
            try db.execute(sql: """
                DELETE FROM journal WHERE deviceId = ? AND day = ? AND question = ?
                """, arguments: [deviceId, day, question])
            return db.changesCount
        }
    }

    /// Atomically replace a device's journal within a day range (#136): clear [from, to] then upsert
    /// `rows`, all in ONE transaction, so the wake-day keying fix leaves no pre-fix onset-keyed duplicates
    /// AND a crash mid-import can't leave the range deleted-but-not-repopulated. Bounded to [from, to] —
    /// journal outside the imported range is never touched. deviceId-scoped (native log untouched).
    @discardableResult
    public func replaceJournalRange(_ rows: [JournalEntry], deviceId: String,
                                    from: String, to: String) async throws -> Int {
        try syncWrite { db in
            try db.execute(sql: """
                DELETE FROM journal WHERE deviceId = ? AND day >= ? AND day <= ?
                """, arguments: [deviceId, from, to])
            var n = 0
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO journal
                        (deviceId, day, question, answeredYes, notes, numericValue)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(deviceId, day, question) DO UPDATE SET
                        answeredYes = excluded.answeredYes,
                        notes = excluded.notes,
                        numericValue = excluded.numericValue
                    """, arguments: [deviceId, r.day, r.question, r.answeredYes ? 1 : 0, r.notes,
                                     r.numericValue])
                n += db.changesCount
            }
            return n
        }
    }

    /// Upsert workouts. Natural key (deviceId, startTs, sport). Returns rows changed.
    @discardableResult
    public func upsertWorkouts(_ rows: [WorkoutRow], deviceId: String) async throws -> Int {
        try syncWrite { db in
            var n = 0
            for r in rows {
                try Self.writeWorkout(r, deviceId: deviceId, in: db)
                n += db.changesCount
            }
            return n
        }
    }

    /// Upserts one workout and, in the SAME transaction, brings its source's step total for the day
    /// (`changingDaySteps`) and the session's heart rate in line with it. Either every write lands or none does, so a
    /// session, its day total and its trace cannot disagree. Returns the day's new total, nil when it has none.
    ///
    /// `heartRate` REPLACES what an earlier import of the same session (start and sport) left: a reading that moved
    /// or is gone from the corrected file goes. A second that another of the source's sessions also spans keeps the
    /// reading it has, because nothing says which file it came from. Empty means the file says nothing about heart
    /// rate, and the stored trace stays, up to the session's new end: past it no session holds the readings, and
    /// nothing could remove them later. A session the wearer removed is turned away with its trace.
    @discardableResult
    public func upsertWorkoutKeepingDaySteps(_ row: WorkoutRow, deviceId: String, day: String,
                                             dayFrom: Int, dayTo: Int, heartRate: [HRSample] = []) async throws -> Int? {
        try syncWrite { db in
            func stored() throws -> Row? {
                try Row.fetchOne(db, sql: "SELECT endTs, steps FROM workout WHERE deviceId = ? AND startTs = ? AND sport = ?",
                                 arguments: [deviceId, row.startTs, row.sport])
            }
            let previous = try stored(), previousEnd = previous?["endTs"] as Int?
            // The replaced session is one of those from before its own `steps`: its steps are in the day's total already.
            let countedAlready = previous.map { $0["steps"] as Int? == nil } ?? false
            let total = try Self.changingDaySteps(deviceId: deviceId, day: day, from: dayFrom, to: dayTo,
                                                  countedAlready: countedAlready, in: db) {
                try Self.writeWorkout(row, deviceId: deviceId, in: db)
            }
            if heartRate.isEmpty {
                if let previousEnd, previousEnd > row.endTs {
                    try Self.deleteSessionHeartRate(deviceId: deviceId, from: row.endTs + 1, to: previousEnd,
                                                    startTs: row.startTs, sport: row.sport, in: db)
                }
            } else if try stored() != nil {
                if let previousEnd {
                    try Self.deleteSessionHeartRate(deviceId: deviceId, from: row.startTs, to: previousEnd,
                                                    startTs: row.startTs, sport: row.sport, except: heartRate, in: db)
                }
                let insert = try db.cachedStatement(sql: """
                    INSERT INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, ?) ON CONFLICT(deviceId, ts) DO NOTHING
                    """)
                var changed: [Int] = []
                for s in heartRate {
                    try insert.execute(arguments: [deviceId, s.ts, s.bpm])
                    if db.changesCount > 0 { changed.append(s.ts) }
                }
                try Self.markAnalysisInputsChanged(db, deviceId: deviceId, timestamps: changed)
            }
            return total
        }
    }

    /// Runs `change` on `deviceId`'s sessions and moves its step total for `day` by what that changed: the total is
    /// the sum over the sessions starting in [`from`, `to`), plus the steps no session accounts for. Those stay:
    /// imports from before the session's own `steps` column kept steps on the day alone, a walk stored in another time
    /// zone can lie outside this day's span, and an edited copy leaves its file's steps here. `countedAlready`: the
    /// change gives a session its steps that the day's total already held.
    ///
    /// Only the `steps` column is written: a day with steps gets them (a row is created when there is none), a day left
    /// without any has its stored total cleared, and a day that never had a row gets none.
    @discardableResult
    static func changingDaySteps(deviceId: String, day: String, from: Int, to: Int, countedAlready: Bool = false,
                                 in db: Database, _ change: () throws -> Void) throws -> Int? {
        func daySum() throws -> Int {
            try Int.fetchOne(db, sql: """
                SELECT COALESCE(SUM(steps), 0) FROM workout
                WHERE deviceId = ? AND steps IS NOT NULL AND startTs >= ? AND startTs < ?
                """, arguments: [deviceId, from, to]) ?? 0
        }
        let stored = try Int.fetchOne(db, sql: "SELECT steps FROM dailyMetric WHERE deviceId = ? AND day = ?",
                                      arguments: [deviceId, day]) ?? 0
        let unaccounted = max(0, stored - (try daySum()))
        try change()
        let sum = try daySum()
        let total = countedAlready ? max(sum, stored) : sum + unaccounted
        if total > 0 {
            try db.execute(sql: """
                INSERT INTO dailyMetric (deviceId, day, steps) VALUES (?, ?, ?)
                ON CONFLICT(deviceId, day) DO UPDATE SET steps = excluded.steps
                """, arguments: [deviceId, day, total])
            return total
        }
        try db.execute(sql: "UPDATE dailyMetric SET steps = NULL WHERE deviceId = ? AND day = ? AND steps IS NOT NULL",
                       arguments: [deviceId, day])
        return nil
    }

    /// Deletes the heart rate the session at `startTs` left in [`from`, `to`], except the readings of `except` and
    /// every second another of the source's sessions spans. For a source whose heart rate comes only with its sessions
    /// (activity files); a strap's or a watch's is not a session's to delete.
    static func deleteSessionHeartRate(deviceId: String, from: Int, to: Int, startTs: Int, sport: String,
                                       except: [HRSample] = [], in db: Database) throws {
        let kept = Dictionary(except.map { ($0.ts, $0.bpm) }, uniquingKeysWith: { first, _ in first })
        let others = try Row.fetchAll(db, sql: """
            SELECT startTs, endTs FROM workout WHERE deviceId = ? AND startTs <= ? AND endTs >= ? AND NOT (startTs = ? AND sport = ?)
            """, arguments: [deviceId, to, from, startTs, sport]).map { ($0["startTs"] as Int)...max($0["startTs"], $0["endTs"]) }
        let stale = try Row.fetchAll(db, sql: "SELECT ts, bpm FROM hrSample WHERE deviceId = ? AND ts >= ? AND ts <= ?",
                                     arguments: [deviceId, from, to])
            .filter { kept[$0["ts"]] != $0["bpm"] as Int }.map { $0["ts"] as Int }
            .filter { ts in !others.contains { $0.contains(ts) } }
        let delete = try db.cachedStatement(sql: "DELETE FROM hrSample WHERE deviceId = ? AND ts = ?")
        for ts in stale { try delete.execute(arguments: [deviceId, ts]) }
        try markAnalysisInputsChanged(db, deviceId: deviceId, timestamps: stale)
    }

    /// Set the encoded GPS route (Google polyline, five decimals) on one stored workout. Android draws it on the
    /// workout's map; Apple keeps its routes in files and leaves the column null. A missing row changes nothing.
    public func setWorkoutRoutePolyline(_ polyline: String?, key: WorkoutKey) async throws {
        try syncWrite { db in
            try db.execute(sql: "UPDATE workout SET routePolyline = ? WHERE deviceId = ? AND startTs = ? AND sport = ?",
                           arguments: [polyline, key.deviceId, key.startTs, key.sport])
        }
    }

    /// Shared by normal upserts and the atomic recorded-workout transaction.
    static func writeWorkout(_ r: WorkoutRow, deviceId: String, in db: Database) throws {
        try db.execute(sql: """
                    INSERT INTO workout
                        (deviceId, startTs, endTs, sport, source, durationS, energyKcal,
                         avgHr, maxHr, strain, distanceM, zonesJSON, notes, steps)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(deviceId, startTs, sport) DO UPDATE SET
                        endTs = excluded.endTs,
                        source = excluded.source,
                        durationS = excluded.durationS,
                        energyKcal = excluded.energyKcal,
                        avgHr = excluded.avgHr,
                        maxHr = excluded.maxHr,
                        strain = excluded.strain,
                        distanceM = excluded.distanceM,
                        zonesJSON = excluded.zonesJSON,
                        notes = excluded.notes,
                        steps = excluded.steps
                    """, arguments: [deviceId, r.startTs, r.endTs, r.sport, r.source, r.durationS,
                                     r.energyKcal, r.avgHr, r.maxHr, r.strain, r.distanceM,
                                     r.zonesJSON, r.notes, r.steps])
    }

    /// Delete one source's workouts of a given sport whose startTs is in [from, to]. Automatic
    /// detected-workout reconciliation no longer calls this; explicit edit/dismiss paths still do.
    /// Returns rows deleted. Port of Android WhoopDao.deleteWorkoutsBySport (#78/#2187).
    @discardableResult
    public func deleteWorkouts(deviceId: String, sport: String, from: Int, to: Int) async throws -> Int {
        try syncWrite { db in
            try db.execute(sql: """
                DELETE FROM workout
                WHERE deviceId = ? AND sport = ? AND startTs >= ? AND startTs <= ?
                """, arguments: [deviceId, sport, from, to])
            let deleted = db.changesCount
            // v78: a workout's elevation goes with it, so a later row on the same key never inherits it. The
            // same holds for the heart rate NOOP filled in (v73), where its energy came from (v72), its
            // interval laps (v121) and its multi-part group link (v122).
            for table in ["workoutElevation", "workoutHeartRateFill", "workoutEnergySource", "workoutLap", "workoutPart"] {
                try db.execute(sql: """
                    DELETE FROM \(table)
                    WHERE deviceId = ? AND sport = ? AND startTs >= ? AND startTs <= ?
                    """, arguments: [deviceId, sport, from, to])
            }
            return deleted
        }
    }

    /// Upsert Apple-Health daily aggregates. Natural key (deviceId, day). Returns rows changed.
    @discardableResult
    public func upsertAppleDaily(_ rows: [AppleDaily], deviceId: String) async throws -> Int {
        try syncWrite { db in
            var n = 0
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO appleDaily
                        (deviceId, day, steps, activeKcal, basalKcal, vo2max,
                         avgHr, maxHr, walkingHr, weightKg)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(deviceId, day) DO UPDATE SET
                        steps = excluded.steps,
                        activeKcal = excluded.activeKcal,
                        basalKcal = excluded.basalKcal,
                        vo2max = excluded.vo2max,
                        avgHr = excluded.avgHr,
                        maxHr = excluded.maxHr,
                        walkingHr = excluded.walkingHr,
                        weightKg = excluded.weightKg
                    """, arguments: [deviceId, r.day, r.steps, r.activeKcal, r.basalKcal, r.vo2max,
                                     r.avgHr, r.maxHr, r.walkingHr, r.weightKg])
                n += db.changesCount
            }
            return n
        }
    }

    // MARK: - Reads

    /// Journal entries for days in [from, to] (lexicographic YYYY-MM-DD compare),
    /// oldest day first, then by question.
    public nonisolated func journalEntries(deviceId: String, from: String, to: String) async throws -> [JournalEntry] {
        try await asyncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT day, question, answeredYes, notes, numericValue FROM journal
                WHERE deviceId = ? AND day >= ? AND day <= ?
                ORDER BY day ASC, question ASC
                """, arguments: [deviceId, from, to])
                .map {
                    JournalEntry(day: $0["day"], question: $0["question"],
                                 answeredYes: ($0["answeredYes"] as Int) != 0,
                                 notes: $0["notes"],
                                 numericValue: $0["numericValue"])
                }
        }
    }

    /// Workouts overlapping [from, to] (by startTs), oldest first.
    public nonisolated func workouts(deviceId: String, from: Int, to: Int,
                                     limit: Int, offset: Int = 0) async throws -> [WorkoutRow] {
        try await asyncRead { db in
            try Row.decodeAll(db, sql: """
                SELECT startTs, endTs, sport, source, durationS, energyKcal, avgHr, maxHr,
                       strain, distanceM, zonesJSON, notes, steps FROM workout
                WHERE deviceId = ? AND startTs >= ? AND startTs <= ?
                ORDER BY startTs ASC LIMIT ? OFFSET ?
                """, arguments: [deviceId, from, to, max(1, limit), max(0, offset)], Self.decodeWorkout)
        }
    }

    /// Every workout of several sources starting in [from, to], in one query: by device id, each oldest first and,
    /// at the same second, by sport, the order `workouts(deviceId:…)` gives (its walk along the primary key).
    public nonisolated func workouts(deviceIds: [String], from: Int, to: Int) async throws -> [String: [WorkoutRow]] {
        let ids = Array(Set(deviceIds)).sorted()
        guard !ids.isEmpty else { return [:] }
        let rows = try await sharedRange("workouts", ids, from: from, to: to,
                                         position: { (entry: (id: String, row: WorkoutRow)) in entry.row.startTs }) { db in
            .init(rows: try Row.decodeAll(db, sql: """
                SELECT deviceId, startTs, endTs, sport, source, durationS, energyKcal, avgHr, maxHr,
                       strain, distanceM, zonesJSON, notes, steps FROM workout
                WHERE deviceId IN (\(databaseQuestionMarks(count: ids.count))) AND startTs >= ? AND startTs <= ?
                ORDER BY deviceId, startTs, sport
                """, arguments: StatementArguments(ids) + [from, to]) { (id: $0["deviceId"], row: Self.decodeWorkout($0)) },
                  complete: true)
        }
        var out: [String: [WorkoutRow]] = [:]
        for entry in rows { out[entry.id, default: []].append(entry.row) }
        return out
    }

    private static func decodeWorkout(_ row: Row) -> WorkoutRow {
        WorkoutRow(startTs: row["startTs"], endTs: row["endTs"], sport: row["sport"], source: row["source"],
                   durationS: row["durationS"], energyKcal: row["energyKcal"], avgHr: row["avgHr"],
                   maxHr: row["maxHr"], strain: row["strain"], distanceM: row["distanceM"],
                   zonesJSON: row["zonesJSON"], notes: row["notes"], steps: row["steps"])
    }

    /// #1058: sum per-session `steps` over one source's workouts whose startTs is in [from, to). Used to
    /// recompute an activity-file day's step total from ALL its sessions, so a second file on the same day
    /// adds rather than clobbers — and re-importing a file is idempotent (its row's steps are replaced,
    /// not re-added, by `upsertWorkouts`). Returns 0 when no session in the range carried steps.
    public nonisolated func sumWorkoutSteps(deviceId: String, from: Int, to: Int) async throws -> Int {
        try await asyncRead { db in
            try Int.fetchOne(db, sql: """
                SELECT COALESCE(SUM(steps), 0) FROM workout
                WHERE deviceId = ? AND steps IS NOT NULL AND startTs >= ? AND startTs < ?
                """, arguments: [deviceId, from, to]) ?? 0
        }
    }

    /// Apple-Health daily aggregates for days in [from, to] (lexicographic compare), oldest first.
    public nonisolated func appleDaily(deviceId: String, from: String, to: String) async throws -> [AppleDaily] {
        try await sharedRange("appleDaily", [deviceId], from: from, to: to, position: \.day) { db in
            .init(rows: try Row.decodeAll(db, sql: """
                SELECT day, steps, activeKcal, basalKcal, vo2max, avgHr, maxHr, walkingHr, weightKg
                FROM appleDaily
                WHERE deviceId = ? AND day >= ? AND day <= ?
                ORDER BY day ASC
                """, arguments: [deviceId, from, to]) {
                    AppleDaily(day: $0["day"], steps: $0["steps"], activeKcal: $0["activeKcal"],
                               basalKcal: $0["basalKcal"], vo2max: $0["vo2max"], avgHr: $0["avgHr"],
                               maxHr: $0["maxHr"], walkingHr: $0["walkingHr"], weightKg: $0["weightKg"])
                }, complete: true)
        }
    }
}
