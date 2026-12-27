import Foundation
import StrandDesign

/// The coach brief the app keeps in the App Group (`CoachBriefScheduler.publishToWidget`), with the moment it was
/// written. The Coach Brief widget and Forge Today both read it here, so neither can show an old brief as today's:
/// one names its day, the other leaves it out.
public struct WidgetCoachBrief: Equatable {
    public static let textKey = "coachBrief.widgetText"
    public static let dateKey = "coachBrief.widgetDate"

    public var text: String
    /// Nil for a brief stored without its moment; it cannot claim to be today's.
    public var written: Date?

    public init(text: String, written: Date?) {
        self.text = text
        self.written = written
    }

    public static func load(_ defaults: UserDefaults? = UserDefaults(suiteName: WidgetSnapshot.suiteName)) -> WidgetCoachBrief? {
        guard let text = defaults?.string(forKey: textKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return WidgetCoachBrief(text: text, written: defaults?.object(forKey: dateKey) as? Date)
    }

    /// Whether the brief was written on the app's day of `now`, which rolls at 04:00.
    public func isToday(at now: Date, calendar: Calendar = .current) -> Bool {
        guard let written else { return false }
        return WidgetDay.key(written, calendar: calendar) == WidgetDay.key(now, calendar: calendar)
    }

    /// "Yesterday", a weekday or "5 days ago" for a brief that is not today's, in the widgets' own words
    /// (`ScoreFreshness`); nil for today's.
    public func age(at now: Date) -> String? {
        guard let written, !isToday(at: now) else { return nil }
        return ScoreFreshness.text(scoreDay: WidgetDay.key(written), asOf: written, now: now)
    }

    /// The first sentence without its bold marks, for a widget with room for one line.
    public var firstSentence: String {
        let plain = text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let line = plain.split(separator: "\n").first.map(String.init) ?? plain
        if let end = line.firstIndex(where: { ".!?".contains($0) }) { return String(line[...end]) }
        return line
    }
}
