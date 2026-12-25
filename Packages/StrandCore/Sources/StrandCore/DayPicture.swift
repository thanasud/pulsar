// i18n: data (memory text the coach model reads; it never reaches a screen)
import Foundation
import StrandAnalytics
import WhoopStore

/// A day in words for the coach's memory (plan 2026-12-12, package 3, "Tagesbild"): the night, Charge, the day's
/// load, training, the journal and anything unusual, each against the wearer's own usual of the 60 days before.
///
/// Words, not figures: a meaning search does not read "HRV 42" as a number, and figures in coach texts always come
/// fresh from the tools. What the memory can find with these is "when was it last like today": a short restless
/// night with low Charge after an evening run and a late meal.
///
/// Read on demand and kept only as memory text, never as a derived table, so no analysis recipe step is involved.
public enum DayPicture {
    public struct Picture: Equatable, Sendable {
        public let day: String
        public let text: String
        public init(day: String, text: String) {
            self.day = day
            self.text = text
        }
    }

    /// How many days before a day make its usual.
    public static let usualDays = 60
    /// The fewest values of a measure in that window before a day is compared on it at all.
    public static let minimumUsual = 14
    /// How far from the usual, in spreads, a value must be to be called short, long, low or high.
    public static let notable = 1.0
    /// A journal answer given on at least this share of the usual days is a habit, not news, and is left out.
    public static let habitShare = 0.6

