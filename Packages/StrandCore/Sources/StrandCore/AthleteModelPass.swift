import Foundation
import GRDB
import StrandAnalytics
import StrandTraining
import WhoopStore

// AthleteModelPass.swift — the daily analysis pass's athlete-model step: reads the history the model needs once a
// day, runs `AthleteModel.evaluate` and stores the profile as JSON in `athleteProfile` (GRDB v117), one row per day.
// The Studio's solver, simulation, guided sessions and coach on both platforms read the stored row
// (`AthleteModelPass.latest`), never a profile computed on screen.
//
// Where the inputs come from:
//   - sessions: the platform's session fusion (`AnalysisDataServices.trainingSessions`), one row per physical
//     session; their route and heart rate from the recording evidence (`workoutRecording.payloadJSON`, the
//     `WorkoutRecordingTimeline` splits and readings). Only NOOP's own GPS recordings carry splits, so critical speed
//     and decoupling read recorded runs; imported runs count for minutes, longest sessions and recovery;
//   - strength sets: the imported and native strength logs (`WhoopStore.strengthWorkouts`, `nativeWorkouts` through
//     `NativeTrainingProjection.strength`), one log per session where two overlap (the more detailed one), each lift
//     keyed by `ExerciseIdentity` and placed in a region by its primary muscles;
//   - Charge and resting heart rate: the resolved series every screen reads (`StoreReader.exploreSeries`);
//   - planned days: the `plannedDay` rows; maximal heart rate and VO₂max: their one resolvers, handed in by the pass.
//
// The step runs once a day (a row for today means done) and on every rebuild (`RebuildStep.athleteModel`, forced).
//
// Analysis migration required: yes — rides on AI-40, new rebuild step (`AnalysisRecipe.RebuildStep.athleteModel`).

public enum AthleteModelPass {

    /// The JSON's own version, stored inside the row, so a reader can tell an older layout.
    public static let formatVersion = 1
    /// Days of history the pass reads: the longest window the model uses (recovery and volume, 26 weeks) plus the
    /// usual band before its first session.
    public static let historyDays = AthleteModel.recoveryWindowDays + AthleteModel.recoveryBaselineDays + 7
    /// The experience suggestion reads three years of strength days (`ExperienceCheck`).
    public static let experienceDays = 3 * 366

    /// The stored row: the profile and the version of its layout.
    public struct Stored: Codable, Equatable, Sendable {
        public let version: Int
        public let profile: AthleteProfile
    }

    // MARK: - Store

    /// Whether today's profile still has to be computed.
    public static func needsRun(store: WhoopStore, today: String) async -> Bool {
        let row = try? await store.registryWriter.read { db in
            try String.fetchOne(db, sql: "SELECT day FROM athleteProfile WHERE day = ?", arguments: [today])
        }
        return (row ?? nil) == nil
    }

    /// The newest profile on or before `day` (default: the newest of all) with the thresholds the wearer accepted in it,
    /// nil without a stored one. The accepted values are laid over when read: the stored row stays what was computed.
    public static func latest(store: WhoopStore, onOrBefore day: String? = nil) async -> AthleteProfile? {
        guard let profile = await stored(store: store, onOrBefore: day) else { return nil }
        return ThresholdOffers.applied((try? await store.thresholdDecisions()) ?? [], to: profile)
    }

    /// The stored row alone, without the wearer's accepted thresholds.
    static func stored(store: WhoopStore, onOrBefore day: String?) async -> AthleteProfile? {
        let json = try? await store.registryWriter.read { db -> String? in
            if let day {
                return try String.fetchOne(db, sql: """
                    SELECT json FROM athleteProfile WHERE day <= ? ORDER BY day DESC LIMIT 1
                    """, arguments: [day])
            }
            return try String.fetchOne(db, sql: "SELECT json FROM athleteProfile ORDER BY day DESC LIMIT 1")
        }
        guard let json = json ?? nil else { return nil }
        return decode(json)
    }

