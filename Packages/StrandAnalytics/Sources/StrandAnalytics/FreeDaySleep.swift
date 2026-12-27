import Foundation
import WhoopStore

// FreeDaySleep.swift: how much later (or earlier) the wearer sleeps on free days than on work days.
//
// Pure and database-free; it reads main nights (`BedtimeRegularity.mainNights`), never raw samples.
//
// The measure is the one the sleep literature uses: the difference between the middle of the night on free days and
// on work days. Wittmann M, Dinich J, Merrow M, Roenneberg T (2006), "Social jetlag: misalignment of biological and
// social time", Chronobiology International 23(1-2):497-509, doi 10.1080/07420520500545979, names the discrepancy
// between work and free days. The middle of the night on free days as the marker of a person's own timing goes back to
// Roenneberg T, Wirz-Justice A, Merrow M (2003), "Life between clocks: daily temporal patterns of human chronotypes",
// Journal of Biological Rhythms 18(1):80-90, which also reports that late types gather a sleep debt in the working week
// and make it up on free days. Later work therefore corrects the free-day figure for that extra sleep; this one is
// NOT corrected, because it says when the wearer sleeps, not what their type is. Both were read as abstracts only.
//
// People on shifts have no fixed weekend and their own questionnaire (Juda M, Vetter C, Roenneberg T (2013), Journal of
// Biological Rhythms 28(2):130-140), so the free weekdays are the wearer's to choose. A rota that changes from week to
// week does not fit fixed weekdays; its nights scatter and then nothing is stated (`minimumAgreement`).
//
// ASSUMPTIONS, not published figures: `spanDays`, `minimumNights`, `sameTimeMinutes`, `minimumAgreement`, `roundingMin`.

public enum FreeDaySleep {

    /// The setting's key: the free weekdays as "1,7" (1 Sunday to 7 Saturday, as `Calendar` counts them).
    public static let settingsKey = "sleep.freeDays"
    /// Saturday and Sunday, until the wearer says otherwise.
    public static let defaultWeekdays: Set<Int> = [1, 7]
    /// The nights compared: the last twelve weeks, long enough for a dozen weekends, short enough to be about now.
    public static let spanDays = 84
    /// Nights of each kind before anything is said.
    public static let minimumNights = 4
    /// Below this many minutes the two kinds of day read as the same time.
    public static let sameTimeMinutes = 15
    /// The difference is stated in steps of this many minutes.
    static let roundingMin = 5
    /// How closely the nights of one kind must agree on the clock before they have a usual time: the length of their
    /// mean direction, 1 when all are alike and 0 when they are spread all round the clock.
    static let minimumAgreement = 0.5

    /// The usual night of one kind of day. Minutes count from the midnight before the wake day, so an evening is
    /// negative (23:30 is -30) and a bar drawn from `onsetMin` to `wakeMin` never wraps.
    public struct Usual: Equatable, Sendable {
        public let nights: Int
        public let onsetMin: Int
        public let wakeMin: Int
    }

    public struct Summary: Equatable, Sendable {
        /// Nights inside the span, whether or not they are enough.
        public let freeNights: Int
        public let workNights: Int
        /// Nil until both kinds have a usual time.
        public let comparison: Comparison?
    }

    public struct Comparison: Equatable, Sendable {
        public let free: Usual
        public let work: Usual
        /// Minutes the middle of a free night lies after the middle of a work night, in steps of five; negative
        /// earlier.
        public let shiftMin: Int
        /// The clock axis both bars sit on, on even hours, with a mark every `tickMin`.
        public let axisFromMin: Int
        public let axisToMin: Int
        public let tickMin: Int

        public var isSameTime: Bool { abs(shiftMin) < FreeDaySleep.sameTimeMinutes }
        public var ticks: [Int] { Array(stride(from: axisFromMin, through: axisToMin, by: tickMin)) }
    }

    // MARK: The setting

    /// The free weekdays a stored setting names. Anything that is not one to six weekdays falls back to the weekend:
    /// with none or all of them free there would be nothing to compare.
    public static func weekdays(stored: String?) -> Set<Int> {
        guard let stored else { return defaultWeekdays }
        let days = Set(stored.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { (1...7).contains($0) })
        return (1...6).contains(days.count) ? days : defaultWeekdays
    }

