import Foundation
import StrandAnalytics
import WhoopStore

// One past day of a score page ("Why was Tuesday so low?"), read from the store for both phones: the iPhone's
// `ForgeScoreDayPage` and Android's op `scoreDay.read`. Everything on it was known on that day. The Charge drivers are
// judged against the nights BEFORE the day (`ChargeBaselines`, the rule the day was scored by), a usual value is the
// mean of the days up to it, and the chart ends on it, so nothing recorded later can change what the page says.
// Only `nextDay` looks ahead, for the arrow. Analysis migration required: no (read on demand, nothing stored).

extension ChargeBaselines {
    /// A manual recalibration as it stood on `day`: one made after that day had not happened yet, so the nights
    /// before it still counted then. On the day itself and later it applies as it does everywhere.
    ///
    /// Only the last recalibration is stored, so a day between two of them reads the nights before the first one too.
    public static func epoch(_ epoch: Double, asKnownOn day: String, timeZone: TimeZone = .current) -> Double {
        guard epoch > 0 else { return 0 }
        let offset = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: epoch))
        return AnalyticsEngine.dayString(Int(epoch), offsetSec: offset) > day ? 0 : epoch
    }
}

/// What moved a Charge, and how sure that is: the one composition every breakdown reads (the iPhone's
/// `ChargeBreakdownWiring`, the past day here), so the same night never gets two explanations.
public enum ChargeReading {
    /// Nil when the night cannot be scored honestly: no heart rate variability or resting heart rate, or a baseline
    /// that is still learning. `restScore` is the night's Rest on 0 to 100.
    public static func breakdown(row: DailyMetric, baselines: ChargeBaselines.Resolved, restScore: Double?)
        -> (drivers: [ChargeDriver], confidence: ScoreConfidence)? {
        guard let hrv = row.avgHrv, let rhr = row.restingHr, baselines.hrv.usable else { return nil }
        let drivers = RecoveryScorer.chargeDrivers(
            hrv: hrv, rhr: Double(rhr), resp: row.respRateBpm,
            hrvBaseline: baselines.hrv,
            rhrBaseline: baselines.restingHR.usable ? baselines.restingHR : nil,
            respBaseline: baselines.resp.usable ? baselines.resp : nil,
            sleepPerf: restScore.map { $0 / 100 },
            skinTempDev: row.skinTempDevC)
        return (drivers, ScoreConfidence.charge(recovery: row.recovery, hrvBaseline: baselines.hrv))
    }
}

public struct ScoreDay: Sendable {
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable { case charge, effort, rest }

    /// Why a day has no figure.
    public enum Missing: String, Sendable {
        /// No reading of any kind.
        case nothing
        /// Readings, but no night (Charge and Rest) or no heart rate through the day (Effort).
        case notMeasured
        /// A night, but the usual values were still being learned.
        case learning
        /// A night that was measured and never got a Charge.
        case notScored
    }

    /// One share of the night behind Rest, on 0 to 100, with the wearer's usual.
    public struct Factor: Equatable, Sendable {
        public enum Kind: String, Sendable { case need, efficiency, steadiness, restorative }
        public let kind: Kind
        public let value: Double
        public let usual: Double?
        /// Which way it moved Rest: two points either way count as usual, as on last night's page.
        public var direction: Int {
            guard let usual else { return 0 }
            return value - usual >= 2 ? 1 : value - usual <= -2 ? -1 : 0
        }
    }

    public struct Night: Equatable, Sendable {
        public let asleepMin: Double
        public let onsetTs: Int
        public let wakeTs: Int
    }

    public struct Point: Equatable, Sendable {
        public let day: String
        public let value: Double
        /// Effort only: the range that day's Charge allowed, on the stored axis.
        public let target: ClosedRange<Double>?
    }

    public let kind: Kind
    public let day: String
    public let score: Double?
    /// Nil when there is a score.
    public let missing: Missing?
    /// The night's Rest, which is also the Charge driver "Sleep quality".
    public let rest: Double?
    /// The day's stored row and the thirty days before it, for a driver's usual range.
    public let row: DailyMetric?
    public let before: [DailyMetric]
    public let baselines: ChargeBaselines.Resolved?
    public let drivers: [ChargeDriver]
    public let confidence: ScoreConfidence?
    /// Effort: what the day's own Charge allowed, on the stored axis.
    public let target: ClosedRange<Double>?
    public let night: Night?
    public let factors: [Factor]
    /// The fourteen scored days up to this one, oldest first.
    public let chart: [Point]

