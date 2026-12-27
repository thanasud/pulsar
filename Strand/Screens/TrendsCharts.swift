import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// Reading a chart point by point: touch and hold, then drag, on the iPhone; the pointer on the Mac. The hold keeps a
/// plain swipe scrolling the page, as in the sleep heart rate chart.
private struct TrendsScrub: ViewModifier {
    let count: Int
    /// The labels' width before the first point.
    let inset: CGFloat
    @Binding var selection: Int?
    @State private var width: CGFloat = 0
    @State private var engaged = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            #if os(iOS)
            .gesture(
                LongPressGesture(minimumDuration: 0.25, maximumDistance: 8)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .onChanged { value in
                        guard case .second(true, let drag) = value else { return }
                        if !engaged {
                            engaged = true
                            StrandHaptic.selection.play()
                        }
                        if let drag { select(drag.location.x) }
                    }
                    .onEnded { _ in
                        engaged = false
                        set(nil)
                    }
            )
            #else
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): select(location.x)
                case .ended: set(nil)
                }
            }
            #endif
    }

    private func select(_ x: CGFloat) {
        guard count > 0, width > inset else { return }
        set(min(max(Int((x - inset) / (width - inset) * CGFloat(count)), 0), count - 1))
    }

    private func set(_ index: Int?) {
        guard selection != index else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { selection = index }
    }
}

/// Recovery, Strain and Sleep as three lines on one axis from 0 to 100, with what happened marked in it. A day without
/// a value breaks its line. A stretch (ill, travelling, no data) is a pale band. Up to three carry their name above
/// the plot, where the names cannot sit on a line; a single day among them is a dashed line, any other a tick on the axis.
struct TrendsThreadChart: View {
    let page: TrendsPageModel
    @Binding var selection: Int?
    @Environment(\.noopDifferentiateWithoutColor) private var differentiateWithoutColor
    @ScaledMetric(relativeTo: .caption) private var axisWidth: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var labelRow: CGFloat = 20
    private static let plotHeight: CGFloat = 188

