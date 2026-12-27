import Foundation
import StrandAnalytics
import WhoopStore

/// One of the four nutrition fields every intake source carries, so a read can name the field it wants
/// without naming a lane.
enum NutritionField: CaseIterable {
    case calories, protein, carbs, fat

    init?(key: String) {
        switch key {
        case NutritionReads.caloriesKey: self = .calories
        case NutritionReads.proteinKey: self = .protein
        case NutritionReads.carbsKey: self = .carbs
        case NutritionReads.fatKey: self = .fat
        default: return nil
        }
    }

    func value(in day: NutritionDay?) -> Double? {
        switch self {
        case .calories: return day?.calories
        case .protein: return day?.proteinG
        case .carbs: return day?.carbsG
        case .fat: return day?.fatG
        }
    }
}

extension StoreReader {
    /// The same Explore precedence on every platform: the daily column, then computed series, then
    /// imported series. The active strap wins within each layer. Explicitly suppressed sleep days stay hidden.
    public func exploreSeries(key: String, source: String, from: String, to: String,
                              dailyRows: [DailyMetric], suppressedSleepWakeDays: Set<String>) async
        -> [(day: String, value: Double)] {
        // Nutrition is RESOLVED, never read from one lane. Four sources carry the same four fields
        // (Apple Health, Health Connect, a CSV import, the food log, a typed correction) and
        // `NutritionReads` is where their order is decided, field by field, never summed. Reading the
        // catalogue's source alone is how the demo account's seven logged days stood on the Food page and
        // read as no data at all on the Today tile and on the measure's own page, on both phones
        // (2026-11-19): the same fact, answered twice, differently. The source argument is immaterial here
        // by design, because for these keys there is one answer per day and this is where it is given.
        if let field = NutritionField(key: key) {
            // Only the field this measure IS: the precedence is decided per field, so the answer for this
            // one is the same whether the other three were read or not, and the catalogue sweep asks for
            // each of the four separately.
            let resolved = await NutritionReads.nutritionByDay(store: store, from: from, to: to,
                                                               fields: [key])
            return resolved.keys.sorted().compactMap { day in
                field.value(in: resolved[day]).map { (day: day, value: $0) }
            }
        }
        guard source == "my-whoop" else {
            return Self.oneSkinTempScale(key: key, await series(key: key, source: source, from: from, to: to, suppressedSleepWakeDays: suppressedSleepWakeDays))
        }
        let store = self.store

        // day → value, lowest-priority source first; higher-priority sources overwrite per day so a
        // real import always wins over the computed strap value.
        // The zone minutes NOOP counts itself stand lowest, so an imported day keeps the import's figure.
        var byDay = await countedZoneMinutes(for: key, from: from, to: to)

        // Layer 3 (lowest): merged daily column for keys that have one. `self.days` is the published
        // imported ∪ computed daily cache (parameter `days` is the lookback window, not this).
        // A Rest rebuilt from a daily row uses that night's stored traits (AI-34), never a fixed 8 h need.
        let traits = key == "sleep_performance" ? await restTraits(from: from, to: to) : .empty
        for d in dailyRows where byDay[d.day] == nil {
            if let v = MetricResolver.dailyColumn(key: key, day: d, restInputs: traits.inputs(forDay: d.day)) {
                byDay[d.day] = v
            }
        }
        // Layer 2: computed metricSeries (covers sleep_performance, which has no daily column). UNION the
        // active strap's computed sibling + the canonical computed sibling (canonical first so the active
        // strap's value, applied last, wins per day).
        for id in computedReadIds.reversed() {
            for p in (try? await store.metricSeries(deviceId: id, key: key, from: from, to: to)) ?? [] { byDay[p.day] = p.value }
        }
        // Rest as Today's ring builds it (`TodaySnapshot.restValue`): the day's row stands over the stored point, which
        // follows a corrected night only with the next pass. A night without traits of its own keeps the point it was
        // scored with. Only an imported figure goes above both.
        if key == "sleep_performance" {
            for d in dailyRows where d.day >= from && d.day <= to && traits.hasOwnTraits(d.day) {
                if let v = MetricResolver.dailyColumn(key: key, day: d, restInputs: traits.inputs(forDay: d.day)) { byDay[d.day] = v }
            }
        }
        // Layer 1 (highest): the imported export's metricSeries. UNION active strap + canonical (canonical
        // first so the active strap's value wins per day).
        for id in importedReadIds.reversed() {
            for p in (try? await store.metricSeries(deviceId: id, key: key, from: from, to: to)) ?? [] { byDay[p.day] = p.value }
        }

        let suppressed = MetricResolver.isSleepDayMetricKey(key) ? suppressedSleepWakeDays : Set<String>()
        let visible = byDay.filter { !suppressed.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { (day: $0.key, value: $0.value) }
        return Self.oneSkinTempScale(key: key, visible)
    }

    /// Several Explore series in one store read, each exactly what `exploreSeries(key:…)` answers for it: the
    /// same layers in the same order (daily column, computed, imported; the active strap wins within each), the
    /// same suppressed sleep days and the same skin-temperature scale. Keys with a read of their own (nutrition,
    /// Rest with its stored traits, the zone minutes, any source other than the strap's) are answered one by one. AgeLess reads its
    /// 34 weekly series this way instead of in 34 queries per id.
    public func exploreSeries(keys: [String], source: String, from: String, to: String,
                              dailyRows: [DailyMetric], suppressedSleepWakeDays: Set<String>) async
        -> [String: [(day: String, value: Double)]] {
        var out: [String: [(day: String, value: Double)]] = [:]
        var plain: [String] = []
        for key in keys where out[key] == nil && !plain.contains(key) {
            if source != "my-whoop" || NutritionField(key: key) != nil || key == "sleep_performance"
                || !HeartZoneMinutes.countedKeys(for: key).isEmpty {
                out[key] = await exploreSeries(key: key, source: source, from: from, to: to, dailyRows: dailyRows,
                                               suppressedSleepWakeDays: suppressedSleepWakeDays)
            } else {
                plain.append(key)
            }
        }
        guard !plain.isEmpty else { return out }
        // Lowest priority first, as the single read applies them: computed (canonical, then the active strap's),
        // then imported (canonical, then the active strap's).
        let order = Array(computedReadIds.reversed()) + Array(importedReadIds.reversed())
        let rows = (try? await store.metricSeries(deviceIds: order, keys: plain, from: from, to: to)) ?? [:]
        let wanted = Set(plain)
        var byKey: [String: [String: Double]] = [:]
        for key in plain {
            var byDay: [String: Double] = [:]
            for d in dailyRows where byDay[d.day] == nil {
                if let v = MetricResolver.dailyColumn(key: key, day: d, restInputs: RestTraitLookup.empty.inputs(forDay: d.day)) {
                    byDay[d.day] = v
                }
            }
            byKey[key] = byDay
        }
        for id in order {
            for p in rows[id] ?? [] where wanted.contains(p.key) { byKey[p.key, default: [:]][p.day] = p.value }
        }
        for key in plain {
            let suppressed = MetricResolver.isSleepDayMetricKey(key) ? suppressedSleepWakeDays : Set<String>()
            let visible = (byKey[key] ?? [:]).filter { !suppressed.contains($0.key) }
                .sorted { $0.key < $1.key }
                .map { (day: $0.key, value: $0.value) }
            out[key] = Self.oneSkinTempScale(key: key, visible)
        }
        return out
    }

    private static func oneSkinTempScale(
        key: String,
        _ series: [(day: String, value: Double)]
    ) -> [(day: String, value: Double)] {
        guard key == "skin_temp",
              let keep = SkinTempDisplay.dominantKind(valuesAscendingByDay: series.map(\.value))
        else { return series }
        return series.filter { SkinTempDisplay.kind(of: $0.value) == keep }
    }
}
