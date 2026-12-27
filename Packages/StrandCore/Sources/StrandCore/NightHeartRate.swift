import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

/// The heart rate around one night, for the night on the Sleep page: how it ran in the half hour before falling
/// asleep against the wearer's usual, and how far it sat lower asleep than in the waking hours before.
///
/// Both analyses were built and unused (`PreSleepHeartRateFeedback`, `SleepHeartRateContrast`); this is the one
/// place that chooses their windows and reads their inputs, so both phones show the same figures (review
/// 2026-12-17). Neither result names a cause, a category or a risk: one night cannot establish an association, and
/// the engines' own contracts forbid a label. A side is nil whenever its data fall short, and the screen then shows
/// nothing for it rather than a guess.
public enum NightHeartRate {
    /// The night on screen: its local wake day ("yyyy-MM-dd") and its onset and wake, unix seconds.
    public struct Window: Equatable, Sendable {
        public let day: String
        public let onset: Int
        public let wake: Int
        public init(day: String, onset: Int, wake: Int) { self.day = day; self.onset = onset; self.wake = wake }
    }

    /// The half hour before sleep against the wearer's usual half hour before sleep.
    public struct PreSleep: Equatable, Sendable {
        public let meanBpm: Int
        public let usualBpm: Int
        /// This night minus the usual, rounded.
        public let deltaBpm: Int
        /// The prior nights the usual stands on.
        public let nights: Int
        /// True while the usual is usable but not yet settled (`Baselines` not trusted).
        public let provisional: Bool
        public init(meanBpm: Int, usualBpm: Int, deltaBpm: Int, nights: Int, provisional: Bool) {
            self.meanBpm = meanBpm; self.usualBpm = usualBpm; self.deltaBpm = deltaBpm
            self.nights = nights; self.provisional = provisional
        }
    }

    /// Asleep against the waking hours before the night.
    public struct Dip: Equatable, Sendable {
        public let asleepBpm: Int
        public let awakeBpm: Int
        /// How much lower asleep than awake, in percent of the awake mean; negative when asleep ran higher.
        public let percentLower: Int
        /// The hours of waking heart rate the comparison stands on (5-minute steps with data).
        public let awakeHours: Double
        public init(asleepBpm: Int, awakeBpm: Int, percentLower: Int, awakeHours: Double) {
            self.asleepBpm = asleepBpm; self.awakeBpm = awakeBpm; self.percentLower = percentLower
            self.awakeHours = awakeHours
        }
    }

    public struct Reading: Equatable, Sendable {
        public let preSleep: PreSleep?
        public let dip: Dip?
        public var isEmpty: Bool { preSleep == nil && dip == nil }
        public init(preSleep: PreSleep?, dip: Dip?) { self.preSleep = preSleep; self.dip = dip }
    }

    /// The waking hours compared with the night: the twelve hours before onset, cut at the previous night's wake.
    public static let awakeWindowSeconds = 12 * 3_600
    /// The fixed grid `SleepHeartRateContrast` asks for: one 5-minute step, its mean or nothing.
    public static let stepSeconds = 300
    /// How many earlier nights the usual pre-sleep heart rate is read from.
    public static let historyNights = 28
    /// How far back the earlier nights are looked for.
    public static let historyLookbackDays = 42

    // MARK: Pure parts

    /// The night's fixed 5-minute grid over `[from, to)`: each step's mean, nil where the store holds none.
    /// `buckets` start on multiples of `stepSeconds`, as `WhoopStore.hrBuckets` groups them.
    public static func grid(_ buckets: [HRBucket], from: Int, to: Int) -> [Double?] {
        guard to > from else { return [] }
        let byStart = Dictionary(buckets.map { ($0.ts, $0.bpm) }, uniquingKeysWith: { first, _ in first })
        var out: [Double?] = []
        var t = (from / stepSeconds) * stepSeconds
        if t < from { t += stepSeconds }
        while t + stepSeconds <= to {
            out.append(byStart[t])
            t += stepSeconds
        }
        return out
    }

    /// The awake window before `night`: twelve hours, never reaching back past the previous night's wake.
    public static func awakeWindow(night: Window, previousWake: Int?) -> (from: Int, to: Int) {
        let floor = night.onset - awakeWindowSeconds
        return (max(floor, previousWake ?? floor), night.onset)
    }

