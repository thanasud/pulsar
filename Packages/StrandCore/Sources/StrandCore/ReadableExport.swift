import Foundation
import GRDB
import StrandAnalytics
import WhoopStore
import ZIPFoundation

// Analysis migration required: no. Reads stored rows into files; no stored or derived value changes.
// i18n: data. The README written into the export explains English CSV column names and is never shown on a screen.

/// "Export everything" (decision 4 of 2026-12-17): the wearer's whole store as files a person can open, one CSV
/// per family of tables, the goals and the coach's conversations as JSON, and a README that says what each file
/// holds and in which units. Both phones write it through this one type over the same GRDB store, so an export
/// from an iPhone and one from an Android phone have the same files, the same columns and the same README.
///
/// The `.noopbak` backup stays the lossless restore path; this export is for reading, for a spreadsheet and for
/// leaving. Every file is plain UTF-8 CSV with a header row, a comma between fields and a point as the decimal
/// mark, whatever the phone's language. Times are kept as they are stored (Unix seconds) and each one gets a
/// `_local` column beside it in the phone's time zone, so neither a script nor a person has to convert anything.
///
/// The raw sample streams can be hundreds of millions of rows, so they are an option (`Options.includeRaw`) with
/// a size estimate first (`rawEstimate`). The per-second waveform streams (optical, motion, ECG traces) never go
/// into this export: they are not readable as a table, and the backup keeps them.
public enum ReadableExport {

    // MARK: - What is written

    /// One CSV file: the query that fills it and what the README says about it.
    public struct FileSpec: Sendable {
        /// The path inside the export, for example `sleep.csv` or `raw/heart_rate.csv`.
        public let name: String
        /// The table that must exist for the file to be written. A store from before it existed skips the file.
        public let table: String
        public let sql: String
        /// Columns left out of the file: internal bookkeeping or blobs no person can read.
        public let dropColumns: Set<String>
        /// The README paragraph for the file.
        public let about: String
        public let raw: Bool
        /// Bytes one row takes in the CSV, roughly: what the raw estimate multiplies with.
        public let bytesPerRow: Int

        init(_ name: String, table: String, sql: String? = nil, drop: Set<String> = [], about: String,
             raw: Bool = false, bytesPerRow: Int = 80) {
            self.name = name
            self.table = table
            self.sql = sql ?? "SELECT * FROM \(table)"
            self.dropColumns = drop
            self.about = about
            self.raw = raw
            self.bytesPerRow = bytesPerRow
        }
    }

