import Foundation
import StrandAnalytics
import StrandCore

/// The Trends page as it is shown, for one range: every figure, sentence and spoken line, worded once. The iPhone and
/// the Mac draw it, Android gets it as JSON (`trends.page`), so the three pages cannot say different things. Built from
/// `TrendsPageInput` without another read. Analysis migration required: no.
struct TrendsPageModel: Codable, Equatable, Sendable {
    /// The units the wearer reads in.
    struct Units: Equatable, Sendable {
        var system: UnitSystem = .metric
        var temperature: TemperatureUnit = .celsius
        var effortScale: EffortScale = .hundred
    }

    /// A measure's page: its catalogue key and source.
    struct Link: Codable, Equatable, Sendable { let key: String; let source: String }

    struct Point: Codable, Equatable, Sendable {
        let day: String
        let charge: Double?
        let effort: Double?
        let rest: Double?
        /// The point read aloud and shown while a finger rests on it: "Tue 12 Nov", then the three scores.
        let when: String
        let read: String
    }
    struct Tick: Codable, Equatable, Sendable { let index: Int; let label: String }
    struct Marker: Codable, Equatable, Sendable {
        let kind: String
        let index: Int
        let endIndex: Int
        let label: String
        /// Whether the chart has room for its name; the others show while reading a point.
        let named: Bool
    }
    struct Average: Codable, Equatable, Sendable {
        /// `recovery`, `strain` or `sleep_performance`.
        let link: Link
        let name: String
        let value: String
        /// The signed difference to the stretch before, nil with nothing to compare.
        let change: String?
        let basis: String
    }
    struct Week: Codable, Equatable, Sendable { let day: String; let gap: Double; let zone: String; let read: String }
    struct Zone: Codable, Equatable, Sendable { let zone: String; let label: String; let count: Int }

    struct Change: Codable, Equatable, Sendable {
        let link: Link
        let title: String
        let now: String
        let sentence: String
        let history: [Double]
        let reference: Double
        let spoken: String
    }
    struct Measure: Codable, Equatable, Sendable {
        let link: Link
        let title: String
        let before: String?
        let now: String
        let basis: String
    }
    struct Slow: Codable, Equatable, Sendable {
        let link: Link
        let title: String
        let value: String
        /// "Average in December".
        let when: String
        let sentence: String
        let months: [Double?]
        let spoken: String
    }
    struct Weekdays: Codable, Equatable, Sendable {
        let link: Link
        let name: String
        let sentence: String
        /// In the wearer's week order.
        let days: [Bar]
        let spoken: String
    }
    struct Bar: Codable, Equatable, Sendable {
        let label: String
        let value: Double?
        let text: String
        /// The highest or the lowest of the week.
        let marked: Bool
    }
    struct Night: Codable, Equatable, Sendable { let day: String; let value: Double }

    let firstDay: String
    let lastDay: String
    /// "13 Nov to 23 Dec 2026".
    let range: String
    let isEmpty: Bool
    let headline: String
    let headlineNote: String

    let points: [Point]
    let ticks: [Tick]
    let markers: [Marker]
    /// "Weekly averages" or "Monthly averages"; nil where every day is drawn.
    let averaging: String?
    /// Said where the wearer reads Strain from 0 to 21, since its line stands on the shared 0 to 100 axis.
    let scaleNote: String?
    let averages: [Average]
    let chartTitle: String
    let chartSpoken: String
    /// Where the imported history ends in this chart, and its day.
    let importIndex: Int?
    let importDay: String?

    let nextMorning: String
    let nextMorningBasis: String?
    /// The day-before switch is offered only where days are drawn.
    let offersDayBefore: Bool

    let balance: [Week]
    let zones: [Zone]
    let balanceNote: String
    let balanceBand: Double
    let balanceSpoken: String

    let changes: [Change]
    let noChange: String?
    let measures: [Measure]

    let slow: [Slow]
    let hrvNights: [Night]
    let weekdays: [Weekdays]
}

