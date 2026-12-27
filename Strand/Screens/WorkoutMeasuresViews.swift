import StrandAnalytics
import StrandCore
import StrandDesign
import SwiftUI
import WhoopStore

/// What sensors measured in a workout, on its page: steady or fading, power, running form, the same route before and
/// the lengths of a swim. The words and numbers come from `WorkoutMeasuresCard`, the same on Android. The page holds the
/// card, because a view that draws nothing yet would never start its own read.
///
/// Analysis migration required: no.
struct WorkoutMeasuresView: View {
    let card: WorkoutMeasuresCard?

    var body: some View {
        if let card {
            NoopCard {
                VStack(alignment: .leading, spacing: 14) {
                    head(card)
                    if let chart = card.chart { MeasuredLine(chart: chart) }
                    if !card.facts.isEmpty { SensorFactGrid(facts: card.facts) }
                    if !card.source.isEmpty {
                        Text(verbatim: card.source).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
            if let swim = card.swim { PoolLengthsView(swim: swim) }
            // With nothing else measured the route is the card itself.
            if let route = card.route, route.headline != card.headline { section(route) }
            if let form = card.form { section(form) }
        }
    }

    private func head(_ card: WorkoutMeasuresCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: card.headline).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !card.info.isEmpty { SettingsInfoButton(text: Text(verbatim: card.info.paragraphs)) }
            }
            detail(card.detail)
        }
    }

    @ViewBuilder private func detail(_ text: String?) -> some View {
        if let text {
            Text(verbatim: text).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ s: WorkoutMeasuresCard.Section) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: s.headline).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    detail(s.detail)
                }
                SensorFactGrid(facts: s.facts)
            }
        }
    }

    /// Reads the card for one workout, off the main actor.
    @MainActor static func read(row: WorkoutRow, repo: Repository, maxHeartRate: Double, units: UnitSystem) async -> WorkoutMeasuresCard? {
        guard let store = await repo.storeHandle() else { return nil }
        let reader = repo.storeReader(store)
        return await Task.detached(priority: .userInitiated) {
            guard let key = await SessionMeasures.key(startTs: row.startTs, sport: row.sport, store: store) else { return nil }
            let analysis = await SessionMeasures.analysis(for: key, reader: reader, maxHeartRate: maxHeartRate)
            // Decoding up to 400 routes takes a moment, so it happens here and not on the main actor.
            let files = RouteStore.loadMap().mapValues(\.polyline)
            let route = await SessionMeasures.sameRoute(key, files: files, store: store)
            return WorkoutMeasuresCard.make(analysis, route: route, units: units)
        }.value
    }
}

/// Labels with their values, two in a row; one below the other in the largest text sizes.
struct SensorFactGrid: View {
    let facts: [SensorFact]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                                 count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 14) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: fact.label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    Text(verbatim: fact.value).font(StrandFont.rounded(20, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The main value over the workout. A gap in the line is a gap in the measurement.
private struct MeasuredLine: View {
    let chart: WorkoutMeasuresCard.Chart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: chart.highest).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            Canvas { context, size in
                let values = chart.points.compactMap { $0 }
                guard let high = values.max(), let low = values.min(), chart.points.count > 1 else { return }
                let span = max(high - low, 1)
                var path = Path(), open = false
                for (i, value) in chart.points.enumerated() {
                    guard let value else { open = false; continue }
                    let point = CGPoint(x: size.width * CGFloat(i) / CGFloat(chart.points.count - 1),
                                        y: size.height * (1 - CGFloat((value - low) / span)))
                    if open { path.addLine(to: point) } else { path.move(to: point); open = true }
                }
                context.stroke(path, with: .color(StrandPalette.effortColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 90)
            .padding(.vertical, 2)
            Text(verbatim: chart.lowest).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        }
        .spokenChart(chart.title, .placed(chart.points.enumerated().compactMap { i, v in
            v.map { (at: Double(i), when: "", value: $0) }
        }), as: .number(unit: chart.unit))
    }
}

/// The lengths of a swim. The first eight, the rest on request.
private struct PoolLengthsView: View {
    let swim: WorkoutMeasuresCard.Swim
    @State private var all = false

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Lengths").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                SensorFactGrid(facts: swim.facts)
                ForEach(all ? swim.lengths : Array(swim.lengths.prefix(8))) { row($0) }
                if swim.lengths.count > 8 {
                    Button(all ? String(localized: "Show fewer") : String(localized: "Show all lengths")) { all.toggle() }
                        .font(StrandFont.subhead.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func row(_ l: WorkoutMeasuresCard.Swim.Length) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(l.number)").foregroundStyle(StrandPalette.textTertiary).frame(minWidth: 24, alignment: .leading)
            Text(verbatim: l.style).foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: 8)
            if let strokes = l.strokes { Text(verbatim: strokes).foregroundStyle(StrandPalette.textSecondary) }
            Text(verbatim: l.time).fontWeight(.semibold).foregroundStyle(StrandPalette.textPrimary).monospacedDigit()
        }
        .font(StrandFont.subhead)
        .accessibilityElement(children: .combine)
    }
}