    /// The readable files, in the order the README lists them.
    public static let readableFiles: [FileSpec] = [
        FileSpec("daily_scores.csv", table: "dailyMetric",
                 sql: "SELECT * FROM dailyMetric ORDER BY day, deviceId",
                 drop: ["spo2Red", "spo2Ir"],
                 about: """
                 One row per day and source. day is the calendar day the night ends on. deviceId says where the \
                 row comes from (see Sources below). recovery is Charge, 0 to 100. strain is Effort as the source \
                 stored it (NOOP's own days use 0 to 100). totalSleepMin, deepMin, remMin and lightMin are minutes. \
                 restingHr is beats per minute. avgHrv and avgSdnn are milliseconds. spo2Pct is blood oxygen in \
                 percent. skinTempC and skinTempDevC are degrees Celsius (the second is the change against your \
                 usual). respRateBpm is breaths per minute. steps is a count. activeKcalEst is kilocalories.
                 """),
        FileSpec("daily_values.csv", table: "metricSeries",
                 sql: "SELECT deviceId, day, key, value FROM metricSeries ORDER BY day, key, deviceId",
                 about: """
                 Every other daily value NOOP keeps, one row per day, value name (key) and source. It holds the \
                 extra columns of a WHOOP export, values imported from Apple Health or Health Connect, and daily \
                 figures NOOP works out. Keys ending in _min are minutes, _kcal kilocalories, _hr beats per minute.
                 """),
        FileSpec("sleep.csv", table: "sleepSession",
                 sql: "SELECT * FROM sleepSession ORDER BY startTs",
                 drop: ["motionJSON", "sleepStateJSON"],
                 about: """
                 One row per sleep, naps included. startTs and endTs are when it began and ended. efficiency is \
                 the share of the time in bed spent asleep. restingHr is beats per minute, avgHrv milliseconds. \
                 stagesJSON lists each stretch with its stage (wake, light, deep, rem); awake_min, light_min, \
                 deep_min and rem_min add them up in minutes. userEdited is 1 for a night you corrected.
                 """),
        FileSpec("workouts.csv", table: "workout",
                 sql: "SELECT * FROM workout ORDER BY startTs",
                 drop: ["routePolyline"],
                 about: """
                 One row per workout from every source (strap, logged by you, imported). durationS is seconds, \
                 energyKcal kilocalories, avgHr and maxHr beats per minute, distanceM metres. zonesJSON holds the \
                 time in each heart rate zone. Routes are not in this file; export a route from its workout.
                 """),
        FileSpec("training_workouts.csv", table: "trainingWorkoutNative",
                 sql: "SELECT * FROM trainingWorkoutNative ORDER BY startedAtTs",
                 drop: ["trackerJSON", "lifecycleVersion"],
                 about: """
                 The workouts you trained with NOOP's own training screens, one row per session. startedAtTs and \
                 endedAtTs are when it began and ended. sessionRPE is how hard the whole session felt, from 1 to 10. \
                 note is your note. Its exercises are in training_exercises.csv and its sets in training_sets.csv, \
                 both by workoutId.
                 """),
        FileSpec("training_exercises.csv", table: "trainingWorkoutExercise",
                 sql: """
                 SELECT e.*, d.title AS exerciseName FROM trainingWorkoutExercise e \
                 LEFT JOIN trainingExerciseDefinition d ON d.id = e.exerciseId ORDER BY e.workoutId, e.idx
                 """,
                 about: """
                 Each exercise of a workout in training_workouts.csv, in order (idx). exerciseName is its name, \
                 restSeconds the rest between sets in seconds, note your note on it.
                 """),
        FileSpec("training_sets.csv", table: "trainingWorkoutSet",
                 sql: """
                 SELECT e.workoutId, e.idx AS exerciseIdx, d.title AS exerciseName, s.* FROM trainingWorkoutSet s \
                 LEFT JOIN trainingWorkoutExercise e ON e.id = s.workoutExerciseId \
                 LEFT JOIN trainingExerciseDefinition d ON d.id = e.exerciseId \
                 ORDER BY e.workoutId, e.idx, s.idx
                 """,
                 about: """
                 Every set of those workouts. weightKg is kilograms, whatever unit the app shows. reps is the \
                 count (leftReps and rightReps for one side at a time), durationS seconds, distanceM metres. \
                 effortScale says how effortValue rates the set. isCompleted is 1 for a set you finished.
                 """),
        FileSpec("session_ratings.csv", table: "trainingSessionRating",
                 sql: "SELECT * FROM trainingSessionRating ORDER BY workoutStartTs",
                 about: """
                 How hard you said a session was: rpe from 1 to 10, given for the workout that started at \
                 workoutStartTs. ratedAtTs is when you answered, when it is known.
                 """),
        FileSpec("gym_sessions.csv", table: "liftSession",
                 sql: "SELECT * FROM liftSession ORDER BY startTs",
                 about: """
                 Gym sessions you logged set by set, one row each. sessionRpe is how hard it felt, from 1 to 10. \
                 The sets are in gym_sets.csv by sessionId.
                 """),
        FileSpec("gym_sets.csv", table: "liftSet",
                 sql: "SELECT * FROM liftSet ORDER BY sessionId, ord",
                 about: """
                 Every set of those sessions. weightKg is kilograms, reps the count, rpe how hard it felt, restSec \
                 the rest after it in seconds. isWarmup is 1 for a warm-up set.
                 """),
        FileSpec("gym_exercises.csv", table: "liftExercise",
                 sql: "SELECT * FROM liftExercise ORDER BY name",
                 about: "The exercises you named for those sessions, with the muscle groups you gave them."),
        FileSpec("hevy_workouts.csv", table: "hevyWorkout",
                 sql: "SELECT * FROM hevyWorkout ORDER BY startTs",
                 about: """
                 Workouts that came from Hevy, one row each. The exercises are in hevy_exercises.csv and the sets \
                 in hevy_sets.csv, both by workoutId.
                 """),
        FileSpec("hevy_exercises.csv", table: "hevyExercise",
                 sql: "SELECT * FROM hevyExercise ORDER BY workoutId, idx",
                 about: "Each exercise of a Hevy workout, in order (idx), with its title and notes."),
        FileSpec("hevy_sets.csv", table: "hevySet",
                 sql: "SELECT * FROM hevySet ORDER BY workoutId, exerciseIdx, idx",
                 about: """
                 Every set of a Hevy workout. weightKg is kilograms, reps the count, distanceM metres, durationS \
                 seconds, rpe how hard it felt.
                 """),
        FileSpec("hevy_routines.csv", table: "hevyRoutine",
                 sql: "SELECT * FROM hevyRoutine ORDER BY title",
                 drop: ["rawJSON"],
                 about: "Your Hevy routines, with their titles and notes."),
        FileSpec("heart_rate_hourly.csv", table: "hrSample",
                 sql: """
                 SELECT deviceId, (ts / 3600) * 3600 AS hourTs, MIN(bpm) AS minBpm, \
                 CAST(ROUND(AVG(bpm)) AS INTEGER) AS avgBpm, MAX(bpm) AS maxBpm, COUNT(*) AS readings \
                 FROM hrSample WHERE bpm > 0 GROUP BY deviceId, ts / 3600 ORDER BY hourTs, deviceId
                 """,
                 about: """
                 Your heart rate summed up per hour: the lowest, average and highest reading in beats per minute \
                 and how many readings the hour had. hourTs is the start of the hour. The single readings are in \
                 raw/heart_rate.csv when you include raw strap data.
                 """),
        FileSpec("weight.csv", table: "bodyWeightEntry",
                 sql: "SELECT * FROM bodyWeightEntry ORDER BY takenAt",
                 about: """
                 Every weigh-in. weightKg is kilograms, whatever unit the app shows. takenAt is when it was \
                 measured. source says whether you entered it, it came from Apple Health or Health Connect, or from \
                 an import.
                 """),
        FileSpec("food.csv", table: "foodLogEntry",
                 sql: "SELECT * FROM foodLogEntry ORDER BY loggedAt",
                 about: """
                 Everything you logged to eat or drink. grams is the amount. per100g holds the nutrients per 100 \
                 grams and totals the nutrients of the amount you had (energy in kilocalories, the rest in grams \
                 unless the name says otherwise). meal is the meal it belongs to. estimatedKeys names values that \
                 were estimated rather than read from a label.
                 """),
        FileSpec("food_own_foods.csv", table: "foodCustom",
                 about: "The foods you created yourself, with their nutrients per 100 grams."),
        FileSpec("food_recipes.csv", table: "foodRecipe",
                 sql: "SELECT * FROM foodRecipe ORDER BY name",
                 about: """
                 Your recipes. servings is how many portions one batch makes, servingsLeft how many are still \
                 there. The ingredients are in food_recipe_items.csv.
                 """),
        FileSpec("food_recipe_items.csv", table: "foodRecipeItem",
                 sql: """
                 SELECT r.name AS recipeName, i.* FROM foodRecipeItem i \
                 LEFT JOIN foodRecipe r ON r.id = i.recipeId ORDER BY i.recipeId, i.position
                 """,
                 about: "Each ingredient of a recipe: grams is the amount, per100g its nutrients per 100 grams."),
        FileSpec("food_meals.csv", table: "foodMeal",
                 sql: "SELECT * FROM foodMeal ORDER BY name",
                 about: "The meals you saved to log again. Their foods are in food_meal_items.csv."),
        FileSpec("food_meal_items.csv", table: "foodMealItem",
                 sql: """
                 SELECT m.name AS mealName, i.* FROM foodMealItem i \
                 LEFT JOIN foodMeal m ON m.id = i.mealId ORDER BY i.mealId, i.position
                 """,
                 about: "Each food of a saved meal: grams is the amount, per100g its nutrients per 100 grams."),
        FileSpec("fasting.csv", table: "fastingWindow",
                 sql: "SELECT id, startTs, endTs, targetMinutes, mealAt, createdTs FROM fastingWindow ORDER BY startTs",
                 about: """
                 Every fast you started. startTs and endTs are when it began and ended (empty while it runs). \
                 targetMinutes is the length you aimed for in minutes. mealAt is a meal you logged during it.
                 """),
        FileSpec("journal.csv", table: "journal",
                 sql: "SELECT * FROM journal ORDER BY day, question",
                 about: """
                 Journal answers by day, including the ones from a WHOOP export. answeredYes is 1 for yes and 0 for \
                 no. numericValue holds an amount when the question asks for one.
                 """),
        FileSpec("journal_entries.csv", table: "journalEvent",
                 sql: """
                 SELECT e.*, b.nameOverride AS behaviourName FROM journalEvent e \
                 LEFT JOIN journalBehaviour b ON b.id = e.behaviourId ORDER BY e.day, e.ts
                 """,
                 about: """
                 What you logged in the journal: one row per entry. behaviourId names what it is about \
                 (behaviourName when you renamed it). amount with unit holds a quantity, scale a rating, answer 1 \
                 for yes and 0 for no. ts and endTs are when it happened, when you gave a time.
                 """),
        FileSpec("journal_questions.csv", table: "journalBehaviour",
                 about: "The journal's questions and your own ones, with how each is asked."),
        FileSpec("lab_values.csv", table: "labMarker",
                 sql: "SELECT * FROM labMarker ORDER BY day, markerKey",
                 about: """
                 Lab and health values you entered or imported. value with unit is the reading (valueText when it \
                 is not a number), referenceText the range the lab gave, takenAt when it was taken.
                 """),
        FileSpec("health_app_days.csv", table: "appleDaily",
                 sql: "SELECT * FROM appleDaily ORDER BY day, deviceId",
                 about: """
                 What NOOP read from Apple Health or Health Connect, one row per day. steps is a count, activeKcal \
                 and basalKcal kilocalories, vo2max millilitres per kilogram per minute, avgHr, maxHr and walkingHr \
                 beats per minute, weightKg kilograms.
                 """),
        FileSpec("ecg_readings.csv", table: "ecgReading",
                 sql: "SELECT * FROM ecgReading ORDER BY startTs",
                 about: """
                 ECG readings you took on an MG, one row each: when, the category the strap gave and the average \
                 heart rate in beats per minute. The trace itself stays in the backup.
                 """),
        FileSpec("devices.csv", table: "device",
                 sql: "SELECT id, name, firstSeen, lastSeen FROM device ORDER BY firstSeen",
                 about: "The straps and sources NOOP has seen, with when each was first and last seen."),
    ]