    public static func encode(_ profile: AthleteProfile) -> String? {
        guard let data = try? JSONEncoder().encode(Stored(version: formatVersion, profile: profile)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ json: String) -> AthleteProfile? {
        (try? JSONDecoder().decode(Stored.self, from: Data(json.utf8)))?.profile
    }

    static func save(_ profile: AthleteProfile, store: WhoopStore, now: Date) async throws {
        guard let json = encode(profile) else { return }
        try await store.registryWriter.write { db in
            try db.execute(sql: """
                INSERT INTO athleteProfile (day, json, computedAt) VALUES (?, ?, ?)
                ON CONFLICT(day) DO UPDATE SET json = excluded.json, computedAt = excluded.computedAt
                """, arguments: [profile.computedFor, json, Int(now.timeIntervalSince1970)])
        }
    }

    // MARK: - Run

    /// Computes and stores today's profile unless it is already stored (`force` computes again: the rebuild).
    /// `sessions` is the platform's fusion over at least `historyDays`. Returns the profile written, nil when
    /// nothing was written.
    @discardableResult
    public static func run(reader: StoreReader, sessions: TrainingSessionFusionResult,
                           maxHeartRate: MaxHeartRate.Resolved, enteredVO2max: (day: String, value: Double)?,
                           sex: String, now: Date = Date(), force: Bool = false) async -> AthleteProfile? {
        let today = StoreReader.localDayKey(now)
        if !force, !(await needsRun(store: reader.store, today: today)) { return nil }
        let inputs = await readInputs(reader: reader, sessions: sessions, maxHeartRate: maxHeartRate,
                                      enteredVO2max: enteredVO2max, sex: sex, now: now)
        let profile = AthleteModel.estimate(inputs: inputs, today: today)
        do {
            try await save(profile, store: reader.store, now: now)
            return profile
        } catch {
            return nil
        }
    }

    // MARK: - Inputs

    /// Everything `AthleteModel` reads, from the store and the fused sessions.
    public static func readInputs(reader: StoreReader, sessions: TrainingSessionFusionResult,
                                  maxHeartRate: MaxHeartRate.Resolved, enteredVO2max: (day: String, value: Double)?,
                                  sex: String, now: Date) async -> AthleteModelInputs {
        let store = reader.store
        let nowTs = Int(now.timeIntervalSince1970)
        let today = StoreReader.localDayKey(now)
        let offset = TimeZone.current.secondsFromGMT(for: now)
        let fromTs = nowTs - historyDays * 86_400
        let fromDay = PlannedWeek.addDays(today, -historyDays)

        // Sessions and their recordings.
        let recordings = await recordingTimelines(store: store, from: fromTs)
        let workouts = sessions.sessions.filter { $0.row.startTs >= fromTs && $0.row.startTs <= nowTs }
            .map { session in workout(session, timeline: recordings[session.row.startTs], offset: offset) }

        // Strength sets.
        let strength = await strengthLogs(store: store, from: nowTs - experienceDays * 86_400, to: nowTs + 86_400)
        let sets = strengthSets(strength, from: fromTs, offset: offset)
        let strengthDays = strength.workouts.map { AnalyticsEngine.dayString($0.startTs, offsetSec: offset) }
        let experience = ExperienceCheck.suggest(sessionDays: strengthDays, today: today)?.experience ?? .beginner

        // Charge and resting heart rate as every screen resolves them.
        let dailyRows = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: fromDay, to: today),
                                               computed: await reader.unionComputedDailyMetrics(from: fromDay, to: today))
        func series(_ key: String) async -> [String: Double] {
            let points = await reader.exploreSeries(key: key, source: MetricResolver.whoopSource, from: fromDay,
                                                    to: today, dailyRows: dailyRows, suppressedSleepWakeDays: [])
            return Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        }
        let charge = await series("recovery")
        let resting = await series("rhr")

        let planned = (try? await store.plannedDays(from: PlannedWeek.addDays(today, -AthleteModel.behaviourDays),
                                                    to: today)) ?? []

        // VO₂max through its one resolver.
        let yearAgo = PlannedWeek.addDays(today, -366)
        func vo2(_ source: String) async -> [(day: String, value: Double)] {
            ((try? await store.metricSeries(deviceId: source, key: MeasuredVO2.measuredKey, from: yearAgo,
                                            to: today)) ?? []).map { (day: $0.day, value: $0.value) }
        }
        let vo2max = MeasuredVO2.resolve(manual: enteredVO2max,
                                         appleHealth: await vo2(MetricResolver.appleHealthSource),
                                         healthConnect: await vo2(MetricResolver.healthConnectSource),
                                         strapTests: FitnessFieldTests.stored(), through: today)