    /// The dip from the night's 5-minute steps, nil when either side has too few steps with data.
    public static func dip(buckets: [HRBucket], night: Window, previousWake: Int?) -> Dip? {
        let awake = awakeWindow(night: night, previousWake: previousWake)
        let awakeGrid = grid(buckets, from: awake.from, to: awake.to)
        let asleepGrid = grid(buckets, from: night.onset, to: night.wake)
        guard let r = SleepHeartRateContrast.evaluate(wakeHR: awakeGrid, primarySleepHR: asleepGrid) else { return nil }
        return Dip(asleepBpm: Int(r.sleepMeanBpm.rounded()), awakeBpm: Int(r.wakeMeanBpm.rounded()),
                   percentLower: Int(r.sleepReductionPercent.rounded()),
                   awakeHours: Double(r.wakeValidSamples * stepSeconds) / 3_600)
    }

    /// One night's own pre-sleep mean, by the engine's own window and sample floor; nil below the floor.
    public static func preSleepMean(night: Window, hr: [HRSample]) -> Double? {
        PreSleepHeartRateFeedback.evaluate(enabled: true, sessions: [session(night)], hr: hr, history: [],
                                           journalEntries: [], day: night.day).observation?.meanBpm
    }

    /// The pre-sleep reading for `night` against the earlier nights' means, nil unless the engine finds the night
    /// covered and the usual usable.
    public static func preSleep(night: Window, hr: [HRSample],
                                history: [PreSleepHeartRateFeedback.HistoricalReading]) -> PreSleep? {
        let f = PreSleepHeartRateFeedback.evaluate(enabled: true, sessions: [session(night)], hr: hr, history: history,
                                                   journalEntries: [], day: night.day)
        guard f.eligibility == .eligible, let o = f.observation, let c = f.comparison else { return nil }
        return PreSleep(meanBpm: Int(o.meanBpm.rounded()), usualBpm: Int(c.baselineBpm.rounded()),
                        deltaBpm: Int(c.deltaBpm.rounded()), nights: c.baselineNights,
                        provisional: f.uncertainty.contains(.provisionalBaseline))
    }

    private static func session(_ night: Window) -> SleepSession {
        SleepSession(start: night.onset, end: night.wake, efficiency: 0, stages: [], restingHR: nil, avgHRV: nil)
    }

    /// A local calendar day key ("yyyy-MM-dd") for a unix time.
    static func dayKey(_ ts: Int, calendar: Calendar) -> String {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Read

    /// Reads both sides for the night from `onset` to `wake`. The earlier nights are the store's own main nights
    /// (`SleepNight.main`, as the Sleep page draws them), so the usual stands on the nights the wearer sees.
    public static func read(reader: StoreReader, onset: Int, wake: Int,
                            calendar: Calendar = .current) async -> Reading {
        guard wake > onset else { return Reading(preSleep: nil, dip: nil) }
        let offset = calendar.timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(onset)))
        let night = Window(day: dayKey(wake, calendar: calendar), onset: onset, wake: wake)
        let now = Int(Date().timeIntervalSince1970)
        let habitual = await reader.habitualMidsleepSec(from: now - 4_000 * 86_400, to: now + 86_400, offsetSec: offset)
        let sessions = await reader.allSleepSessions(from: onset - historyLookbackDays * 86_400, to: onset)
        let earlier: [Window] = SleepNight.days(sessions, calendar: calendar).compactMap { day in
            guard let main = SleepNight.main(day, offsetSec: offset, habitualMidsleepSec: habitual),
                  main.wake <= onset, main.wake > main.onset else { return nil }
            return Window(day: dayKey(main.wake, calendar: calendar), onset: main.onset, wake: main.wake)
        }
        .sorted { $0.onset < $1.onset }
        .filter { $0.day < night.day }
        let previousWake = earlier.last?.wake

        let window = PreSleepHeartRateFeedback.defaultPreSleepWindowSeconds
        var history: [PreSleepHeartRateFeedback.HistoricalReading] = []
        for prior in earlier.suffix(historyNights) {
            let hr = await reader.hrSamples(from: prior.onset - window, to: prior.onset)
            if let mean = preSleepMean(night: prior, hr: hr) {
                history.append(.init(day: prior.day, meanBpm: mean))
            }
        }
        let hr = await reader.hrSamples(from: onset - window, to: onset)
        let preSleep = preSleep(night: night, hr: hr, history: history)

        let awake = awakeWindow(night: night, previousWake: previousWake)
        let buckets = await reader.hrBuckets(from: awake.from, to: wake, bucketSeconds: stepSeconds)
        return Reading(preSleep: preSleep, dip: dip(buckets: buckets, night: night, previousWake: previousWake))
    }
}
