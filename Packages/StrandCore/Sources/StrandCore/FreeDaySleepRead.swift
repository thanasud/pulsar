import Foundation
import StrandAnalytics
import WhoopStore

/// The stored nights behind "On free days you sleep later" (`FreeDaySleep`), shaped once for both phones: the main
/// night of each day by the Sleep page's own rule and clock times in the wearer's zone, with the offset each instant
/// had, so a clock change inside the span moves nothing.
public enum FreeDaySleepRead {
    public static func summary(sessions: [CachedSleepSession], freeWeekdays: Set<Int>, now: Date = Date(),
                               timeZone: TimeZone = .current) -> FreeDaySleep.Summary {
        func offset(_ ts: Int) -> Int { timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(ts))) }
        func day(_ ts: Int) -> String { AnalyticsEngine.dayString(ts, offsetSec: offset(ts)) }
        let nowTs = Int(now.timeIntervalSince1970)
        let first = nowTs - (FreeDaySleep.spanDays + 2) * 86_400
        let nights = BedtimeRegularity.mainNights(
            sessions: sessions.filter { $0.endTs >= first }
                .map { SleepTimingConsistency.Interval(start: $0.effectiveStartTs, end: $0.endTs) },
            offsetSec: offset(nowTs), dayOf: day)
        return FreeDaySleep.summary(nights: nights, endDay: day(nowTs), freeWeekdays: freeWeekdays) { ts in
            let s = (ts + offset(ts)) % 86_400
            return (s + 86_400) % 86_400 / 60
        }
    }
}
