import Foundation

/// The Deep Timeline uses local day boundaries. Its caller selects the initial logical day.
public enum TimelineDay {
    public static func start(_ date: Date, offset: Int, calendar: Calendar = .current) -> Date {
        let target = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        return calendar.startOfDay(for: target)
    }

    /// The start in `calendar`'s zone of the local date `dayStart` begins in `oldZone`: a new time zone keeps the
    /// shown date, unless that date is still ahead there (`today`), which shows today.
    public static func moved(_ dayStart: Date, from oldZone: TimeZone, today: Date, calendar: Calendar = .current) -> Date {
        var old = calendar
        old.timeZone = oldZone
        let date = old.dateComponents([.era, .year, .month, .day], from: dayStart)
        // Noon, which no clock change skips, then that day's first instant.
        let noon = calendar.date(from: DateComponents(era: date.era, year: date.year, month: date.month, day: date.day, hour: 12))
        return min(calendar.startOfDay(for: noon ?? dayStart), today)
    }
}
