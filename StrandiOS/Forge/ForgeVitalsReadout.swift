#if os(iOS)
import SwiftUI
import Combine
import StrandAnalytics
import StrandCore
import WhoopStore

/// The nightly vitals as every Forge screen shows them: Today's tiles, the Health tab's tiles and head, and the
/// bands on the heart page. One resolve per data refresh, logical day and unit choice, shared, so the screens
/// cannot hold different values, days or verdicts for the same night.
///
/// The values and their verdicts are `BodyVitalSigns.readings`, the resolver the Health tiles always read. On
/// top of it the snapshot carries the one logical day everything is read against, the newest stored day per
/// vital (so a blank tile can say when it last had a reading) and each vital's usual band (`VitalReadout`).
@MainActor
final class ForgeVitalsReadout: ObservableObject {
    static let shared = ForgeVitalsReadout()

    /// What a screen shows the vitals against: the loaded store, the logical day and the reader's units. A screen
    /// keys its resolve on this and treats a snapshot with an equal key as current, so a data refresh, which does
    /// not change the key, keeps the last snapshot on screen while the readout builds the next (`follow`) instead
    /// of putting every vital tile back to loading.
    struct Key: Hashable {
        /// A snapshot built before the store's first refresh holds no rows, so it is never current once loaded.
        let loaded: Bool
        let todayKey: String
        let unitSystem: String
        let temperature: String
        let skinTemp: String
    }

    /// Everything a resolve depends on: the key plus the source rows. `refreshSeq` stands for the rows: the
    /// Repository assigns `vitalRows` only in the publish that bumps it; `dayCount` covers previews, which set
    /// `days` alone.
    struct Revision: Hashable {
        let key: Key
        let refreshSeq: Int
        let dayCount: Int
    }

    /// Immutable once built; the readings' closures are pure number formatters, so handing a snapshot to the
    /// screens that wait on the same resolve shares nothing mutable.
    struct Snapshot: @unchecked Sendable {
        let revision: Revision
        var key: Key { revision.key }
        /// The logical day every line under the vitals is read against: the snapshot's one clock.
        var todayKey: String { key.todayKey }
        let readings: [BodyVitalReading]
        /// The newest stored day per reading key, including days past the carry window.
        let lastDay: [String: String]
        /// Each shown vital's usual band, by reading key. Missing where it could not be placed.
        let bands: [String: VitalReadout.UsualBand]

        func reading(_ key: String) -> BodyVitalReading? { readings.first { $0.key == key } }

        /// Which night a vital's value belongs to. A blank vital is stale when its newest stored night lies past
        /// the carry window, and has none otherwise (for example a night refused for an over-count).
        func recency(_ key: String) -> VitalReadout.Recency {
            if let r = reading(key), r.value != nil {
                return VitalReadout.recency(day: r.day, todayKey: todayKey)
            }
            let last = VitalReadout.recency(day: lastDay[key], todayKey: todayKey)
            if case .stale = last { return last }
            return .none
        }

        /// Count personal verdicts when there are any. Population ranges still have their own tile caption.
        var headline: VitalReadout.Headline {
            let scored = readings.filter { $0.value != nil }.map(\.banding)
            let personal = scored.filter { $0.basis == .personal && $0.band != .noData }
            return VitalReadout.headline(personal.isEmpty ? scored : personal)
        }

        /// The newest day any counted vital was measured, for a head with nothing current to count.
        var newestLastDay: String? {
            Self.bandedKeys.compactMap { lastDay[$0] }.max()
        }

        /// The vitals the head and the bands speak about, in the order the Health tab shows them.
        static let bandedKeys = ["hrv", "rhr", "spo2", "resp", "skin"]
    }

    @Published private(set) var snapshot: Snapshot?
    private var inflight: (revision: Revision, task: Task<Snapshot, Never>)?
    /// The repository whose refreshes the readout follows once a screen has asked (`follow`).
    private weak var followedRepo: Repository?
    private var following: AnyCancellable?