extension TrendsPageModel {
    static func make(_ input: TrendsPageInput, spanDays: Int?, today: String, firstWeekday: Int = 2,
                     effortFromDayBefore: Bool = false, units: Units = Units()) -> TrendsPageModel {
        let summary = TrendsSummaryEngine.summarize(input.scores, spanDays: spanDays, today: today, firstWeekday: firstWeekday,
                                                    effortFromDayBefore: effortFromDayBefore)
        let words = Words(units: units)
        let span = max(1, summary.points.isEmpty ? 1 : TrendsSummaryEngine.days(from: summary.firstDay, through: today).count)
        let rows = TrendsChangeEngine.rows(input.measures, spanDays: span, today: today)
        let changes = TrendsChangeEngine.notable(rows).compactMap { change($0, words) }
        let importDay = ImportedHistoryEnd.line(at: input.importEnds[.recovery], firstShown: summary.firstDay, lastShown: today)
        let balance = summary.balance
        return TrendsPageModel(
            firstDay: summary.firstDay, lastDay: today, range: Words.range(summary.firstDay, today, year: true),
            isEmpty: input.isEmpty, headline: TrendsPageText.headline(summary),
            headlineNote: TrendsPageText.headlineNote(summary, spanDays: spanDays),
            points: summary.points.map { point($0, words) }, ticks: ticks(summary),
            markers: markers(input, summary, today: today),
            averaging: summary.granularity == .day ? nil : summary.granularity == .week
                ? String(localized: "Weekly averages") : String(localized: "Monthly averages"),
            scaleNote: units.effortScale == .whoop ? String(localized: "In this chart Effort runs from 0 to 100, like the other two.") : nil,
            averages: [average(.charge, summary.charge, words), average(.effort, summary.effort, words),
                       average(.rest, summary.rest, words)],
            chartTitle: String(localized: "Your scores over this time"),
            chartSpoken: ChartSpeech.summary([(Score.charge.name, summary.points.compactMap(\.charge)),
                                              (Score.effort.name, summary.points.compactMap(\.effort)),
                                              (Score.rest.name, summary.points.compactMap(\.rest))], as: .number()),
            importIndex: importDay.flatMap { day in summary.points.firstIndex { $0.lastDay >= day } }, importDay: importDay,
            nextMorning: TrendsPageText.nextMorning(summary.nextMorning),
            nextMorningBasis: summary.nextMorning.map(TrendsPageText.nextMorningBasis),
            offersDayBefore: summary.granularity == .day,
            balance: balance.map { week in
                Week(day: week.firstDay, gap: week.gap, zone: week.zone.rawValue,
                     read: Words.range(week.firstDay, week.lastDay) + " · " + TrendsPageText.zone(week.zone))
            },
            zones: [.harder, .balanced, .easier].map { zone in
                Zone(zone: zone.rawValue, label: TrendsPageText.zone(zone), count: balance.filter { $0.zone == zone }.count)
            },
            balanceNote: TrendsPageText.balanceNote, balanceBand: TrendsSummaryEngine.balanceBand,
            balanceSpoken: balance.isEmpty ? String(localized: "No data") : [TrendsBalanceZone.harder, .balanced, .easier]
                .map { zone in "\(TrendsPageText.zone(zone)): \(balance.filter { $0.zone == zone }.count)" }.joined(separator: ", "),
            changes: changes, noChange: changes.isEmpty ? TrendsPageText.noChange(rows, spanDays: spanDays) : nil,
            measures: rows.compactMap { measure($0, words) },
            slow: slow(input, today: today, words),
            hrvNights: nights(input.values("hrv"), today: today),
            weekdays: [weekdays(.charge, input.scores.charge, spanDays, today, firstWeekday, words),
                       // Today's Strain still grows, so its week ends with yesterday.
                       weekdays(.effort, input.scores.effort, spanDays, WeeklyDigestEngine.addDays(today, -1), firstWeekday, words),
                       weekdays(.rest, input.scores.rest, spanDays, today, firstWeekday, words)])
    }

    // MARK: - The parts

    enum Score {
        case charge, effort, rest
        var name: String {
            switch self {
            case .charge: return String(localized: "Charge")
            case .effort: return String(localized: "Effort")
            case .rest: return String(localized: "Rest")
            }
        }
        var link: Link {
            Link(key: self == .charge ? "recovery" : self == .effort ? "strain" : "sleep_performance",
                 source: MetricResolver.whoopSource)
        }
    }

    private static func point(_ p: TrendsPoint, _ words: Words) -> Point {
        let read = [(Score.charge, p.charge), (.effort, p.effort), (.rest, p.rest)].compactMap { score, value in
            value.map { score.name + " " + words.score($0, score) }
        }
        return Point(day: p.firstDay, charge: p.charge, effort: p.effort, rest: p.rest,
                     when: p.firstDay == p.lastDay ? Words.day(p.firstDay, weekday: true) : Words.range(p.firstDay, p.lastDay),
                     read: read.isEmpty ? String(localized: "No data") : read.joined(separator: " · "))
    }

