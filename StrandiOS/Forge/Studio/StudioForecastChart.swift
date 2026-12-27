#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandTraining

// "If you train like this" (ui-brief.md §6): the form curve from the wearer's real past (the core's `forecast.past`)
// into the plan, the past quiet and the planned future in the training colour over a soft area, recovery valleys as
// shaded dips, the event day flagged. The curve continues the
// Training Load screen's own model with its fixed time constants; it is a picture of the planned load against the
// wearer's usual, never a prediction of performance (science.md finding 1), and the page says so in one line.
//
// Analysis migration required: no.

struct StudioForecastChart: View {
    let forecast: StudioForecast
    /// The leading goal's event day, if it has one.
    let eventDay: String?
    /// The chart's height; the forecast page gives it more room than the builder's review card.
    var height: CGFloat = 180

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let form: Double
        let planned: Bool
    }

    /// Which days are drawn and how they read, shared with Android (`StudioForecastChartModel`).
    private var model: StudioForecastChartModel { StudioForecastChartModel(forecast: forecast, eventDay: eventDay) }

    private func dated(_ points: [StudioForecastChartModel.Point]) -> [Point] {
        points.compactMap { p in Self.date(p.day).map { Point(id: p.id, date: $0, form: p.form, planned: p.planned) } }
    }

    private var points: [Point] { dated(model.points) }

    /// The planned curve as a seven-day centred mean (`StudioForecastChartModel.trend`).
    private var trend: [Point] { dated(model.trend) }

    /// The past, and the daily values in the three weeks before an event (`StudioForecastChartModel.drawn`).
    private var drawn: [Point] { dated(model.drawn) }

    private var domain: ClosedRange<Date> {
        let dates = points.map(\.date)
        guard let first = dates.min(), let last = dates.max(), first < last else {
            let now = Date()
            return now...now.addingTimeInterval(86_400)
        }
        return first...last
    }

    var body: some View {
        Chart {
            ForEach(forecast.valleys, id: \.self) { valley in
                if let date = Self.date(valley) {
                    RectangleMark(xStart: .value("Start", date.addingTimeInterval(-2 * 86_400)),
                                  xEnd: .value("End", date.addingTimeInterval(2 * 86_400)))
                        .foregroundStyle(ForgeColor.rest.opacity(ForgeOpacity.wash))
                }
            }
            RuleMark(y: .value("Usual", 0))
                .foregroundStyle(ForgeColor.separator)
                .lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(trend) { point in
                AreaMark(x: .value("Day", point.date), yStart: .value("Usual", 0), yEnd: .value("Form", point.form),
                         series: .value("Part", "trend"))
                    .foregroundStyle(LinearGradient(colors: [ForgeColor.charge.opacity(0.38),
                                                             ForgeColor.charge.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            ForEach(drawn) { point in
                LineMark(x: .value("Day", point.date), y: .value("Form", point.form),
                         series: .value("Part", point.planned ? "daily" : "past"))
                    .foregroundStyle(point.planned ? ForgeColor.charge.opacity(0.3) : ForgeColor.secondary)
                    .lineStyle(StrokeStyle(lineWidth: point.planned ? 1 : 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            ForEach(trend) { point in
                LineMark(x: .value("Day", point.date), y: .value("Form", point.form), series: .value("Part", "trend"))
                    .foregroundStyle(ForgeColor.charge)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let eventDay, let date = Self.date(eventDay) {
                RuleMark(x: .value("Event", date))
                    .foregroundStyle(ForgeColor.text.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            if let word = model.eventWord {
                                Text(word).font(.system(.caption2, design: .rounded, weight: .semibold))
                            }
                            Image(systemName: "flag.fill").font(.system(.caption2, weight: .bold))
                        }
                        .foregroundStyle(ForgeColor.text)
                    }
            }
            if let today = trend.first {
                PointMark(x: .value("Today", today.date), y: .value("Form", today.form))
                    .foregroundStyle(ForgeColor.text)
                    .symbolSize(30)
            }
        }
        .chartXScale(domain: domain)
        // The zones are named on the axis beside the chart: the line is the usual, above it fresher, below more
        // tired. A zone the plan never reaches gets no name, so no word stands where nothing is drawn.
        .chartYAxis {
            AxisMarks(position: .leading, values: model.zoneMarks) { value in
                AxisValueLabel {
                    if let y = value.as(Double.self) {
                        Text(StudioForecastChartModel.zoneName(y))
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(ForgeColor.secondary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.5))
                AxisValueLabel(format: .dateTime.month(.abbreviated))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Form curve"))
        .accessibilityValue(model.summary)
        .chartAudio(String(localized: "Form curve"), [.dated((drawn.filter { !$0.planned } + trend).map { (date: $0.date, value: $0.form) })],
                    as: .number())
    }

    static func date(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }
}
#endif
