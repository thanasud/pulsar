import Foundation

/// The app's day for the widget extension, which links neither StrandCore nor the store: the local date, rolling at
/// 04:00 like Today's (`LogicalDay` in StrandCore, the rule this repeats; `WidgetSnapshotTests` asserts the two agree
/// and `NoopCoreTests` that the hour is one). A widget asks here whether stored figures are still today's and when to
/// draw again, so food logged at 23:00 is still today's at 01:00, as on the Food page.
public enum WidgetDay {
    /// The logical day of `now`, as noon of that day. The boundary is the wall clock, not four hours of seconds, which
    /// are three or five on the nights the clocks change.
    public static func date(_ now: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: now)
        let day = calendar.component(.hour, from: now) < ScoreFreshness.dayRolloverHour
            ? calendar.date(byAdding: .day, value: -1, to: start) ?? start
            : start
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    /// `yyyy-MM-dd` of the logical day of `now`, on the Gregorian calendar every stored day key is written in.
    public static func key(_ now: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date(now, calendar: gregorian))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The next moment the day rolls: when a widget must draw again, because today's figures stop being today's.
    public static func nextTurn(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: ScoreFreshness.dayRolloverHour, minute: 0, second: 0),
                          matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
    }
}
