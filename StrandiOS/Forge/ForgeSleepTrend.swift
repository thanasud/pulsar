#if os(iOS)
import SwiftUI
import Charts
import WhoopStore
import StrandDesign

/// The measure the Sleep history draws. Hours stay bars against the need; every other measure is a line on a
/// labelled scale with the wearer's usual as a dotted rule, so a drift over weeks reads at a glance. Each
/// measure keeps one colour of its own, the same in its chip, its line and its readout.
enum SleepTrendMetric: String, CaseIterable, Identifiable {
    case hours, efficiency, consistency, restorative, restingHr, hrv, breathing
    var id: String { rawValue }

    var label: String {
        switch self {
        case .hours: String(localized: "Hours")
        case .efficiency: String(localized: "Efficiency")
        case .consistency: String(localized: "Consistency")
        case .restorative: String(localized: "Restorative")
        case .restingHr: String(localized: "Resting HR")
        case .hrv: String(localized: "HRV")
        case .breathing: String(localized: "Breathing")
        }
    }

    var unit: String {
        switch self {
        case .hours, .restorative: "h"
        case .efficiency, .consistency: "%"
        case .restingHr: "bpm"
        case .hrv: "ms"
        case .breathing: String(localized: "breaths/min")
        }
    }

    var tint: Color {
        switch self {
        case .hours: ForgeColor.rest
        case .efficiency: ForgeColor.charge
        case .consistency: ForgeColor.cycleShift
        case .restorative: ForgeColor.nutrientIndigo
        case .restingHr: ForgeColor.nutrientRose
        case .hrv: ForgeColor.nutrientSea
        case .breathing: ForgeColor.nutrientSky
        }
    }

    /// Whether a higher value is the better night; the caption says which way is good.
    var higherIsBetter: Bool { self != .restingHr && self != .breathing }

    func value(_ d: DailyMetric, consistency: [String: Double]) -> Double? {
        switch self {
        case .hours: d.totalSleepMin.map { $0 / 60 }
        case .efficiency: d.efficiency.map { $0 <= 1.5 ? $0 * 100 : $0 }
        case .consistency: consistency[d.day]
        case .restorative:
            d.deepMin.flatMap { deep in d.remMin.map { (deep + $0) / 60 } }.flatMap { $0 > 0 ? $0 : nil }
        case .restingHr: d.restingHr.map(Double.init)
        case .hrv: d.avgHrv
        case .breathing: d.respRateBpm
        }
    }

    /// How the measure is said aloud; hours are said from minutes (`spokenValue`).
    var figure: ChartSpeech.Figure {
        switch self {
        case .hours, .restorative: .duration
        case .efficiency, .consistency: .percent
        case .restingHr, .hrv: .number(unit: unit)
        case .breathing: .number(decimals: 1, unit: unit)
        }
    }

    func spokenValue(_ v: Double) -> Double { figure == .duration ? v * 60 : v }

    func format(_ v: Double) -> String {
        switch self {
        case .hours, .restorative: ForgeTodayView.hoursMinutes(v * 60)
        case .breathing: UnitFormatter.localizedMark(String(format: "%.1f", v))
        default: "\(Int(v.rounded()))"
        }
    }
}

