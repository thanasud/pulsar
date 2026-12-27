import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The Training Studio on Android (owner order 2026-12-11: Android 1:1 with the iPhone). The one shared
/// `StudioController` runs here over the core's store, answered by `Host` the way the iPhone's `Repository` answers
/// it, and every screen's words come from the shared `Studio*Text` enums. Kotlin asks with an op, gets a page as JSON
/// and draws it; it decides nothing. The pages are built in `CoreStudioPages.swift`.
///
/// Analysis migration required: no. Plans and answers are the wearer's input; nothing derived changes.
@MainActor
enum CoreStudio {
    /// The controller for the open store, made on first use; its state (candidates, the forecast, offers) lives as long
    /// as the process, as the iPhone's lives as long as the Training tab.
    private static var controller: StudioController?
    private static var controllerDevice: String?
    private static var host: Host?

    /// One entry for every `studio.*` op. The shared ops are here; each page group answers its own prefix in its own
    /// file (`CoreStudioKit`, `CoreStudioEntry`, `CoreStudioBuilder`, `CoreStudioGoals`, `CoreStudioPlan`,
    /// `CoreStudioEditor`, `CoreStudioSession`, `CoreRace`), so the pages never share a switch. Every answer is JSON; a plan travels as the shared `StudioPlan` Codable, so Kotlin hands back exactly
    /// what it was given.
    static func run(_ op: String, _ args: [String: Any], reader: StoreReader) async -> String {
        let (studio, host) = await studio(reader: reader, args: args)
        // Every page may read the limits, the morning advice or low energy; the data host is kept between ops, so
        // this loads it only when the settings changed or a write dropped it.
        await host.loadGuidance()
        // Each page group answers its own prefix in its own file, so no two groups share a switch.
        let group = op.split(separator: ".").dropFirst().first.map(String.init) ?? ""
        let answer: String?
        switch group {
        case "kit": answer = await CoreStudioKit.run(op, args, studio: studio, host: host)
        case "entry":
            if let start = await CoreStudioStart.run(op, args, studio: studio, host: host) { answer = start }
            else { answer = await CoreStudioEntry.run(op, args, studio: studio, host: host) }
        case "builder": answer = await CoreStudioBuilder.run(op, args, studio: studio, host: host)
        case "first": answer = await CoreStudioFirst.run(op, args, studio: studio, host: host)
        case "goals": answer = await CoreStudioGoals.run(op, args, studio: studio, host: host)
        case "plan": answer = await CoreStudioPlan.run(op, args, studio: studio, host: host)
        case "editor": answer = await CoreStudioEditor.run(op, args, studio: studio, host: host)
        case "race": answer = await CoreRace.run(op, args, studio: studio, host: host)
        case "session": answer = await CoreStudioSession.run(op, args, studio: studio, host: host)
        default: answer = nil
        }
        if let answer { return answer }
        switch op {
        case "studio.load":
            // The Training tab's load: the guidance (limits), the controller, then AgeLess with the profile's age and sex.
            await host.loadGuidance()
            await studio.load(repo: host)
            await studio.loadAgeLess(repo: host,
                                     age: ExactAge.years(dateOfBirthMillis: (args["dobMillis"] as? NSNumber)?.doubleValue,
                                                         fallback: Double((args["age"] as? NSNumber)?.intValue ?? 0)),
                                     sexValue: args["sex"] as? String ?? "")
            return state(studio, host: host)
        case "studio.state":
            return state(studio, host: host)
        case "studio.saveDraft":
            guard let plan = plan(args) else { return error("plan") }
            return CoreRead.json(["saved": await studio.saveDraft(plan, repo: host)])
        case "studio.activate":
            guard let plan = plan(args) else { return error("plan") }
            await studio.activate(plan, repo: host)
            return state(studio, host: host)
        case "studio.update":
            guard let plan = plan(args) else { return error("plan") }
            await studio.update(plan, repo: host)
            return state(studio, host: host)
        case "studio.rest":
            guard let plan = plan(args) else { return error("plan") }
            await studio.rest(plan, repo: host)
            return state(studio, host: host)
        case "studio.discard":
            guard let plan = plan(args) else { return error("plan") }
            await studio.discard(plan, repo: host)
            return state(studio, host: host)
        case "studio.remindersChanged":
            // Read and cleared: the Android shell plans its session reminders again when this was set.
            let changed = host.remindersChanged
            host.remindersChanged = false
            return CoreRead.json(["changed": changed])
        default:
            return error("unknownOp")
        }
    }

