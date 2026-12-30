import Foundation
import WhoopStore

// What the badges on sleep, recovery, the strap, training and lifting are read from. Like the rest of
// `GoalMotivation` it is worked out from the wearer's own history every time, so nothing is stored.

extension GoalMotivation {

    /// Days worth remembering, one badge each. The numbers are part of the badges' ids: add at the end, never reuse one.
    public enum SpecialDay: Int, CaseIterable, Sendable {
        /// A workout that began between four and seven in the morning.
        case earlyBird = 1
        /// A night of nine hours or more.
        case longNight
        /// A recovery of 90 or more.
        case topRecovery
        /// 10,000 steps, a workout and a good night on one day.
        case fullDay
        /// A workout of two hours or more.
        case longWorkout
        /// Two different sports on one day.
        case twoSports
        /// A workout on both days of a weekend.
        case fullWeekend
        /// The first workout after two weeks without one.
        case comeback
        /// A workout on 1 January.
        case newYear
    }

    public struct BadgeFacts: Equatable, Sendable {
        public static let goodNightHours = 7.0
        public static let highRecovery = 70.0

        /// The day each entry was earned on, in order: a night, a record, a new sport; for a run the day it first
        /// reached each length.
        public var days: [BadgeFamily: [String]] = [:]
        /// What is added up, per day.
        public var amounts: [BadgeFamily: [String: Double]] = [:]
        /// The first day of each kind.
        public var specials: [SpecialDay: String] = [:]

        public init() {}

        /// How far a family has come, on the scale of its thresholds.
        public func progress(_ family: BadgeFamily) -> Double {
            days[family].map { Double($0.count) } ?? amounts[family]?.values.reduce(0, +) ?? 0
        }

