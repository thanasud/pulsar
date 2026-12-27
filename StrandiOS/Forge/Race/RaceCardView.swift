#if os(iOS)
import SwiftUI
import StrandDesign

// One card of the race page. A card is always built the same way: title with its info symbol, the big number, one short
// line, the picture (time band or course), the choices, the lines, one note and its buttons.
//
// Analysis migration required: no.

struct RaceCardView: View {
    let card: RaceCardModel
    var onAction: (RaceAction) -> Void
    var onChoice: (String) -> Void
    @State private var showsAll = false

    private var lines: [RaceLine] { showsAll ? card.lines : Array(card.lines.prefix(card.shown)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading
            if let band = card.band { RaceTimeBand(band: band) }
            if let chart = card.chart { RaceProfileView(chart: chart) }
            if !card.choices.isEmpty { choices }
            if !card.lines.isEmpty { list }
            if let note = card.note {
                Text(note).font(ForgeFont.body).foregroundStyle(ForgeColor.text).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(card.actions) { button($0) }
            if let source = card.source { Text(source).font(ForgeFont.axis).foregroundStyle(ForgeColor.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title).font(ForgeFont.section).foregroundStyle(ForgeColor.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let info = card.info { SettingsInfoButton(title: Text(card.title), text: Text(info)) }
            }
            if let headline = card.headline {
                Text(headline).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    .foregroundStyle(ForgeColor.text).fixedSize(horizontal: false, vertical: true)
            }
            if let sub = card.sub {
                Text(sub).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Choices

    private var choices: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ForEach(card.choices) { choice($0) } }
            VStack(spacing: 8) { ForEach(card.choices) { choice($0) } }
        }
        .sensoryFeedback(.selection, trigger: card.choices.first(where: \.selected)?.id)
    }

    private func choice(_ c: RaceChoiceItem) -> some View {
        Button { if !c.selected { onChoice(c.id) } } label: {
            VStack(spacing: 2) {
                Text(c.title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                if !c.detail.isEmpty { Text(c.detail).font(ForgeFont.axis).monospacedDigit().foregroundStyle(ForgeColor.secondary) }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: ForgeRadius.inner).fill(ForgeColor.fill))
            .overlay(RoundedRectangle(cornerRadius: ForgeRadius.inner)
                .strokeBorder(c.selected ? ForgeColor.trainingAccent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle())
        .accessibilityAddTraits(c.selected ? .isSelected : [])
    }

    // MARK: Lines

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                RaceLineRow(line: line)
                if line.id != lines.last?.id { Divider().overlay(ForgeColor.separator) }
            }
            if card.lines.count > card.shown {
                Button { withAnimation(.easeOut(duration: 0.2)) { showsAll.toggle() } } label: {
                    Text(showsAll ? String(localized: "Show less") : String(localized: "Show all \(card.lines.count)"))
                        .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func button(_ action: RaceAction) -> some View {
        Button { onAction(action) } label: {
            Text(action.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(action.prominent ? ForgeColor.onTrainingAccent : ForgeColor.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                .background(Capsule().fill(action.prominent ? ForgeColor.trainingAccent : ForgeColor.fill))
                .contentShape(Capsule())
        }
        .buttonStyle(StudioPressStyle())
    }
}

/// One line: symbol, name over its detail, value at the end; a thin bar under it when the line carries a share.
struct RaceLineRow: View {
    let line: RaceLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let symbol = line.symbol {
                Image(systemName: line.past ? "checkmark" : symbol)
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(line.current ? ForgeColor.trainingAccent : ForgeColor.secondary)
                    .frame(width: 22).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(line.title).font(line.current ? ForgeFont.rowLabel : ForgeFont.body).foregroundStyle(ForgeColor.text)
                if let detail = line.detail { Text(detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
                if let share = line.share { StudioMeterBar(value: share, tint: ForgeColor.trainingData, height: 4) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let value = line.value {
                Text(value).font(ForgeFont.rowLabel).monospacedDigit().foregroundStyle(ForgeColor.text)
            }
        }
        .padding(.vertical, 10)
        .opacity(line.past ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }
}

/// The finishing time as a band: the likely range, its middle, and today's time and the target marked on it.
struct RaceTimeBand: View {
    let band: RaceBand

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(ForgeColor.fill).frame(height: 10)
                    Capsule().fill(ForgeColor.trainingAccent.opacity(0.45))
                        .frame(width: max(10, (band.high - band.low) * w), height: 10).offset(x: band.low * w)
                    Circle().fill(ForgeColor.trainingAccent).frame(width: 16, height: 16).offset(x: band.value * w - 8)
                    ForEach(Array(band.marks.enumerated()), id: \.offset) { i, m in
                        RaceMarkShape(diamond: i > 0).fill(ForgeColor.text).frame(width: 12, height: 12).offset(x: m.at * w - 6)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 20)
            ForEach(Array(band.marks.enumerated()), id: \.offset) { i, m in
                HStack(spacing: 8) {
                    RaceMarkShape(diamond: i > 0).fill(ForgeColor.text).frame(width: 9, height: 9)
                    Text(m.label).font(ForgeFont.caption).monospacedDigit().foregroundStyle(ForgeColor.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A triangle for the first mark and a diamond for the second, so they are told apart without colour.
struct RaceMarkShape: Shape {
    let diamond: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: diamond ? r.midY : r.maxY))
        if diamond { p.addLine(to: CGPoint(x: r.midX, y: r.maxY)) }
        p.addLine(to: CGPoint(x: r.minX, y: diamond ? r.midY : r.maxY))
        p.closeSubpath()
        return p
    }
}

/// The course's heights with its climbs in the accent and the aid stations as ticks.
struct RaceProfileView: View {
    let chart: RaceProfileChart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let high = chart.yTicks.last { axis(high.label) }
            GeometryReader { geo in plot(geo.size) }.frame(height: 130)
            HStack {
                ForEach(Array(chart.xTicks.enumerated()), id: \.offset) { i, tick in
                    if i > 0 { Spacer(minLength: 2) }
                    axis(tick.label)
                }
                // The last tick rarely sits at the finish; the space after it keeps it at its place.
                if let last = chart.xTicks.last, last.at < 0.97 { Spacer(minLength: 2).layoutPriority(-1) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(chart.spoken))
        .chartAudio(String(localized: "The course"), [.placed(chart.points.map { (at: $0.x, when: "\(Int($0.x * 100)) %", value: $0.y * 100) })],
                    as: .number(decimals: 0))
    }

    private func axis(_ text: String) -> some View {
        Text(text).font(ForgeFont.axis).monospacedDigit().foregroundStyle(ForgeColor.secondary)
    }

    private func plot(_ size: CGSize) -> some View {
        let points = chart.points.map { CGPoint(x: $0.x * size.width, y: size.height * (1 - $0.y * 0.9) - 2) }
        let area = StudioSmoothPath.area(points, baseline: size.height)
        return ZStack(alignment: .topLeading) {
            area.fill(LinearGradient(colors: [ForgeColor.trainingData.opacity(0.35), ForgeColor.trainingData.opacity(0.08)],
                                     startPoint: .top, endPoint: .bottom))
            ForEach(Array(chart.climbs.enumerated()), id: \.offset) { _, c in
                area.fill(ForgeColor.trainingAccent.opacity(0.55))
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(2, (c.to - c.from) * size.width)).offset(x: c.from * size.width)
                    }
            }
            StudioSmoothPath.line(points).stroke(ForgeColor.text, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ForEach(Array(chart.stations.enumerated()), id: \.offset) { _, at in
                Capsule().fill(ForgeColor.text).frame(width: 2, height: 12).offset(x: at * size.width - 1, y: size.height - 12)
            }
        }
    }
}
#endif