/// The row of measures above the history chart, each chip in its measure's colour once chosen.
struct SleepTrendMetricPicker: View {
    @Binding var selection: SleepTrendMetric

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SleepTrendMetric.allCases) { metric in
                    let on = metric == selection
                    Button { withAnimation(.snappy) { selection = metric } } label: {
                        HStack(spacing: 6) {
                            Circle().fill(metric.tint).frame(width: 7, height: 7)
                            Text(metric.label)
                                .font(.system(.subheadline, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? metric.tint : ForgeColor.text)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(Capsule().fill(on ? metric.tint.opacity(0.18) : ForgeColor.fill))
                        .overlay(Capsule().strokeBorder(on ? metric.tint.opacity(0.55) : .clear, lineWidth: 1))
                        // The row scrolls and so clips a tap: the 44 pt are real, and the padding below takes them back.
                        .frame(minHeight: NoopButtonMetrics.minHitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, -5)
        .forgeKeepsSideSwipe()
    }
}

/// One measure night by night on a time line that zooms (pinch, or the range above) and scrolls sideways.
/// Touching the chart reads out one night with its date; a span wider than four months draws weekly means,
/// since single nights over a year only make noise.
struct SleepTrendChart: View {
    let metric: SleepTrendMetric
    let days: [DailyMetric]
    let consistency: [String: Double]
    /// Hours asleep the need line marks, only for `.hours`.
    let needHours: Double
    /// Days the range buttons ask for; a pinch moves away from it until the range is chosen again.
    let rangeDays: Int

    @State private var visibleDays: Double = 30
    @State private var pinchBase: Double?
    @State private var scrollStart = Date()
    @State private var selected: Date?

    private static let day: TimeInterval = 86_400
    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private struct Point: Identifiable { let date: Date; let value: Double; var id: Date { date } }

    /// Everything the chart derives from the nights, built once per change of its input. The chart reads it for
    /// every mark: as computed properties it parsed every night's date again for each mark, which on a history of
    /// two thousand nights was 40 % of the main thread's hang time in the iPhone trace of 2026-12-19.
    private struct Series {
        let nightly: [Point]
        /// Weekly means, each placed in the middle of its week, for a span wider than four months.
        let weeklyMeans: [Point]
        /// The usual: the median of the last 60 nights, so it holds still while the reader scrolls.
        let usual: Double?
        let domain: ClosedRange<Double>
        var firstDate: Date { nightly.first?.date ?? Date() }
        var lastDate: Date { nightly.last?.date ?? Date() }
        var maxDays: Double { max(7, lastDate.timeIntervalSince(firstDate) / SleepTrendChart.day + 1) }
    }

    /// Holds the last `Series` between renders. A class, so storing into it never asks for another render.
    private final class SeriesMemo {
        var key: Int?
        var series: Series?
    }

    @State private var memo = SeriesMemo()

    /// The series for the current input, rebuilt only when a night, its value or the need changed.
    private var series: Series {
        var hasher = Hasher()
        hasher.combine(metric)
        hasher.combine(needHours)
        for d in days {
            hasher.combine(d.day)
            hasher.combine(metric.value(d, consistency: consistency))
        }
        let key = hasher.finalize()
        if memo.key == key, let cached = memo.series { return cached }
        let built = Self.buildSeries(metric: metric, days: days, consistency: consistency, needHours: needHours)
        memo.key = key
        memo.series = built
        return built
    }

    private static func buildSeries(metric: SleepTrendMetric, days: [DailyMetric], consistency: [String: Double],
                                    needHours: Double) -> Series {
        let nightly = days.compactMap { d -> Point? in
            guard let v = metric.value(d, consistency: consistency), let date = parser.date(from: d.day) else { return nil }
            return Point(date: date, value: v)
        }
        let cal = Calendar(identifier: .iso8601)
        var weeks: [Date: (sum: Double, count: Int)] = [:]
        for p in nightly {
            let start: Date = cal.dateInterval(of: .weekOfYear, for: p.date)?.start ?? p.date
            let prior = weeks[start] ?? (0, 0)
            weeks[start] = (prior.sum + p.value, prior.count + 1)
        }
        var weeklyMeans: [Point] = []
        for (start, acc) in weeks {
            weeklyMeans.append(Point(date: start.addingTimeInterval(3.5 * day), value: acc.sum / Double(acc.count)))
        }
        weeklyMeans.sort { $0.date < $1.date }
        let recent = nightly.suffix(60).map(\.value).sorted()
        let usual = recent.isEmpty ? nil : recent[recent.count / 2]
        let values = nightly.map(\.value) + (usual.map { [$0] } ?? [])
        let domain: ClosedRange<Double>
        if metric == .hours {
            domain = 0...max((values.max() ?? 8) + 0.5, needHours + 0.5)
        } else {
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let pad = max((hi - lo) * 0.12, metric == .breathing ? 0.5 : 1)
            domain = (lo - pad)...(hi + pad)
        }
        return Series(nightly: nightly, weeklyMeans: weeklyMeans, usual: usual, domain: domain)
    }

    private var weekly: Bool { visibleDays > 120 }

    /// Nights, or weekly means once the span is wide.
    private func points(_ s: Series) -> [Point] { weekly ? s.weeklyMeans : s.nightly }

    private func selectedPoint(in points: [Point]) -> Point? {
        guard let selected else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    private func show(days: Double, keepingEnd: Bool = true) {
        let s = series
        let clamped = min(max(days, 5), s.maxDays)
        let end = keepingEnd ? scrollStart.addingTimeInterval(visibleDays * Self.day) : s.lastDate.addingTimeInterval(Self.day)
        visibleDays = clamped
        scrollStart = min(max(end.addingTimeInterval(-clamped * Self.day), s.firstDate), s.lastDate)
    }

    var body: some View {
        let s = series
        let pts = points(s)
        let picked = selectedPoint(in: pts)
        return VStack(alignment: .leading, spacing: 10) {
            header(s, picked: picked)
            chart(s, points: pts, picked: picked)
            footer
        }
        .onAppear { show(days: Double(rangeDays), keepingEnd: false) }
        .onChange(of: rangeDays) { _, new in withAnimation(.snappy) { show(days: Double(new), keepingEnd: false) } }
    }

    private func header(_ s: Series, picked: Point?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let p = picked {
                Text(metric.format(p.value))
                    .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(metric.tint)
                Text(metric.unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Spacer()
                Text(weekly
                     ? String(localized: "Week of \(p.date.addingTimeInterval(-3.5 * Self.day).formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale)))")
                     : p.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale)))
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
            } else if let last = s.nightly.last {
                Text(metric.format(last.value))
                    .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(metric.tint)
                Text(metric.unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Spacer()
                if metric == .hours {
                    Text("need \(ForgeTodayView.hoursMinutes(needHours * 60)) h")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                } else if let usual = s.usual {
                    Text("usually \(metric.format(usual)) \(metric.unit)")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .frame(minHeight: 30)
    }

    private func chart(_ s: Series, points: [Point], picked: Point?) -> some View {
        let ref = metric == .hours ? needHours : s.usual
        let base = s.domain.lowerBound
        return Chart {
            if let ref {
                RuleMark(y: .value("Usual", ref))
                    .foregroundStyle(metric.tint.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
            }
            ForEach(points) { p in
                if metric == .hours {
                    BarMark(x: .value("Night", p.date, unit: weekly ? .weekOfYear : .day), y: .value(metric.label, p.value))
                        .foregroundStyle(metric.tint.opacity(picked == nil || picked?.date == p.date ? 0.85 : 0.35))
                        .cornerRadius(visibleDays > 60 && !weekly ? 1.5 : 4)
                } else {
                    AreaMark(x: .value("Night", p.date), yStart: .value("Base", base), yEnd: .value(metric.label, p.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [metric.tint.opacity(0.30), metric.tint.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Night", p.date), y: .value(metric.label, p.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(metric.tint)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    if visibleDays <= 14 {
                        PointMark(x: .value("Night", p.date), y: .value(metric.label, p.value))
                            .foregroundStyle(metric.tint).symbolSize(30)
                    }
                }
            }
            if let p = picked {
                RuleMark(x: .value("Selected", p.date))
                    .foregroundStyle(ForgeColor.text.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                if metric != .hours {
                    PointMark(x: .value("Night", p.date), y: .value(metric.label, p.value))
                        .foregroundStyle(ForgeColor.text).symbolSize(70)
                }
            }
        }
        .chartYScale(domain: s.domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.45))
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(metric.format(v)).font(.caption2) }
                }
            }
        }
        .chartXAxis {
            if visibleDays <= 10 {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.25))
                    AxisValueLabel(format: .dateTime.weekday(.narrow).day().locale(AppLanguage.activeLocale), centered: true)
                }
            } else if visibleDays <= 45 {
                AxisMarks(values: .stride(by: .weekOfYear)) { _ in
                    AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.25))
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
                }
            } else {
                // Year view: month names only, spaced out so labels never collide.
                AxisMarks(values: .stride(by: .month, count: visibleDays <= 200 ? 1 : 2)) { _ in
                    AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.25))
                    AxisValueLabel(format: .dateTime.month(.abbreviated).locale(AppLanguage.activeLocale))
                }
            }
        }
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: visibleDays * Self.day)
        .chartScrollPosition(x: $scrollStart)
        .chartXSelection(value: $selected)
        // A scrolling chart never hears the built-in selection, so a tap picks the night.
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
        }
        .forgeKeepsSideSwipe()
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { g in
                    let base = pinchBase ?? visibleDays
                    if pinchBase == nil { pinchBase = visibleDays }
                    show(days: base / g.magnification)
                }
                .onEnded { _ in pinchBase = nil }
        )
        .frame(height: 190)
        .spokenChart(String(localized: "\(metric.label) night by night"),
                     .dated(s.nightly.suffix(Int(visibleDays.rounded())).map { (date: $0.date, value: metric.spokenValue($0.value)) }),
                     as: metric.figure,
                     reference: metric == .hours ? .need(needHours * 60) : s.usual.map { .usual(metric.spokenValue($0)) })
    }

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(metric.tint).frame(width: 2.5, height: 2.5) }
            }
            Text(metric == .hours ? String(localized: "Your need")
                 : metric.higherIsBetter ? String(localized: "Your usual · higher is better")
                 : String(localized: "Your usual · lower is better"))
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            Spacer()
            zoomButton("minus.magnifyingglass", label: "Zoom out") { show(days: visibleDays * 2) }
            zoomButton("plus.magnifyingglass", label: "Zoom in") { show(days: visibleDays / 2) }
        }
    }

    private func zoomButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: symbol)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(ForgeColor.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(ForgeColor.fill))
                .contentShape(Circle())
                .tapArea(5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
#endif