        return AthleteModelInputs(workouts: workouts, strengthSets: sets, charge: charge, plannedDays: planned,
                                  restingHeartRate: resting, maxHeartRate: maxHeartRate, vo2max: vo2max,
                                  sex: studioSex(sex), experience: experience)
    }

    static func studioSex(_ raw: String) -> StudioSex {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "female": return .female
        case "male": return .male
        default: return .unspecified
        }
    }

    // MARK: Sessions

    /// The family a session counts as, from its stored sport label and its fused kind. Stable keys only (never a
    /// localized name); the same running words as `RunAnchor.performances`.
    public static func family(sport: String, kind: TrainingActivityKind) -> PlannedDay.Family {
        if kind == .strength { return .strength }
        if kind == .mobilityRecovery { return .mobility }
        let key = sport.lowercased().filter(\.isLetter)
        func has(_ words: [String]) -> Bool { words.contains(where: key.contains) }
        if has(["walk", "spazier"]) { return .walking }
        if has(["hik", "wander", "ruck"]) { return .hiking }
        if has(["run", "jog", "lauf", "treadmill"]) { return .running }
        if has(["cycl", "bike", "biking", "radfahr", "spin"]) { return .cycling }
        if has(["swim", "schwimm"]) { return .swimming }
        if has(["row", "ruder"]) { return .rowing }
        if has(["hiit", "interval", "crossfit", "bootcamp"]) || kind == .conditioning { return .hiit }
        if has(["yoga", "mobility", "stretch", "pilates"]) { return .mobility }
        return .other
    }

    static func workout(_ session: UnifiedTrainingSession, timeline: WorkoutRecordingTimeline?,
                        offset: Int) -> AthleteModelInputs.Workout {
        let row = session.row
        let local = row.startTs + offset
        let minute = ((local % 86_400) + 86_400) % 86_400 / 60
        var w = AthleteModelInputs.Workout(
            startTs: row.startTs, day: AnalyticsEngine.dayString(row.startTs, offsetSec: offset), startMinute: minute,
            family: family(sport: row.sport, kind: session.kind),
            durationS: row.durationS ?? Double(max(0, row.endTs - row.startTs)), distanceM: row.distanceM,
            avgHr: row.avgHr.map(Double.init), maxHr: row.maxHr.map(Double.init))
        if let timeline {
            w.trace = trace(timeline)
            w.heartRate = timeline.readings.map { .init(seconds: $0.seconds, bpm: Double($0.bpm)) }
        }
        return w
    }

    /// The route as cumulative distance at the split boundaries; an interrupted split, or a gap between two
    /// splits, starts a new segment.
    static func trace(_ timeline: WorkoutRecordingTimeline) -> [AthleteModelInputs.TracePoint] {
        var out: [AthleteModelInputs.TracePoint] = []
        var segment = 0
        var distance = 0.0
        var previousEnd: Double?
        for split in timeline.splits.sorted(by: { $0.index < $1.index }) {
            guard !split.interrupted, let meters = split.distanceM, meters > 0,
                  split.endSeconds > split.startSeconds else {
                previousEnd = nil
                continue
            }
            if previousEnd.map({ abs($0 - split.startSeconds) > 1 }) ?? true {
                if !out.isEmpty { segment += 1 }
                out.append(.init(seconds: split.startSeconds, distanceM: distance, segment: segment))
            }
            distance += meters
            out.append(.init(seconds: split.endSeconds, distanceM: distance, segment: segment))
            previousEnd = split.endSeconds
        }
        return out
    }

    /// The recording evidence of the sessions since `from`, keyed by start: only the timeline is read.
    static func recordingTimelines(store: WhoopStore, from: Int) async -> [Int: WorkoutRecordingTimeline] {
        struct Envelope: Decodable { let timeline: WorkoutRecordingTimeline }
        let rows = (try? await store.registryWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT startTs, payloadJSON FROM workoutRecording WHERE startTs >= ?",
                             arguments: [from])
                .map { (startTs: $0["startTs"] as Int, json: $0["payloadJSON"] as String) }
        }) ?? []
        var out: [Int: WorkoutRecordingTimeline] = [:]
        for row in rows {
            guard let envelopes = try? JSONDecoder().decode([Envelope].self, from: Data(row.json.utf8)),
                  let timeline = envelopes.first?.timeline, timeline.isValid else { continue }
            out[row.startTs] = timeline
        }
        return out
    }

    // MARK: Strength

    struct StrengthLogs {
        let workouts: [HevyWorkout]
        let templates: [String: HevyExerciseTemplate]
        let native: [String: TrainingExercise]
        let aliases: [TrainingExerciseAnatomyAlias]
    }

    /// The imported and native strength logs of the window, one per session: where two overlap by more than 80 %
    /// of the shorter, the more detailed one is kept (native first, then the Hevy API, then other imports, then the
    /// most working sets), the rule `StrengthHistoryReader` applies in the apps.
    static func strengthLogs(store: WhoopStore, from: Int, to: Int) async -> StrengthLogs {
        let imported = (try? await store.strengthWorkouts(from: from, to: to, limit: 20_000)) ?? []
        let templates = (try? await store.strengthExerciseTemplates()) ?? [:]
        let nativeWorkouts = (try? await store.nativeWorkouts(from: from, to: to, limit: 20_000)) ?? []
        let exercises = (try? await store.trainingExercises()) ?? []
        let aliases = (try? await store.trainingExerciseAnatomyAliases()) ?? []
        let native = NativeTrainingProjection.strength(workouts: nativeWorkouts, exercises: exercises)
        var allTemplates = templates
        allTemplates.merge(native.templates) { imported, _ in imported }
        func priority(_ w: HevyWorkout) -> Int {
            let source: Int
            switch w.source {
            case .noopNative: source = 600
            case .hevyAPI: source = 500
            case .hevyCSV, .strong, .fitNotes, .liftosaur, .imported: source = 400
            case .manual: source = 300
            }
            return source + min(99, w.exercises.flatMap(\.workingSets).count)
        }
        func overlap(_ a: HevyWorkout, _ b: HevyWorkout) -> Double {
            let shared = max(0, min(a.endTs, b.endTs) - max(a.startTs, b.startTs))
            return Double(shared) / Double(max(1, min(a.endTs - a.startTs, b.endTs - b.startTs)))
        }
        var kept: [HevyWorkout] = []
        for candidate in (imported + native.workouts).sorted(by: { priority($0) > priority($1) }) {
            if kept.contains(where: { overlap($0, candidate) > 0.8 }) { continue }
            kept.append(candidate)
        }
        return StrengthLogs(workouts: kept.sorted { $0.startTs < $1.startTs }, templates: allTemplates,
                            native: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                            aliases: aliases)
    }

    /// The working sets of the logs since `from`, each with its lift's identity and regions.
    static func strengthSets(_ logs: StrengthLogs, from: Int, offset: Int) -> [AthleteModelInputs.StrengthSet] {
        var out: [AthleteModelInputs.StrengthSet] = []
        for workout in logs.workouts where workout.startTs >= from {
            let day = AnalyticsEngine.dayString(workout.startTs, offsetSec: offset)
            let source = TrainingRecordSource(rawValue: workout.source.rawValue) ?? .imported
            for exercise in workout.exercises {
                let template = exercise.templateId.flatMap { logs.templates[$0] }
                let identity = identity(exercise, source: source, template: template, logs: logs)
                let primary = identity.anatomy?.primaryMuscleIds
                    ?? template?.primaryMuscleGroup.trainingMuscleIds ?? []
                let secondary = identity.anatomy?.secondaryMuscleIds
                    ?? template?.secondaryMuscleGroups.flatMap(\.trainingMuscleIds) ?? []
                let region = TrainingBodyRegion.forMuscles(primary)
                let secondaryRegions = Array(Set(secondary.map(TrainingBodyRegion.forMuscle)).subtracting([.other]))
                // The same domain as `OneRepMax.forSet`: a known template that is not weight-and-reps has no 1RM.
                let supports = template.map(\.isWeightAndReps) ?? true
                for set in exercise.workingSets {
                    // RPE 6 to 10 maps to reserve 4 to 0, as `OneRepMax.forSet` reads it.
                    let rir = set.rpe.flatMap { $0.isFinite && (6...10).contains($0) ? 10 - $0 : nil }
                    out.append(.init(sessionId: workout.id, day: day, exerciseKey: identity.key, region: region,
                                     secondaryRegions: secondaryRegions, weightKg: set.weightKg, reps: set.reps,
                                     rir: rir, supportsOneRepMax: supports))
                }
            }
        }
        return out
    }

    /// A lift's identity: a native exercise by `ExerciseIdentity.key`; an imported one by its reviewed anatomy (the
    /// wearer's alias first, then the catalogue), else by its folded title, the same two forms the key takes.
    static func identity(_ exercise: HevyExercise, source: TrainingRecordSource, template: HevyExerciseTemplate?,
                         logs: StrengthLogs) -> (key: String, anatomy: ExerciseAnatomy?) {
        if let id = exercise.templateId, let definition = logs.native[id] {
            return (ExerciseIdentity.key(definition), TrainingMuscleProjection.anatomy(for: definition))
        }
        let title = template?.title ?? exercise.title
        let normalized = ExerciseAnatomyCatalog.normalize(title)
        let stored = logs.aliases.first { alias in
            if alias.origin == "user" { return alias.normalizedTitle == normalized }
            return alias.source == source && alias.sourceExerciseId != nil && alias.sourceExerciseId == exercise.templateId
        }?.anatomy
        let anatomy = stored ?? ExerciseAnatomyCatalog.resolve(title: title, source: source,
                                                               sourceId: exercise.templateId)
        if let anatomy, !anatomy.id.hasPrefix("exercise:") { return ("anatomy:" + anatomy.id, anatomy) }
        return ("title:" + ExerciseIdentity.folded(title), anatomy)
    }
}