    static let lines: [(key: KeyPath<TrendsPageModel.Point, Double?>, color: Color, dash: Int)] = [
        (\.rest, StrandPalette.restColor, 2), (\.effort, StrandPalette.effortColor, 1), (\.charge, StrandPalette.chargeColor, 0),
    ]

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .frame(height: Self.plotHeight + labelRow * 2)
            .modifier(TrendsScrub(count: page.points.count, inset: axisWidth, selection: $selection))
            .spokenChart(page.chartTitle, spoken, as: .number())
    }

    private var spoken: [SpokenSeries] {
        let keys: [KeyPath<TrendsPageModel.Point, Double?>] = [\.charge, \.effort, \.rest]
        return zip(page.averages.map(\.name), keys).map { name, key in
            SpokenSeries.placed(page.points.enumerated().compactMap { index, point in
                point[keyPath: key].map { (at: Double(index), when: point.when, value: $0) }
            }, name: name)
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let plot = CGRect(x: axisWidth, y: labelRow, width: max(1, size.width - axisWidth), height: Self.plotHeight)
        let slot = plot.width / CGFloat(max(page.points.count, 1))
        func x(_ index: Int) -> CGFloat { plot.minX + slot * (CGFloat(index) + 0.5) }
        func y(_ value: Double) -> CGFloat { plot.maxY - plot.height * CGFloat(min(max(value, 0), 100) / 100) }
        func text(_ string: String, _ color: Color) -> GraphicsContext.ResolvedText {
            var resolved = context.resolve(Text(verbatim: string).font(StrandFont.caption.monospacedDigit()))
            resolved.shading = .color(color)
            return resolved
        }

        for tick in [0.0, 25, 50, 75, 100] {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.minX, y: y(tick)))
            rule.addLine(to: CGPoint(x: plot.maxX, y: y(tick)))
            context.stroke(rule, with: .color(StrandPalette.hairline), lineWidth: tick == 0 ? 1 : 0.5)
            context.draw(text("\(Int(tick))", StrandPalette.textTertiary), at: CGPoint(x: plot.minX - 6, y: y(tick)), anchor: .trailing)
        }

        var labelEnd = -CGFloat.infinity
        for marker in page.markers {
            if marker.endIndex > marker.index {
                let band = CGRect(x: x(marker.index) - slot / 2, y: plot.minY,
                                  width: slot * CGFloat(marker.endIndex - marker.index + 1), height: plot.height)
                context.fill(Path(band), with: .color(StrandPalette.textTertiary.opacity(0.14)))
            } else {
                // A drink every weekend would fill the chart with lines: what has no name is a short tick on the axis.
                rule(&context, x(marker.index),
                     marker.named ? plot : CGRect(x: plot.minX, y: plot.maxY - 7, width: plot.width, height: 7),
                     marker.named ? StrandPalette.textTertiary : StrandPalette.textSecondary, dash: marker.named ? [2, 3] : [])
            }
            guard marker.named else { continue }
            let label = text(marker.label, StrandPalette.textSecondary)
            let half = label.measure(in: CGSize(width: plot.width, height: labelRow)).width / 2
            let middle = min(max((x(marker.index) + x(marker.endIndex)) / 2, plot.minX + half), plot.maxX - half)
            // Two events close together: the second keeps its mark, and reading its days names it.
            guard middle - half > labelEnd else { continue }
            context.draw(label, at: CGPoint(x: middle, y: labelRow / 2 - 1), anchor: .center)
            labelEnd = middle + half + 8
        }
        if let index = page.importIndex { rule(&context, x(index), plot, StrandPalette.textSecondary, dash: [4, 3]) }

        for line in Self.lines {
            let dash = differentiateWithoutColor ? ChartDifferentiation.dashPattern(seriesIndex: line.dash) : []
            var run: [CGPoint] = []
            func flush() {
                if run.count == 1 {
                    context.fill(Path(ellipseIn: CGRect(x: run[0].x - 2, y: run[0].y - 2, width: 4, height: 4)), with: .color(line.color))
                } else if run.count > 1 {
                    context.stroke(TrendsLinePath.monotone(run), with: .color(line.color),
                                   style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
                }
                run.removeAll()
            }
            for (index, point) in page.points.enumerated() {
                if let value = point[keyPath: line.key] { run.append(CGPoint(x: x(index), y: y(value))) } else { flush() }
            }
            flush()
        }

        if let selection, page.points.indices.contains(selection) {
            rule(&context, x(selection), plot, StrandPalette.textSecondary, dash: [])
            for line in Self.lines {
                guard let value = page.points[selection][keyPath: line.key] else { continue }
                let at = CGPoint(x: x(selection), y: y(value))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)), with: .color(StrandPalette.surfaceBase))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 3.5, y: at.y - 3.5, width: 7, height: 7)), with: .color(line.color))
            }
        }

        for tick in page.ticks {
            let label = text(tick.label, StrandPalette.textTertiary)
            let half = label.measure(in: CGSize(width: plot.width, height: labelRow)).width / 2
            context.draw(label, at: CGPoint(x: min(max(x(tick.index), plot.minX + half), plot.maxX - half), y: plot.maxY + labelRow / 2 + 3),
                         anchor: .center)
        }
    }

    private func rule(_ context: inout GraphicsContext, _ x: CGFloat, _ plot: CGRect, _ color: Color, dash: [CGFloat]) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: plot.minY))
        line.addLine(to: CGPoint(x: x, y: plot.maxY))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dash))
    }
}

/// One bar per week around a zero line: up while Strain stood above Recovery against the wearer's own last 90 days,
/// down the other way, grey inside the band where both match.
struct TrendsBalanceChart: View {
    let page: TrendsPageModel
    @Binding var selection: Int?
    /// The gap at the upper and lower edge; larger ones are drawn to the edge.
    private static let reach = 60.0
    private static let height: CGFloat = 188

    static func color(_ zone: String) -> Color {
        zone == TrendsBalanceZone.harder.rawValue ? StrandPalette.effortColor
            : zone == TrendsBalanceZone.easier.rawValue ? StrandPalette.chargeColor : StrandPalette.textTertiary
    }

    var body: some View {
        Canvas { context, size in
            func y(_ gap: Double) -> CGFloat { size.height / 2 * CGFloat(1 - min(max(gap, -Self.reach), Self.reach) / Self.reach) }
            let band = CGRect(x: 0, y: y(page.balanceBand), width: size.width, height: y(-page.balanceBand) - y(page.balanceBand))
            context.fill(Path(roundedRect: band, cornerRadius: 4), with: .color(StrandPalette.surfaceInset))
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: y(0)))
            zero.addLine(to: CGPoint(x: size.width, y: y(0)))
            context.stroke(zero, with: .color(StrandPalette.hairline), lineWidth: 1)
            let slot = size.width / CGFloat(max(page.balance.count, 1)), width = max(2, min(18, slot * 0.62))
            for (index, week) in page.balance.enumerated() {
                let top = min(y(week.gap), y(0)), bottom = max(y(week.gap), y(0))
                let bar = CGRect(x: slot * (CGFloat(index) + 0.5) - width / 2, y: top, width: width, height: max(2, bottom - top))
                context.fill(Path(roundedRect: bar, cornerRadius: min(3, width / 2)),
                             with: .color(Self.color(week.zone).opacity(selection == nil || selection == index ? 1 : 0.4)))
            }
        }
        .frame(height: Self.height)
        .modifier(TrendsScrub(count: page.balance.count, inset: 0, selection: $selection))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Balance"))
        .accessibilityValue(Text(verbatim: page.balanceSpoken))
        .chartAudio(String(localized: "Balance"),
                    [.placed(page.balance.enumerated().map { (at: Double($0.offset), when: $0.element.read, value: $0.element.gap) })],
                    as: .number())
    }
}