    /// Weekday letters for a week, otherwise the start, two places between and the end.
    private static func ticks(_ s: TrendsSummary) -> [Tick] {
        guard s.points.count > 1 else { return s.points.enumerated().map { Tick(index: $0.offset, label: Words.day($0.element.firstDay)) } }
        if s.granularity == .day, s.points.count <= 7 {
            return s.points.enumerated().map { Tick(index: $0.offset, label: Words.weekday($0.element.firstDay)) }
        }
        let last = s.points.count - 1
        let places = last < 3 ? Array(0...last) : [0, last / 3, last * 2 / 3, last]
        // More than ten months: the month says more than the day.
        let months = (TrendLongView.epochDay(s.lastDay) ?? 0) - (TrendLongView.epochDay(s.firstDay) ?? 0) > 300
        return places.map { Tick(index: $0, label: months ? Words.month(s.points[$0].firstDay) : Words.day(s.points[$0].firstDay)) }
    }

    private static func markers(_ input: TrendsPageInput, _ s: TrendsSummary, today: String) -> [Marker] {
        // Before the first stored day there is no gap: the history begins later. Today is not over yet.
        let from = max(s.firstDay, input.scores.earliestDay ?? today)
        let gaps = TrendsPatternEngine.gaps(input.dataDays, from: from, through: WeeklyDigestEngine.addDays(today, -1))
        return TrendsPatternEngine.shown(input.markers + gaps, from: s.firstDay, through: today).compactMap { marker, named in
            guard let start = s.points.firstIndex(where: { $0.lastDay >= marker.firstDay }) else { return nil }
            let end = s.points.lastIndex { $0.firstDay <= marker.lastDay } ?? start
            return Marker(kind: String(describing: marker.kind), index: start, endIndex: max(start, end),
                          label: TrendsPageText.marker(marker), named: named)
        }
    }

    private static func average(_ score: Score, _ a: TrendsAverage?, _ words: Words) -> Average {
        let change = a.flatMap { a in a.before.map { words.signed(a.mean - $0, score) } }
        return Average(link: score.link, name: score.name, value: a.map { words.score($0.mean, score) } ?? "–", change: change,
                       basis: DataBasisWording.line(DataBasis.count(readings: a?.days ?? 0), key: score.link.key))
    }

    private static func change(_ row: TrendsChangeEngine.Row, _ words: Words) -> Change? {
        guard let notable = row.notable, let metric = MetricCatalog.metric(key: row.key, source: row.source) else { return nil }
        let now = words.value(row.now, metric)
        let sentence = TrendsPageText.change(notable, now: row.now) { words.value($0, metric) }
        return Change(link: Link(key: row.key, source: row.source), title: metric.title, now: now, sentence: sentence,
                      history: row.history, reference: notable.reference, spoken: "\(metric.title): \(now). \(sentence)")
    }

    private static func measure(_ row: TrendsChangeEngine.Row, _ words: Words) -> Measure? {
        guard let metric = MetricCatalog.metric(key: row.key, source: row.source) else { return nil }
        return Measure(link: Link(key: row.key, source: row.source), title: metric.title,
                       before: row.before.map { words.value($0, metric) }, now: words.value(row.now, metric),
                       basis: DataBasisWording.line(DataBasis.count(readings: row.readings), key: row.key))
    }

    /// The values that move by the month, over the last twelve whatever range is on screen.
    private static func slow(_ input: TrendsPageInput, today: String, _ words: Words) -> [Slow] {
        let series = [input.vo2max] + ["rhr", "hrv", TrendsPageRead.weightKey].map { key in input.measures.first { $0.key == key } }
        return series.compactMap { $0 }.compactMap { one in
            let months = TrendsPatternEngine.months(one.values, today: today)
            guard let last = months.last(where: { $0.mean != nil }), let mean = last.mean,
                  let metric = MetricCatalog.metric(key: one.key, source: one.source)
                    ?? MetricCatalog.metric(key: one.key, source: MetricResolver.appleHealthSource) else { return nil }
            let value = words.value(mean, metric)
            let when = String(localized: "Average in \(Words.monthName(last.month))"), sentence = TrendsPageText.direction(months)
            return Slow(link: Link(key: metric.key, source: metric.source), title: metric.title, value: value, when: when,
                        sentence: sentence, months: months.map(\.mean), spoken: "\(metric.title): \(value). \(when). \(sentence)")
        }
    }