    /// The raw sample streams, written only with `Options.includeRaw`.
    public static let rawFiles: [FileSpec] = [
        FileSpec("raw/heart_rate.csv", table: "hrSample",
                 sql: "SELECT deviceId, ts, bpm FROM hrSample ORDER BY ts",
                 about: "Every heart rate reading in beats per minute, about one a second while the strap was worn.",
                 raw: true, bytesPerRow: 52),
        FileSpec("raw/beat_intervals.csv", table: "rrInterval",
                 sql: "SELECT deviceId, ts, rrMs FROM rrInterval ORDER BY ts",
                 about: "The time between two heartbeats, in milliseconds. Heart rate variability is worked out from these.",
                 raw: true, bytesPerRow: 54),
        FileSpec("raw/steps.csv", table: "stepSample",
                 sql: "SELECT * FROM stepSample ORDER BY ts",
                 about: "The strap's step counter as it was read. counter is a running total, not steps per row.",
                 raw: true, bytesPerRow: 56),
        FileSpec("raw/skin_temperature.csv", table: "skinTempSample",
                 sql: "SELECT * FROM skinTempSample ORDER BY ts",
                 about: "The skin temperature sensor as the strap sent it. raw is the sensor's own value, not degrees.",
                 raw: true, bytesPerRow: 60),
        FileSpec("raw/blood_oxygen.csv", table: "spo2Sample",
                 sql: "SELECT * FROM spo2Sample ORDER BY ts",
                 about: "The red and infrared light readings blood oxygen is worked out from, as the strap sent them.",
                 raw: true, bytesPerRow: 60),
        FileSpec("raw/breathing.csv", table: "respSample",
                 sql: "SELECT * FROM respSample ORDER BY ts",
                 about: "The breathing sensor as the strap sent it. raw is the sensor's own value.",
                 raw: true, bytesPerRow: 52),
    ]

