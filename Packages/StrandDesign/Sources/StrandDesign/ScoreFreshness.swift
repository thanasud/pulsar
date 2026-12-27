import Foundation

// Analysis migration required: no. Presentation of stored scores; moved out of `WatchScoreSnapshot.swift` so the
// Android core compiles the same rule (`Packages/NoopCoreJNI/Sources/NoopCore/Shared/ScoreFreshness.swift`).

// MARK: - How fresh a score is, for every surface off the app's pages

/// One rule for how old a score may look outside the app: the watch, its complications and the phone's widgets all
/// ask here, so a recovery from yesterday never reads as today's on one of them while another names its age
/// (decision 3 of the app-wide review, 2026-12-17).
///
/// - `isStale`: older than about a day and a half; the surface stops presenting the number (a dash) and names its age.
/// - `text`: a short recency label, by the day the score is ABOUT when known ("Today", "Yesterday", a weekday,
///   "5 days ago"), else by the build age ("2h ago").
/// - `isFreshToday`: the score describes today, so the label adds nothing and can be left out. Display code keys off
///   this, never off the localized text.
public enum ScoreFreshness {
    /// ~36h, not 24h: scores anchor on a logical day and Rest in particular lands the morning after, so a little past
    /// a full day is normal. Beyond this it is almost certainly a phone that has not run for a while.
    static let stalenessThreshold: TimeInterval = 36 * 3600

    public static func isStale(asOf: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(asOf) > stalenessThreshold
    }

    /// The semantic freshness buckets behind `text`; `isFreshToday` switches on them.
    enum Kind: Equatable {
        case today
        case yesterday
        case weekday(Date)
        case daysAgo(Int)
        case builtJustNow
        case builtMinutesAgo(Int)
        case builtHoursAgo(Int)
        case builtDaysAgo(Int)
    }

    /// The hour the app's day rolls (04:00 local): `LogicalDay.rolloverHour` in StrandCore, which this package cannot
    /// import. A score day is a LOGICAL day key, so "today" is measured from the logical day of `now`, or every surface
    /// would call today's scores "Yesterday" from midnight to 04:00. `NoopCoreTests` asserts the two stay equal.
    static let dayRolloverHour = 4

    /// Prefers `scoreDay` (the day the scores are ABOUT), so the label reads "Today" / "Yesterday" / a weekday rather
    /// than implying live numbers; falls back to the build age of `asOf` when no day is known.
    static func kind(scoreDay: String?, asOf: Date, now: Date, calendar: Calendar = .current) -> Kind {
        if let scoreDay, let scored = dayKeyFormatter.date(from: scoreDay) {
            let logicalNow = now.addingTimeInterval(-Double(dayRolloverHour) * 3_600)
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: scored),
                                               to: calendar.startOfDay(for: logicalNow)).day ?? 0
            if days == 0 { return .today }
            if days == 1 { return .yesterday }
            // Within the last week a weekday name ("Mon") is the most readable; past that, a plain count.
            if days <= 6 { return .weekday(scored) }
            return .daysAgo(max(days, 0))
        }
        let age = now.timeIntervalSince(asOf)
        if age < 60 { return .builtJustNow }
        if age < 3600 { return .builtMinutesAgo(Int(age / 60)) }
        if age < 86_400 { return .builtHoursAgo(Int(age / 3600)) }
        return .builtDaysAgo(Int(age / 86_400))
    }

    #if !NOOP_CORE
    public static func text(scoreDay: String?, asOf: Date, now: Date = Date()) -> String {
        text(kind(scoreDay: scoreDay, asOf: asOf, now: now))
    }

    /// The age of a score about `day` beside that score, in the same words: nil while it is today's and the snapshot
    /// is not stale. Without a day an older snapshot makes no claim unless it is stale; then its build age is all
    /// there is. The widgets (`WidgetSnapshot.chargeAge`) and Android's widgets (`widgets.scoreAge`) read it.
    public static func ageText(of day: String?, asOf: Date, now: Date = Date()) -> String? {
        ageKind(of: day, asOf: asOf, now: now).map { text($0) }
    }

    static func text(_ kind: Kind) -> String {
        switch kind {
        case .today:                  return String(localized: "Today", bundle: .module)
        case .yesterday:              return String(localized: "Yesterday", bundle: .module)
        case .weekday(let scored):
            let f = DateFormatter()
            f.dateFormat = "EEE"
            return f.string(from: scored)
        case .daysAgo(let days):      return String(localized: "\(days) days ago", bundle: .module)
        case .builtJustNow:           return String(localized: "just now", bundle: .module)
        case .builtMinutesAgo(let m): return String(localized: "\(m)m ago", bundle: .module)
        case .builtHoursAgo(let h):   return String(localized: "\(h)h ago", bundle: .module)
        case .builtDaysAgo(let d):    return String(localized: "\(d)d ago", bundle: .module)
        }
    }
    #endif

    /// The kind behind `ageText`, for a host that words it itself (Android names the age from its own resources).
    static func ageKind(of day: String?, asOf: Date, now: Date) -> Kind? {
        let stale = isStale(asOf: asOf, now: now)
        guard let day else { return stale ? kind(scoreDay: nil, asOf: asOf, now: now) : nil }
        if isFreshToday(scoreDay: day, asOf: asOf, now: now) && !stale { return nil }
        return kind(scoreDay: day, asOf: asOf, now: now)
    }

    public static func isFreshToday(scoreDay: String?, asOf: Date, now: Date = Date()) -> Bool {
        switch kind(scoreDay: scoreDay, asOf: asOf, now: now) {
        case .today, .builtJustNow: return true
        default:                    return false
        }
    }

    /// Shared "YYYY-MM-DD" parser for a score day. Fixed locale + POSIX so it round-trips the phone's
    /// `Repository.localDayKey` keys regardless of region settings.
    static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
