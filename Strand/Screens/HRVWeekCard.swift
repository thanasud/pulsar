import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// The week's HRV on the HRV page (issue 143): one line saying where the week's average sits against the wearer's
/// usual, and a small chart of that average over four weeks with the usual range behind it. The range has its own
/// name and its own ms scale, because the chart above shows the wider one single nights move in.
///
/// Reading and words are the core's (`HRVWeek`, `HRVWeekText`), the same on Android (`ForgeHrvWeekCard`).
struct HRVWeekCard: View {
    /// The page's nights, oldest first, from one kind of source.
    let nights: [(day: String, value: Double)]
    let today: String
    let tint: Color

    @State private var outcome: HRVWeek.Outcome?

    /// What the reading depends on; the page redraws more often than its nights change.
    private struct Input: Equatable { let count: Int; let lastDay: String?; let lastValue: Double?; let today: String }
    private var input: Input {
        Input(count: nights.count, lastDay: nights.last?.day, lastValue: nights.last?.value, today: today)
    }

    var body: some View {
        Group {
            if let outcome {
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        Text(HRVWeekText.line(outcome))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if case .reading(let reading) = outcome {
                            chart(reading)
                            legend
                            Text(HRVWeekText.detail(reading))
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: input) { outcome = HRVWeek.read(nights.map { (day: $0.day, ms: $0.value) }, today: today) }
    }

    @ViewBuilder private func chart(_ reading: HRVWeek.Reading) -> some View {
        let points = Self.points(reading.trail)
        if points.count > 1 {
            let values = reading.trail.map(\.ms) + [reading.lowMs, reading.highMs]
            let low = values.min() ?? 0, high = values.max() ?? 1
            let pad = max((high - low) * 0.15, 1)
            TrendChart(points: points,
                       gradient: Gradient(colors: [tint, tint]),
                       valueRange: (low - pad)...(high + pad),
                       showsArea: false,
                       normalBand: reading.lowMs...reading.highMs,
                       height: 120,
                       valueFormat: { "\(Int($0.rounded())) ms" },
                       accessibilityLabel: HRVWeekText.line(.reading(reading)),
                       yAxisLabel: { "\(Int($0.rounded())) ms" })
                .frame(height: 120)
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(StrandPalette.statusPositive.opacity(0.25)).frame(width: 16, height: 10)
                Text("Your usual range")
            }
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 16, height: 2)
                Text("7-day average")
            }
            Spacer(minLength: 0)
        }
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textTertiary)
        .accessibilityHidden(true)
    }

    /// The averages as chart points; a stretch without enough nights breaks the line instead of being bridged.
    static func points(_ trail: [HRVWeek.Point]) -> [TrendPoint] {
        var segment = 0, before: Int?
        return trail.compactMap { point in
            guard let epoch = TrendLongView.epochDay(point.day) else { return nil }
            if let before, epoch - before > 1 { segment += 1 }
            before = epoch
            let parts = point.day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = Calendar.current.gregorianForDayKeys.date(
                from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
            return TrendPoint(date: date, value: point.ms, segment: String(segment))
        }
    }
}