    /// A JSON file the platform hands in: what only it can read (the goals and the coach's conversations).
    public enum ExtraKind: String, Sendable, CaseIterable {
        case goals
        case coachConversations

        public var fileName: String {
            switch self {
            case .goals: return "goals.json"
            case .coachConversations: return "coach_conversations.json"
            }
        }

        var about: String {
            switch self {
            case .goals:
                return "Your goals and goal settings, each under the name NOOP stores it with."
            case .coachConversations:
                return "Your conversations with the AI coach, each with its messages and when they were written."
            }
        }
    }

    public struct Extra: Sendable {
        public let kind: ExtraKind
        public let data: Data
        public init(kind: ExtraKind, data: Data) {
            self.kind = kind
            self.data = data
        }
    }

    public struct Options: Sendable {
        public var includeRaw: Bool
        public var timeZone: TimeZone
        public var exportedAt: Date
        /// The app's version, for the README.
        public var appVersion: String
        public init(includeRaw: Bool, timeZone: TimeZone = .current, exportedAt: Date = Date(), appVersion: String) {
            self.includeRaw = includeRaw
            self.timeZone = timeZone
            self.exportedAt = exportedAt
            self.appVersion = appVersion
        }
    }

    /// What an export wrote: each file with its row count, in the README's order.
    public struct Summary: Equatable, Sendable {
        public var files: [(name: String, rows: Int)]
        public static func == (a: Summary, b: Summary) -> Bool {
            a.files.map(\.name) == b.files.map(\.name) && a.files.map(\.rows) == b.files.map(\.rows)
        }
    }

