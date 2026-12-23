import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore

// MARK: - What a saved ECG adds beside its strip: the time between beats, a comparison, a PDF page

/// The time between beats over the reading, in milliseconds and seconds; irregular ones in orange.
struct EcgIntervalChart: View {
    let analysis: EcgAnalysis.Result

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 58, bottom: CGFloat = 22, top: CGFloat = 8
            let width = size.width - left - 8, height = size.height - bottom - top
            let span = analysis.intervalSpanMs
            let end = max(10, analysis.intervals.map(\.seconds).max() ?? 10)
            func x(_ seconds: Double) -> CGFloat { left + CGFloat(seconds / end) * width }
            func y(_ ms: Double) -> CGFloat {
                top + CGFloat((span.upperBound - ms) / (span.upperBound - span.lowerBound)) * height
            }
            func label(_ text: String) -> Text {
                Text(verbatim: text).font(StrandFont.diagramLabel).foregroundColor(StrandPalette.textTertiary)
            }
            for ms in [span.lowerBound, (span.lowerBound + span.upperBound) / 2, span.upperBound] {
                var line = Path()
                line.move(to: CGPoint(x: left, y: y(ms)))
                line.addLine(to: CGPoint(x: left + width, y: y(ms)))
                context.stroke(line, with: .color(StrandPalette.hairline), lineWidth: 1)
                context.draw(label("\(Int(ms.rounded())) ms"), at: CGPoint(x: 0, y: y(ms)), anchor: .leading)
            }
            for seconds in stride(from: 0, through: Int(end), by: 10) {
                context.draw(label("\(seconds) s"), at: CGPoint(x: x(Double(seconds)), y: size.height), anchor: .bottom)
            }
            for interval in analysis.intervals {
                let dot = CGRect(x: x(interval.seconds) - 3, y: y(interval.ms) - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: dot), with: .color(interval.irregular ? StrandPalette.statusWarning : StrandPalette.accent))
            }
        }
        .frame(height: 170)
        .accessibilityLabel(Text("Time between beats"))
    }
}

// MARK: - Comparing

struct EcgComparisonHeader: View {
    let first: LocalizedStringKey
    let second: LocalizedStringKey

    var body: some View {
        HStack {
            Spacer()
            Text(first).frame(width: 64, alignment: .trailing)
            Text(second).frame(width: 64, alignment: .trailing)
            Text("Diff.").frame(width: 56, alignment: .trailing)
        }
        .font(StrandFont.caption)
        .foregroundStyle(StrandPalette.textTertiary)
        .padding(.vertical, 8)
    }
}

/// The measurements of two readings side by side (`EcgComparison`).
struct EcgComparisonRows: View {
    let first: EcgAnalysis.Result?
    let second: EcgAnalysis.Result?

    var body: some View {
        ForEach(EcgComparison.rows(first, second), id: \.measure) { row in
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(row.measure)).foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: unit(row.measure)).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer()
                Text(verbatim: row.first.map(String.init) ?? "–").frame(width: 64, alignment: .trailing)
                Text(verbatim: row.second.map(String.init) ?? "–").frame(width: 64, alignment: .trailing)
                Text(verbatim: row.difference.map { $0 > 0 ? "+\($0)" : "\($0)" } ?? "–")
                    .frame(width: 56, alignment: .trailing)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .font(StrandFont.bodyNumber)
            .padding(.vertical, 8)
        }
    }

    private func name(_ measure: EcgComparison.Measure) -> LocalizedStringKey {
        switch measure {
        case .heartRate: return "Heart rate"
        case .pr: return "PR interval"
        case .qrs: return "QRS duration"
        case .qt: return "QT interval"
        case .qtc: return "QTc (Fridericia)"
        case .rWave: return "R wave"
        case .rmssd: return "RMSSD"
        }
    }

    private func unit(_ measure: EcgComparison.Measure) -> String {
        switch measure {
        case .heartRate: return "bpm"
        case .rWave: return "µV"
        default: return "ms"
        }
    }
}

/// Pick another saved reading, then see both.
struct EcgComparisonSheet: View {
    let reading: EcgReadingRow
    let others: [EcgReadingRow]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(others) { other in
                NavigationLink {
                    EcgComparisonView(reading: reading, other: other)
                } label: {
                    EcgReadingRowView(reading: other)
                }
            }
            .navigationTitle("Choose a reading")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: NoopMetrics.detailSheetMinWidth, minHeight: NoopMetrics.detailSheetMinHeight)
        #endif
    }
}