        /// - `daily`: the whole history of day rows, not the window the dashboards publish.
        /// - `lifting`: every session with its sets. `workouts` holds the same sessions with their time.
        /// - `sportKey`: folds the names one sport goes by; nil for an activity no sport is known for.
        public static func read(daily: [DailyMetric], workouts: [WorkoutRow], lifting: [HevyWorkout],
                                templates: [String: HevyExerciseTemplate], stepsByDay: [String: Int],
                                calendar: Calendar, sportKey: (String) -> String?) -> BadgeFacts {
            // Day keys are Gregorian whatever calendar the phone shows.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = calendar.timeZone
            var facts = BadgeFacts()
            let daily = daily.sorted { $0.day < $1.day }
            let nights = daily.compactMap { row in row.totalSleepMin.map { (day: row.day, hours: $0 / 60) } }
                .filter { $0.hours > 0 }
            facts.days[.goodNights] = nights.filter { $0.hours >= goodNightHours }.map(\.day)
            // A night without a reading neither counts nor breaks the run, as with the step streak.
            facts.days[.nightStreak] = runs(nights.map { ($0.day, $0.hours >= goodNightHours) })
            facts.days[.highRecovery] = daily.filter { ($0.recovery ?? 0) >= highRecovery }.map(\.day)
            facts.days[.daysWorn] = daily.filter { $0.restingHr != nil || $0.strain != nil }.map(\.day)

            let sessions = workouts.sorted { $0.startTs < $1.startTs }.map { row in
                (row: row, day: dayKey(row.startTs, gregorian), seconds: row.durationS ?? Double(row.endTs - row.startTs))
            }
            facts.days[.trainingWeeks] = weekRuns(sessions.map(\.day), firstWeekday: calendar.firstWeekday)
            var hours: [String: Double] = [:], kilometres: [String: Double] = [:]
            var sportsSeen: Set<String> = [], sportsOnDay: [String: Set<String>] = [:], firstOfSport: [String] = []
            for session in sessions {
                hours[session.day, default: 0] += max(0, session.seconds) / 3_600
                if let metres = session.row.distanceM, metres > 0 { kilometres[session.day, default: 0] += metres / 1_000 }
                guard let sport = sportKey(session.row.sport) else { continue }
                sportsOnDay[session.day, default: []].insert(sport)
                if sportsSeen.insert(sport).inserted { firstOfSport.append(session.day) }
            }
            facts.amounts[.trainingHours] = hours
            facts.amounts[.distance] = kilometres
            facts.days[.sports] = firstOfSport

            var tonnes: [String: Double] = [:]
            for workout in lifting {
                let kilograms = workout.exercises.flatMap(\.workingSets).compactMap(\.volumeLoadKg).reduce(0, +)
                if kilograms > 0 { tonnes[dayKey(workout.startTs, gregorian), default: 0] += kilograms / 1_000 }
            }
            facts.amounts[.weightLifted] = tonnes
            // The first time a lift is done sets its mark; only beating it is a record.
            let records = StrengthOverview.calculate(workouts: lifting, templates: templates, from: 0, to: Int(Int32.max))
                .personalRecords.sorted { $0.timestamp < $1.timestamp }
            var lifts: Set<String> = []
            facts.days[.strengthRecords] = records.filter { !lifts.insert($0.exerciseId).inserted }
                .map { dayKey($0.timestamp, gregorian) }

            facts.specials[.earlyBird] = sessions.first {
                (4..<7).contains(gregorian.component(.hour, from: Date(timeIntervalSince1970: Double($0.row.startTs))))
            }?.day
            facts.specials[.longNight] = nights.first { $0.hours >= 9 }?.day
            facts.specials[.topRecovery] = daily.first { ($0.recovery ?? 0) >= 90 }?.day
            let trained = Set(sessions.map(\.day))
            facts.specials[.fullDay] = nights.first {
                $0.hours >= goodNightHours && trained.contains($0.day) && (stepsByDay[$0.day] ?? 0) >= 10_000
            }?.day
            facts.specials[.longWorkout] = sessions.first { $0.seconds >= 7_200 }?.day
            facts.specials[.twoSports] = sportsOnDay.filter { $0.value.count > 1 }.keys.min()
            facts.specials[.fullWeekend] = trained.filter {
                WeeklyDigestEngine.weekStart(containing: $0, firstWeekday: 1) == $0
                    && trained.contains(WeeklyDigestEngine.addDays($0, -1))
            }.min()
            facts.specials[.comeback] = zip(sessions, sessions.dropFirst()).first {
                $1.day >= WeeklyDigestEngine.addDays($0.day, 14)
            }?.1.day
            facts.specials[.newYear] = trained.filter { $0.hasSuffix("-01-01") }.min()
            return facts
        }

        /// The day a run first reached each length, from days in order and whether each was met.
        static func runs(_ days: [(day: String, met: Bool)]) -> [String] {
            var run = 0
            var reached: [String] = []
            for entry in days {
                run = entry.met ? run + 1 : 0
                if run > reached.count { reached.append(entry.day) }
            }
            return reached
        }

        /// The same for weeks with two workouts: a week is met on the day of its second one.
        static func weekRuns(_ workoutDays: [String], firstWeekday: Int) -> [String] {
            var count: [String: Int] = [:], met: [String: String] = [:]
            for day in workoutDays.sorted() {
                guard let week = WeeklyDigestEngine.weekStart(containing: day, firstWeekday: firstWeekday) else { continue }
                count[week, default: 0] += 1
                if count[week] == 2 { met[week] = day }
            }
            guard var week = met.keys.min(), let last = met.keys.max() else { return [] }
            var weeks: [(day: String, met: Bool)] = []
            while week <= last {
                weeks.append((met[week] ?? week, met[week] != nil))
                week = WeeklyDigestEngine.addDays(week, 7)
            }
            return runs(weeks)
        }

        private static func dayKey(_ ts: Int, _ calendar: Calendar) -> String {
            let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(ts)))
            return WeeklyDigestEngine.formatYMD(c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
    }
}
