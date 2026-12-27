import Foundation
import StrandAnalytics

/// Trends' "did it move" for Android (`trends.window.*`), through the resolvers the iPhone reads (decision
/// 2026-11-15), so the two phones cannot split, gate or measure a move differently. No store: Android sends the
/// readings it already shows as `points`, `[[day, value], ...]` with `yyyy-MM-dd` day keys.
///
/// - `trends.window.halves`: a chart card's chip (`TrendWindow.halves`, the iPhone's `TrendsView.periodChange`).
///   The days are parsed in UTC, as the iPhone's chart parses its stored day strings.
/// - `trends.window.span`: `span` days ending on `today` against the `span` days before (`WhatChanged.change`).
///
/// Both answer the move (`TrendWindowChange`) or `null` where a half is too thin to compare.
///
/// - `trends.window.weekly`: the points as one mean per calendar week, dated at the week's first reading, with the
///   week starting on `firstWeekday` (1 Sunday, 2 Monday), as the iPhone's `ForgeTrendsView.weeklyMeans` draws a
///   range of three months or more. Display only: answers `[[day, value], ...]`.
/// - `trends.window.buckets`: the line of a range as the iPhone draws it (`TrendLongView.line`): every day under three
///   months, weekly means up to two years, monthly means beyond, chosen from the range's `spanDays` (omitted for all
///   history: the span the points reach to `today`).
///   Answers `{"granularity": "day|week|month", "points": [{day, value, count}]}`.
/// - `trends.window.jump`: the week step of "Week by week" that holds `day` (`TrendLongView.weekOffset`), and whether
///   the two-year range is worth offering for the history's `earliest` day. Answers `{"offset": n, "twoYears": bool}`.
enum CoreTrendWindow {

    static func run(_ op: String, _ args: [String: Any]) -> String? {
        switch op {
        case "trends.window.halves":
            let series = points(args).compactMap { p in utc.date(from: p.day).map { (key: $0, value: p.value) } }
            return answer(TrendWindow.halves(of: series))
        case "trends.window.weekly":
            return CoreRead.json(weeklyMeans(points(args), firstWeekday: (args["firstWeekday"] as? NSNumber)?.intValue ?? 2)
                .map { WeekPoint(day: $0.day, value: $0.value) })
        case "trends.window.buckets":
            let line = TrendLongView.line(points(args), today: args["today"] as? String ?? "",
                                          spanDays: (args["spanDays"] as? NSNumber)?.intValue,
                                          firstWeekday: (args["firstWeekday"] as? NSNumber)?.intValue ?? 2)
            struct Line: Encodable { let granularity: String; let points: [TrendLongView.Bucket] }
            return CoreRead.json(Line(granularity: line.granularity.rawValue, points: line.buckets))
        case "trends.window.jump":
            let today = args["today"] as? String ?? ""
            let earliest = args["earliest"] as? String
            struct Jump: Encodable { let offset: Int; let twoYears: Bool }
            let offset = (args["day"] as? String).map {
                TrendLongView.weekOffset(to: $0, today: today,
                                         firstWeekday: (args["firstWeekday"] as? NSNumber)?.intValue ?? 2,
                                         earliestDay: earliest)
            } ?? 0
            return CoreRead.json(Jump(offset: offset,
                                      twoYears: TrendLongView.offersTwoYears(earliestDay: earliest, today: today)))
        case "trends.window.span":
            return answer(WhatChanged.change(series: points(args),
                                             span: (args["span"] as? NSNumber)?.intValue ?? 0,
                                             today: args["today"] as? String ?? ""))
        default:
            return nil
        }
    }

    /// One mean per calendar week through the long view's one rule (`TrendLongView.buckets`).
    static func weeklyMeans(_ pts: [(day: String, value: Double)], firstWeekday: Int) -> [(day: String, value: Double)] {
        TrendLongView.buckets(pts, granularity: .week, firstWeekday: firstWeekday).map { (day: $0.day, value: $0.value) }
    }

    private struct WeekPoint: Encodable {
        let day: String
        let value: Double
    }

    private struct Wire: Encodable {
        let beforeMean: Double
        let nowMean: Double
        let beforeCount: Int
        let nowCount: Int
        let absolute: Double
        /// Left out where the earlier half was zero (`TrendWindowChange.relative`).
        let relative: Double?
    }

    private static func answer(_ change: TrendWindowChange?) -> String {
        guard let change else { return "null" }
        return CoreRead.json(Wire(beforeMean: change.beforeMean, nowMean: change.nowMean,
                                  beforeCount: change.beforeCount, nowCount: change.nowCount,
                                  absolute: change.absolute, relative: change.relative))
    }

    private static func points(_ args: [String: Any]) -> [(day: String, value: Double)] {
        ((args["points"] as? [[Any]]) ?? []).compactMap { p in
            guard p.count == 2, let day = p[0] as? String, let value = (p[1] as? NSNumber)?.doubleValue else { return nil }
            return (day: day, value: value)
        }
    }

    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