/// Two saved readings: both average beats on one scale, then the numbers side by side.
struct EcgComparisonView: View {
    let reading: EcgReadingRow
    let other: EcgReadingRow
    @EnvironmentObject private var repo: Repository
    @State private var results: (first: EcgAnalysis.Result?, second: EcgAnalysis.Result?)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let results {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("This reading: \(date(reading))").foregroundStyle(StrandPalette.accent)
                        Text("Other reading: \(date(other))").foregroundStyle(StrandPalette.statusWarningForeground)
                    }
                    .font(StrandFont.footnote)
                    if let a = results.first, let b = results.second, !a.template.isEmpty, !b.template.isEmpty {
                        EcgAverageBeatView(template: a.template, rIndex: a.templateRIndex, fiducials: nil, other: b.template)
                    }
                    VStack(spacing: 0) {
                        EcgComparisonHeader(first: "This", second: "Other")
                        EcgComparisonRows(first: results.first, second: results.second)
                    }
                    .padding(.horizontal, 16)
                    .background(StrandPalette.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: NoopMetrics.groupedRadius, style: .continuous))
                    Text("Both beats are drawn on the same scale. Heart rate and how much the beats vary change from moment to moment. The other rows should be close when both readings are good.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(16)
        }
        .background(StrandPalette.surfaceBase)
        .navigationTitle("Compare readings")
        .toolbar { ToolbarItem(placement: .primaryAction) { EcgInfoButton() } }
        .task {
            guard let store = await repo.storeHandle() else { return }
            let a = EcgReadingStrip.flatten((try? await store.ecgReadingPackets(id: reading.id)) ?? [])
            let b = EcgReadingStrip.flatten((try? await store.ecgReadingPackets(id: other.id)) ?? [])
            results = await Task.detached(priority: .userInitiated) {
                (EcgAnalysis.analyze(a, compensatingHighPassHz: EcgAnalysis.strapHighPassHz),
                 EcgAnalysis.analyze(b, compensatingHighPassHz: EcgAnalysis.strapHighPassHz))
            }.value
        }
    }

    private func date(_ row: EcgReadingRow) -> String {
        Date(timeIntervalSince1970: TimeInterval(row.startTs))
            .formatted(.dateTime.day().month().year().hour().minute().locale(AppLanguage.activeLocale))
    }
}

// MARK: - PDF page

/// A saved reading as one A4 page: result, measurements, the strip on ECG paper, the limits. Always light, as paper.
struct EcgReportPage: View {
    let reading: EcgReadingRow
    let samples: [Int16?]
    let analysis: EcgAnalysis.Result?

    private static let width: CGFloat = 595
    private static let margin: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ECG reading").font(StrandFont.title2)
                Text(verbatim: ["Pulsar", "WHOOP MG", date].joined(separator: " · ")).font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Text(EcgCategoryText.title(reading.category)).font(StrandFont.headline)
            Grid(alignment: .leading, horizontalSpacing: 40, verticalSpacing: 10) {
                GridRow {
                    value("Heart rate", reading.averageHr.map(Double.init), "bpm")
                    value("RMSSD", analysis?.rmssdMs, "ms")
                    value("PR interval", analysis?.prMs, "ms")
                }
                GridRow {
                    value("QRS duration", analysis?.qrsMs, "ms")
                    value("QT interval", analysis?.qtMs, "ms")
                    value("QTc (Fridericia)", analysis?.qtcFridericiaMs, "ms")
                }
            }
            EcgPrintout(samples: samples, beats: analysis?.beatPositions ?? [], fixedWidth: Self.width - 2 * Self.margin)
            Text("25 mm/s, 10 mm/mV nominal: the strap's amplitude scale is not calibrated.")
            Text("NOOP is not a medical device. These numbers are estimates and no diagnosis.")
            Spacer(minLength: 0)
        }
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textPrimary)
        .padding(Self.margin)
        .frame(width: Self.width, alignment: .topLeading)
        .frame(minHeight: 842, alignment: .topLeading)
        .background(StrandPalette.surfaceRaised)
        .environment(\.colorScheme, .light)
        .environment(\.locale, AppLanguage.activeLocale)
    }

    private var date: String {
        Date(timeIntervalSince1970: TimeInterval(reading.startTs))
            .formatted(.dateTime.day().month().year().hour().minute().locale(AppLanguage.activeLocale))
    }

    private func value(_ label: LocalizedStringKey, _ number: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: number.map { "\(Int($0.rounded())) \(unit)" } ?? "–").font(StrandFont.bodyNumber)
        }
    }
}
