import Foundation

/// The year letter (wave 2, package W2-4): one calendar year read back from what is stored, as figures with their
/// basis. Pure: the caller hands in the stored daily rows, the recorded sessions and the goals closed as reached; the
/// words are written beside the screens (`YearLetterText`) from the figures this returns, so a letter reads in the
/// language in force when it is opened.
///
/// The rule for the full letter: a calendar year with at least `fullYearMinimumDays` days of data (a recorded night, a
/// Charge or an Effort). Only such a year is offered by itself, once, in the first `deliveryWindowDays` days of the
/// next year. Any other year is a "so far" letter, on demand only. Nothing here is stored: the letter is built on
/// read. Analysis migration required: no.
public enum YearReview {
    /// Days of data a calendar year needs before its letter is offered by itself.
    public static let fullYearMinimumDays = 300
    /// Days of data a "so far" letter needs at all.
    public static let soFarMinimumDays = 14
    /// The full letter is offered by itself in the first this many days of the following year.
    public static let deliveryWindowDays = 14
    /// Days with a reading a month needs before its mean is named.
    public static let monthMinimumDays = 10
    /// The smallest relative move the letter calls "the biggest change"; below it nothing is called a change.
    public static let minimumChange = 0.05

    public struct Day: Sendable {
        public let day: String
        public let sleepMin: Double?, charge: Double?, effort: Double?, restingHR: Double?, hrv: Double?
        public init(day: String, sleepMin: Double?, charge: Double?, effort: Double?, restingHR: Double?, hrv: Double?) {
            self.day = day; self.sleepMin = sleepMin; self.charge = charge; self.effort = effort
            self.restingHR = restingHR; self.hrv = hrv
        }

        /// A day with data: a recorded night, a Charge or an Effort.
        var hasData: Bool { (sleepMin ?? 0) > 0 || charge != nil || effort != nil }
    }

    /// One recorded session: its day and minutes.
    public struct Session: Sendable {
        public let day: String
        public let minutes: Double
        public init(day: String, minutes: Double) { self.day = day; self.minutes = minutes }
    }

    /// Goals closed as reached in the year and waypoints passed on the way; nil where the caller cannot tell.
    public struct Goals: Sendable, Equatable {
        public let achieved: Int
        public let waypoints: Int
        public init(achieved: Int, waypoints: Int) { self.achieved = achieved; self.waypoints = waypoints }
    }

    public enum Kind: String, Sendable, Codable {
        /// A year with enough days of data: "Your year with Forge".
        case fullYear = "year"
        /// A year still short of it: "Your year so far", on demand only.
        case soFar = "sofar"
    }

    /// The letter as figures. `numbers` carries every figure under a fixed key; the words may use no other.
    public struct Letter: Equatable, Sendable {
        public let year: Int
        public let kind: Kind
        public let numbers: [String: Double]

        /// The message id: one per year and kind.
        public var id: String { Self.id(year: year, kind: kind) }

        public static func id(year: Int, kind: Kind) -> String {
            kind == .fullYear ? "year-letter:\(year)" : "year-letter:\(year)-sofar"
        }
    }

    /// The figures of single months in `numbers`: the key and the month's number ("sleepM7"), for months with at least
    /// `monthMinimumDays` readings. A letter written before they existed has none, and its page draws no chart.
    public enum MonthKey {
        /// The middle night of the month in minutes.
        public static let sleep = "sleepM"
        /// The month's mean Charge.
        public static let charge = "chargeM"
        /// The month's training minutes and sessions.
        public static let trainingMin = "trainingMinM", sessions = "sessionsM"
    }

    /// The measure the biggest change names (`numbers["changeMeasure"]`).
    public enum ChangeMeasure: Int, Sendable {
        case restingHR = 1, hrv = 2, trainingMinutesPerWeek = 3
    }

    // MARK: Rules

    /// The days of `year` up to `today` that hold data.
    public static func dataDays(_ days: [Day], year: Int, through today: String) -> Int {
        let prefix = String(format: "%04d-", year)
        return Set(days.filter { $0.day.hasPrefix(prefix) && $0.day <= today && $0.hasData }.map(\.day)).count
    }

    /// Whether a year with this many days of data gets the full letter.
    public static func qualifiesAsFullYear(dataDays: Int) -> Bool { dataDays >= fullYearMinimumDays }

