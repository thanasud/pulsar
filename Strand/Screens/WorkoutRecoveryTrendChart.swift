// The heart-rate recovery trend chart of Workouts and its points, split out of WorkoutsView.swift.

import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore
import Foundation
import StrandCore

/// One workout's heart-rate recovery, a point of the trend chart.
struct WorkoutRecoveryTrendPoint: Identifiable, Equatable {
    let startTs: Int
    let result: HeartRateRecovery.Result
    var id: Int { startTs }
}

/// Three raw-bpm HRR lines on one shared axis (#516). Unlike Compare's normalized overlay, these values
/// share a unit and scale, so their vertical distance remains meaningful. Point marks keep a single eligible
/// workout visible even when there is not yet enough history to draw a line.
///
/// PERF: an active period (multiple workouts/day over the 90-day window `recoveryTrendRows` caps to) can
/// put several hundred points on this chart — up to 3 (1/2/5-min) per workout. `displayPlots` downsamples
/// EACH interval's line independently with StrandDesign's `ChartDownsample.minMaxBucketed` (the same
/// helper TrendChart/OverviewHRChart use, generalized to a date/value key-path form so it can be called
/// from here); hover still reads the full-resolution `points`, never the downsampled draw set.
///
/// Hover/tooltip (previously missing): reuses the same `CrosshairRule`/`HighlightDot`/`PositionedTooltip`/
/// `ChartTooltip` components `TrendChart`'s `chartOverlay` uses — no new mechanism.
struct WorkoutRecoveryTrendChart: View {
    let points: [WorkoutRecoveryTrendPoint]

    /// The x-position the cursor is hovering, in chart-local coordinates.
    @State private var hoverX: CGFloat? = nil