/// A row's small line, the newest value dotted. `reference` is the value the row's sentence compares with. A nil value
/// breaks the line. Its words are the row's.
struct TrendsRowLine: View {
    let values: [Double?]
    var reference: Double?

    var body: some View {
        Canvas { context, size in
            let known = values.compactMap { $0 } + [reference].compactMap { $0 }
            guard let low = known.min(), let high = known.max(), values.count > 1 else { return }
            let span = high > low ? high - low : 1
            func point(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(x: 3 + (size.width - 6) * CGFloat(index) / CGFloat(values.count - 1),
                        y: high > low ? 3 + (size.height - 6) * CGFloat((high - value) / span) : size.height / 2)
            }
            if let reference {
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: point(0, reference).y))
                rule.addLine(to: CGPoint(x: size.width, y: point(0, reference).y))
                context.stroke(rule, with: .color(StrandPalette.textTertiary), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            var run: [CGPoint] = [], last: CGPoint?
            func flush() {
                if run.count > 1 {
                    context.stroke(TrendsLinePath.monotone(run), with: .color(StrandPalette.textSecondary),
                                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else if let only = run.first {
                    context.fill(Path(ellipseIn: CGRect(x: only.x - 1.5, y: only.y - 1.5, width: 3, height: 3)), with: .color(StrandPalette.textSecondary))
                }
                run.removeAll()
            }
            for (index, value) in values.enumerated() {
                guard let value else { flush(); continue }
                let at = point(index, value)
                run.append(at)
                last = at
            }
            flush()
            if let last {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(StrandPalette.textPrimary))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The mean of each weekday as bars from zero on the scores' own scale; the highest and the lowest day keep the score's
/// colour, the others step back.
struct TrendsWeekdayBars: View {
    let days: [TrendsPageModel.Bar]
    let color: Color
    private static let height: CGFloat = 64

    var body: some View {
        HStack(alignment: .bottom, spacing: NoopMetrics.space2) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                VStack(spacing: NoopMetrics.space1) {
                    Text(verbatim: day.text).monospacedDigit()
                        .foregroundStyle(day.marked ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(day.marked ? color : color.opacity(0.35))
                        .frame(height: day.value.map { max(2, Self.height * CGFloat(min(max($0, 0), 100) / 100)) } ?? 0)
                    Text(verbatim: day.label)
                        .foregroundStyle(day.marked ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                }
                .font(StrandFont.caption)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: Self.height, alignment: .bottom)
    }
}

/// A monotone cubic (Fritsch and Carlson) through points ordered by x. Between two neighbours the curve never leaves the
/// range they span, so a rounded line cannot show a peak nobody measured.
enum TrendsLinePath {
    static func monotone(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        let n = points.count
        let slopes = (0..<(n - 1)).map { k -> CGFloat in
            let dx = points[k + 1].x - points[k].x
            return dx == 0 ? 0 : (points[k + 1].y - points[k].y) / dx
        }
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for k in 1..<(n - 1) where slopes[k - 1] * slopes[k] > 0 { tangents[k] = (slopes[k - 1] + slopes[k]) / 2 }
        for k in 0..<(n - 1) {
            guard slopes[k] != 0 else { tangents[k] = 0; tangents[k + 1] = 0; continue }
            let a = tangents[k] / slopes[k], b = tangents[k + 1] / slopes[k], h = a * a + b * b
            guard h > 9 else { continue }
            let t = 3 / h.squareRoot()
            tangents[k] = t * a * slopes[k]
            tangents[k + 1] = t * b * slopes[k]
        }
        for k in 0..<(n - 1) {
            let from = points[k], to = points[k + 1], dx = (to.x - from.x) / 3
            path.addCurve(to: to, control1: CGPoint(x: from.x + dx, y: from.y + tangents[k] * dx),
                          control2: CGPoint(x: to.x - dx, y: to.y - tangents[k + 1] * dx))
        }
        return path
    }
}
