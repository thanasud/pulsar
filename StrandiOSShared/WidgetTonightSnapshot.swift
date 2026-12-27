import Foundation
import StrandDesign

/// The coming nights for the Tonight widget: when to go to bed for a full night, the next alarm that will ring and
/// whether the strap needs a charge first. The app writes it from the resolvers its own screens read
/// (`TonightWidgetPublisher`); the widget only picks what is true at the moment it draws.
public struct WidgetTonightSnapshot: Codable, Equatable {
    /// The bedtime of one of the app's days (`WidgetDay`, rolling at 04:00).
    public struct Night: Codable, Equatable {
        public var day: String
        public var bedtime: Date

        public init(day: String, bedtime: Date) {
            self.day = day
            self.bedtime = bedtime
        }
    }

    /// Several nights ahead, so the widget is right in a week in which the app stays closed.
    public var nights: [Night]
    /// The next alarm that will really ring; nil when none is set or none reaches the strap.
    public var alarm: Date?
    /// Until when the strap should be charged because it will not last the night; nil when it will.
    public var chargeUntil: Date?
    /// The wearer's Clock setting, which the extension cannot read.
    public var uses24Hour: Bool

    public init(nights: [Night], alarm: Date?, chargeUntil: Date?, uses24Hour: Bool) {
        self.nights = nights
        self.alarm = alarm
        self.chargeUntil = chargeUntil
        self.uses24Hour = uses24Hour
    }

    public static let storageKey = "noop.widget.tonight"
    public static let widgetKind = "NOOPTonightWidget"

    /// The bedtime of the night `now` belongs to: at 01:00 still the one just past, as on the Sleep page.
    public func bedtime(at now: Date, calendar: Calendar = .current) -> Date? {
        let day = WidgetDay.key(now, calendar: calendar)
        return nights.first { $0.day == day }?.bedtime
    }

    /// The alarm while it is still to come. One that has rung is not replaced by a guess at the next.
    public func alarm(at now: Date) -> Date? { alarm.flatMap { $0 > now ? $0 : nil } }

    /// Whether to say that the strap needs a charge before bed.
    public func chargeFirst(at now: Date) -> Bool { chargeUntil.map { $0 > now } ?? false }

    /// The moments after `now` at which the widget reads differently: bedtime reached, the alarm rung, the charge note
    /// over, the day turned.
    public func turns(after now: Date, calendar: Calendar = .current) -> [Date] {
        var moments = nights.map(\.bedtime) + [alarm, chargeUntil].compactMap { $0 }
        var turn = now
        for _ in nights {
            turn = WidgetDay.nextTurn(after: turn, calendar: calendar)
            moments.append(turn)
        }
        return Array(Set(moments.filter { $0 > now })).sorted()
    }

    /// A time of day in the wearer's clock, with the weekday when it is more than a day away, as the app words an alarm.
    public func clock(_ date: Date, now: Date, locale: Locale = .current, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        let day = date.timeIntervalSince(now) > 24 * 3600 ? "EEE" : ""
        formatter.setLocalizedDateFormatFromTemplate(day + (uses24Hour ? "Hmm" : "hmm"))
        return formatter.string(from: date)
    }

    public static func load(_ defaults: UserDefaults? = UserDefaults(suiteName: WidgetSnapshot.suiteName)) -> WidgetTonightSnapshot? {
        defaults?.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(WidgetTonightSnapshot.self, from: $0) }
    }

    /// Writes the snapshot when it differs from the stored one. True when it wrote, so the caller asks WidgetKit for a
    /// new timeline only then.
    @discardableResult
    public func save(_ defaults: UserDefaults? = UserDefaults(suiteName: WidgetSnapshot.suiteName)) -> Bool {
        guard let defaults, Self.load(defaults) != self, let encoded = try? JSONEncoder().encode(self) else { return false }
        defaults.set(encoded, forKey: Self.storageKey)
        return true
    }
}
