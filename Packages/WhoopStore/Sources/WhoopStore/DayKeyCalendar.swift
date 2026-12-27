import Foundation

public extension Calendar {
    /// This calendar's time zone, week start and locale on the Gregorian calendar, which every stored
    /// `yyyy-MM-dd` key is written in (`StoreReader.localDayKey`, en_US_POSIX).
    ///
    /// A key built from, or read through, the device's own calendar is wrong wherever that calendar is not
    /// Gregorian: a Thai iPhone defaults to the Buddhist calendar, where today's components read 2569-11-28 and
    /// the key "2026-11-28" names a day in 1483. Every helper that turns a date into a day key or back takes
    /// its calendar through this, so the time zone still follows the wearer while the numbering never does.
    var gregorianForDayKeys: Calendar {
        if identifier == .gregorian { return self }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        gregorian.locale = locale
        gregorian.firstWeekday = firstWeekday
        gregorian.minimumDaysInFirstWeek = minimumDaysInFirstWeek
        return gregorian
    }

    /// The local day holding `date` in this calendar's time zone: its `yyyy-MM-dd` key and its [start, end) span, both
    /// from ONE Gregorian calendar, so the two cannot name neighbouring days. A calendar day: 23 or 25 h across a
    /// daylight-saving change.
    func dayKeySpan(containing date: Date) -> (key: String, start: Date, end: Date) {
        let gregorian = gregorianForDayKeys
        let start = gregorian.startOfDay(for: date)
        // The day's own end, not `start` plus a day: where a clock change skips midnight the day starts at 01:00,
        // and a day later is 01:00 of the next one.
        let end = gregorian.dateInterval(of: .day, for: date)?.end ?? start.addingTimeInterval(86_400)
        let parts = gregorian.dateComponents([.year, .month, .day], from: start)
        return (String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0), start, end)
    }
}

/// The one reading of a `yyyy-MM-dd` day key into its numbers.
public enum DayKeyNumbers {
    /// `[year, month, day]` of a real Gregorian day, or an empty array for anything else.
    ///
    /// The copies this replaces split on "-" and kept whatever parsed as a number, and a calendar then rolled an
    /// impossible day forward without a word: "2026-02-30" became the 2nd of March. Two readers of the coach's
    /// own dates did exactly that (`StudioDay.date`, `AICoachEngine.parseSetupDay`, fixed 2026-12-17). Here a
    /// month outside 1 to 12, a day past the month's end, a fourth field or a field of the wrong length (a year
    /// other than four digits, a month or a day of more than two) gives no numbers at all. The empty
    /// array instead of nil keeps every caller's existing `guard parts.count == 3` as its one check.
    public static func of(_ key: some StringProtocol) -> [Int] {
        let fields = key.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }),
              fields[0].count == 4, fields[1].count <= 2, fields[2].count <= 2,
              let year = Int(fields[0]), let month = Int(fields[1]), let day = Int(fields[2]),
              (1...9999).contains(year), (1...12).contains(month),
              day >= 1, day <= daysIn(month: month, year: year)
        else { return [] }
        return [year, month, day]
    }

    /// Days in a Gregorian month, leap years included.
    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) && isASCII }
}
