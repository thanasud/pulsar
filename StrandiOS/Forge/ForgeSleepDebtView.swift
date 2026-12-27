#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// Analysis migration required: no. Presentation only: the history is `SleepDebtHistory` over the stored
// nights, the same credited series and need the sleep-debt card reads.

/// The sleep-debt subpage, opened from the Sleep page's debt card: the estimate night by night over a chosen
/// span as a calm line, with what the span says in four figures.
///
/// Every value is `SleepDebtHistory.summary`, which runs `SleepDebt.debtSeries` over the series the card's
/// ledger is built from (main night plus naps, `SleepModel.napSleepMinutesByDay`; need
/// `SleepModel.currentNeedMin`). The newest point is therefore the card's own figure, pinned by a core test.
struct ForgeSleepDebtView: View {
    /// The page's day groups and learned midsleep, for the nap credit the card's ledger counts.
    let groups: [[CachedSleepSession]]
    let habitualMidsleepSec: Int?

    @EnvironmentObject private var repo: Repository
    @State private var span: Span = .fortnight
    @State private var napMinByDay: [String: Double]?

    /// `napMinByDay` is the nap credit the Sleep page's model already holds (`SleepModel.napSleepMinByDay`), so the
    /// page draws on its first frame; without it the page works the credit out from `groups` itself.
    init(groups: [[CachedSleepSession]], habitualMidsleepSec: Int?, napMinByDay: [String: Double]? = nil) {
        self.groups = groups
        self.habitualMidsleepSec = habitualMidsleepSec
        _napMinByDay = State(initialValue: napMinByDay)
    }

    enum Span: Int, CaseIterable, Identifiable {
        case fortnight = 14, month = 30, quarter = 90
        var id: Int { rawValue }
        var label: LocalizedStringKey {
            switch self {
            case .fortnight: return "14 nights"
            case .month: return "30 nights"
            case .quarter: return "3 months"
            }
        }
    }