    /// What a driver was measured at, by the driver's label; nil for one with no figure on `row`.
    public static func figure(_ label: String, _ row: DailyMetric) -> Double? {
        switch label {
        case "Heart rate variability": return row.avgHrv
        case "Resting heart rate": return row.restingHr.map(Double.init)
        case "Respiratory rate": return row.respRateBpm
        case "Skin temperature": return row.skinTempDevC
        default: return nil
        }
    }
}

/// Which days the arrows and the calendar of a score page reach.
public struct ScoreDayNavigation: Equatable, Sendable {
    public let today: String
    /// The first day with any reading, nil with an empty store.
    public let firstDay: String?
    /// The nearest earlier day that has this score; days without one are passed over.
    public let previousDay: String?
    /// The nearest later day that has it, else today; nil on today itself.
    public let nextDay: String?

    /// - Parameter scored: every day that has this score, in any order.
    public init(day: String, today: String, scored: [String], firstDay: String?) {
        self.today = today
        self.firstDay = firstDay
        previousDay = scored.filter { $0 < min(day, today) }.max()
        nextDay = day >= today ? nil : scored.filter { $0 > day && $0 < today }.min() ?? today
    }
}

public enum ScoreDayRead {
    /// The days a usual value is the mean of: what the score pages hold of today (`Repository.refresh`).
    public static let windowDays = 120
    /// The nights before a driver's usual range is read from (`DriverUsualRange`).
    public static let usualRangeNights = 30
    public static let chartDays = 14