    /// The year whose letter may be offered by itself on `today`: the year before, in the first `deliveryWindowDays`
    /// days of January; nil on every other day.
    public static func deliveryYear(today: String) -> Int? {
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[1] == 1, (1...deliveryWindowDays).contains(parts[2]) else { return nil }
        return parts[0] - 1
    }

    /// The letter a wearer who asks for it gets on `today`: early in a year whose own days are still few, the year
    /// before when it qualifies; otherwise this year, full once it qualifies, "so far" before; nil while even that
    /// has too few days.
    public static func onDemand(today: String, dataDaysThisYear: Int,
                                dataDaysLastYear: Int) -> (year: Int, kind: Kind)? {
        guard let year = Int(today.prefix(4)) else { return nil }
        if dataDaysThisYear < 30, qualifiesAsFullYear(dataDays: dataDaysLastYear) { return (year - 1, .fullYear) }
        if qualifiesAsFullYear(dataDays: dataDaysThisYear) { return (year, .fullYear) }
        if dataDaysThisYear >= soFarMinimumDays { return (year, .soFar) }
        return nil
    }

    // MARK: Building

    /// The letter of `year` as figures, nil when the year holds fewer than `soFarMinimumDays` days of data up to
    /// `today`. `goals` nil leaves the goals out.
    public static func build(year: Int, kind: Kind, days: [Day], sessions: [Session], goals: Goals?,
                             today: String) -> Letter? {
        let prefix = String(format: "%04d-", year)
        var byDay: [String: Day] = [:]
        for d in days where d.day.hasPrefix(prefix) && d.day <= today { byDay[d.day] = d }
        let inYear = byDay.keys.sorted().compactMap { byDay[$0] }
        let dataDays = inYear.filter(\.hasData).count
        guard dataDays >= soFarMinimumDays else { return nil }
        var n: [String: Double] = ["year": Double(year), "full": kind == .fullYear ? 1 : 0, "dataDays": Double(dataDays)]
        func month(_ day: String) -> Int { Int(day.dropFirst(5).prefix(2)) ?? 0 }

        // Sleep: the typical night and how it moved from the first month with enough nights to the last.
        let nights = inYear.compactMap { d in d.sleepMin.flatMap { $0 > 0 ? (month(d.day), $0) : nil } }
        n["nights"] = Double(nights.count)
        if nights.count >= soFarMinimumDays, let med = median(nights.map(\.1)) {
            n["sleepMedian"] = med.rounded()
            let months = monthly(nights, reduce: median)
            for m in months { n["\(MonthKey.sleep)\(m.month)"] = m.value.rounded() }
            if let from = months.first, let to = months.last, from.month != to.month {
                n["sleepFromMonth"] = Double(from.month); n["sleepFromMin"] = from.value.rounded()
                n["sleepFromNights"] = Double(from.count)
                n["sleepToMonth"] = Double(to.month); n["sleepToMin"] = to.value.rounded()
                n["sleepToNights"] = Double(to.count)
            }
        }

        // Charge: the month it was highest and lowest on average, and the middle half of all days.
        let charges = inYear.compactMap { d in d.charge.map { (month(d.day), $0) } }
        let chargeMonths = monthly(charges, reduce: mean)
        for m in chargeMonths { n["\(MonthKey.charge)\(m.month)"] = m.value.rounded() }
        if chargeMonths.count >= 2, let high = chargeMonths.max(by: { $0.value < $1.value }),
           let low = chargeMonths.min(by: { $0.value < $1.value }), high.month != low.month,
           high.value.rounded() != low.value.rounded() {
            n["chargeHighMonth"] = Double(high.month); n["chargeHighMean"] = high.value.rounded()
            n["chargeHighDays"] = Double(high.count)
            n["chargeLowMonth"] = Double(low.month); n["chargeLowMean"] = low.value.rounded()
            n["chargeLowDays"] = Double(low.count)
        }
        if charges.count >= soFarMinimumDays, let q = quartiles(charges.map(\.1)) {
            n["chargeLow"] = q.low.rounded(); n["chargeHigh"] = q.high.rounded(); n["chargeDays"] = Double(charges.count)
        }

        // Effort: the middle half of all days.
        let efforts = inYear.compactMap(\.effort)
        if efforts.count >= soFarMinimumDays, let q = quartiles(efforts) {
            n["effortLow"] = q.low.rounded(); n["effortHigh"] = q.high.rounded(); n["effortDays"] = Double(efforts.count)
        }

        // Training: sessions and time.
        let yearSessions = sessions.filter { $0.day.hasPrefix(prefix) && $0.day <= today && $0.minutes > 0 }
        n["sessions"] = Double(yearSessions.count)
        n["trainingMin"] = yearSessions.reduce(0) { $0 + $1.minutes }.rounded()

        // Each month the strap covered, a month without a session among them; one it hardly covered stays away, so it
        // does not read as a month without training.
        let coveredDays = Dictionary(grouping: inYear.filter(\.hasData), by: { month($0.day) })
        let sessionsByMonth = Dictionary(grouping: yearSessions, by: { month($0.day) })
        for (m, covered) in coveredDays where covered.count >= monthMinimumDays {
            let rows = sessionsByMonth[m] ?? []
            n["\(MonthKey.trainingMin)\(m)"] = rows.reduce(0) { $0 + $1.minutes }.rounded()
            n["\(MonthKey.sessions)\(m)"] = Double(rows.count)
        }

        // The biggest change, from the first month with enough data to the last.
        if let change = biggestChange(inYear: inYear, sessions: yearSessions, month: month) {
            n["changeMeasure"] = Double(change.measure.rawValue)
            n["changeFromMonth"] = Double(change.from.month); n["changeFrom"] = change.from.value
            n["changeFromCount"] = Double(change.from.count)
            n["changeToMonth"] = Double(change.to.month); n["changeTo"] = change.to.value
            n["changeToCount"] = Double(change.to.count)
        }

        if let goals {
            n["goalsAchieved"] = Double(goals.achieved)
            n["waypoints"] = Double(goals.waypoints)
        }
        return Letter(year: year, kind: kind, numbers: n)
    }

