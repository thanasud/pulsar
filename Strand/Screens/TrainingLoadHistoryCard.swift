import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics

// Analysis migration required: no. A new presentation of the same daily ratios and weekly bands the
// Training Load page already reads; nothing is computed here beyond picking the lane to draw.

/// "Last 8 weeks" in the new design (design round 2026-12-02, second pass). A native segmented control
/// picks the lane; a Health-style header carries the touched day's ratio and the band its week was judged
/// in; the chart is one plain line over quiet grid lines. The first pass (tinted lane boxes, a filled
/// area, band capsules with a legend and a caption) read as generated, so each of those is gone: the band
/// is named in words in the header instead of drawn a second time.
struct ForgeLoadHistoryCard: View {
    let points: [TrainingLoadModel.RatioPoint]
    let history: [TrainingStatusModel.WeeklyLoadBands]

    @State private var lane: TrainingLane = .strength
    @State private var selection: Date?

    private static let floor = 0.4
    private static let ceiling = 1.8

    private struct Sample: Equatable {
        let day: String
        let date: Date
        let value: Double
    }

    private static let parser: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser
    }()

    private func samples(_ lane: TrainingLane) -> [Sample] {
        points.compactMap { point in
            guard let date = Self.parser.date(from: point.day),
                  let value = lane == .strength ? point.strength : point.cardio else { return nil }
            return Sample(day: point.day, date: date, value: value)
        }
    }

    var body: some View {
        let shown = samples(lane)
        let focus = focusSample(in: shown)
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            ForgeSectionHeading("Last 8 weeks")
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    Picker(selection: Binding(get: { lane }, set: { next in
                        withAnimation(NoopMotion.card) { lane = next; selection = nil }
                    })) {
                        Text(TrainingLane.strength.title).tag(TrainingLane.strength)
                        Text(TrainingLane.cardio.title).tag(TrainingLane.cardio)
                    } label: {
                        Text("Last 8 weeks")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    header(focus)
                    if shown.isEmpty {
                        Text("No comparison yet")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        chart(shown, focus: focus)
                    }
                }
            }
        }
    }

    private func focusSample(in samples: [Sample]) -> Sample? {
        guard let selection else { return samples.last }
        return samples.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    /// The band the focused day's week was judged in: the first week ending on or after that day.
    private func band(for focus: Sample) -> RelativeLoadBand? {
        guard let week = history.first(where: { $0.day >= focus.day }) else { return nil }
        return lane == .strength ? week.strength : week.cardio
    }

    // MARK: Header

    private func header(_ focus: Sample?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let focus {
                Text(focus.date, format: .dateTime.day().month(.wide))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: focus.value.formatted(.number.precision(.fractionLength(2))))
                        .font(StrandFont.number(34))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .contentTransition(.numericText())
                    Text("× usual (after a ratio)")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                if let band = band(for: focus) {
                    Text(band.label)
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(band.color)
                }
            }
        }
        .animation(NoopMotion.value, value: focus?.date)
        .accessibilityElement(children: .combine)
    }

    // MARK: Chart

    private func clamped(_ value: Double) -> Double { min(max(value, Self.floor), Self.ceiling) }

    private func chart(_ samples: [Sample], focus: Sample?) -> some View {
        let tint = lane.color
        return Chart {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                LineMark(x: .value("Day", sample.date), y: .value("Ratio", clamped(sample.value)))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
            }
            if let focus, selection != nil {
                RuleMark(x: .value("Day", focus.date))
                    .foregroundStyle(StrandPalette.textTertiary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Day", focus.date), y: .value("Ratio", clamped(focus.value)))
                    .foregroundStyle(tint)
                    .symbolSize(50)
            }
        }
        .chartYScale(domain: Self.floor...Self.ceiling)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0.5, 1.0, 1.5]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: value.as(Double.self) == 1.0 ? 1 : 0.5))
                    .foregroundStyle(StrandPalette.textTertiary.opacity(value.as(Double.self) == 1.0 ? 0.7 : 0.3))
                AxisValueLabel {
                    if let ratio = value.as(Double.self) {
                        Text(ratio == 1.0 ? String(localized: "Usual level (chart line)")
                             : ratio.formatted(.number.precision(.fractionLength(1))))
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .chartLegend(.hidden)
        .trainingChartSelection($selection)
        .liquidSelectionHaptic(trigger: focus?.date)
        .animation(NoopMotion.card, value: lane)
        .frame(height: 180)
        .spokenChart(String(localized: "Load against your usual"),
                     .dated(samples.map { (date: $0.date, value: $0.value) }), as: .number(decimals: 2), reference: .usual(1))
    }
}
