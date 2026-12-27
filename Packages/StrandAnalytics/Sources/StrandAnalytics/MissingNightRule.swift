import Foundation

/// Whether last night is missing from the store (messages page plan, B1). Pure: the caller hands in the sleep blocks
/// of the last two weeks and the wearer's usual wake time (`SleepWindow.wakeMinute`), and gets back what the page
/// should say, if anything.
///
/// - Two hours after the usual wake time with no main night ending since a little after midnight, the night is
///   missing: one urgent message for the day, while the night may still be on the strap and can be handed over.
/// - When the night before was missing too, it is not one lost night but a strap that is not being worn: one quieter
///   message for the whole gap, not one every morning.
/// - Nothing when the store has had no night for two weeks (the strap is put away, or there never was one): the page
///   has nothing useful to say then.
public enum MissingNightRule {
    public enum Finding: Equatable, Sendable {
        /// Last night alone is missing.
        case nightMissing
        /// Several nights in a row are missing; `lastNightEnd` names the gap, `nights` how many wake times passed.
        case notWorn(lastNightEnd: Int, nights: Int)
    }

    /// Why the night holds no sleep, said only when the strap's own data shows it. The raw value is the figure the
    /// message stores (`AppMessageText.reasonKey`), so it must not change.
    public enum Reason: Int, Equatable, Sendable {
        /// The strap reported that it was off the wrist for most of the night.
        case offWrist = 1
        /// The strap handed the night over and hardly anything was recorded in it.
        case hardlyRecorded = 2
    }

    /// Heart rate in less than this share of the night's five-minute stretches is "hardly anything".
    public static let recordedShare = 0.5
    /// The stretch one heart rate reading speaks for when coverage is counted.
    public static let coverageBucket = 300

    /// A sleep block this long counts as a night; a nap does not.
    public static let mainNightSeconds = 3 * 3600
    /// How long after the usual wake time the night may still be on its way from the strap.
    public static let graceAfterWake = 2 * 3600
    /// A night that ends this long before the usual wake time or later belongs to last night.
    public static let lastNightReach = 6 * 3600
    /// Beyond this, silence: nobody is wearing the strap.
    public static let lookback = 14 * 86_400

    public static func evaluate(nights: [(start: Int, end: Int)], now: Int, wakeMinute: Int,
                                calendar: Calendar = .current) -> Finding? {
        let ends = nights.filter { $0.end - $0.start >= mainNightSeconds && $0.end <= now }.map(\.end)
        guard let latest = ends.max(), now - latest <= lookback else { return nil }
        let midnight = Int(calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now))).timeIntervalSince1970)
        let wake = midnight + max(0, min(wakeMinute, 24 * 60 - 1)) * 60
        guard now >= wake + graceAfterWake else { return nil }
        let reach = wake - lastNightReach
        guard latest < reach else { return nil }
        let nights = (reach - latest) / 86_400 + 1
        return nights == 1 ? .nightMissing : .notWorn(lastNightEnd: latest, nights: nights)
    }

    /// Last night by the usual sleep window: from the usual bedtime to today's usual wake time.
    public static func lastNight(now: Int, bedtimeMinute: Int, wakeMinute: Int,
                                 calendar: Calendar = .current) -> (start: Int, end: Int) {
        let midnight = Int(calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now))).timeIntervalSince1970)
        let wake = midnight + max(0, min(wakeMinute, 24 * 60 - 1)) * 60
        let length = ((wakeMinute - bedtimeMinute) % 1440 + 1440) % 1440
        return (wake - (length == 0 ? 8 * 60 : length) * 60, wake)
    }

    /// The reason, or nil when it cannot be told: `arrivedUntil` is the newest moment of the strap's history in the
    /// store. Until it passes the middle of the night the rest may still be on the strap, and nothing is claimed;
    /// after that only the part that has arrived is judged. `coveredSeconds` is how much of that part holds heart rate.
    public static func reason(night: (start: Int, end: Int), arrivedUntil: Int, coveredSeconds: Int,
                              offWrist: [(start: Int, end: Int)]) -> Reason? {
        let end = min(night.end, arrivedUntil)
        guard night.end > night.start, end - night.start >= (night.end - night.start) / 2 else { return nil }
        let span = Double(end - night.start)
        guard Double(coveredSeconds) < span * recordedShare else { return nil }
        let off = offWrist.reduce(0) { $0 + max(0, min($1.end, end) - max($1.start, night.start)) }
        return Double(off) >= span * 0.5 ? .offWrist : .hardlyRecorded
    }
}
