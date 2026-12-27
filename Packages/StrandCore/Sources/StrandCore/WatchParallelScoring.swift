import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

/// Scores the Apple Watch's own days into its own computed rows (`apple-watch-noop`), beside whatever
/// device the main pass scores, so a wearer of both can compare the two (Lab switch "Score the watch
/// alongside", `Tools/device_agreement.py`), and so a strap wearer's watch-only days keep a value of
/// their own (owner decision 2026-12-09: history carries on across a device change).
///
/// Deliberately LEAN rather than a second full `DailyAnalysis` pass: the full pass also detects workouts,
/// learns the step calibration, refreshes the energy model, writes suggestions and heals edited nights,
/// all of which belong to the main device and must not run twice. This scores each day with the SAME
/// `AnalyticsEngine.analyzeDay`, the SAME provided-night path (#804), the SAME Charge baselines
/// (`ChargeBaselines`, own nights only, so the watch's SDNN never meets a strap's RMSSD) and the SAME
/// recovery recompute, and writes the daily row, the nights and the Rest score.
public enum WatchParallelScoring {
    public static let ownerId = HealthPlatformDevice.appleWatch
    public static let computedId = HealthPlatformDevice.appleWatch + "-noop"
    /// The metric-series key Rest is stored under, the same one the main pass writes.
    public static let restKey = "sleep_performance"

    public struct Summary: Equatable, Sendable {
        public let scoredDays: [String]
        public let skippedDays: [String]
    }

    /// Score the last `days` local days (today included) from the watch's stored streams.
    @MainActor
    public static func run(store: WhoopStore, profile: UserProfile, days: Int, now: Date = Date(),
                           hrvEpoch: Double = 0, recoveryEpoch: Double = 0) async -> Summary {
        let nowTs = Int(now.timeIntervalSince1970)
        let calendar = Calendar.current
        let nowLocalMidnight = Int(calendar.startOfDay(for: now).timeIntervalSince1970)
        let tzNow = TimeZone.current.secondsFromGMT(for: now)
        let (midsleep, nights) = await DailyAnalysis.computeHabitualSleep(
            store: store, importedId: ownerId, computedId: computedId,
            windowStart: nowLocalMidnight - days * 86_400 - StreamReadCap.lookbackSeconds,
            windowEnd: nowTs, finishedBefore: nowLocalMidnight, offsetSec: tzNow,
            nightsLookbackDays: AnalyticsEngine.Rest.needWindowDays)
        var own = ((try? await store.dailyMetrics(deviceId: computedId, from: "0000-01-01", to: "9999-12-31")) ?? [])
            .sorted { $0.day < $1.day }

        var scored: [String] = [], skipped: [String] = []
        var rows: [DailyMetric] = [], sessions: [CachedSleepSession] = [], points: [MetricPoint] = []
        for back in stride(from: max(0, days - 1), through: 0, by: -1) {
            let (dayStart, dayOffset) = DailyAnalysis.localDay(daysBefore: back, nowLocalMidnight: nowLocalMidnight,
                                                               nowOffset: tzNow)
            let day = AnalyticsEngine.dayString(dayStart, offsetSec: dayOffset)
            let from = dayStart - StreamReadCap.lookbackSeconds
            let to = DailyAnalysis.sleepReadWindowEnd(dayStart: dayStart, nowLocalMidnight: nowLocalMidnight, now: nowTs)
            let hr = (try? await store.hrSamples(deviceId: ownerId, from: from, to: to, limit: Int.max)) ?? []
            guard hr.count >= DailyAnalysis.minHrSamples else { skipped.append(day); continue }
            let respRows = (try? await store.respSamples(deviceId: ownerId, from: from, to: to, limit: Int.max)) ?? []
            let skin = (try? await store.skinTempSamples(deviceId: ownerId, from: from, to: to, limit: Int.max)) ?? []
            let stored = (try? await store.sleepSessions(deviceId: ownerId, from: from, to: to, limit: 4000)) ?? []
            let provided = stored.compactMap { AnalyticsEngine.sleepSession(fromProvided: $0) }
            let dayHr = hr.filter { $0.ts >= dayStart && $0.ts < dayStart + 86_400 }
            let restInputs = AnalyticsEngine.Rest.inputs(forDay: day, nights: nights, age: Int(profile.age))
            let baselines = chargeBaselines(day: day, own: own, hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch)

            let effortActivity = await WatchEffortActivity.read(store: store, owner: ownerId, from: dayStart,
                                                                 to: dayStart + 86_400)
            let res = AnalyticsEngine.analyzeDay(
                day: day, hr: hr,
                vendorResp: OuraRespScale.forVendorRate(respRows, deviceId: ownerId),
                dayHr: dayHr,
                effortActivity: effortActivity,
                skinTemp: skin, skinTempFamily: .whoop5,
                skinTempWornToleranceSec: HealthStreamMapping.wornToleranceSec,
                profile: profile, baselines: baselines,
                tzOffsetSeconds: dayOffset,
                sleepNeedHours: restInputs.needHours, sleepConsistency: restInputs.consistency,
                habitualMidsleepSec: midsleep,
                providedSleep: provided)
            let daily = DailyAnalysis.recomputeRecoveryDaily(res.daily, nightlySkinTempC: res.daily.skinTempC,
                                                             baselines: baselines, restInputs: restInputs)
            rows.append(daily)
            sessions += res.cachedSleep
            if let rest = res.restScore { points.append(MetricPoint(day: day, key: restKey, value: rest)) }
            // Later days in this run fold this night into their baseline, as the main pass does.
            own.removeAll { $0.day == day }
            own.append(daily)
            own.sort { $0.day < $1.day }
            scored.append(day)
        }
        if !rows.isEmpty { _ = try? await store.upsertDailyMetrics(rows, deviceId: computedId) }
        if !sessions.isEmpty { _ = try? await store.upsertSleepSessions(sessions, deviceId: computedId) }
        if !points.isEmpty { _ = try? await store.upsertMetricSeries(points, deviceId: computedId) }
        return Summary(scoredDays: scored, skippedDays: skipped)
    }

    /// The Charge baselines for `day` from the watch's OWN earlier nights: HRV, resting HR and respiration
    /// through `ChargeBaselines.resolve`, skin temperature through the same history fold the main pass uses.
    static func chargeBaselines(day: String, own: [DailyMetric], hrvEpoch: Double,
                                recoveryEpoch: Double) -> AnalyticsEngine.ProfileBaselines {
        let resolved = ChargeBaselines.resolve(imported: [], own: own, scoredDay: day,
                                               hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch)
        let anchor = ChargeBaselines.anchorDay(forScoredDay: day) ?? ""
        let skinCfg = ChargeBaselines.skinTempCfg
        let skinHistory = ChargeBaselines.history(imported: [], own: own.map { (day: $0.day, value: $0.skinTempC) },
                                                  anchorDay: anchor, cfg: skinCfg, baselineEpoch: recoveryEpoch)
        let skinFold = Baselines.foldHistory(skinHistory.values, dayKeys: skinHistory.dayKeys, cfg: skinCfg,
                                             baselineEpoch: recoveryEpoch)
        return AnalyticsEngine.ProfileBaselines(hrv: resolved.hrv, restingHR: resolved.restingHR,
                                                resp: resolved.resp.usable ? resolved.resp : nil,
                                                skinTemp: skinFold.usable ? skinFold : nil)
    }
}
