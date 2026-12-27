import Foundation

// MARK: - Breaks and the way back (Training Load plan §9.7, Q73)
//
// Life gets in the way: a holiday, a busy fortnight, an illness. A break of a week or more is not a decline to be
// reported, it is a break. So:
//   - the days of a break (seven or more days in a row without any training, or a break the wearer set
//     themselves) leave the lanes' comparison windows the way unpriced days do: the usual is frozen at what it was
//     before, and nothing reads "far below usual" or "detraining" while the wearer is away;
//   - the first week after the return is a light week: the advice never pushes, the strength plan offers about
//     60 % of its sets and the running plan repeats a week (Q28, Q39), and the app says welcome back rather than
//     counting what was missed (§9.2 rule 5).
// After an illness the way back starts only once the wearer ends the "sick" status, which the app asks as "free of
// fever and symptoms?" (Q73); until then the illness rule of the morning advice rests the body anyway.

public enum TrainingComeback {
    /// Days in a row without any training that make a break (Q73).
    public static let breakDays = 7
    /// How long the light week after a return lasts.
    public static let lightWeekDays = 7
    /// The share of its sets the strength plan offers in the light week (Q28).
    public static let reentrySetShare = 0.6

    /// Every day from `from` through `through` that lies in a break: a run of at least `breakDays` days without a
    /// training day (also one still running at `through`), plus the days the wearer declared a break or illness.
    /// Training days themselves are never pause days.
    public static func pauseDays(trainingDays: Set<String>, from: String, through: String,
                                 declared: Set<String> = []) -> Set<String> {
        guard from <= through else { return [] }
        var out = Set<String>()
        var run: [String] = []
        func close() {
            if run.count >= breakDays { out.formUnion(run) }
            run.removeAll(keepingCapacity: true)
        }
        var day = from
        while day <= through {
            if trainingDays.contains(day) { close() } else { run.append(day) }
            day = WeeklyDigestEngine.addDays(day, 1)
        }
        close()
        out.formUnion(declared.filter { $0 >= from && $0 <= through && !trainingDays.contains($0) })
        return out
    }

    /// Where the wearer stands: away, back in the light week, or neither.
    public struct Reading: Equatable, Codable, Sendable {
        /// No training for `breakDays` or more up to today, or a declared break or illness.
        public let away: Bool
        /// Days since the last training day (0 when trained today); nil without any training in the window.
        public let daysSinceTraining: Int?
        /// The first training day after the last break, when it lies within the light week.
        public let returnedOn: String?
        /// The last day of the light week, when today is in it.
        public let lightUntil: String?

        public var lightWeek: Bool { lightUntil != nil }

        public init(away: Bool, daysSinceTraining: Int?, returnedOn: String?, lightUntil: String?) {
            self.away = away; self.daysSinceTraining = daysSinceTraining
            self.returnedOn = returnedOn; self.lightUntil = lightUntil
        }

        public static let none = Reading(away: false, daysSinceTraining: nil, returnedOn: nil, lightUntil: nil)
    }

    /// The reading for `today` from the training days of the window and whether a break or illness is declared now.
    /// `illnessEndedOn` is the day the wearer answered "Back on your feet?" with yes (plan "lebendig", step 4): the
    /// light week starts that day, however short the illness was, as Q73 promises the way back after one.
    public static func reading(trainingDays: Set<String>, today: String, declaredAway: Bool = false,
                               illnessEndedOn: String? = nil) -> Reading {
        let plain = plainReading(trainingDays: trainingDays, today: today, declaredAway: declaredAway)
        guard !plain.away, let ended = illnessEndedOn, ended <= today,
              StrengthSession.daysBetween(ended, and: today) < lightWeekDays,
              plain.returnedOn.map({ $0 < ended }) ?? true else { return plain }
        return Reading(away: false, daysSinceTraining: plain.daysSinceTraining, returnedOn: ended,
                       lightUntil: WeeklyDigestEngine.addDays(ended, lightWeekDays - 1))
    }

    static func plainReading(trainingDays: Set<String>, today: String, declaredAway: Bool) -> Reading {
        let past = trainingDays.filter { $0 <= today }.sorted()
        guard let last = past.last else {
            return Reading(away: declaredAway, daysSinceTraining: nil, returnedOn: nil, lightUntil: nil)
        }
        let since = StrengthSession.daysBetween(last, and: today)
        // Away: the days after the last training, today included, already make a break.
        let away = declaredAway || since >= breakDays
        // The return: the first training day after a gap of at least `breakDays` empty days, if the light week
        // that follows it still covers today.
        var returned: String?
        for (index, day) in past.enumerated().reversed() {
            let previous = index > 0 ? past[index - 1] : nil
            let gap = previous.map { StrengthSession.daysBetween($0, and: day) - 1 } ?? 0
            if gap >= breakDays { returned = day; break }
            if StrengthSession.daysBetween(day, and: today) >= lightWeekDays { break }
        }
        guard !away, let returned else {
            return Reading(away: away, daysSinceTraining: since, returnedOn: nil, lightUntil: nil)
        }
        let until = WeeklyDigestEngine.addDays(returned, lightWeekDays - 1)
        return Reading(away: false, daysSinceTraining: since, returnedOn: until >= today ? returned : nil,
                       lightUntil: until >= today ? until : nil)
    }
}