    /// What every Studio page reads from the controller: the active plan, the drafts and the flags, plans as JSON.
    static func state(_ studio: StudioController, host: Host) -> String {
        var out: [String: Any] = ["loaded": studio.loaded, "solving": studio.solving, "newcomer": studio.newcomer,
                                  "drafts": studio.drafts.compactMap { encode($0) }, "today": studio.today]
        out["active"] = studio.active.flatMap { encode($0) }
        // The race the app's own race page opens on, for the page that has no plan in hand yet.
        out["race"] = studio.active.flatMap { studio.shownRace($0)?.id }
        out["profile"] = encode(studio.profile)
        out["lastError"] = studio.lastError
        let limits = host.limits
        out["limits"] = ["stop": limits.stop, "holdWeights": limits.holdWeights, "noMaxStrength": limits.noMaxStrength,
                         "clearance": limits.clearance]
        return object(out)
    }

    /// A JSON object built by hand (Codable parts already encoded with `encode`).
    static func object(_ value: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return error("encode")
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The guidance's limits for a plan (`PlanSafety.limits`), as the iPhone's Training tab passes them to every page.
    static func limits(_ host: Host) -> PlanLimits { host.limits }

    // MARK: JSON

    /// A Codable value as a JSON object or array, for nesting in an answer.
    static func encode<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// A Codable value read from an argument Kotlin passed back (an object or a JSON string).
    static func decode<T: Decodable>(_ type: T.Type, _ raw: Any?) -> T? {
        guard let raw else { return nil }
        let data: Data?
        if let text = raw as? String { data = text.data(using: .utf8) }
        else { data = try? JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed]) }
        return data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func plan(_ args: [String: Any], key: String = "plan") -> StudioPlan? { decode(StudioPlan.self, args[key]) }

    static func error(_ code: String) -> String { CoreRead.json(["error": code]) }

    static func studio(reader: StoreReader, args: [String: Any]) async -> (StudioController, Host) {
        let settings = CoreGoalEnergy.settings(args)
        let age = (args["age"] as? NSNumber)?.intValue ?? 0
        // The same device on a reopened store (a restore, a reanalysis) is a new store: the cached controller would
        // otherwise keep writing through the old reader.
        if let controller, let host, controllerDevice == reader.activeDeviceId, host.reader.store === reader.store {
            host.update(settings: settings, age: age)
            return (controller, host)
        }
        let made = StudioController()
        let h = Host(reader: reader, settings: settings, age: age)
        controller = made
        host = h
        controllerDevice = reader.activeDeviceId
        return (made, h)
    }

    /// The Android side of `StudioRepository`: the core's reader and the coach's data host, which already answers the
    /// workout, strength, journal and series reads exactly as the coach and the goal screens see them.
    @MainActor
    final class Host: StudioRepository {
        let reader: StoreReader
        private(set) var settings: CoreGoals.Settings
        private(set) var age: Int
        private var data: CoreCoachData?
        /// The training guidance as last read. Kept when a write drops `data`, so the limits never fall back to "no
        /// limits" between a write and the next read.
        private var guidance: TrainingGuidanceReader.Snapshot?
        /// Set when the plan's rows changed, so the Android shell plans its session reminders again.
        var remindersChanged = false

        init(reader: StoreReader, settings: CoreGoals.Settings, age: Int) {
            self.reader = reader
            self.settings = settings
            self.age = age
        }

        /// Takes the host settings Kotlin sent with this op. The data host is read again only when they changed (a sync
        /// moves `lastSync`, so new data is read after one), not on every op.
        func update(settings: CoreGoals.Settings, age: Int) {
            let changed = String(reflecting: settings) != String(reflecting: self.settings) || age != self.age
            self.settings = settings
            self.age = age
            if changed { data = nil }
        }

        /// The coach's data host, loaded once per call that needs it.
        private func loaded() async -> CoreCoachData {
            if let data { return data }
            let made = CoreCoachData(reader: reader, settings: settings)
            await made.load()
            data = made
            guidance = made.trainingGuidance
            return made
        }

