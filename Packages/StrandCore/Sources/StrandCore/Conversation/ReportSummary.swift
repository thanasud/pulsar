import Foundation

/// The two summaries without a coach: last night's scores in the morning and the figures of a finished workout. When
/// each may go out, pure over plain values; the words are `ReportSummaryText`. The iPhone and the Mac send through it
/// (2026-12-23); Android has sent both since #517 from its own notifier, which can move here.
///
/// Analysis migration required: no. It reads scores and writes none.
public enum ReportSummary {
    /// What to do with a summary now. `done` settles its night or workout without a word.
    public enum Verdict: Equatable, Sendable { case send, wait, done }

    // MARK: - Morning

    /// The morning, as minutes of the day: before it the recap would land on someone asleep, after it "Good morning"
    /// is no longer true. The morning advice keeps the same hours.
    public static let morning = 5 * 60 ..< 12 * 60

    /// How long the night has to be over. A sync while the wearer still sleeps scores the night so far, whose end is
    /// simply where the data stops; a summary of that would be half a night, and the only one.
    public static let awakeSeconds = 20 * 60

    /// Last night's summary, once per night.
    /// - Parameters:
    ///   - nightDay: the day of the scored night (the day it was woken up on), nil while nothing is scored.
    ///   - lastDay: the night a summary was last settled for.
    ///   - secondsAwake: how long ago the night ended.
    ///   - unsettled: the strap has not handed over the whole night yet.
    ///   - quiet: the wearer's quiet hours hold now; it waits for their end.
    ///   - taken: another voice says this morning (the coach's letter, brief or check-in, the morning advice).
    public static func morning(nightDay: String?, today: String, lastDay: String?, minuteOfDay: Int, secondsAwake: Int,
                               unsettled: Bool, quiet: Bool, taken: Bool) -> Verdict {
        // Only the night that ended today: a long sync or an import brings older ones, and nobody waits for those.
        guard let nightDay, nightDay == today, nightDay != lastDay, morning.contains(minuteOfDay) else { return .wait }
        if taken { return .done }
        return quiet || unsettled || secondsAwake < awakeSeconds ? .wait : .send
    }

    // MARK: - After a workout

    /// A workout that ended longer ago is history: it arrived with a long sync or an import. The same three hours after
    /// which the app stops asking how hard a session was (`SessionRatingReminders`).
    public static let workoutWindow = 3 * 3600

    /// The workout to summarise now: the newest one, when it ended within the window and starts after everything that
    /// was already summarised (`coveredUntil`, the end of the last one). Reading the end rather than the start keeps a
    /// second copy of one workout, from the watch a few seconds later, from being announced again.
    public static func workoutDue<W>(_ workouts: [W], coveredUntil: Int, now: Int, start: (W) -> Int,
                                     end: (W) -> Int) -> W? {
        guard let newest = workouts.filter({ end($0) <= now }).max(by: { end($0) < end($1) }),
              start(newest) >= coveredUntil, now - end(newest) <= workoutWindow else { return nil }
        return newest
    }

    /// What to do with the workout that is due.
    /// - Parameter coachSpeaks: the coach wrote about this workout or is about to.
    public static func workout(quiet: Bool, coachSpeaks: Bool) -> Verdict {
        if coachSpeaks { return .done }
        return quiet ? .wait : .send
    }
}
