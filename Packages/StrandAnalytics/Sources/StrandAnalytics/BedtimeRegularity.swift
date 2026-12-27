import Foundation

// BedtimeRegularity.swift — how far each night's sleep onset lay from the wearer's usual onset, and the
// longest run of nights that stayed close to it.
//
// Pure and database-free. It reads stored sleep sessions (start and end only), never raw samples:
//   1. `onsets` picks one main night per wake day with the rule the Sleep page and the daily totals use
//      (`SleepStageTotals.bridgedNightGroups` + `mainNightIndex`), so a night split by a short wake starts at its
//      first fragment and a nap never stands in for the night. Spans shorter than
//      `UsualSleepWindow.minimumNightSeconds` are not nights.
//   2. `summary` takes the usual onset as the median clock time of the newest `usualNights` nights, on the clock
//      face (`UsualSleepWindow.clockMedian`), so onsets either side of midnight (23:50 and 00:10) average to
//      midnight rather than to noon. Each night's offset is the shorter way round the clock from that usual.
//   3. A night is steady within ±`steadyBandMin` minutes. The steady stretch counts consecutive calendar
//      nights; a night without a record ends it, since nothing says that night was steady.
//
// Local time comes from one fixed `offsetSec`, as `SleepTimingConsistency` takes it, so a daylight-saving
// change shifts the nights on the other side of it by an hour.

public enum BedtimeRegularity {

    /// Minutes either side of the usual onset that still count as steady.
    public static let steadyBandMin = 30
    /// Nights the usual onset is the median of.
    public static let usualNights = 14
    /// Fewer nights than this give no usual onset.
    public static let minimumNights = 5

    /// One night's onset, keyed by the local day it ended on.
    public struct Onset: Equatable, Sendable {
        public let day: String
        public let onsetTs: Int
        public init(day: String, onsetTs: Int) { self.day = day; self.onsetTs = onsetTs }
    }

    /// One night against the usual onset.
    public struct Night: Equatable, Sendable {
        public let day: String
        /// Local minutes after midnight the night began.
        public let onsetMinute: Int
        /// Signed minutes from the usual onset, the short way round the clock: positive later, negative earlier.
        public let offsetMin: Int
        public var isSteady: Bool { abs(offsetMin) <= BedtimeRegularity.steadyBandMin }
    }

    public struct Summary: Equatable, Sendable {
        /// Local minutes after midnight.
        public let usualOnsetMinute: Int
        /// Nights inside the span, oldest first.
        public let nights: [Night]
        /// The longest run of consecutive calendar nights in the span that were all steady.
        public let longestSteadyStretch: Int
        /// Steady nights in the span.
        public let steadyNights: Int
    }

    /// One main night from falling asleep to waking, keyed by the local day it ended on.
    public struct MainNight: Equatable, Sendable {
        public let day: String
        public let onsetTs: Int
        public let wakeTs: Int
        public init(day: String, onsetTs: Int, wakeTs: Int) { self.day = day; self.onsetTs = onsetTs; self.wakeTs = wakeTs }
    }

    /// One main-night onset per wake day from stored sessions, oldest first (see `mainNights`).
    public static func onsets(sessions: [SleepTimingConsistency.Interval], offsetSec: Int,
                              dayOf: (Int) -> String) -> [Onset] {
        mainNights(sessions: sessions, offsetSec: offsetSec, dayOf: dayOf).map { Onset(day: $0.day, onsetTs: $0.onsetTs) }
    }

    /// One main night per wake day from stored sessions, oldest first.
    /// - Parameters:
    ///   - sessions: sleep blocks (effective start, end), in any order.
    ///   - offsetSec: seconds east of UTC, for the overnight band the bridge reads.
    ///   - dayOf: the local day key an instant falls on.
    public static func mainNights(sessions: [SleepTimingConsistency.Interval], offsetSec: Int,
                                  dayOf: (Int) -> String) -> [MainNight] {
        let valid = sessions.filter { $0.end > $0.start }
        let blocks = valid.map { SleepStageTotals.NightBlock(start: $0.start, end: $0.end) }
        var spansByDay: [String: [SleepStageTotals.NightBlock]] = [:]
        for group in SleepStageTotals.bridgedNightGroups(blocks, offsetSec: offsetSec) {
            let span = SleepStageTotals.NightBlock(start: group.indices.map { valid[$0].start }.min() ?? 0,
                                                   end: group.indices.map { valid[$0].end }.max() ?? 0)
            guard span.durationS >= UsualSleepWindow.minimumNightSeconds else { continue }
            spansByDay[dayOf(span.end), default: []].append(span)
        }
        var out: [MainNight] = []
        for (day, spans) in spansByDay {
            if let i = SleepStageTotals.mainNightIndex(spans, offsetSec: offsetSec) {
                out.append(MainNight(day: day, onsetTs: spans[i].start, wakeTs: spans[i].end))
            }
        }
        return out.sorted { $0.day < $1.day }
    }

    /// The span of `spanNights` calendar nights ending on `endDay` against the usual onset, or nil while
    /// fewer than `minimumNights` nights up to `endDay` are recorded.
    public static func summary(onsets: [Onset], endDay: String, spanNights: Int, offsetSec: Int) -> Summary? {
        var byDay: [String: Int] = [:]
        for o in onsets where o.day <= endDay { byDay[o.day] = o.onsetTs }
        let days = byDay.keys.sorted()
        let recent = days.suffix(usualNights)
        guard recent.count >= minimumNights else { return nil }
        let usual = UsualSleepWindow.clockMedian(recent.compactMap { byDay[$0] }.map { localMinute($0, offsetSec: offsetSec) })

        let startDay = HealthspanWindow.dayKey(endDay, plus: -(max(spanNights, 1) - 1))
        var nights: [Night] = []
        var longest = 0, run = 0
        var previousDay: String?
        for day in days where day >= startDay {
            guard let ts = byDay[day] else { continue }
            let minute = localMinute(ts, offsetSec: offsetSec)
            let night = Night(day: day, onsetMinute: minute, offsetMin: circularOffset(minute, from: usual))
            nights.append(night)
            let follows = previousDay.map { HealthspanWindow.dayKey($0, plus: 1) == day } ?? false
            run = night.isSteady ? (follows ? run + 1 : 1) : 0
            longest = max(longest, run)
            previousDay = day
        }
        return Summary(usualOnsetMinute: usual, nights: nights, longestSteadyStretch: longest,
                       steadyNights: nights.filter(\.isSteady).count)
    }

    /// Signed minutes from `usual` to `minute` the short way round a 24-hour clock, in -720 ..< 720.
    public static func circularOffset(_ minute: Int, from usual: Int) -> Int {
        let d = ((minute - usual) % 1_440 + 1_440) % 1_440
        return d >= 720 ? d - 1_440 : d
    }

    static func localMinute(_ ts: Int, offsetSec: Int) -> Int {
        (((ts + offsetSec) % 86_400) + 86_400) % 86_400 / 60
    }
}