    public static func stored(_ weekdays: Set<Int>) -> String {
        weekdays.sorted().map(String.init).joined(separator: ",")
    }

    /// The set after a tap on one weekday; unchanged when the tap would leave none free or all of them.
    public static func toggled(_ weekday: Int, in weekdays: Set<Int>) -> Set<Int> {
        let next = weekdays.symmetricDifference([weekday])
        return (1...6).contains(next.count) ? next : weekdays
    }

    // MARK: The comparison

    /// The nights of the `spanDays` up to `endDay`, split by the weekday they END on: a night belongs to the day the
    /// wearer can or cannot sleep into.
    /// - Parameter minuteOfDay: local minutes after midnight for an instant, with the zone's offset at that instant.
    public static func summary(nights: [BedtimeRegularity.MainNight], endDay: String, freeWeekdays: Set<Int>,
                               minuteOfDay: (Int) -> Int) -> Summary {
        let startDay = HealthspanWindow.dayKey(endDay, plus: -(spanDays - 1))
        var free: [(onset: Int, wake: Int)] = [], work: [(onset: Int, wake: Int)] = []
        for n in nights where n.day >= startDay && n.day <= endDay {
            guard let weekday = weekday(n.day) else { continue }
            let clock = (onset: minuteOfDay(n.onsetTs), wake: minuteOfDay(n.wakeTs))
            if freeWeekdays.contains(weekday) { free.append(clock) } else { work.append(clock) }
        }
        return Summary(freeNights: free.count, workNights: work.count, comparison: comparison(free: free, work: work))
    }

    private static func comparison(free: [(onset: Int, wake: Int)], work: [(onset: Int, wake: Int)]) -> Comparison? {
        guard let f = usual(free), let w = usual(work) else { return nil }
        // Both bars on one line: the free night is placed the short way round from the work night.
        let exact = circular(f.middle - w.middle)
        let onAxis = { (u: (middle: Double, half: Double), middle: Double, n: Int) in
            Usual(nights: n, onsetMin: Int((middle - u.half).rounded()), wakeMin: Int((middle + u.half).rounded()))
        }
        let workNight = onAxis(w, w.middle, work.count)
        let freeNight = onAxis(f, w.middle + exact, free.count)
        let from = Int((Double(min(workNight.onsetMin, freeNight.onsetMin)) / 120).rounded(.down)) * 120
        let to = Int((Double(max(workNight.wakeMin, freeNight.wakeMin)) / 120).rounded(.up)) * 120
        return Comparison(free: freeNight, work: workNight,
                          shiftMin: Int((exact / Double(roundingMin)).rounded()) * roundingMin,
                          axisFromMin: from, axisToMin: to, tickMin: to - from > 720 ? 240 : 120)
    }

    /// The usual middle of these nights (minutes from midnight, -720 to 720) and half their usual length. The middle is the mean
    /// direction on the clock face, so 23:50 and 00:10 average to midnight.
    private static func usual(_ nights: [(onset: Int, wake: Int)]) -> (middle: Double, half: Double)? {
        guard nights.count >= minimumNights else { return nil }
        var x = 0.0, y = 0.0, length = 0.0
        for n in nights {
            let minutes = Double(((n.wake - n.onset) % 1_440 + 1_440) % 1_440)
            let angle = (Double(n.onset) + minutes / 2) / 1_440 * 2 * .pi
            x += cos(angle); y += sin(angle); length += minutes
        }
        let count = Double(nights.count)
        guard (x * x + y * y).squareRoot() / count >= minimumAgreement else { return nil }
        return (circular(atan2(y, x) / (2 * .pi) * 1_440), length / count / 2)
    }

    /// Minutes the short way round a 24-hour clock, in -720 ..< 720.
    private static func circular(_ minutes: Double) -> Double {
        var m = minutes.truncatingRemainder(dividingBy: 1_440)
        if m >= 720 { m -= 1_440 } else if m < -720 { m += 1_440 }
        return m
    }

    /// The weekday of a "yyyy-MM-dd" key, 1 Sunday to 7 Saturday.
    static func weekday(_ day: String) -> Int? {
        let parts = DayKeyNumbers.of(day)
        guard parts.count == 3 else { return nil }
        guard let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return utc.component(.weekday, from: date)
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? c.timeZone
        return c
    }()
}