    /// The nights the week's HRV reading needs (`HRVWeek`): its three months and the four weeks it draws.
    private static func nights(_ hrv: [String: Double], today: String) -> [Night] {
        let from = WeeklyDigestEngine.addDays(today, -130)
        return hrv.filter { $0.key >= from && $0.key <= today }.sorted { $0.key < $1.key }.map { Night(day: $0.key, value: $0.value) }
    }

    private static func weekdays(_ score: Score, _ series: [String: Double], _ spanDays: Int?, _ today: String,
                                 _ firstWeekday: Int, _ words: Words) -> Weekdays {
        let profile = TrendsPatternEngine.weekdays(series, spanDays: spanDays, today: today)
        let order = (0..<7).map { firstWeekday == 1 ? ($0 + 6) % 7 : $0 }
        let sentence = TrendsPageText.weekdays(profile) { Words.weekdayName(monday: $0) }
        let days = order.map { i in
            Bar(label: Words.weekdayLetters(monday: i), value: profile.means[i],
                text: profile.means[i].map { words.score($0, score) } ?? "–", marked: i == profile.highest || i == profile.lowest)
        }
        return Weekdays(link: score.link, name: score.name, sentence: sentence, days: days,
                        spoken: zip(order, days).map { Words.weekdayName(monday: $0) + " " + $1.text }.joined(separator: ", "))
    }

    // MARK: - Words for days and values

    struct Words {
        let units: Units

        func score(_ value: Double, _ score: Score) -> String {
            // The 0 to 21 scale is read with its tenth, as everywhere in the app.
            score == .effort && units.effortScale == .whoop
                ? UnitFormatter.localizedMark(String(format: "%.1f", UnitFormatter.effortValue(value, scale: .whoop)))
                : TrendsPageText.whole(value)
        }

        /// "+3", "−2" or "±0", in the figures the averages show.
        func signed(_ delta: Double, _ score: Score) -> String {
            let text = self.score(abs(delta), score)
            let isZero = !text.contains { $0.isNumber && $0 != "0" }
            return (isZero ? "±" : delta > 0 ? "+" : "−") + text
        }

        func value(_ value: Double, _ metric: MetricDescriptor) -> String {
            metric.unit == "min" ? ChartSpeech.Figure.duration.text(value)
                : metric.format(value, system: units.system, temperature: units.temperature, effortScale: units.effortScale)
        }

        private static let utc = TimeZone(identifier: "UTC") ?? .gmt
        private static func date(_ day: String) -> Date? {
            TrendLongView.epochDay(day).map { Date(timeIntervalSince1970: TimeInterval($0) * 86_400) }
        }
        private static func style(_ day: String, _ make: (Date.FormatStyle) -> Date.FormatStyle) -> String {
            guard let date = date(day) else { return day }
            return date.formatted(make(Date.FormatStyle(locale: AppLanguage.activeLocale, timeZone: utc)))
        }

        static func day(_ day: String, weekday: Bool = false, year: Bool = false) -> String {
            style(day) {
                var s = $0.day().month(.abbreviated)
                if weekday { s = s.weekday(.abbreviated) }
                return year ? s.year() : s
            }
        }
        static func weekday(_ day: String) -> String { style(day) { $0.weekday(.abbreviated) } }
        static func month(_ day: String) -> String { style(day) { $0.month(.abbreviated).year(.twoDigits) } }
        static func monthName(_ month: String) -> String { style(month + "-01") { $0.month(.wide) } }
        static func range(_ first: String, _ last: String, year: Bool = false) -> String {
            first == last ? day(last, year: year)
                : String(localized: "\(day(first, year: year && first.prefix(4) != last.prefix(4))) to \(day(last, year: year))")
        }

        private static var calendar: Calendar {
            var c = Calendar(identifier: .gregorian); c.locale = AppLanguage.activeLocale; return c
        }
        /// Monday is 0; the symbols start on Sunday.
        static func weekdayName(monday: Int) -> String { calendar.standaloneWeekdaySymbols[(monday + 1) % 7] }
        static func weekdayLetters(monday: Int) -> String { calendar.shortStandaloneWeekdaySymbols[(monday + 1) % 7] }
    }
}