        func studioStore() async -> WhoopStore? { reader.store }
        func studioExercises() async -> [TrainingExercise] { await loaded().nativeTrainingExercises() }
        func studioCardioLaneDailyLoads() async -> [TrainingLoadEngine.DailyLoad] { await loaded().cardioDailyLoads }
        func studioLatestWeightKg() async -> Double? {
            await loaded().weightSeries(days: GoalMeasure.weightWindowDays).last?.value
        }
        func studioRefreshGuidance() async {
            _ = try? await StudioPlanSync.refresh(store: reader.store, today: StoreReader.localDayKey(Date()))
            data = nil
            _ = await loaded()
        }
        func studioSaveManualWorkout(_ row: WorkoutRow) async {
            _ = try? await reader.store.upsertWorkouts([row], deviceId: reader.activeDeviceId)
            data = nil
        }
        func studioRecordSessionRPE(_ rpe: Double, startTs: Int, sport: String, ratedAtTs: Int) async {
            _ = await SessionRPEEntry.record(store: reader.store, rpe: rpe, startTs: startTs, sport: sport,
                                             sessionId: nil, ratedAtTs: ratedAtTs)
        }
        func studioJournalEntries(days: Int) async -> [JournalEntry] { await loaded().journalEntries(days: days) }
        func studioStoreReader(_ store: WhoopStore) -> StoreReader { reader }
        func studioWorkoutRows(days: Int) async -> [WorkoutRow] { await loaded().workoutRows(days: days) }
        func studioDailyMetrics(fromDay: String, toDay: String) async -> [DailyMetric] {
            await reader.unionDailyMetrics(from: fromDay, to: toDay)
        }
        func studioExploreSeries(key: String, source: String, days: Int) async -> [(day: String, value: Double)] {
            await loaded().exploreSeries(key: key, source: source, days: days)
        }
        func studioStrengthHistory(days: Int) async -> ResolvedStrengthHistory {
            await loaded().resolvedStrengthHistory(days: days)
        }
        var studioLowEnergy: Bool { guidance?.lowEnergy == true }
        /// The guidance's limits (`PlanSafety.limits`), as the iPhone's Training tab reads them. Unknown before a load.
        var limits: PlanLimits { PlanSafety.limits(guidance?.safety ?? TrainingSafety.Constraints()) }
        /// Today's morning advice (`TrainingGuidanceReader.Snapshot.advice`), for the living plan's offers.
        var advice: MorningAdviceReading? { guidance?.advice }
        /// Reads the guidance once, so `limits` and `studioLowEnergy` answer from it.
        func loadGuidance() async { _ = await loaded() }
        var studioProfileAge: Int { age }
        var studioHeightCm: Double? { settings.energyProfile?.heightCm }
        /// The safety answers Kotlin sends with the guidance's inputs, as `CoreTrainingGuidance` reads them.
        var studioSafety: TrainingSafety.Settings {
            let guidance = settings.guidanceArgsJSON?.data(using: .utf8)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return TrainingSafety.Settings.decode(guidance?["safety"] as? String)
        }
        func studioTrainingPlace() async -> (lat: Double, lon: Double)? {
            let now = Int(Date().timeIntervalSince1970)
            let lines = (try? await reader.store.workoutRoutePolylines(from: now - 365 * 86_400, to: now)) ?? [:]
            for (_, line) in lines.sorted(by: { $0.key.startTs > $1.key.startTs }) {
                if let first = RouteMatch.decode(line)?.first { return (first.lat, first.lon) }
            }
            return nil
        }
        func studioAdoptWeightTarget(_ kg: Double) async {
            let current = await studioLatestWeightKg()
            await CoreGoalHost.with(reader.store) {
                WeightTrackerPreparation.adoptStudioTarget(kg, currentKg: current, goals: CoachGoalStore.shared)
            }
        }
        func studioRemindersChanged() async { remindersChanged = true }

        // HealthspanSeriesReading, as the AgeLess page reads it.
        func healthspanSeries(key: String, days: Int?) async -> [(day: String, value: Double)] {
            await CoreAgeLess.Reader(reader: reader, now: Date()).healthspanSeries(key: key, days: days)
        }
        func healthspanSeries(keys: [String], days: Int?) async -> [String: [(day: String, value: Double)]] {
            await CoreAgeLess.Reader(reader: reader, now: Date()).healthspanSeries(keys: keys, days: days)
        }
    }
}

/// The catalogue's words for Kotlin (`l10n.format`): each item's key read from the loaded language table and filled
/// with its values the way `String(localized:)` fills them, so an Android screen shows a text exactly as the iPhone
/// does without a second translation. A key the table lacks is the English source, as on the iPhone.
enum CoreCatalogText {
    static func run(_ args: [String: Any]) -> String {
        let items = args["items"] as? [[String: Any]] ?? []
        let texts = items.map { item -> String in
            let key = item["key"] as? String ?? ""
            let values: [AndroidLocalizedString.Argument] = (item["args"] as? [[String: Any]] ?? []).map { a in
                if let i = a["i"] as? NSNumber { return .int(i.int64Value) }
                if let d = a["d"] as? NSNumber { return .double(d.doubleValue) }
                return .text(a["s"] as? String ?? "")
            }
            let format = CoreLocalization.translation(key, values) ?? key
            return values.isEmpty ? format : CoreLocalization.format(format, values)
        }
        return CoreRead.json(["texts": texts])
    }
}
