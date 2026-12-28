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

    /// When the heart rate settled near its low for the night.
    public struct Settled: Equatable, Sendable {
        /// The start of the 5-minute step it settled in, unix seconds.
        public let at: Int
        /// Minutes after falling asleep.
        public let minutes: Int
        /// The median minutes of the earlier nights, nil below `settledUsualNights`.
        public let usualMinutes: Int?
        /// The earlier nights the usual stands on; 0 without one.
        public let nights: Int
        public init(at: Int, minutes: Int, usualMinutes: Int? = nil, nights: Int = 0) {
            self.at = at; self.minutes = minutes; self.usualMinutes = usualMinutes; self.nights = nights
        }
    }

    public struct Reading: Equatable, Sendable {
        public let preSleep: PreSleep?
        public let dip: Dip?
        /// Read only on request (`read(includesSettled:)`), and left out of `isEmpty`: a host that does not show it
        /// must not draw an empty card for it.
        public let settled: Settled?
        public var isEmpty: Bool { preSleep == nil && dip == nil }
        public init(preSleep: PreSleep?, dip: Dip?, settled: Settled? = nil) {
            self.preSleep = preSleep; self.dip = dip; self.settled = settled
        }
    }

    /// The waking hours compared with the night: the twelve hours before onset, cut at the previous night's wake.
    public static let awakeWindowSeconds = 12 * 3_600
    /// The fixed grid `SleepHeartRateContrast` asks for: one 5-minute step, its mean or nothing.
    public static let stepSeconds = 300
    /// How many earlier nights the usual pre-sleep heart rate is read from.
    public static let historyNights = 28
    /// How far back the earlier nights are looked for.
    public static let historyLookbackDays = 42

    // The numbers behind "settled": first values, not validated on many nights.
    static let settledMinNightSeconds = 3 * 3_600
    static let settledMinCoverage = 0.8
    static let settledLowPercentile = 0.15
    static let settledBandBpm = 3.0
    /// The 30 minutes that must hold near the low, in steps, and how many of them need data or may sit above.
    static let settledRunSteps = 6
    static let settledRunMinData = 5
    static let settledRunMaxAbove = 1
    /// Missing data before the moment that leaves it unknown: too many steps, or a gap of 15 minutes or more
    /// ending less than an hour before it.
    static let settledMaxMissingSteps = 2
    static let settledMaxMissingShare = 0.2
    static let settledGapSteps = 3
    static let settledGapClearSteps = 12
    static let settledUsualNights = 7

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

    /// The first 5-minute step of the night from which the heart rate stayed near its low for half an hour. Nil
    /// when the data cannot say, and for a flat night, which has no such moment to name.
    public static func settled(buckets: [HRBucket], night: Window) -> Settled? {
        guard night.wake - night.onset >= settledMinNightSeconds else { return nil }
        let raw = grid(buckets, from: night.onset, to: night.wake)
        guard Double(raw.compactMap { $0 }.count) >= settledMinCoverage * Double(raw.count) else { return nil }
        let smooth: [Double?] = raw.indices.map { i in
            let near = raw[max(0, i - 1)...min(raw.count - 1, i + 1)].compactMap { $0 }
            return near.count >= 2 ? median(near) : nil
        }
        let sorted = smooth.compactMap { $0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let low = sorted[max(0, Int((settledLowPercentile * Double(sorted.count)).rounded(.up)) - 1)]
        let limit = low + settledBandBpm
        let opening = smooth.prefix(settledRunSteps).compactMap { $0 }
        guard !opening.isEmpty, median(opening) >= limit, raw.count >= settledRunSteps else { return nil }
        guard let first = (0...(raw.count - settledRunSteps)).first(where: { i in
            let run = i..<(i + settledRunSteps)
            // The step it names is itself near the low; the one allowed above it comes later.
            return (smooth[i] ?? .infinity) <= limit
                && run.filter { raw[$0] != nil }.count >= settledRunMinData
                && run.filter { (smooth[$0] ?? low) > limit }.count <= settledRunMaxAbove
        }) else { return nil }

        let missing = raw[..<first].filter { $0 == nil }.count
        if missing > settledMaxMissingSteps, Double(missing) > settledMaxMissingShare * Double(first) { return nil }
        var gap = 0
        for i in raw.indices {
            gap = raw[i] == nil ? gap + 1 : 0
            // A long gap that began before the moment and ends less than an hour before it, or past it.
            if gap >= settledGapSteps, i - gap + 1 < first, first - (i + 1) < settledGapClearSteps { return nil }
        }
        let gridStart = (night.onset + stepSeconds - 1) / stepSeconds * stepSeconds
        let at = gridStart + first * stepSeconds
        return Settled(at: at, minutes: (at - night.onset) / 60)
    }

    /// The usual minutes to settle over the earlier nights, nil below `settledUsualNights`.
    static func usualSettled(_ minutes: [Int]) -> Int? {
        guard minutes.count >= settledUsualNights else { return nil }
        return Int(median(minutes.map(Double.init)).rounded())
    }

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        return s.count.isMultiple(of: 2) ? (s[s.count / 2 - 1] + s[s.count / 2]) / 2 : s[s.count / 2]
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
                            calendar: Calendar = .current, includesSettled: Bool = false) async -> Reading {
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
        var settledReading = includesSettled ? settled(buckets: buckets, night: night) : nil
        if let own = settledReading {
            var minutes: [Int] = []
            for prior in earlier.suffix(historyNights) {
                let b = await reader.hrBuckets(from: prior.onset, to: prior.wake, bucketSeconds: stepSeconds)
                if let s = settled(buckets: b, night: prior) { minutes.append(s.minutes) }
            }
            if let usual = usualSettled(minutes) {
                settledReading = Settled(at: own.at, minutes: own.minutes, usualMinutes: usual, nights: minutes.count)
            }
        }
        return Reading(preSleep: preSleep, dip: dip(buckets: buckets, night: night, previousWake: previousWake),
                       settled: settledReading)
    }
}
