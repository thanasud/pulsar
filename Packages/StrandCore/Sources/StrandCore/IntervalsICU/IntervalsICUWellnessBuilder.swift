import Foundation
import StrandImport
import WhoopStore

/// Builds the intervals.icu wellness records for given local days from what Forge has stored, through the same
/// resolvers the screens read, so a sent value is the value the wearer sees.
///
/// Day convention (PLAN.md): the night that ended on the morning of day D belongs to D, which is how Forge keys its
/// nights already (`DailyMetric.day` is the local wake day). Steps, the day's weigh-in and the food diary's
/// kilocalories describe a whole day: they go out for D only once D is over, the following morning, as a partial
/// update of D's record. So the record for `today` never carries them.
///
/// What is left out on purpose:
/// - `hrv` comes only from the strap or an imported WHOOP history, which store RMSSD (`DailyMetric.avgHrv`). Apple
///   Health and Health Connect HRV is SDNN, the resolver's last fallback for the key, and is never sent as `hrv`.
/// - `steps` never takes the strap's motion estimate (`steps_est`): an estimate is not sent as a count.
/// - `avgSleepingHR`: Forge stores no average heart rate over the night, so the field stays empty even when switched
///   on. A later change that stores it fills `DayValues.avgSleepingHR`.
/// - `weight` is a real weigh-in that day (NOOP's own, then Apple Health or Health Connect), never the trend.
public struct IntervalsICUWellnessBuilder: Sendable {
    /// One day's values as Forge holds them, before switches, rounding and the day convention.
    public struct DayValues: Equatable, Sendable {
        public var hrvRMSSD: Double?
        public var restingHR: Double?
        public var asleepMinutes: Double?
        public var sleepScore: Double?
        public var avgSleepingHR: Double?
        public var spO2: Double?
        public var respiration: Double?
        public var weighInKg: Double?
        public var steps: Double?
        public var recovery: Double?
        public var kcalEaten: Double?

        public init(hrvRMSSD: Double? = nil, restingHR: Double? = nil, asleepMinutes: Double? = nil,
                    sleepScore: Double? = nil, avgSleepingHR: Double? = nil, spO2: Double? = nil,
                    respiration: Double? = nil, weighInKg: Double? = nil, steps: Double? = nil,
                    recovery: Double? = nil, kcalEaten: Double? = nil) {
            self.hrvRMSSD = hrvRMSSD; self.restingHR = restingHR; self.asleepMinutes = asleepMinutes
            self.sleepScore = sleepScore; self.avgSleepingHR = avgSleepingHR; self.spO2 = spO2
            self.respiration = respiration; self.weighInKg = weighInKg; self.steps = steps; self.recovery = recovery
            self.kcalEaten = kcalEaten
        }
    }

    public let reader: StoreReader
    /// Wake days whose night the wearer deleted: their sleep values are not sent.
    public var suppressedSleepWakeDays: Set<String>
    public var stepsSource: StepsSource

    public init(reader: StoreReader, suppressedSleepWakeDays: Set<String> = [], stepsSource: StepsSource = .current) {
        self.reader = reader
        self.suppressedSleepWakeDays = suppressedSleepWakeDays
        self.stepsSource = stepsSource
    }

    // MARK: - Records

    /// The records for `days` (any order, duplicates ignored), oldest first, with only the switched-on fields that
    /// have a value. Days with nothing to send are left out.
    public func records(days: [String], today: String, settings: IntervalsICUSettings) async -> [IntervalsICUWellness] {
        let values = await values(days: days)
        let fields = Set(settings.wellnessFieldsOn)
        return Set(days).sorted().compactMap { day in
            let record = Self.record(day: day, today: today, values: values[day] ?? DayValues(), fields: fields)
            return record.isEmpty ? nil : record
        }
    }

