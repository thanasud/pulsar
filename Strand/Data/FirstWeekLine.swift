import Foundation
import StrandAnalytics
import WhoopStore

/// The line at the top of Today in the wearer's first week (owner 2026-11-28, onboarding round 7): what NOOP is
/// doing right now, so a new wearer knows why Charge is still empty and when it fills. It goes after seven days.
///
/// One resolver for both apps (Android reads it through `today.firstWeek`). The baseline count comes from the same
/// `RecoveryScorer.calibrationNights` the Charge ring reads (`ChargeDisplay`), so the line and the ring cannot
/// disagree about whether NOOP is still learning. The line never repeats the ring's "N of 4": it says what happens
/// and when, which the ring does not.
///
/// Analysis migration required: no. Presentation of values already stored.
enum FirstWeekLine {
    /// How long the line stays: the first seven days from the first recorded day.
    static let days = 7

    enum State: Equatable {
        /// Data has arrived but no night yet.
        case waitingForFirstNight
        /// Nights are coming in; the baseline is not set yet.
        case learning(day: Int)
        /// The baseline is set; it keeps settling for two weeks.
        case settling(day: Int)
        /// The week is over: a short look back, once, until put away (days 8 to 10).
        case recap(nights: Int)
        /// The strap's history is downloading; the percent when it can be worked out.
        case loadingHistory(percent: Int?)
        /// Nights from before the first week (an import or a restored backup) already set the usual values.
        case withHistory(day: Int)
    }

    /// The day the first week began, stamped when setup finishes (`markStart`). An import of older data does not
    /// move it, so the line stays right after one. Installs from before the stamp count from their first recorded
    /// day, as they always did.
    static let startDayKey = "help.firstWeek.startDay"

    /// Stamps the first week's start once; a second setup (after "Delete everything") stamps again because the
    /// erase removed the first stamp.
    static func markStart(todayKey: String, defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: startDayKey) == nil else { return }
        defaults.set(todayKey, forKey: startDayKey)
    }

    /// How far the strap's history download is, in percent, from the window the strap reported when it connected
    /// (`oldestUnix` to `newestUnix`, drained oldest first) and the newest record banked from that download so far.
    /// Nil when any part is missing or the window is under an hour, since a percent of nothing says nothing. Never
    /// 100 while the download runs: the last chunk lands before the strap says it is done.
    static func historyPercent(oldestUnix: Int?, newestUnix: Int?, frontierUnix: Int?) -> Int? {
        guard let oldest = oldestUnix, let newest = newestUnix, newest - oldest >= 3600 else { return nil }
        guard let frontier = frontierUnix else { return 0 }
        let done = Double(min(max(frontier, oldest), newest) - oldest) / Double(newest - oldest)
        return min(99, max(0, Int((done * 100).rounded(.down))))
    }

    /// The look back was put away.
    static let recapSeenKey = "help.firstWeek.recapSeen"

    static func dismissRecap(defaults: UserDefaults = .standard) { defaults.set(true, forKey: recapSeenKey) }

    /// The state for `days` (oldest first) on `todayKey`, or nil outside the first week or without data.
    /// `startDay` is the stamped start of the first week (`startDayKey`); without it the first recorded day is the
    /// start. `loading` is the strap's history download while it runs in the first week (its percent, or nil when
    /// it cannot be worked out yet); it says what is happening right now, so it goes before every other line.
    static func state(days: [DailyMetric], todayKey: String, recapSeen: Bool = false,
                      startDay: String? = nil, loading: Int?? = nil) -> State? {
        let recorded = days.filter { $0.day <= todayKey }
        guard let first = startDay ?? recorded.first?.day, first <= todayKey else { return nil }
        let day = TrainingHistory.daysBetween(first, todayKey) + 1
        if let loading, (1...Self.days).contains(day) { return .loadingHistory(percent: loading) }
        let own = recorded.filter { $0.day >= first }
        // Imported or restored nights from before the start already carry a baseline. "Day N with your
        // strap", waiting for the first night, and the first-week recap are all for a new wearer; someone
        // whose usual values are already set does not see them.
        let earlier = recorded.filter { $0.day < first }
        if !earlier.isEmpty,
           RecoveryScorer.calibrationNights(nightlyHrv: earlier.map(\.avgHrv), dayKeys: earlier.map(\.day),
                                            hasRecovery: false) == nil {
            return nil
        }
        if (Self.days + 1...Self.days + 3).contains(day) {
            guard !recapSeen else { return nil }
            let week = own.filter { TrainingHistory.daysBetween(first, $0.day) < Self.days }
            let nights = week.filter { $0.avgHrv != nil }.count
            return nights > 0 ? .recap(nights: nights) : nil
        }
        guard (1...Self.days).contains(day) else { return nil }
        let hasNight = own.contains { $0.avgHrv != nil || $0.recovery != nil }
        guard hasNight else { return .waitingForFirstNight }
        let today = recorded.last { $0.day == todayKey }
        let learning = RecoveryScorer.calibrationNights(nightlyHrv: recorded.map(\.avgHrv),
                                                        dayKeys: recorded.map(\.day),
                                                        hasRecovery: today?.recovery != nil) != nil
        return learning ? .learning(day: day) : .settling(day: day)
    }

    static func text(_ state: State) -> String {
        switch state {
        case .waitingForFirstNight:
            return String(localized: "Wear your strap tonight. Tomorrow morning you see your first night.")
        case .learning(let day):
            return String(localized: "Day \(day) of your first week. NOOP is learning your usual values from your nights. Charge appears after four of them.")
        case .settling(let day):
            return String(localized: "Day \(day) of your first week. Charge has a first baseline now and settles over two weeks.")
        case .recap(let nights):
            return String(localized: "Your first week is done, with nights recorded: \(nights). NOOP knows your usual values now. From here on Charge, Rest and Effort measure you against yourself.")
        case .loadingHistory(let percent):
            if let percent {
                return String(localized: "Loading strap history: \(percent) %. Keep the strap close to this phone until it is done.")
            }
            return String(localized: "Loading strap history. Keep the strap close to this phone until it is done.")
        case .withHistory(let day):
            return String(localized: "Day \(day) with your strap. Your earlier nights already give NOOP your usual values, so Charge compares you with yourself from the start.")
        }
    }

    /// The line and whether it can be put away (only the look back can).
    /// `loading` as in `state`: pass `.some(percent)` while the strap's history downloads.
    static func line(days: [DailyMetric], todayKey: String, loading: Int?? = nil,
                     defaults: UserDefaults = .standard) -> (text: String, dismissible: Bool)? {
        state(days: days, todayKey: todayKey, recapSeen: defaults.bool(forKey: recapSeenKey),
              startDay: defaults.string(forKey: startDayKey), loading: loading).map { state in
            if case .recap = state { return (text(state), true) }
            return (text(state), false)
        }
    }
}
