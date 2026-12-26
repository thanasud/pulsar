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
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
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

    private var nightly: [Point] {
        days.compactMap { d in
            guard let v = metric.value(d, consistency: consistency), let date = Self.parser.date(from: d.day) else { return nil }
            return Point(date: date, value: v)
        }
    }

    private var weekly: Bool { visibleDays > 120 }

    /// Nights, or weekly means once the span is wide, each placed in the middle of its week.
    private var points: [Point] {
        let all = nightly
        guard weekly else { return all }
        let cal = Calendar(identifier: .iso8601)
        let groups = Dictionary(grouping: all) { cal.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
        return groups.map { start, pts in
            Point(date: start.addingTimeInterval(3.5 * Self.day), value: pts.map(\.value).reduce(0, +) / Double(pts.count))
        }
        .sorted { $0.date < $1.date }
    }

    /// The usual: the median of the last 60 nights, so it holds still while the reader scrolls.
    private var usual: Double? {
        let recent = nightly.suffix(60).map(\.value).sorted()
        guard !recent.isEmpty else { return nil }
        return recent[recent.count / 2]
    }

    private var domain: ClosedRange<Double> {
        let values = nightly.map(\.value) + (usual.map { [$0] } ?? [])
        if metric == .hours { return 0...max((values.max() ?? 8) + 0.5, needHours + 0.5) }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.12, metric == .breathing ? 0.5 : 1)
        return (lo - pad)...(hi + pad)
    }

    private var lastDate: Date { nightly.last?.date ?? Date() }
    private var firstDate: Date { nightly.first?.date ?? Date() }
    private var maxDays: Double { max(7, lastDate.timeIntervalSince(firstDate) / Self.day + 1) }

    private var selectedPoint: Point? {
        guard let selected else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    private func show(days: Double, keepingEnd: Bool = true) {
        let clamped = min(max(days, 5), maxDays)
        let end = keepingEnd ? scrollStart.addingTimeInterval(visibleDays * Self.day) : lastDate.addingTimeInterval(Self.day)
        visibleDays = clamped
        scrollStart = min(max(end.addingTimeInterval(-clamped * Self.day), firstDate), lastDate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            chart
            footer
        }
        .onAppear { show(days: Double(rangeDays), keepingEnd: false) }
        .onChange(of: rangeDays) { _, new in withAnimation(.snappy) { show(days: Double(new), keepingEnd: false) } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let p = selectedPoint {
                Text(metric.format(p.value))
                    .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(metric.tint)
                Text(metric.unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Spacer()
                Text(weekly
                     ? String(localized: "Week of \(p.date.addingTimeInterval(-3.5 * Self.day).formatted(.dateTime.day().month(.abbreviated)))")
                     : p.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
            } else if let last = nightly.last {
                Text(metric.format(last.value))
                    .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(metric.tint)
                Text(metric.unit).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Spacer()
                if metric == .hours {
                    Text("need \(ForgeTodayView.hoursMinutes(needHours * 60)) h")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                } else if let usual {
                    Text("usually \(metric.format(usual)) \(metric.unit)")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .frame(minHeight: 30)
    }

    private var chart: some View {
        let ref = metric == .hours ? needHours : usual
        return Chart {
            if let ref {
                RuleMark(y: .value("Usual", ref))
                    .foregroundStyle(metric.tint.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
            }
            ForEach(points) { p in
                if metric == .hours {
                    BarMark(x: .value("Night", p.date, unit: weekly ? .weekOfYear : .day), y: .value(metric.label, p.value))
                        .foregroundStyle(metric.tint.opacity(selectedPoint == nil || selectedPoint?.date == p.date ? 0.85 : 0.35))
                        .cornerRadius(visibleDays > 60 && !weekly ? 1.5 : 4)
                } else {
                    AreaMark(x: .value("Night", p.date), yStart: .value("Base", domain.lowerBound), yEnd: .value(metric.label, p.value))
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
            if let p = selectedPoint {
                RuleMark(x: .value("Selected", p.date))
                    .foregroundStyle(ForgeColor.text.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                if metric != .hours {
                    PointMark(x: .value("Night", p.date), y: .value(metric.label, p.value))
                        .foregroundStyle(ForgeColor.text).symbolSize(70)
                }
            }
        }
        .chartYScale(domain: domain)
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
                    AxisValueLabel(format: .dateTime.weekday(.narrow).day(), centered: true)
                }
            } else if visibleDays <= 120 {
                AxisMarks(values: .stride(by: .weekOfYear)) { _ in
                    AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.25))
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            } else {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisGridLine().foregroundStyle(ForgeColor.separator.opacity(0.25))
                    AxisValueLabel(format: .dateTime.month(.abbreviated))
                }
            }
        }
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: visibleDays * Self.day)
        .chartScrollPosition(x: $scrollStart)
        .chartXSelection(value: $selected)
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
        .accessibilityLabel(Text("\(metric.label) night by night"))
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
#endif