    /// The pure half: one day's record from its values, the switches and the day convention. Values are rounded to
    /// what intervals.icu shows, so a re-score that moves a figure in its tenth decimal does not count as a change.
    public static func record(day: String, today: String, values v: DayValues,
                              fields: Set<IntervalsICUWellnessField>) -> IntervalsICUWellness {
        let dayIsOver = day < today
        func on(_ field: IntervalsICUWellnessField) -> Bool {
            fields.contains(field) && (dayIsOver || !field.isWholeDayTotal)
        }
        func inRange(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
            guard let value, value.isFinite, range.contains(value) else { return nil }
            return value
        }
        func rounded(_ value: Double?, _ places: Double) -> Double? {
            value.map { ($0 * places).rounded() / places }
        }
        var record = IntervalsICUWellness(id: day)
        if on(.hrv) { record.hrv = rounded(inRange(v.hrvRMSSD, 1...400), 10) }
        if on(.restingHR) { record.restingHR = inRange(v.restingHR, 20...150).map { Int($0.rounded()) } }
        if on(.sleepSecs) { record.sleepSecs = inRange(v.asleepMinutes, 1...(24 * 60)).map { Int(($0 * 60).rounded()) } }
        if on(.sleepScore) { record.sleepScore = rounded(inRange(v.sleepScore, 0...100), 1) }
        if on(.avgSleepingHR) { record.avgSleepingHR = rounded(inRange(v.avgSleepingHR, 20...200), 1) }
        if on(.spO2) { record.spO2 = rounded(inRange(v.spO2, 50...100), 10) }
        if on(.respiration) { record.respiration = rounded(inRange(v.respiration, 2...60), 10) }
        if on(.weight) { record.weight = rounded(inRange(v.weighInKg, 20...400), 100) }
        if on(.steps) { record.steps = inRange(v.steps, 0...200_000).map { Int($0.rounded()) } }
        if on(.readiness) { record.readiness = rounded(inRange(v.recovery, 0...100), 1) }
        if on(.kcalConsumed) { record.kcalConsumed = inRange(v.kcalEaten, 0...20_000).map { Int($0.rounded()) } }
        return record
    }

    // MARK: - Reading the store

    /// Forge's values for `days`, read through the screens' resolvers.
    public func values(days: [String]) async -> [String: DayValues] {
        guard let from = days.min(), let to = days.max() else { return [:] }
        let wanted = Set(days)
        var out: [String: DayValues] = [:]
        func set(_ points: [(day: String, value: Double)], _ apply: (inout DayValues, Double) -> Void) {
            for point in points where wanted.contains(point.day) {
                var entry = out[point.day] ?? DayValues()
                apply(&entry, point.value)
                out[point.day] = entry
            }
        }

        // RMSSD only: the phone health stores' HRV is SDNN.
        let phoneSources: Set<String> = [MetricResolver.appleHealthSource, MetricResolver.healthConnectSource]
        let hrv = await resolve("hrv", from: from, to: to).points.filter { !phoneSources.contains($0.source) }
        set(hrv.map { (day: $0.day, value: $0.value) }) { $0.hrvRMSSD = $1 }
        set(await resolve("rhr", from: from, to: to).values) { $0.restingHR = $1 }
        set(await resolve("sleep_total_min", from: from, to: to).values) { $0.asleepMinutes = $1 }
        set(await resolve("sleep_performance", from: from, to: to).values) { $0.sleepScore = $1 }
        set(await resolve("spo2", from: from, to: to).values) { $0.spO2 = $1 }
        set(await resolve("resp_rate", from: from, to: to).values) { $0.respiration = $1 }
        set(await resolve("recovery", from: from, to: to).values) { $0.recovery = $1 }

        let steps = await MetricResolver.resolvedSteps(store: reader.store, actualWhoopSource: reader.activeDeviceId,
                                                       from: from, to: to, source: stepsSource)
        set(steps.points.filter { $0.sourceKey != "steps_est" }.map { (day: $0.day, value: $0.value) }) { $0.steps = $1 }

        let weights = await WeightSeries.series(reader: reader, from: from, to: to)
        set(weights.map { (day: $0.day, value: $0.value) }) { $0.weighInKg = $1 }

        let food = await NutritionReads.nutritionByDay(store: reader.store, from: from, to: to,
                                                       fields: [NutritionReads.caloriesKey])
        set(food.values.compactMap { day in day.calories.map { (day: day.day, value: $0) } }) { $0.kcalEaten = $1 }
        return out
    }

    private func resolve(_ key: String, from: String, to: String) async -> MetricSeriesResolution {
        await MetricResolver.resolve(store: reader.store, key: key, preferredSource: MetricResolver.whoopSource,
                                     actualWhoopSource: reader.activeDeviceId, from: from, to: to,
                                     suppressedSleepWakeDays: suppressedSleepWakeDays)
    }

    // MARK: - Days

    /// The local day key of `date`, the way Forge keys its days.
    public static func dayKey(_ date: Date) -> String { StoreReader.localDayKey(date) }

    /// The `count` days ending with `today`, oldest first.
    public static func recentDays(count: Int, today: String) -> [String] {
        // Noon of `today`, read with the fixed calendar the keys are written with, so a daylight-saving night cannot
        // move a step onto the neighbouring day.
        guard count > 0, let midnight = StoreReader.localDay(fromKey: today) else { return [] }
        let anchor = midnight.addingTimeInterval(12 * 3_600)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: anchor).map(StoreReader.localDayKey)
        }
    }
}
