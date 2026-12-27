import Foundation
import WhoopStore

/// The logical day: the calendar date of `now`, or the date before while the local clock reads earlier than the
/// rollover hour, so the small hours after midnight still read as the day before (#144). The ONE definition of the
/// app's day boundary, for the Apple apps (through `Repository.logicalDayKey`) and the Android core alike. Every
/// "which day is it" and "which day does this moment belong to" goes through here with the clock passed in: Today,
/// food, water and the cycle page.
public enum LogicalDay {
    /// The hour the LOGICAL day rolls (04:00 local). Between midnight and this hour, "Today" stays put.
    public static let rolloverHour = 4

    /// The logical day of `now`, as noon of that day in `calendar`'s zone. Read only its calendar date
    /// (`StoreReader.localDayKey`, `startOfDay`, `date(byAdding: .day, ...)`), never its time.
    ///
    /// The boundary is the local wall clock, not elapsed time: subtracting four hours of seconds put 04:00-05:00
    /// on a spring-forward day on the day before, and 03:00-04:00 on a fall-back day on the new day. Noon is the
    /// anchor because daylight-saving changes happen overnight, so noon is hours from the nearest one and a
    /// one-hour shift around it stays on the same date.
    public static func date(_ now: Date, rolloverHour: Int = rolloverHour, calendar: Calendar = .current) -> Date {
        let dayStart = calendar.startOfDay(for: now)
        let logicalStart = calendar.component(.hour, from: now) < rolloverHour
            ? calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
            : dayStart
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: logicalStart) ?? logicalStart
    }

    /// `yyyy-MM-dd` key for the logical day of `now`. Also the day a logged moment belongs to: a drink at 01:30
    /// counts to the evening before, one at 04:30 to the new day.
    public static func key(_ now: Date, rolloverHour: Int = rolloverHour) -> String {
        StoreReader.localDayKey(date(now, rolloverHour: rolloverHour))
    }

    /// The `count` logical days ending on `now`'s, oldest first, each as `date` returns it. Calendar-day steps, so
    /// a 23- or 25-hour day neither repeats nor skips a date.
    public static func days(endingAt now: Date, count: Int, rolloverHour: Int = rolloverHour,
                            calendar: Calendar = .current) -> [Date] {
        let today = date(now, rolloverHour: rolloverHour, calendar: calendar)
        return (0..<max(1, count)).map { index in
            let back = max(1, count) - 1 - index
            let day = calendar.date(byAdding: .day, value: -back, to: today) ?? today
            return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        }
    }

    /// `yyyy-MM-dd` keys of the `count` logical days ending on `now`'s, oldest first (`days(endingAt:)`): today is
    /// the last, yesterday the one before. One `now` for all of them, so they cannot straddle a rollover.
    public static func keys(endingAt now: Date, count: Int, rolloverHour: Int = rolloverHour) -> [String] {
        days(endingAt: now, count: count, rolloverHour: rolloverHour).map(StoreReader.localDayKey)
    }

    /// The moment with `time`'s clock time that belongs to the logical day `day`: a clock time before the rollover
    /// lies on the calendar date after `day`. A time picked or copied onto a day stays on that day this way, where
    /// "01:00 on the 3rd" would otherwise belong to the 2nd. Nil for a key that is not a day.
    public static func moment(onDay day: String, timeOf time: Date, calendar: Calendar = .current,
                              rolloverHour: Int = rolloverHour) -> Date? {
        let parts = DayKeyNumbers.of(day)
        guard parts.count == 3 else { return nil }
        let calendar = calendar.gregorianForDayKeys
        let clock = calendar.dateComponents([.hour, .minute, .second], from: time)
        let hour = clock.hour ?? 12
        guard let base = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let date = hour < rolloverHour ? calendar.date(byAdding: .day, value: 1, to: base) : base else { return nil }
        return calendar.date(bySettingHour: hour, minute: clock.minute ?? 0, second: clock.second ?? 0, of: date)
    }
}