    var body: some View {
        ScrollView {
<<<<<<< HEAD
            LoadingFade(loaded: napMinByDay != nil) {
                PageLoading(what: "Loading your sleep history…", title: "Reading your sleep history", symbol: "moon.fill")
            } content: {
                VStack(alignment: .leading, spacing: 14) {
                    if let napMinByDay {
                        let summary = summary(napMinByDay: napMinByDay, today: Repository.localDayKey(Date()))
                        headline(summary)
                        Picker("Span", selection: $span) {
                            ForEach(Span.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        chartCard(summary)
                        figures(summary)
                        Text("A short night adds to the debt and a longer one pays it back. Only your last 14 nights with sleep count, the recent ones most.")
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
=======
            VStack(alignment: .leading, spacing: 14) {
                if let napMinByDay, repo.loaded {
                    let summary = summary(napMinByDay: napMinByDay, today: Repository.localDayKey(Date()))
                    headline(summary)
                    Picker("Span", selection: $span) {
                        ForEach(Span.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    chartCard(summary)
                    figures(summary)
                    Text("A short night adds to the debt and a longer one pays it back. Only your last 14 nights with sleep count, the recent ones most.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                } else {
                    ForgePageLoading(cards: 2)
>>>>>>> v13.2.0-dx
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .sleep))
        .forgeDetailBar(title: String(localized: "Sleep debt"), showsTitle: true)
        .task(id: repo.refreshSeq) {
            // The credit comes from `groups`, which a refresh does not change here, so a map handed over by the
            // Sleep page (or read once) is already the answer.
            guard napMinByDay == nil else { return }
            let groups = groups, habitual = habitualMidsleepSec
            // The same nap credit the card's ledger counts; decoding every day's blocks stays off the main thread.
            napMinByDay = await Task.detached(priority: .userInitiated) {
                SleepModel.napSleepMinutesByDay(navDays: groups, habitualMidsleepSec: habitual)
            }.value
        }
    }

    private func summary(napMinByDay: [String: Double], today: String) -> SleepDebtHistory.Summary {
        let series = repo.days.map { day in
            (day: day.day, totalSleepMin: SleepDebt.creditedSleepMin(mainSleepMin: day.totalSleepMin,
                                                                     napSleepMin: napMinByDay[day.day] ?? 0))
        }
        let need = SleepModel.currentNeedMin(days: repo.days, restTraits: repo.restTraits)
        return SleepDebtHistory.summary(series: series, needHours: need / 60, endDay: today, spanNights: span.rawValue)
    }

    // MARK: Headline

    @ViewBuilder private func headline(_ s: SleepDebtHistory.Summary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let debt = s.currentDebtMin {
                if debt > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: ForgeTodayView.hoursMinutes(debt))
                            .font(ForgeFont.figure(46)).foregroundStyle(ForgeColor.text)
                        Text("h").font(.system(.title3, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                    }
                    Text("of sleep debt right now").font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(ForgeColor.restInk)
                } else {
                    Text("No sleep debt").font(ForgeFont.rounded(30, .semibold)).foregroundStyle(ForgeColor.text)
                    Text("Your recent nights have covered your need.").font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(ForgeColor.restInk)
                }
            } else {
                Text("No nights yet").font(ForgeFont.rounded(30, .semibold)).foregroundStyle(ForgeColor.text)
                Text("Your sleep debt appears after the first night with the strap.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: Chart

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private struct Plotted: Identifiable {
        let date: Date
        let hours: Double
        let segment: Int
        let isNewest: Bool
        let standsAlone: Bool
        var id: Date { date }
    }

    @ViewBuilder private func chartCard(_ s: SleepDebtHistory.Summary) -> some View {
        let segmentSizes = Dictionary(grouping: s.points, by: \.segment).mapValues(\.count)
        let plotted: [Plotted] = s.points.enumerated().compactMap { i, p in
            guard let date = Self.dayParser.date(from: p.day) else { return nil }
            return Plotted(date: date, hours: p.debtMin / 60, segment: p.segment,
                           isNewest: i == s.points.count - 1, standsAlone: segmentSizes[p.segment] == 1)
        }
        let top = max(plotted.map(\.hours).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 10) {
            if plotted.isEmpty {
                Text("No nights with sleep in this span yet. The line fills in night by night as you wear the strap to bed.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            } else {
                Chart {
                    ForEach(plotted) { p in
                        AreaMark(x: .value("Night", p.date, unit: .day), y: .value("Debt", p.hours),
                                 series: .value("Stretch", p.segment), stacking: .unstacked)
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LinearGradient(colors: [ForgeColor.rest.opacity(ForgeOpacity.band),
                                                                     ForgeColor.rest.opacity(0)],
                                                            startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Night", p.date, unit: .day), y: .value("Debt", p.hours),
                                 series: .value("Stretch", p.segment))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(ForgeColor.rest)
                        if p.isNewest || p.standsAlone {
                            PointMark(x: .value("Night", p.date, unit: .day), y: .value("Debt", p.hours))
                                .symbolSize(p.isNewest ? 60 : 24)
                                .foregroundStyle(ForgeColor.rest)
                        }
                    }
                }
                .chartYScale(domain: 0...(top * 1.15))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(ForgeColor.separator)
                        AxisValueLabel {
                            if let h = value.as(Double.self) {
                                Text(ForgeSleepView.durationText(h * 60))
                                    .font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
                    }
                }
                .frame(height: 180)
                .spokenChart(String(localized: "Sleep debt night by night"),
                             .dated(plotted.map { (date: $0.date, value: $0.hours * 60) }), as: .duration)
                if s.points.last.map({ $0.segment > 0 }) ?? false {
                    Text("Gaps are nights without a record.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: Figures

    private func figures(_ s: SleepDebtHistory.Summary) -> some View {
        ForgeGroup {
            figureRow(title: String(localized: "Your need"),
                      value: ForgeSleepView.durationText(s.needMin),
                      words: String(localized: "Each night is measured against this."))
            ForgeRowDivider(inset: 16)
            figureRow(title: String(localized: "Nights without debt"),
                      value: String(localized: "\(s.nightsWithoutDebt) of \(s.nightsCounted)"),
                      words: s.nightsCounted == 0
                        ? String(localized: "No nights with sleep in this span yet.")
                        : String(localized: "Nights that left nothing to make up."))
            ForgeRowDivider(inset: 16)
            figureRow(title: String(localized: "Time won back"),
                      value: ForgeSleepView.durationText(s.wonBackMin),
                      words: String(localized: "Debt cleared by longer nights in this span."))
            ForgeRowDivider(inset: 16)
            if let shortest = s.shortestNight, let date = Self.dayParser.date(from: shortest.day) {
                figureRow(title: String(localized: "Shortest night"),
                          value: ForgeSleepView.durationText(shortest.sleptMin),
                          words: date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(AppLanguage.activeLocale)))
            } else {
                figureRow(title: String(localized: "Shortest night"), value: nil,
                          words: String(localized: "Shows once a night is recorded in this span."))
            }
        }
    }

    private func figureRow(title: String, value: String?, words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Text(words).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let value {
                Text(verbatim: value).font(ForgeFont.figure(20)).foregroundStyle(ForgeColor.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
#endif