    private struct Plot: Identifiable {
        let startTs: Int
        let interval: String
        let value: Int
        var id: String { "\(interval)@\(startTs)" }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(startTs)) }
    }

    private static let oneLabel = String(localized: "1 min")
    private static let twoLabel = String(localized: "2 min")
    private static let fiveLabel = String(localized: "5 min")

    private var plots: [Plot] {
        points.flatMap { point in
            var out: [Plot] = []
            if let value = point.result.after1Minute {
                out.append(Plot(startTs: point.startTs, interval: Self.oneLabel, value: value))
            }
            if let value = point.result.after2Minutes {
                out.append(Plot(startTs: point.startTs, interval: Self.twoLabel, value: value))
            }
            if let value = point.result.after5Minutes {
                out.append(Plot(startTs: point.startTs, interval: Self.fiveLabel, value: value))
            }
            return out
        }
    }

    @Environment(\.noopDifferentiateWithoutColor) private var differentiateWithoutColor

    /// `plots`, min/max-bucketed per interval so a dense line downsamples on its OWN shape rather than
    /// having one series' bucket choice clip another's peaks.
    private var displayPlots: [Plot] {
        let byInterval = Dictionary(grouping: plots, by: \.interval)
        return [Self.oneLabel, Self.twoLabel, Self.fiveLabel].flatMap { key -> [Plot] in
            let series = (byInterval[key] ?? []).sorted { $0.startTs < $1.startTs }
            return ChartDownsample.minMaxBucketed(series, threshold: ChartDownsample.markThreshold,
                                                   targetCount: ChartDownsample.targetVertices,
                                                   date: { $0.date }, value: { Double($0.value) })
        }
    }

    /// The full-resolution workout nearest a given chart-local x (not per-interval — one workout can carry
    /// up to 3 values at the SAME x, so the tooltip names whichever are available together).
    private func nearestPoint(toX x: CGFloat, proxy: ChartProxy, plot: CGRect) -> WorkoutRecoveryTrendPoint? {
        guard !points.isEmpty else { return nil }
        let relX = x - plot.minX
        guard let date: Date = proxy.value(atX: relX) else { return nil }
        return points.min(by: {
            abs(TimeInterval($0.startTs) - date.timeIntervalSince1970)
                < abs(TimeInterval($1.startTs) - date.timeIntervalSince1970)
        })
    }

    private static let tooltipDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    private func tooltipValue(for point: WorkoutRecoveryTrendPoint) -> String {
        var parts: [String] = []
        if let v = point.result.after1Minute { parts.append(String(localized: "1m \(v)")) }
        if let v = point.result.after2Minutes { parts.append(String(localized: "2m \(v)")) }
        if let v = point.result.after5Minutes { parts.append(String(localized: "5m \(v)")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        // Bound once: `displayPlots` groups and downsamples on every read, and this chart is the one the
        // note above calls out for putting several hundred marks on screen. The axis is derived from the
        // SAME drawn collection, so the marks cannot span days the chart is not plotting.
        let drawn = displayPlots
        let axisDays = ChartAxisDays.spanning(drawn.map(\.date), targetLabels: 4)
        Chart(drawn) { point in
            LineMark(
                x: .value("Workout", point.date),
                y: .value("Recovery", point.value)
            )
            .foregroundStyle(by: .value("Recovery interval", point.interval))
            // Three curves told apart by hue alone. When the reader has asked for a second encoding,
            // each interval also takes its own dash (`ChartDifferentiation`); the legend below shows
            // the same pattern so the two still match.
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round,
                                   dash: differentiateWithoutColor
                                       ? ChartDifferentiation.dashPattern(
                                           seriesIndex: [Self.oneLabel, Self.twoLabel, Self.fiveLabel].firstIndex(of: point.interval) ?? 0)
                                       : []))
            .interpolationMethod(.catmullRom)
            PointMark(
                x: .value("Workout", point.date),
                y: .value("Recovery", point.value)
            )
            .foregroundStyle(by: .value("Recovery interval", point.interval))
            .symbol(by: .value("Recovery interval", differentiateWithoutColor ? point.interval : ""))
            .symbolSize(28)
        }
        .chartForegroundStyleScale(
            domain: [Self.oneLabel, Self.twoLabel, Self.fiveLabel],
            range: [StrandPalette.metricRose, StrandPalette.metricCyan, StrandPalette.metricPurple]
        )
        .chartLegend(.hidden)
        // Day-aligned marks, not a requested count. This axis already formats day-only, so a sub-day
        // stride from `.automatic(desiredCount:)` put two marks in one day carrying the SAME string, one
        // over the other. Four labels kept, matching what the count asked for.
        .chartXAxis {
            AxisMarks(values: axisDays) { value in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel(format: ChartAxisDays.labelFormat(for: axisDays))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine().foregroundStyle(StrandPalette.hairline)
                AxisValueLabel {
                    if let bpm = value.as(Int.self) { Text("\(bpm)") }
                }
                .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotRectCompat(in: geo)
                ZStack(alignment: .topLeading) {
                    if let hx = hoverX,
                       let p = nearestPoint(toX: hx, proxy: proxy, plot: plot),
                       let px = proxy.position(forX: Date(timeIntervalSince1970: TimeInterval(p.startTs))) {
                        let cx = px + plot.minX
                        CrosshairRule(x: cx, height: geo.size.height)
                        PositionedTooltip(
                            anchor: CGPoint(x: cx, y: plot.minY + 8),
                            container: geo.size,
                            tooltip: ChartTooltip(
                                value: tooltipValue(for: p),
                                label: Self.tooltipDateFormatter.string(
                                    from: Date(timeIntervalSince1970: TimeInterval(p.startTs)))
                            )
                        )
                    }
                }
                .animation(StrandMotion.fade, value: hoverX)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    // Non-animating transaction: otherwise crossing the plot edge re-runs the line's
                    // draw-on animation and flickers the curve (mirrors TrendChart #104).
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        switch phase {
                        case .active(let location): hoverX = location.x
                        case .ended: hoverX = nil
                        }
                    }
                }
            }
        }
        .spokenChart(String(localized: "Heart-rate recovery trend in beats per minute"),
                     [Self.oneLabel, Self.twoLabel, Self.fiveLabel].map { interval in
                         SpokenSeries.dated(plots.filter { $0.interval == interval }.sorted { $0.startTs < $1.startTs }
                                    .map { (date: $0.date, value: Double($0.value)) }, name: interval)
                     }, as: .number())
    }
}
