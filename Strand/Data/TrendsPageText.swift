import Foundation
import StrandAnalytics

/// The sentences of the Trends page, one wording for the iPhone, the Mac and Android (op `trends.page`). They say what
/// the figures show and nothing about why: no cause, no advice. Analysis migration required: no.
enum TrendsPageText {
    // MARK: The headline

    /// The two halves of the headline, Strain first, then Recovery. Under 28 days with a Recovery it says that there is
    /// too little to go by yet.
    static func headline(_ s: TrendsSummary) -> String {
        guard s.points.contains(where: { $0.charge != nil || $0.effort != nil || $0.rest != nil }) else {
            return String(localized: "Nothing was recorded in this time.")
        }
        guard s.hasReference else { return String(localized: "Your history is still short.") }
        let said = [load(s.load), recovery(s.recovery)].compactMap { $0 }.joined(separator: " ")
        return said.isEmpty ? String(localized: "There is too little in this time to compare.") : said
    }

    private static func load(_ load: TrendsLoad) -> String? {
        switch load {
        case .more: return String(localized: "More Effort than before.")
        case .less: return String(localized: "Less Effort than before.")
        case .same: return String(localized: "About as much Effort as before.")
        case .rising: return String(localized: "Your Effort rose over this time.")
        case .falling: return String(localized: "Your Effort fell over this time.")
        case .unclear: return String(localized: "Your Effort went neither clearly up nor down.")
        case .unknown: return nil
        }
    }

    private static func recovery(_ recovery: TrendsRecovery) -> String? {
        switch recovery {
        case .normal: return String(localized: "Your Charge is where it usually is.")
        case .below: return String(localized: "Your Charge is lower than usual.")
        case .above: return String(localized: "Your Charge is higher than usual.")
        case .rising: return String(localized: "Your Charge rose over this time.")
        case .falling: return String(localized: "Your Charge fell over this time.")
        case .unclear: return String(localized: "Your Charge went neither clearly up nor down.")
        case .unknown: return nil
        }
    }

    /// What the headline is measured against.
    static func headlineNote(_ s: TrendsSummary, spanDays: Int?) -> String {
        // Said once for the whole page: averages, comparisons and balance leave the unfinished day out.
        let untilYesterday = s.effort == nil ? nil : String(localized: "Today is not over yet, so Effort and steps count up to yesterday.")
        guard s.hasReference else {
            let short = String(localized: "Days with a Charge in the last three months: \(s.referenceCount). From \(TrendsRank.minimumReferenceDays) on, this page also says what is usual for you. Until then it shows what is there.")
            return [short, untilYesterday].compactMap { $0 }.joined(separator: " ")
        }
        var parts: [String] = []
        if [.more, .less, .same].contains(s.load), let spanDays {
            parts.append(String(localized: "Compared with the \(spanDays) days before") + ".")
        }
        if [.below, .normal, .above].contains(s.recovery) {
            parts.append(String(localized: "Usual is the middle half of your last three months."))
        }
        return (parts + [untilYesterday].compactMap { $0 }).joined(separator: " ")
    }

    // MARK: Next morning and balance

    static func nextMorning(_ next: TrendsNextMorning?) -> String {
        guard let next else {
            return String(localized: "After ten hard days, your Charge on the mornings after them stands here.")
        }
        return String(localized: "The morning after your hardest days your Charge averaged \(whole(next.afterHard)), after the other days \(whole(next.afterOther)).")
    }

    static func nextMorningBasis(_ next: TrendsNextMorning) -> String {
        String(localized: "Last 12 months. Hard days: \(next.hardDays). Other days: \(next.otherDays).")
    }

    static func zone(_ zone: TrendsBalanceZone) -> String {
        switch zone {
        case .harder: return String(localized: "Effort higher")
        case .balanced: return String(localized: "Balanced")
        case .easier: return String(localized: "Charge higher")
        }
    }

    static var balanceNote: String {
        String(localized: "One bar per week: how far Effort and Charge stood apart, each measured against your own last 90 days.")
    }

    // MARK: Changes

    /// "Up from 48 ms before", against the stretch before or the year.
    static func change(_ notable: TrendsChangeEngine.Notable, now: Double, text: (Double) -> String) -> String {
        let was = text(notable.reference), up = now > notable.reference
        switch notable.baseline {
        case .before: return up ? String(localized: "Up from \(was) before") : String(localized: "Down from \(was) before")
        case .year: return up ? String(localized: "Above your average of \(was) over the year")
            : String(localized: "Below your average of \(was) over the year")
        }
    }

    /// What stands in place of the rows when none is listed.
    static func noChange(_ rows: [TrendsChangeEngine.Row], spanDays: Int?) -> String {
        if spanDays == nil { return String(localized: "This is your whole history, so there is nothing before it to compare with.") }
        return rows.contains(where: \.judged)
            ? String(localized: "Everything stayed within what is usual for you.")
            : String(localized: "There is too little before this time to say what is usual for you.")
    }

    // MARK: Slow values and patterns

    static func direction(_ months: [TrendsMonth]) -> String {
        switch SeriesDirection.read(months.compactMap(\.mean)) {
        case .rising?: return String(localized: "Rising over 12 months")
        case .falling?: return String(localized: "Falling over 12 months")
        case .unclear?: return String(localized: "No clear direction over 12 months")
        case nil: return String(localized: "Too few months for a direction yet")
        }
    }

    static func weekdays(_ profile: TrendsWeekdays, name: (Int) -> String) -> String {
        guard let high = profile.highest, let low = profile.lowest else {
            return String(localized: "From four of every weekday on, your week shows here.")
        }
        return String(localized: "Highest: \(name(high)). Lowest: \(name(low)).")
    }

    // MARK: Markers

    static func marker(_ marker: TrendsMarker) -> String {
        switch marker.kind {
        case .strapChange: return marker.detail ?? String(localized: "Another strap")
        case .sick: return String(localized: "Sick")
        case .gap: return String(localized: "No data")
        case .timeZone: return String(localized: "New time zone")
        case .travel: return String(localized: "Travel")
        case .alcohol: return String(localized: "Alcohol")
        }
    }

    static func whole(_ value: Double) -> String { String(Int(value.rounded())) }
}