    /// The key for `now` and the reader's current unit choices.
    func key(repo: Repository, now: Date) -> Key {
        let defaults = UserDefaults.standard
        return Key(loaded: repo.loaded, todayKey: BodyVitalSigns.logicalDayKey(now),
                   unitSystem: defaults.string(forKey: UnitPrefs.systemKey) ?? "",
                   temperature: defaults.string(forKey: UnitPrefs.temperatureKey) ?? "",
                   skinTemp: defaults.string(forKey: UnitPrefs.skinTempDisplayKey) ?? "")
    }

    /// Counts the resolves that started a build, so only the latest one stores its snapshot.
    private var generation = 0

    private func revision(repo: Repository, now: Date) -> Revision {
        Revision(key: key(repo: repo, now: now), refreshSeq: repo.refreshSeq, dayCount: repo.days.count)
    }

    /// The snapshot for `now`, resolved at most once per revision however many screens ask at the same moment.
    @discardableResult
    func resolve(repo: Repository, now: Date = Date()) async -> Snapshot {
        follow(repo)
        let revision = self.revision(repo: repo, now: now)
        if let snapshot, snapshot.revision == revision { return snapshot }
        if let inflight, inflight.revision == revision { return await inflight.task.value }
        let task = Task { await Self.build(repo: repo, revision: revision, now: now) }
        inflight = (revision, task)
        generation &+= 1
        let started = generation
        let built = await task.value
        if inflight?.revision == revision { inflight = nil }
        // A slower resolve for an older revision never replaces a newer one: the build runs detached, so an older
        // one can finish last. Only the latest resolve started may store its result.
        if snapshot == nil || started == generation { snapshot = built }
        return built
    }

    /// Builds the next snapshot after each data refresh by itself, since the screens' key does not change with one:
    /// the last snapshot stays on screen until the new one replaces it. `@Published` sends before the value is
    /// stored, so the resolve runs on the next turn of the main actor, once the refresh has landed.
    private func follow(_ repo: Repository) {
        guard followedRepo !== repo else { return }
        followedRepo = repo
        following = repo.$refreshSeq.removeDuplicates()
            .combineLatest(repo.$days.map(\.count).removeDuplicates())
            .dropFirst()
            .sink { [weak self, weak repo] _ in
                Task { @MainActor in
                    guard let self, let repo else { return }
                    await self.resolve(repo: repo)
                }
            }
    }