    /// The arrows and the calendar around `day`, from the stored rows of every day.
    public static func navigation(reader: StoreReader, kind: ScoreDay.Kind, day: String?, now: Date = Date()) async
        -> ScoreDayNavigation {
        let today = LogicalDay.key(now)
        let rows = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: "2000-01-01", to: today),
                                          computed: await reader.unionComputedDailyMetrics(from: "2000-01-01", to: today))
        let scored = rows.filter { row in
            switch kind {
            case .charge: return row.recovery != nil
            case .effort: return row.strain != nil
            case .rest: return (row.totalSleepMin ?? 0) > 0
            }
        }
        return ScoreDayNavigation(day: day ?? today, today: today, scored: scored.map(\.day), firstDay: rows.first?.day)
    }

    /// - Parameters:
    ///   - hrvEpoch, recoveryEpoch: the manual recalibrations (epoch seconds, 0 for none); nil reads this device's.
    ///   - suppressedWakeDays: days whose night the wearer deleted.
    public static func read(reader: StoreReader, kind: ScoreDay.Kind, day: String,
                            hrvEpoch: Double? = nil, recoveryEpoch: Double? = nil,
                            suppressedWakeDays: Set<String> = [], timeZone: TimeZone = .current) async -> ScoreDay {
        let from = HealthspanWindow.dayKey(day, plus: -(windowDays - 1))
        let days = await reader.dailyRows(from: from, to: day).map {
            suppressedWakeDays.contains($0.day) ? $0.clearingSleepFields() : $0
        }
        let row = days.last { $0.day == day }
        let traits = await reader.restTraits(from: from, to: day)
        let rests = await reader.exploreSeries(key: "sleep_performance", source: MetricResolver.whoopSource,
                                               from: from, to: day, dailyRows: days,
                                               suppressedSleepWakeDays: suppressedWakeDays)
        let importedRest = suppressedWakeDays.contains(day) ? nil
            : await reader.unionMetricSeries(key: "sleep_performance", from: day, to: day).last?.value
        // The rule Today pages back with (`TodaySnapshot`): the imported figure, the rebuilt one, the stored one.
        let rest = TodaySnapshot.restValue(day: day, days: days, importedPct: importedRest, restTraits: traits)
            ?? rests.last(where: { $0.day == day })?.value

        var score: Double?, target: ClosedRange<Double>?, chart: [ScoreDay.Point] = []
        var baselines: ChargeBaselines.Resolved?
        var breakdown: (drivers: [ChargeDriver], confidence: ScoreConfidence)?
        var night: ScoreDay.Night?, factors: [ScoreDay.Factor] = []
        func allowed(_ charge: Double?) -> ClosedRange<Double>? {
            EffortTargetBand.forCharge(charge).map(EffortTargetBand.stored)
        }
        switch kind {
        case .charge:
            score = row?.recovery
            chart = days.compactMap { d in d.recovery.map { .init(day: d.day, value: $0, target: nil) } }
            let known = await chargeBaselines(reader: reader, day: day, hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch,
                                              timeZone: timeZone)
            baselines = known
            // Only a Charge that was given is explained.
            if let row, score != nil { breakdown = ChargeReading.breakdown(row: row, baselines: known, restScore: rest) }
        case .effort:
            score = row?.strain
            target = allowed(row?.recovery)
            chart = days.compactMap { d in d.strain.map { .init(day: d.day, value: $0, target: allowed(d.recovery)) } }
        case .rest:
            score = rest
            chart = rests.map { .init(day: $0.day, value: $0.value, target: nil) }
            if let read = await self.night(reader: reader, day: day, timeZone: timeZone), !suppressedWakeDays.contains(day) {
                night = read.night
                factors = await restFactors(reader: reader, day: day, days: days, traits: traits, main: read.main,
                                            sessions: read.sessions, from: from, timeZone: timeZone)
            }
        }
        return ScoreDay(kind: kind, day: day, score: score,
                        missing: score == nil ? missing(kind: kind, row: row, baselines: baselines) : nil,
                        rest: rest, row: row, before: Array(days.filter { $0.day < day }.suffix(usualRangeNights)),
                        baselines: baselines, drivers: breakdown?.drivers ?? [], confidence: breakdown?.confidence,
                        target: target, night: night, factors: factors, chart: Array(chart.suffix(chartDays)))
    }

    /// The baselines `day`'s Charge was scored against, from the stored rows: the nights before it, with the
    /// recalibrations that had been made by then.
    static func chargeBaselines(reader: StoreReader, day: String, hrvEpoch: Double?, recoveryEpoch: Double?,
                                timeZone: TimeZone) async -> ChargeBaselines.Resolved {
        let from = HealthspanWindow.dayKey(day, plus: -ChargeBaselines.windowDays)
        return ChargeBaselines.resolve(
            imported: await reader.unionDailyMetrics(from: from, to: day),
            own: await reader.unionComputedDailyMetrics(from: from, to: day), scoredDay: day,
            hrvEpoch: ChargeBaselines.epoch(hrvEpoch ?? Baselines.hrvBaselineEpoch(), asKnownOn: day, timeZone: timeZone),
            recoveryEpoch: ChargeBaselines.epoch(recoveryEpoch ?? Baselines.recoveryBaselineEpoch(), asKnownOn: day,
                                                 timeZone: timeZone))
    }

    private static func missing(kind: ScoreDay.Kind, row: DailyMetric?, baselines: ChargeBaselines.Resolved?)
        -> ScoreDay.Missing {
        guard let row, row.recovery != nil || row.strain != nil || row.avgHrv != nil || row.restingHr != nil
            || (row.totalSleepMin ?? 0) > 0 || (row.steps ?? 0) > 0 else { return .nothing }
        guard kind == .charge, row.avgHrv != nil else { return .notMeasured }
        return baselines?.hrv.usable == true ? .notScored : .learning
    }

    // MARK: The night behind Rest

    private static func night(reader: StoreReader, day: String, timeZone: TimeZone) async
        -> (night: ScoreDay.Night, main: SleepNight.Main, sessions: [CachedSleepSession])? {
        guard let midnight = StoreReader.localDay(fromKey: day) else { return nil }
        let start = Int(midnight.timeIntervalSince1970), end = start + 26 * 3_600
        func ended(_ s: CachedSleepSession) -> String {
            AnalyticsEngine.dayString(s.endTs, offsetSec: timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(s.endTs))))
        }
        let sessions = await reader.allSleepSessions(from: start - windowDays * 86_400, to: end).filter { ended($0) <= day }
        let offset = timeZone.secondsFromGMT(for: midnight)
        let habitual = await reader.habitualMidsleepSec(from: start - 4_000 * 86_400, to: end, offsetSec: offset)
        guard let main = SleepNight.main(sessions.filter { ended($0) == day }, offsetSec: offset,
                                         habitualMidsleepSec: habitual) else { return nil }
        return (.init(asleepMin: main.minutes.asleep, onsetTs: main.onset, wakeTs: main.wake), main, sessions)
    }

    /// The four shares last night's Rest page names, for this night: hours against the need, efficiency, steadiness of
    /// the bedtime and deep plus REM, each beside its mean over the window. One that has never left zero has no
    /// nights behind it and is left out.
    private static func restFactors(reader: StoreReader, day: String, days: [DailyMetric], traits: RestTraitLookup,
                                    main: SleepNight.Main, sessions: [CachedSleepSession], from: String,
                                    timeZone: TimeZone) async -> [ScoreDay.Factor] {
        func byDay(_ key: String) async -> [String: Double] {
            Dictionary(await reader.unionMetricSeries(key: key, from: from, to: day).map { ($0.day, $0.value) },
                       uniquingKeysWith: { first, _ in first })
        }
        let needs = await byDay("sleep_need_min"), regularity = await byDay("sleep_consistency")
        func factor(_ kind: ScoreDay.Factor.Kind, _ value: Double?, _ usual: [Double]) -> ScoreDay.Factor? {
            guard let value, value.isFinite else { return nil }
            let mean = usual.isEmpty ? nil : usual.reduce(0, +) / Double(usual.count)
            return value == 0 && (mean ?? 0) == 0 ? nil : ScoreDay.Factor(kind: kind, value: value, usual: mean)
        }
        func need(_ d: DailyMetric) -> Double? {
            let need = needs[d.day] ?? traits.needMin(forDay: d.day)
            guard let asleep = d.totalSleepMin, asleep > 0, need > 0 else { return nil }
            return asleep / need * 100
        }
        func restorative(_ d: DailyMetric) -> Double? {
            guard let deep = d.deepMin, let rem = d.remMin, let asleep = d.totalSleepMin, asleep > 0 else { return nil }
            return (deep + rem) / asleep * 100
        }
        let row = days.last { $0.day == day }
        let steady: [Double]
        if regularity[day] != nil {
            steady = days.compactMap { regularity[$0.day] }
        } else {
            steady = bedtimeSteadiness(sessions.sorted { $0.effectiveStartTs < $1.effectiveStartTs }.map { s in
                let offset = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(s.effectiveStartTs)))
                return ((s.effectiveStartTs + offset) % 86_400 + 86_400) % 86_400 / 60
            })
        }
        let efficiency = NightSummaryFacts.efficiencyPct(asleepMin: main.minutes.asleep, inBedMin: main.minutes.total,
                                                         stored: main.efficiency)
        return [
            factor(.need, row.flatMap(need), days.compactMap(need)),
            factor(.efficiency, efficiency, days.compactMap { $0.efficiency.map { $0 <= 1 ? $0 * 100 : $0 } }),
            factor(.steadiness, steady.last, steady),
            factor(.restorative, row.flatMap(restorative), days.compactMap(restorative)),
        ].compactMap { $0 }
    }

    /// The rolling steadiness of bedtimes the Sleep page draws where no stored figure covers the night
    /// (`SleepModel.consistencySeries`): 100 less the spread over two hours, over the fourteen bedtimes up to each.
    /// - Parameter minutes: bedtimes as local minutes after midnight, oldest first.
    static func bedtimeSteadiness(_ minutes: [Int]) -> [Double] {
        let clock = minutes.map { Double($0 < 720 ? $0 + 1_440 : $0) }
        return clock.indices.compactMap { i in
            let window = clock[max(0, i - 13)...i]
            guard window.count >= 3 else { return nil }
            let mean = window.reduce(0, +) / Double(window.count)
            let variance = window.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(window.count)
            return max(0, min(100, 100 * (1 - variance.squareRoot() / 120)))
        }
    }
}

extension StoreReader {
    /// The daily rows as the iPhone's `Repository.days` holds them: imports win a day, the core's own rows fill it, a
    /// hand-edited night's sleep comes from the edit, and an activity file supplies steps a day lacks.
    public func dailyRows(from: String, to: String) async -> [DailyMetric] {
        let start = Int(WeightSeries.date(forDay: from)?.timeIntervalSince1970 ?? 0) - 86_400
        let end = Int(WeightSeries.date(forDay: to)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) + 2 * 86_400
        // Nothing that ends after `to`: a later night has no row here and must not move the ones that have.
        let sessions = await allSleepSessions(from: start, to: end).filter { Self.sleepEndDayKey($0.endTs) <= to }
        let merged = Self.applyingEditedSleepSessions(sessions, to: Self.mergeDaily(
            imported: await unionDailyMetrics(from: from, to: to),
            computed: await unionComputedDailyMetrics(from: from, to: to),
            userEditedDays: Self.userEditedDays(sessions)))
        let activityFile = (try? await store.dailyMetrics(deviceId: ScoreProvenance.activityFileSource,
                                                          from: from, to: to)) ?? []
        return Self.mergeActivityFileSteps(into: merged, activityFile)
    }
}