    /// The name of the ZIP for an export made on `dayKey` (`yyyy-MM-dd`).
    public static func archiveName(dayKey: String) -> String { "NOOP-export-\(dayKey).zip" }

    // MARK: - Size of the raw streams

    /// What including the raw streams adds, roughly: rows across the raw tables and the bytes they take, in the CSV
    /// and in the ZIP. An estimate by design; it multiplies row counts with a typical row length.
    public struct RawEstimate: Equatable, Sendable {
        public let rows: Int
        public let csvBytes: Int64
        public let zippedBytes: Int64
    }

    /// The CSVs of these streams shrink to about a fifth in the ZIP: digits and repeated source names compress well.
    static let rawCompressionFactor: Int64 = 5

    /// The estimate over the store both apps hold.
    public static func rawEstimate(store: WhoopStore) async throws -> RawEstimate {
        try await rawEstimate(reader: store.registryWriter)
    }

    public static func rawEstimate(reader: any DatabaseReader) async throws -> RawEstimate {
        try await reader.read { db in try rawEstimate(db) }
    }

    static func rawEstimate(_ db: Database) throws -> RawEstimate {
        let existing = try tableNames(db)
        var rows = 0
        var bytes: Int64 = 0
        for spec in rawFiles where existing.contains(spec.table) {
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(spec.table)") ?? 0
            rows += count
            bytes += Int64(count) * Int64(spec.bytesPerRow)
        }
        return RawEstimate(rows: rows, csvBytes: bytes, zippedBytes: bytes / rawCompressionFactor)
    }

    // MARK: - Writing

    public struct Cancelled: Error {}