    private static func build(repo: Repository, revision: Revision, now: Date) async -> Snapshot {
        // The flags the shipped Health tiles read, so an over-counted night is captioned identically, and the
        // strap's own nightly blood-oxygen estimate.
        let overCount = await repo.exploreSeries(key: "hrv_rr_overcount", source: "my-whoop", days: 14)
        let candidates = await repo.exploreSeries(key: "spo2_candidate", source: "my-whoop", days: 30)
        let overCountByDay = Dictionary(overCount.map { ($0.day, $0.value) }, uniquingKeysWith: { a, _ in a })
        let candidateByDay = Dictionary(candidates.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        let rows = repo.vitalMetricRows
        // The readings, bands and history walk every vital row of every day: off the main thread.
        return await Task.detached(priority: .userInitiated) {
            compute(rows: rows, revision: revision, now: now, candidateByDay: candidateByDay,
                    overCountByDay: overCountByDay)
        }.value
    }

    nonisolated private static func compute(rows: [SourcedDailyMetric], revision: Revision, now: Date,
                                            candidateByDay: [String: Double],
                                            overCountByDay: [String: Double]) -> Snapshot {
        let key = revision.key
        let system = UnitSystem(rawValue: key.unitSystem) ?? .metric
        let readings = BodyVitalSigns.readings(
            sourceRows: rows,
            temperatureUnit: UnitPrefs.resolveTemperature(system: system, override: key.temperature),
            now: now,
            spo2CandidateByDay: candidateByDay,
            hrvOverCountByDay: overCountByDay,
            skinTempPreferred: SkinTempDisplay.Kind(rawValue: key.skinTemp) ?? .absolute)
        var lastDay = lastDays(rows)
        if let newest = candidateByDay.keys.max(), newest > (lastDay["spo2"] ?? "") { lastDay["spo2"] = newest }
        var bands: [String: VitalReadout.UsualBand] = [:]
        for r in readings {
            if let band = usualBand(r, rows: rows) { bands[r.key] = band }
        }
        return Snapshot(revision: revision, readings: readings, lastDay: lastDay, bands: bands)
    }

    // MARK: - The newest stored day per vital

    nonisolated private static func lastDays(_ rows: [SourcedDailyMetric]) -> [String: String] {
        var out: [String: String] = [:]
        func note(_ key: String, _ day: String, _ has: Bool) {
            guard has, day > (out[key] ?? "") else { return }
            out[key] = day
        }
        for row in rows {
            let m = row.metric
            note("hrv", m.day, m.avgHrv != nil)
            note("rhr", m.day, m.restingHr != nil)
            note("resp", m.day, m.respRateBpm != nil)
            note("spo2", m.day, m.spo2Pct != nil)
            // Skin temperature has no Apple Health stand-in (`BodyVitalSigns`), so an Apple row does not count.
            note("skin", m.day, row.source != .appleHealth && (m.skinTempC != nil || m.skinTempDevC != nil))
        }
        return out
    }

    // MARK: - The usual band behind each verdict

    /// The usual band for a shown reading, from the nights before it, in the source order `BodyVitalSigns`
    /// resolves (import, then computed, then Apple Health). The band is kept only when its verdict equals the
    /// reading's own: a band that disagreed with the tile's "In your range" would be a second answer to one
    /// question, so a vital whose history cannot be rebuilt exactly shows its value without a band.
    nonisolated private static func usualBand(_ r: BodyVitalReading, rows: [SourcedDailyMetric]) -> VitalReadout.UsualBand? {
        guard let value = r.value, let day = r.day else { return nil }
        let series: [(day: String, value: Double)]
        switch r.key {
        case "hrv": series = points(rows) { $0.avgHrv }
        case "rhr": series = points(rows) { $0.restingHr.map(Double.init) }
        case "resp": series = points(rows) { $0.respRateBpm }
        case "spo2": series = []
        case "skin":
            let absPoints = points(rows, skin: true) { $0.skinTempC }
            // The series the tile is showing: the absolute column when that night's absolute is the figure.
            let fromAbsolute = absPoints.last(where: { $0.day == day })?.value == value
            series = fromAbsolute ? absPoints : points(rows, skin: true) { $0.skinTempDevC }
        default:
            return nil
        }
        guard let band = VitalReadout.usualBand(key: r.key, value: value, history: history(before: day, series)) else { return nil }
        return band.result == r.banding ? band : nil
    }

    nonisolated private static func points(_ rows: [SourcedDailyMetric], skin: Bool = false,
                               _ value: (DailyMetric) -> Double?) -> [(day: String, value: Double)] {
        let order: [DailyMetricSource] = skin ? [.whoopImport, .noopComputed, .localCache]
                                              : [.whoopImport, .noopComputed, .appleHealth, .localCache]
        var byDay: [String: Double] = [:]
        for source in order {
            for row in rows where row.source == source {
                guard byDay[row.metric.day] == nil, let v = value(row.metric) else { continue }
                byDay[row.metric.day] = v
            }
        }
        return byDay.map { (day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }

    nonisolated private static func history(before day: String, _ points: [(day: String, value: Double)]) -> [Double?] {
        VitalBands.calendarSeries(points.filter { $0.day < day }.map { ($0.day, Optional($0.value)) })
    }

    // MARK: - Words

    /// The reading key of a Today measure, for the measures that are nightly vitals.
    static func readingKey(forMeasure key: String) -> String? {
        switch key {
        case "hrv": return "hrv"
        case "rhr": return "rhr"
        case "spo2": return "spo2"
        case "resp_rate": return "resp"
        case "skin_temp": return "skin"
        default: return nil
        }
    }

    /// A day key as a short date in the reader's language: day and month, the year only when it is not this one.
    static func dayText(_ day: String, todayKey: String) -> String? {
        guard let date = WeightSeries.date(forDay: day) else { return nil }
        let locale = AppLanguage.activeLocale
        if day.prefix(4) == todayKey.prefix(4) {
            return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
    }

    /// The quiet line under a vital that is not from last night: "from 3 Dec" under an older value still shown,
    /// "Last reading 28 Nov" under a blank one. Nil for last night and for a vital never measured.
    /// With `lastKnown` (the stored figure past the carry window) a blank one reads "Last 55 ms · 28 Nov".
    static func recencyLine(_ recency: VitalReadout.Recency, todayKey: String, lastKnown: String? = nil) -> String? {
        switch recency {
        case .earlier(let day):
            return dayText(day, todayKey: todayKey).map { String(localized: "from \($0)") }
        case .stale(let day):
            guard let text = dayText(day, todayKey: todayKey) else { return nil }
            if let lastKnown { return String(localized: "Last \(lastKnown) · \(text)") }
            return String(localized: "Last reading \(text)")
        case .lastNight, .none:
            return nil
        }
    }

    /// The sentence over the vitals and the quiet line under it. One function, read by the Health tab and the
    /// heart page, so the two heads cannot word the same state differently.
    static func head(_ snapshot: Snapshot?, recalculating: Bool) -> (title: String, detail: String?) {
        // A snapshot built before the store's first refresh holds no rows; it knows as little as none at all.
        guard let snapshot, snapshot.key.loaded else { return (String(localized: "Reading your vitals…"), nil) }
        switch snapshot.headline {
        case .nothingScored:
            if recalculating {
                return (String(localized: "Your vitals are being recalculated"),
                        String(localized: "They come back as soon as the update finishes."))
            }
            if let last = snapshot.newestLastDay, let text = dayText(last, todayKey: snapshot.todayKey) {
                return (String(localized: "No readings in the last week"),
                        String(localized: "Last reading \(text). Wear the strap overnight to fill these in."))
            }
            return (String(localized: "No readings yet"),
                    String(localized: "They appear after your first night with the strap."))
        case .noUsualYet:
            return (String(localized: "Not enough nights yet to know your usual range"),
                    recalculating ? String(localized: "Recalculating, so figures may still change.") : nil)
        case .counted(let inRange, let of):
            return (String(localized: "\(inRange) of \(of) in your usual range"),
                    recalculating ? String(localized: "Recalculating, so figures may still change.") : nil)
        }
    }

    /// The count over the vitals, on the Health tab and on "Your vitals": every vital that has both a figure and a
    /// band, blood oxygen on a typical range included. "All 5" only when all five are and are inside (T2-H23).
    static func title(_ snapshot: Snapshot?, recalculating: Bool) -> String {
        let head = head(snapshot, recalculating: recalculating)
        guard let snapshot, snapshot.key.loaded else { return head.title }
        let banded = Snapshot.bandedKeys.compactMap { key in
            snapshot.reading(key)?.value == nil ? nil : snapshot.bands[key]
        }
        guard !banded.isEmpty else { return head.title }
        let inside = banded.filter(\.isInside).count
        if banded.count == Snapshot.bandedKeys.count && inside == banded.count {
            return String(localized: "All 5 in your usual range")
        }
        return String(localized: "\(inside) of \(banded.count) in your usual range")
    }

    /// Whether an update is recalculating stored analysis right now (the state the Today banner follows).
    static func isRecalculating(_ engine: IntelligenceEngine) -> Bool {
        AnalysisUpdateBanner.kind(of: engine.analysisMaintenancePhase) == .running
    }
}
#endif
