import Foundation
import StrandAnalytics
import WhoopProtocol

// HeartRateEdgeTrim — a REJECTED candidate, kept here so `--section edges` can replay it.
//
// The idea (2026-12-17, a WHOOP 4.0 tester: "wake-ups are missed, the morning wake time trails by 10 to 15
// minutes, time in bed reading counts as sleep"): detection sets a night's edges from wrist stillness alone,
// so let the heart rate move them. Per minute of an accepted run take the median heart rate; the night's
// reference is the median of those minutes; a minute is sleep-like at or below
// `reference + max(minRiseBpm, riseFraction × reference)`. The night starts at its first run of `sustainMin`
// sleep-like minutes and ends after its last one, when that cuts between `minTrimMin` and `maxTrimMin`.
//
// Why it is not in the app: against polysomnography it removes the average over-count of sleep but does
// not make a night more accurate. On Wearanize+ (88 nights, with R-R) the mean absolute wake error moves
// from 5.3 to 5.2 points and the absolute sleep-time error from 25.1 to 25.2 minutes, while nights that
// over-call wake by more than 5 points rise from 8 to 19. In the lab, lying still awake often runs at the
// heart rate of early light sleep or of morning REM, so the rule cuts real sleep about as often as it
// finds missed wake (sleep-accel subject 8530312: 41 minutes of REM before the final awakening cut).
// Numbers and the decision: docs/fork/decisions.md, 2026-12-17.

public enum HeartRateEdgeTrim {

    public struct Params: Equatable, Sendable {
        /// Relative rise over the night's reference that reads awake.
        public var riseFraction: Double
        /// The rise never needs to be smaller than this, so a low reference does not make a few beats decide.
        public var minRiseBpm: Double
        /// Consecutive sleep-like minutes that mark where sleep holds.
        public var sustainMin: Int
        /// An edge moves only when it moves at least this far ...
        public var minTrimMin: Int
        /// ... and never further than this.
        public var maxTrimMin: Int
        /// Minutes with heart rate a night needs before its reference is trusted.
        public var minCoveredMinutes: Int

        public init(riseFraction: Double, minRiseBpm: Double, sustainMin: Int,
                    minTrimMin: Int, maxTrimMin: Int, minCoveredMinutes: Int) {
            self.riseFraction = riseFraction; self.minRiseBpm = minRiseBpm; self.sustainMin = sustainMin
            self.minTrimMin = minTrimMin; self.maxTrimMin = maxTrimMin; self.minCoveredMinutes = minCoveredMinutes
        }

        public static let standard = Params(riseFraction: 0.10, minRiseBpm: 5, sustainMin: 5,
                                            minTrimMin: 5, maxTrimMin: 60, minCoveredMinutes: 60)
    }

    /// The night's bounds after the trim. Equal to the input when nothing moves.
    public static func trimmedBounds(start: Int, end: Int, hr: [HRSample],
                                     params: Params = .standard) -> (start: Int, end: Int) {
        let minutes = perMinuteMedians(start: start, end: end, hr: hr)
        let covered = minutes.compactMap { $0 }
        guard end > start, covered.count >= params.minCoveredMinutes,
              params.sustainMin > 0, minutes.count >= params.sustainMin else { return (start, end) }
        let reference = median(covered)
        let ceiling = reference + max(params.minRiseBpm, params.riseFraction * reference)
        let sleepLike = minutes.map { m in m.map { $0 <= ceiling } ?? false }

        // First and last minute index that opens / closes a run of `sustainMin` sleep-like minutes.
        var first: Int?, last: Int?
        var run = 0
        for (i, s) in sleepLike.enumerated() {
            run = s ? run + 1 : 0
            if run >= params.sustainMin {
                if first == nil { first = i - params.sustainMin + 1 }
                last = i
            }
        }
        guard let first, let last else { return (start, end) }

        var newStart = start, newEnd = end
        let lead = first * 60
        if lead >= params.minTrimMin * 60, lead <= params.maxTrimMin * 60 { newStart = start + lead }
        let tailEnd = min(end, start + (last + 1) * 60)
        let tail = end - tailEnd
        if tail >= params.minTrimMin * 60, tail <= params.maxTrimMin * 60 { newEnd = tailEnd }
        return newEnd > newStart ? (newStart, newEnd) : (start, end)
    }

    /// The median heart rate of each whole minute from `start`, nil for a minute without a sample. The last
    /// minute may be partial.
    static func perMinuteMedians(start: Int, end: Int, hr: [HRSample]) -> [Double?] {
        guard end > start else { return [] }
        let count = (end - start + 59) / 60
        var buckets = [[Int]](repeating: [], count: count)
        for s in hr where s.ts >= start && s.ts < end && s.bpm > 0 {
            buckets[(s.ts - start) / 60].append(s.bpm)
        }
        return buckets.map { $0.isEmpty ? nil : median($0.map(Double.init)) }
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// The session cut to `bounds`: stages clipped to it, efficiency recomputed on what is left. The resting
    /// heart rate and HRV stay as the full run measured them, since the trimmed edges were awake.
    public static func apply(_ s: SleepSession, bounds: (start: Int, end: Int)) -> SleepSession {
        guard bounds.start != s.start || bounds.end != s.end else { return s }
        let stages = s.stages.compactMap { seg -> StageSegment? in
            let a = max(seg.start, bounds.start), b = min(seg.end, bounds.end)
            return b > a ? StageSegment(start: a, end: b, stage: seg.stage) : nil
        }
        return SleepSession(start: bounds.start, end: bounds.end,
                            efficiency: efficiency(start: bounds.start, end: bounds.end, stages: stages),
                            stages: stages, restingHR: s.restingHR, avgHRV: s.avgHRV, hrOnly: s.hrOnly)
    }

    /// Asleep over in-bed, as `SleepStager.efficiency` computes it (internal to the package).
    static func efficiency(start: Int, end: Int, stages: [StageSegment]) -> Double {
        let inBed = Double(end - start)
        guard inBed > 0 else { return 0 }
        let wake = stages.filter { SleepStageVocabulary.isWake($0.stage) }.reduce(0.0) { $0 + Double($1.end - $1.start) }
        return min(1.0, max(0.0, inBed - wake) / inBed)
    }
}
