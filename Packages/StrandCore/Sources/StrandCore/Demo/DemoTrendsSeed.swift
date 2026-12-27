// i18n: data (demo rows only; no text a screen shows comes from here)
import Foundation
import StrandAnalytics
import WhoopStore

/// What a year on the wrist leaves in a history, for the demo accounts: a change of strap, five days without one, a
/// stretch of being ill with the figures it came with, and a move to another time zone. Without them the Trends page of
/// a demo shows no event and no gap. The journal's own answers for the same days are `JournalDemoSeed`'s.
///
/// `lived` is applied to the rows before a demo account writes them; `seed` adds the strap and the move. Both belong to
/// the write of a new demo account into an EMPTY store and are never called on one that holds days. Synthetic.
/// Analysis migration required: no.
public enum DemoTrendsSeed {
    /// The days `JournalDemoSeed` answers as sick, counted back from today.
    static let sickDaysAgo = 36...39
    static let gapDaysAgo = 52...56
    static let strapChangeDaysAgo = 74
    /// The first of the three days `JournalDemoSeed` answers as travelling.
    static let timeZoneMoveDaysAgo = 21
    static let previousStrapId = "whoop-demo-previous"

    private static func days(_ back: ClosedRange<Int>, _ today: String) -> Set<String> {
        Set(back.map { WeeklyDigestEngine.addDays(today, -$0) })
    }

    /// False on the days the strap was off.
    public static func worn(_ day: String, today: String) -> Bool { !days(gapDaysAgo, today).contains(day) }

    /// The account's days without the gap and with the ill ones as ill days read: Recovery and heart rate variability
    /// down, resting pulse, breathing and skin temperature up, hardly any Strain.
    public static func lived(_ daily: [DailyMetric], today: String) -> [DailyMetric] {
        let sick = days(sickDaysAgo, today)
        return daily.filter { worn($0.day, today: today) }.map { d in
            guard sick.contains(d.day) else { return d }
            func part(_ v: Double?, _ f: Double) -> Double? { v.map { ($0 * f * 10).rounded() / 10 } }
            func plus(_ v: Double?, _ x: Double) -> Double? { v.map { (($0 + x) * 100).rounded() / 100 } }
            return DailyMetric(day: d.day, totalSleepMin: d.totalSleepMin, efficiency: d.efficiency, deepMin: d.deepMin,
                               remMin: d.remMin, lightMin: d.lightMin, disturbances: d.disturbances,
                               restingHr: d.restingHr.map { $0 + 8 }, avgHrv: part(d.avgHrv, 0.65),
                               recovery: part(d.recovery, 0.4), strain: part(d.strain, 0.35), exerciseCount: d.exerciseCount,
                               spo2Pct: d.spo2Pct, skinTempDevC: plus(d.skinTempDevC, 0.7), respRateBpm: plus(d.respRateBpm, 1.6),
                               skinTempC: plus(d.skinTempC, 0.7))
        }
    }

    /// The nightly figures the strap is behind; a weigh-in or a weekly score has nothing to do with one night.
    private static let nightly: Set<String> = ["sleep_performance", "sleep_consistency", "sleep_need_min", "sleep_debt_min",
                                               "stress", "rhr_primary_session"]

    /// The series without the nights the strap was off.
    public static func lived(_ series: [MetricPoint], today: String) -> [MetricPoint] {
        series.filter { worn($0.day, today: today) || !nightly.contains($0.key) }
    }

    /// The nights without those of the gap, by the day they ended on.
    public static func lived(_ nights: [CachedSleepSession], today: String) -> [CachedSleepSession] {
        nights.filter { worn(StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))), today: today) }
    }

    /// An earlier strap, the current one paired `strapChangeDaysAgo` days ago, and the move the phone noticed.
    public static func seed(store: WhoopStore, now: Date = Date(), timeZone: TimeZone = .current) async {
        let nowTs = Int(now.timeIntervalSince1970), current = JournalDemoSeed.deviceId
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let capabilities: Set<Metric> = [.hr, .hrv, .spo2, .skinTemp, .steps, .sleep, .strainLoad]
        try? registry.add(PairedDevice(id: previousStrapId, brand: "WHOOP", model: "WHOOP 4.0", sourceKind: .liveBLE,
                                       capabilities: capabilities, status: .archived, addedAt: nowTs - 200 * 86_400,
                                       lastSeenAt: nowTs - strapChangeDaysAgo * 86_400))
        try? registry.add(PairedDevice(id: current, brand: "WHOOP", model: "WHOOP 5.0", sourceKind: .liveBLE,
                                       capabilities: capabilities, status: .active,
                                       addedAt: nowTs - strapChangeDaysAgo * 86_400, lastSeenAt: nowTs - 600))
        let offset = timeZone.secondsFromGMT(for: now) / 60
        let before = offset + 360 <= 840 ? offset + 360 : offset - 360
        let book = JetLagBook(store: store)
        var clock = await book.state()
        clock.settledOffsetMinutes = offset
        clock.body = JetLag.Body(offsetMinutes: before, usualOffsetMinutes: before,
                                 usualUntil: nowTs - timeZoneMoveDaysAgo * 86_400,
                                 day: WeeklyDigestEngine.addDays(StoreReader.localDayKey(now), -timeZoneMoveDaysAgo))
        await book.save(clock)
    }
}