    /// `writeFolder(reader:…)` over the store both apps hold, read as one snapshot beside the app's own writes.
    public static func writeFolder(store: WhoopStore, to folder: URL, options: Options, extras: [Extra],
                                   isCancelled: @escaping @Sendable () -> Bool = { false },
                                   progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> Summary {
        try await writeFolder(reader: store.registryWriter, to: folder, options: options, extras: extras,
                              isCancelled: isCancelled, progress: progress)
    }

    /// Writes the export's files into `folder` (created when missing) and answers what it wrote. Reads one
    /// consistent snapshot of the store. `isCancelled` is asked every few thousand rows; a cancelled export throws
    /// `Cancelled` and leaves the folder for the caller to remove. `progress` hears (files done, files in all).
    public static func writeFolder(reader: any DatabaseReader, to folder: URL, options: Options,
                                   extras: [Extra],
                                   isCancelled: @escaping @Sendable () -> Bool = { false },
                                   progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> Summary {
        try await reader.read { db in
            try writeFolder(db, to: folder, options: options, extras: extras, isCancelled: isCancelled,
                            progress: progress)
        }
    }

    static func writeFolder(_ db: Database, to folder: URL, options: Options, extras: [Extra],
                            isCancelled: () -> Bool, progress: (Int, Int) -> Void) throws -> Summary {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = try tableNames(db)
        let specs = (readableFiles + (options.includeRaw ? rawFiles : [])).filter { existing.contains($0.table) }
        let total = specs.count + extras.count + 1
        var written: [(name: String, rows: Int)] = []
        let formatter = localTimeFormatter(options.timeZone)
        for (index, spec) in specs.enumerated() {
            if isCancelled() { throw Cancelled() }
            let url = folder.appendingPathComponent(spec.name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let rows = try writeCSV(db, spec: spec, to: url, formatter: formatter, isCancelled: isCancelled)
            written.append((spec.name, rows))
            progress(index + 1, total)
        }
        for (index, extra) in extras.enumerated() {
            try extra.data.write(to: folder.appendingPathComponent(extra.kind.fileName), options: .atomic)
            written.append((extra.kind.fileName, -1))
            progress(specs.count + index + 1, total)
        }
        let readme = self.readme(files: written, extras: extras.map(\.kind), options: options)
        try Data(readme.utf8).write(to: folder.appendingPathComponent("README.txt"), options: .atomic)
        progress(total, total)
        return Summary(files: written)
    }

    /// Packs `folder` into a deflated ZIP at `archive`, every file under the folder's own name so the ZIP opens
    /// into one folder. Replaces a file already at `archive`.
    public static func zip(folder: URL, to archive: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: archive.path) { try fm.removeItem(at: archive) }
        let zip = try Archive(url: archive, accessMode: .create)
        let base = folder.deletingLastPathComponent()
        let top = folder.lastPathComponent
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        var paths: [String] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(folder.standardizedFileURL.path.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            paths.append(top + "/" + relative)
        }
        for path in paths.sorted() {
            try zip.addEntry(with: path, relativeTo: base, compressionMethod: .deflate)
        }
    }

    // MARK: - CSV

    /// Column names that hold Unix times. Each gets a `_local` column beside it.
    static let timeColumns: Set<String> = [
        "ts", "startTs", "endTs", "takenAt", "loggedAt", "createdAt", "updatedAt", "createdTs", "updatedTs",
        "firstSeen", "lastSeen", "hourTs", "strapTerminalTs", "startedAtTs", "endedAtTs", "createdAtTs",
        "updatedAtTs", "workoutStartTs", "ratedAtTs", "mealAt", "lastUsedTs",
    ]

    static func localTimeFormatter(_ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }

    /// A stored time as local wall time. A value past the year 5138 in seconds is read as milliseconds, since a
    /// few tables keep their bookkeeping times that way.
    static func localTime(_ value: DatabaseValue, formatter: DateFormatter) -> String {
        let seconds: Double
        switch value.storage {
        case .int64(let v): seconds = Double(v)
        case .double(let v): seconds = v
        default: return ""
        }
        guard seconds > 0 else { return "" }
        let unix = seconds > 100_000_000_000 ? seconds / 1000 : seconds
        return formatter.string(from: Date(timeIntervalSince1970: unix))
    }

    static func field(_ value: DatabaseValue) -> String {
        switch value.storage {
        case .null: return ""
        case .int64(let v): return String(v)
        case .double(let v):
            if v.isFinite, v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
            return v.isFinite ? String(v) : ""
        case .string(let s): return escape(s)
        case .blob: return ""
        }
    }

    /// One CSV field: quoted when it holds a comma, a quote or a line break, with quotes doubled.
    static func escape(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Minutes per stage of a `stagesJSON` list, in the order wake, light, deep, rem; empty fields when it has none.
    /// Stage names are read as the stager and the imports write them: either spelling of wake
    /// (`SleepStageVocabulary`, Oura and other imports write "awake") and any case.
    static func stageMinutes(_ json: String?) -> [String] {
        guard let json, let data = json.data(using: .utf8),
              let segments = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !segments.isEmpty
        else { return ["", "", "", ""] }
        var seconds: [String: Double] = [:]
        for s in segments {
            guard let start = (s["start"] as? NSNumber)?.doubleValue, let end = (s["end"] as? NSNumber)?.doubleValue,
                  let stage = s["stage"] as? String, end > start else { continue }
            let key = SleepStageVocabulary.isWake(stage)
                ? "wake" : stage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            seconds[key, default: 0] += end - start
        }
        return ["wake", "light", "deep", "rem"].map { stage in
            let minutes = (seconds[stage] ?? 0) / 60
            return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), minutes)
        }
    }

    /// Writes one file and answers its row count.
    static func writeCSV(_ db: Database, spec: FileSpec, to url: URL, formatter: DateFormatter,
                         isCancelled: () -> Bool) throws -> Int {
        let statement = try db.makeStatement(sql: spec.sql)
        let columns = statement.columnNames
        let kept = columns.indices.filter { !spec.dropColumns.contains(columns[$0]) }
        let stagesIndex = spec.table == "sleepSession" ? columns.firstIndex(of: "stagesJSON") : nil
        var header: [String] = []
        for i in kept {
            header.append(columns[i])
            if timeColumns.contains(columns[i]) { header.append(columns[i] + "_local") }
        }
        if stagesIndex != nil { header += ["awake_min", "light_min", "deep_min", "rem_min"] }

        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buffer = header.map(escape).joined(separator: ",") + "\n"
        func flush(force: Bool) throws {
            guard force || buffer.utf8.count > 256 * 1024 else { return }
            try handle.write(contentsOf: Data(buffer.utf8))
            buffer.removeAll(keepingCapacity: true)
        }
        var rows = 0
        let cursor = try Row.fetchCursor(statement)
        while let row = try cursor.next() {
            var fields: [String] = []
            fields.reserveCapacity(header.count)
            for i in kept {
                let value: DatabaseValue = row[i]
                fields.append(field(value))
                if timeColumns.contains(columns[i]) { fields.append(localTime(value, formatter: formatter)) }
            }
            if let stagesIndex {
                let json: String? = row[stagesIndex]
                fields += stageMinutes(json)
            }
            buffer += fields.joined(separator: ",") + "\n"
            rows += 1
            if rows % 5000 == 0 {
                if isCancelled() { throw Cancelled() }
                try flush(force: false)
            }
        }
        try flush(force: true)
        return rows
    }

    static func tableNames(_ db: Database) throws -> Set<String> {
        try String.fetchSet(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
    }

    // MARK: - README

    static func readme(files: [(name: String, rows: Int)], extras: [ExtraKind], options: Options) -> String {
        let stamp = localTimeFormatter(options.timeZone).string(from: options.exportedAt)
        var lines: [String] = [
            "NOOP Forge export",
            "=================",
            "",
            "Made on \(stamp) (\(options.timeZone.identifier)) by NOOP Forge \(options.appVersion).",
            "",
            "Your records from NOOP on this device, as files you can open in a spreadsheet or a text editor. The CSV files",
            "use a comma between fields and a point as the decimal mark. Times are stored as Unix seconds; the column",
            "next to each one, ending in _local, gives the same moment as a date and time in the time zone above.",
            "An empty field means the value was not recorded.",
            "",
            "This export is for reading. To move NOOP to another device, use a backup (.noopbak) instead.",
            "",
            "Files",
            "-----",
        ]
        let specs = Dictionary((readableFiles + rawFiles).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for file in files {
            lines.append("")
            if let spec = specs[file.name] {
                lines.append("\(file.name) (\(file.rows) rows)")
                lines.append(spec.about)
            } else if let kind = ExtraKind.allCases.first(where: { $0.fileName == file.name }) {
                lines.append(file.name)
                lines.append(kind.about)
            }
        }
        if !options.includeRaw {
            lines += ["", "The raw strap data (every single reading) is not in this export. Choose \"Include raw strap data\"",
                      "to add it in a folder named raw."]
        }
        lines += [
            "", "Sources", "-------",
            "deviceId names where a row comes from. An id ending in -noop is what NOOP worked out on this device from",
            "the strap. my-whoop and ids starting with whoop- hold a WHOOP export you imported and the strap's own",
            "records. apple-health is Apple Health, health-connect is Health Connect. Other ids are further imports",
            "or devices; devices.csv lists them.",
            "",
            "Not in this export: the strap's per-second optical, motion and ECG traces, photos, your training plans and",
            "routines, and the app's settings. A backup keeps them.",
            "",
        ]
        return lines.joined(separator: "\n")
    }
}