    // MARK: Helpers

    struct MonthValue: Equatable { let month: Int; let value: Double; let count: Int }

    /// One value per month that holds at least `monthMinimumDays` readings, in calendar order.
    static func monthly(_ values: [(Int, Double)], reduce: ([Double]) -> Double?) -> [MonthValue] {
        let grouped = Dictionary(grouping: values, by: \.0)
        return grouped.keys.sorted().compactMap { m in
            guard let g = grouped[m], g.count >= monthMinimumDays, let v = reduce(g.map(\.1)) else { return nil }
            return MonthValue(month: m, value: v, count: g.count)
        }
    }

    static func biggestChange(inYear: [Day], sessions: [Session],
                              month: (String) -> Int) -> (measure: ChangeMeasure, from: MonthValue, to: MonthValue)? {
        var candidates: [(ChangeMeasure, MonthValue, MonthValue, Double)] = []
        func consider(_ measure: ChangeMeasure, _ months: [MonthValue]) {
            guard let from = months.first, let to = months.last, from.month != to.month, from.value > 0 else { return }
            candidates.append((measure, from, to, abs(to.value - from.value) / from.value))
        }
        consider(.restingHR, monthly(inYear.compactMap { d in d.restingHR.map { (month(d.day), $0) } }, reduce: mean)
            .map { MonthValue(month: $0.month, value: $0.value.rounded(), count: $0.count) })
        consider(.hrv, monthly(inYear.compactMap { d in d.hrv.map { (month(d.day), $0) } }, reduce: mean)
            .map { MonthValue(month: $0.month, value: $0.value.rounded(), count: $0.count) })
        // Training time a week, over the months the strap covered (enough days of data), so a month before the
        // first recording does not read as a month without training.
        let covered = Dictionary(grouping: inYear.filter(\.hasData), by: { month($0.day) })
            .filter { $0.value.count >= monthMinimumDays }
        let perMonth = Dictionary(grouping: sessions, by: { month($0.day) })
        let training = covered.keys.sorted().map { m -> MonthValue in
            let rows = perMonth[m] ?? []
            let minutes = rows.reduce(0) { $0 + $1.minutes }
            let weekly = minutes / (Double(covered[m]?.count ?? 1) / 7)
            return MonthValue(month: m, value: (weekly / 5).rounded() * 5, count: rows.count)
        }
        consider(.trainingMinutesPerWeek, training)
        guard let best = candidates.max(by: { $0.3 < $1.3 }), best.3 >= minimumChange,
              best.1.value != best.2.value else { return nil }
        return (best.0, best.1, best.2)
    }

    static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    /// The first and third quartile (nearest rank): the middle half of the values lies between them.
    static func quartiles(_ v: [Double]) -> (low: Double, high: Double)? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        func at(_ p: Double) -> Double { s[Int((Double(s.count - 1) * p).rounded())] }
        return (at(0.25), at(0.75))
    }
}
