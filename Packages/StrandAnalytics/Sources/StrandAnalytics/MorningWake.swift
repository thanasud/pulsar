import Foundation
import WhoopProtocol

/// Decides whether the wearer is up after sleep ended, and whether a later offload grew the night enough
/// to rewrite morning guidance. Pure on purpose so both platforms share the same thresholds.
public enum MorningWake {
    public static let maxWaitSeconds = 3 * 3600
    public static let windowSeconds = 30 * 60
    public static let minWalkingMinutes = 5
    public static let minSpanSeconds = 10 * 60
    public static let minStepsPerMinute = 10
    public static let nightGrowthMinutes = 45.0

    /// True when the wearer confirmed being up, 3 hours have passed since `sleepEndTs`, or some 30-minute
    /// window after `sleepEndTs` contains at least 5 walking minutes spanning at least 10 minutes.
    public static func isUp(sleepEndTs: Int, steps: [StepSample], nowTs: Int, confirmed: Bool) -> Bool {
        if confirmed { return true }
        if nowTs - sleepEndTs >= maxWaitSeconds { return true }
        let byMinute = StepsCounter.stepsByMinute(steps)
        let walking = byMinute.compactMap { minuteTs, count -> Int? in
            guard minuteTs >= sleepEndTs, minuteTs <= nowTs, count >= minStepsPerMinute else { return nil }
            return minuteTs
        }.sorted()
        var start = 0
        for end in walking.indices {
            while walking[end] - walking[start] > windowSeconds { start += 1 }
            if end - start + 1 >= minWalkingMinutes,
               walking[end] - walking[start] >= minSpanSeconds {
                return true
            }
        }
        return false
    }

    /// True when both sleep durations are known and the night grew by at least 45 minutes.
    public static func nightGrew(fromMinutes: Double?, toMinutes: Double?) -> Bool {
        guard let fromMinutes, let toMinutes else { return false }
        return toMinutes - fromMinutes >= nightGrowthMinutes
    }
}
