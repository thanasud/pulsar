import Foundation
import StrandAnalytics
import WhoopStore

/// Whether last night is missing, read from the store (`MissingNightRule`, messages page plan B1): the sleep blocks of
/// the last two weeks and the usual wake time of the one sleep window. One read for both phones (Apple:
/// `AppModel.checkMissingNight`, Android: the core op `messages.nightCheck`).
public enum MissingNightRead {
    /// The finding and, when the strap's own data shows it, why the night is missing.
    public struct Result: Equatable, Sendable {
        public let finding: MissingNightRule.Finding
        public let reason: MissingNightRule.Reason?
    }

    public static func check(reader: StoreReader, now: Int = Int(Date().timeIntervalSince1970),
                             window: SleepWindow, calendar: Calendar = .current) async -> Result? {
        let nights = await EnergyModelRefresh.sleepIntervals(reader: reader, from: now - MissingNightRule.lookback - 86_400,
                                                             to: now)
        guard let finding = MissingNightRule.evaluate(nights: nights, now: now, wakeMinute: window.wakeMinute,
                                                      calendar: calendar) else { return nil }
        // After days apart the strap hands over its oldest data first: the nights may be on their way right now.
        if let times = await TodayStateLine.strapTimes(store: reader.store, deviceId: reader.activeDeviceId),
           StrapSyncHealth.isCatchingUp(lastHistoryTs: times.history, lastArrivalTs: times.arrived, nowTs: now) { return nil }
        return Result(finding: finding, reason: await reason(reader: reader, now: now, window: window, calendar: calendar))
    }

    /// Why last night holds no sleep, from what the strap handed over for it. Motion rows only ever come from the
    /// strap's stored history, which it hands over oldest first, so the newest one says how far the history has
    /// arrived; a live heart rate from this morning would not.
    static func reason(reader: StoreReader, now: Int, window: SleepWindow, calendar: Calendar) async -> MissingNightRule.Reason? {
        let night = MissingNightRule.lastNight(now: now, bedtimeMinute: window.bedtimeMinute,
                                               wakeMinute: window.wakeMinute, calendar: calendar)
        var arrivedUntil = 0
        for id in reader.rawPhysiologyReadIds {
            let motion = try? await reader.store.gravityFingerprint(deviceId: id, from: night.start, to: now)
            arrivedUntil = max(arrivedUntil, motion?.maxTs ?? 0)
        }
        guard arrivedUntil > night.start else { return nil }
        let bucket = MissingNightRule.coverageBucket
        let covered = await reader.hrBuckets(from: night.start, to: min(night.end, arrivedUntil), bucketSeconds: bucket).count
        let off = await EnergyModelRefresh.offWristIntervals(reader: reader, from: night.start, to: now)
        return MissingNightRule.reason(night: night, arrivedUntil: arrivedUntil, coveredSeconds: covered * bucket, offWrist: off)
    }
}
