import Foundation
import StrandAnalytics
import WhoopStore

/// The sleep window read from the store (`SleepWindow`): the main nights of the last two weeks and a little more,
/// resolved as of `now`, with the alarm's wake time and the sleep need as the fallback the caller knows. One read for
/// both phones (Apple: `Repository.sleepWindow`, Android: the core op `sleep.window`).
public enum SleepWindowRead {
    public static func current(reader: StoreReader, now: Int = Int(Date().timeIntervalSince1970),
                               alarmWakeMinute: Int? = nil, sleepNeedMinutes: Int? = nil,
                               calendar: Calendar = .current) async -> SleepWindow {
        let from = now - (UsualSleepWindow.nightsConsidered + 2) * 86_400
        let nights = await EnergyModelRefresh.sleepIntervals(reader: reader, from: from, to: now)
        return SleepWindow.resolve(nights: nights, now: now, alarmWakeMinute: alarmWakeMinute,
                                   sleepNeedMinutes: sleepNeedMinutes, calendar: calendar)
    }
}

/// The wake the strap's data confirms for the quiet hours' "end when awake" (`QuietHours.confirmedWake`, PR #124): the
/// main nights (split sleep grouped, naps left out) and the five-minute pulse buckets after the latest one, read from
/// the store. One read for both phones (Apple: `SleepWindowProvider.refresh`, Android: the core op
/// `notify.confirmedWake`).
public enum QuietWakeRead {
    public static func confirmedWake(reader: StoreReader, windowStart: Int, now: Int = Int(Date().timeIntervalSince1970),
                                     offsetSec: Int = TimeZone.current.secondsFromGMT()) async -> Int? {
        guard now - windowStart >= QuietHours.wakeConfirmSeconds else { return nil }
        let sessions = await reader.allSleepSessions(from: windowStart - 86_400, to: now)
        let habitual = await reader.habitualMidsleepSec(from: now - 4000 * 86_400, to: now + 86_400, offsetSec: offsetSec)
        let nights = SleepNight.days(sessions).compactMap { day -> (start: Int, end: Int)? in
            SleepNight.main(day, offsetSec: offsetSec, habitualMidsleepSec: habitual).map { (start: $0.onset, end: $0.wake) }
        }
        guard let latest = nights.max(by: { $0.end < $1.end }), latest.end > windowStart else { return nil }
        let to = min(now, latest.end + 2 * QuietHours.wakeConfirmSeconds)
        let pulse = await reader.hrBuckets(from: latest.end, to: to, bucketSeconds: 300).map { (ts: $0.ts, bpm: Int($0.bpm)) }
        return QuietHours.confirmedWake(windowStart: windowStart, now: now, nights: nights, heartRate: pulse)
    }
}