    /// One picture per day from `from` to `to` (both "yyyy-MM-dd") that has any data. `journal` holds only what the
    /// caller may show (the consent and sensitivity filters are the caller's).
    public static func pictures(rows: [DailyMetric], workouts: [WorkoutRow], journal: [JournalEntry],
                                from: String, to: String, charge: [String: Double] = [:],
                                calendar: Calendar = .current) -> [Picture] {
        let sorted = rows.sorted { $0.day < $1.day }
        let byDay = Dictionary(sorted.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        var sessions: [String: [WorkoutRow]] = [:]
        let keyFormatter = formatter(calendar)
        // A span the strap only guessed at is not a workout until the wearer confirmed it.
        for workout in workouts where WorkoutSource.classify(workout.source) != .detected {
            let day = keyFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(workout.startTs)))
            sessions[day, default: []].append(workout)
        }
        var yes: [String: [String]] = [:]
        var answered: [String: Set<String>] = [:]
        for entry in journal {
            answered[entry.day, default: []].insert(entry.question)
            if entry.answeredYes { yes[entry.day, default: []].append(entry.question) }
        }
        var result: [Picture] = []
        var day = from
        while day <= to {
            let window = (shift(day, by: -usualDays, formatter: keyFormatter, calendar: calendar) ?? day, day)
            let usual = sorted.filter { $0.day >= window.0 && $0.day < window.1 }
            let usualJournal = journal.filter { $0.day >= window.0 && $0.day < window.1 }
            if let text = describe(day: day, row: byDay[day], charge: charge[day], usual: usual,
                                   workouts: sessions[day] ?? [],
                                   yes: yes[day] ?? [], usualJournal: usualJournal,
                                   formatter: keyFormatter, calendar: calendar) {
                result.append(Picture(day: day, text: text))
            }
            guard let next = shift(day, by: 1, formatter: keyFormatter, calendar: calendar) else { break }
            day = next
        }
        return result
    }

    /// One day's text, or nil when the day has nothing to say.
    static func describe(day: String, row: DailyMetric?, charge resolvedCharge: Double? = nil, usual: [DailyMetric],
                         workouts: [WorkoutRow],
                         yes: [String], usualJournal: [JournalEntry], formatter: DateFormatter,
                         calendar: Calendar) -> String? {
        var sentences: [String] = []

        if let row, let sleep = row.totalSleepMin, sleep > 0 {
            var night: [String] = []
            switch band(sleep, usual.compactMap { $0.totalSleepMin.flatMap { $0 > 0 ? $0 : nil } }) {
            case .low: night.append("a short night")
            case .high: night.append("a long night")
            case .usual: night.append("a night of usual length")
            case nil: night.append("a night")
            }
            if band(row.disturbances.map(Double.init), usual.compactMap { $0.disturbances.map(Double.init) }) == .high {
                night.append("restless")
            }
            if band(deepShare(row), usual.compactMap(deepShare)) == .low { night.append("little deep sleep") }
            if band(row.avgHrv, usual.compactMap(\.avgHrv)) == .low { night.append("HRV below usual") }
            if band(row.avgHrv, usual.compactMap(\.avgHrv)) == .high { night.append("HRV above usual") }
            if band(row.restingHr.map(Double.init), usual.compactMap { $0.restingHr.map(Double.init) }) == .high {
                night.append("resting heart rate above usual")
            }
            sentences.append("Night: " + night.joined(separator: ", ") + ".")
        }

        // Charge has its own fixed bands (`RecoveryScorer.bandRedMax`, `bandYellowMax`): a 22 is low whatever the weeks
        // before looked like, which a spread from a run of poor weeks would hide.
        if let charge = resolvedCharge ?? row?.recovery {
            if charge < RecoveryScorer.bandRedMax {
                sentences.append("Charge low.")
            } else if charge >= RecoveryScorer.bandYellowMax {
                sentences.append("Charge high.")
            } else {
                sentences.append("Charge medium.")
            }
        }

        if let strain = row?.strain {
            switch band(strain, usual.compactMap(\.strain)) {
            case .low: sentences.append("An easy day.")
            case .high: sentences.append("A hard day.")
            default: break
            }
        }

        if !workouts.isEmpty {
            // One entry per sport with the parts of the day it took place in: five walks are "Walking in the
            // morning and afternoon", not five lines of the same.
            var order: [String] = []
            var parts: [String: [Int]] = [:]
            for workout in workouts.sorted(by: { $0.startTs < $1.startTs }) {
                let trimmed = workout.sport.trimmingCharacters(in: .whitespacesAndNewlines)
                let sport = trimmed.isEmpty ? "a workout" : trimmed
                let hour = calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(workout.startTs)))
                let part = hour < 12 ? 0 : hour < 17 ? 1 : 2
                if parts[sport] == nil { order.append(sport) }
                if !(parts[sport] ?? []).contains(part) { parts[sport, default: []].append(part) }
            }
            let names = ["morning", "afternoon", "evening"]
            let described = order.map { sport -> String in
                let when = (parts[sport] ?? []).sorted().map { names[$0] }
                let list = when.count > 1 ? when.dropLast().joined(separator: ", ") + " and " + when.last! : when[0]
                return "\(sport) in the \(list)"
            }
            sentences.append("Training: " + described.joined(separator: ", ") + ".")
        } else if row != nil {
            sentences.append("No workout.")
        }

        let notable = notableAnswers(yes, usual: usualJournal)
        if !notable.isEmpty { sentences.append("Journal: " + notable.joined(separator: ", ") + ".") }

        var unusual: [String] = []
        if let row {
            if bandFar(row.skinTempDevC, usual.compactMap(\.skinTempDevC)) == .high { unusual.append("skin temperature up") }
            if bandFar(row.respRateBpm, usual.compactMap(\.respRateBpm)) == .high { unusual.append("breathing faster than usual") }
            if band(row.steps.map(Double.init), usual.compactMap { $0.steps.map(Double.init) }) == .low {
                unusual.append("few steps")
            }
            if band(row.steps.map(Double.init), usual.compactMap { $0.steps.map(Double.init) }) == .high {
                unusual.append("many steps")
            }
        }
        if !unusual.isEmpty { sentences.append("Unusual: " + unusual.joined(separator: ", ") + ".") }

        guard !sentences.isEmpty, !(sentences == ["No workout."]) else { return nil }
        return "\(day) (\(weekday(day, formatter: formatter, calendar: calendar))). " + sentences.joined(separator: " ")
    }

    enum Band: Equatable { case low, usual, high }

    /// Where a value sits against the usual: nil without the value or with too short a usual.
    static func band(_ value: Double?, _ usual: [Double], notable: Double = notable) -> Band? {
        guard let value, usual.count >= minimumUsual else { return nil }
        let sorted = usual.sorted()
        let median = sorted[sorted.count / 2]
        let deviations = sorted.map { abs($0 - median) }.sorted()
        let spread = max(deviations[deviations.count / 2] * 1.4826, 1e-9)
        let z = (value - median) / spread
        return z <= -notable ? .low : z >= notable ? .high : .usual
    }

    /// The same, for measures that only mean something when far off (skin temperature, breathing).
    static func bandFar(_ value: Double?, _ usual: [Double]) -> Band? { band(value, usual, notable: 2) }

    static func deepShare(_ row: DailyMetric) -> Double? {
        guard let sleep = row.totalSleepMin, sleep > 0, let deep = row.deepMin else { return nil }
        return deep / sleep
    }

    /// The most journal answers one day names.
    public static let maximumAnswers = 5

    /// The yes answers of a day that are not a daily habit: answered yes on fewer than `habitShare` of the usual days
    /// that have a journal, the rarest first, at most `maximumAnswers`. Nothing without `minimumUsual` journal days to
    /// judge by: on the owner's data a first week after a break named every answer of the day, "Single?" included.
    static func notableAnswers(_ yes: [String], usual: [JournalEntry]) -> [String] {
        let journalDays = Set(usual.map(\.day)).count
        guard journalDays >= minimumUsual else { return [] }
        var yesDays: [String: Set<String>] = [:]
        for entry in usual where entry.answeredYes { yesDays[entry.question, default: []].insert(entry.day) }
        func share(_ question: String) -> Double { Double(yesDays[question]?.count ?? 0) / Double(journalDays) }
        return Array(Set(yes))
            .filter { share($0) < habitShare }
            .sorted { (share($0), $0) < (share($1), $1) }
            .prefix(maximumAnswers)
            .map { $0 }
    }

    static func weekday(_ day: String, formatter: DateFormatter, calendar: Calendar) -> String {
        guard let date = formatter.date(from: day) else { return "" }
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return names[(calendar.component(.weekday, from: date) - 1) % 7]
    }

    /// Day keys are Gregorian whatever the phone's calendar (`StoreReader.localDayKey`): on a Thai or Japanese calendar
    /// the device's own one wrote a different year (review B8).
    static func formatter(_ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = gregorian(calendar)
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    static func gregorian(_ calendar: Calendar) -> Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g
    }

    static func shift(_ day: String, by days: Int, formatter: DateFormatter, calendar: Calendar) -> String? {
        guard let date = formatter.date(from: day),
              let moved = gregorian(calendar).date(byAdding: .day, value: days, to: date) else { return nil }
        return formatter.string(from: moved)
    }

    /// The days the memory keeps pictures of, ending with yesterday: today is not over yet.
    public static let memoryDays = 365

    /// The pictures for the memory straight from the store: `memoryDays` days ending yesterday, each against its own
    /// usual.
    public static func memoryPictures(reader: StoreReader, journal: [JournalEntry], now: Date = Date(),
                                      calendar: Calendar = .current) async -> [Picture] {
        let f = formatter(calendar)
        let today = f.string(from: now)
        guard let to = shift(today, by: -1, formatter: f, calendar: calendar),
              let from = shift(today, by: -memoryDays, formatter: f, calendar: calendar),
              let usualFrom = shift(from, by: -usualDays, formatter: f, calendar: calendar) else { return [] }
        let rows = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: usualFrom, to: to),
                                          computed: await reader.unionComputedDailyMetrics(from: usualFrom, to: to))
        let start = Int(now.timeIntervalSince1970) - (memoryDays + 1) * 86_400
        let nowTs = Int(now.timeIntervalSince1970)
        let rawWorkouts = await reader.rawWorkoutRows(from: start, to: nowTs, dismissedDetectedSpans: [])
        let partLinks = (try? await reader.store.workoutParts(from: start, to: nowTs)) ?? [:]
        let workouts = partLinks.isEmpty ? rawWorkouts : WorkoutParts.fold(rows: rawWorkouts, links: partLinks)
        let charge = await SimilarDaysRead.resolvedCharge(reader: reader, from: from, to: to, rows: rows)
        return pictures(rows: rows, workouts: workouts, journal: journal, from: from, to: to, charge: charge,
                        calendar: calendar)
    }
}
