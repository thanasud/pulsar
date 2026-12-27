#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// Today's Training load card under its head: one block per lane with a hairline between them. A block says the lane and
/// its verdict, both in text colour, and shows where the week stands on one scale over the full width with the word of
/// each part under it. Only the dot and the part it stands in are coloured. Amounts, history and coverage are on the
/// Training Load page the card opens.
struct ForgeTrainingLoadLanes: View {
    /// nil while the lanes are being read.
    let payload: LiquidTrainingLoadSection.Payload?

    var body: some View {
        if let payload {
            if payload.lanes.isEmpty {
                ForgeTileEmpty(symbol: nil, text: String(localized: "Log a workout and NOOP compares your training with your usual load."),
                               tint: ForgeColor.trainingAccent)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(payload.lanes.enumerated()), id: \.element.id) { index, lane in
                        if index > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }
                        ForgeTrainingLoadLane(lane: lane)
                    }
                    recovery(payload.recovery)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        LoadingBar(width: 120, height: 14)
                        LoadingBar(width: 260, height: 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement()
            .accessibilityLabel(Text("loading"))
        }
    }

    /// How recovery is taking the load, the card's last line; nothing while that is not known.
    @ViewBuilder private func recovery(_ state: RecoveryState) -> some View {
        switch state {
        case .holding:
            line(String(localized: "Recovery is keeping up"), "heart", ForgeColor.secondary)
        case .strained:
            line(String(localized: "Recovery is lagging behind"), "exclamationmark.triangle", StrandPalette.statusWarningForeground)
        case .unknown:
            EmptyView()
        }
    }

    private func line(_ text: String, _ symbol: String, _ tint: Color) -> some View {
        Label {
            Text(verbatim: text).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(ForgeFont.caption)
    }
}

private struct ForgeTrainingLoadLane: View {
    let lane: LiquidTrainingLoadSection.Payload.LaneRow
    @Environment(\.dynamicTypeSize) private var typeSize

    private var name: String { lane.kind == .strength ? String(localized: "Strength") : String(localized: "Cardio") }
    private var color: Color { lane.kind == .strength ? StrandPalette.strengthColor : StrandPalette.cardioColor }
    private var verdict: String { lane.verdict?.label ?? String(localized: "Learning your usual") }

    static func word(_ band: RelativeLoadBand) -> String {
        switch band {
        case .below: return String(localized: "less")
        case .usual: return String(localized: "usual")
        case .higher: return String(localized: "more")
        case .muchHigher: return String(localized: "much more")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: lane.kind == .strength ? "dumbbell.fill" : "figure.run")
                    .font(.system(.footnote, weight: .semibold)).foregroundStyle(color).frame(minWidth: 20)
                Text(verbatim: name).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 8)
                Text(verbatim: verdict)
                    .font(lane.verdict == nil ? ForgeFont.caption : ForgeFont.rowLabel)
                    .foregroundStyle(lane.verdict == nil ? ForgeColor.secondary : ForgeColor.text)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            scale
            words
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: [verdict, lane.band.map(Self.word)].compactMap { $0 }.joined(separator: ", ")))
    }

    /// Amber is kept for the one part that asks for care, "much more"; every other part takes the lane's own colour.
    private var mark: Color { lane.band == .muchHigher ? StrandPalette.metricAmber : color }

    private var scale: some View {
        ForgeShareRow(shares: LaneScale.segmentWidths, spacing: 2) {
            ForEach(LaneScale.bands, id: \.self) { band in
                Capsule().fill(band == lane.band ? mark : ForgeColor.tertiary.opacity(0.3)).frame(height: 8)
            }
        }
        .frame(height: 14)
        .overlay {
            GeometryReader { geo in
                if let position = LiquidTrainingLoadSection.position(lane) {
                    Circle().fill(mark)
                        .overlay(Circle().strokeBorder(ForgeColor.card, lineWidth: 2))
                        .frame(width: 14, height: 14)
                        .offset(x: min(max(geo.size.width * position - 7, 0), geo.size.width - 14))
                }
            }
        }
    }

    /// The four words under their parts. At the largest text sizes only the current one, which then has the full width.
    @ViewBuilder private var words: some View {
        if typeSize.isAccessibilitySize {
            if let band = lane.band {
                Text(verbatim: Self.word(band)).font(ForgeFont.caption).foregroundStyle(ForgeColor.text)
            }
        } else {
            ForgeShareRow(shares: LaneScale.segmentWidths, spacing: 2) {
                ForEach(LaneScale.bands, id: \.self) { band in
                    Text(verbatim: Self.word(band)).font(ForgeFont.caption)
                        .foregroundStyle(band == lane.band ? ForgeColor.text : ForgeColor.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Children side by side, each as wide as its share of the row, their tops on one line: a scale's parts and the words
/// that belong under them take the same widths. A word that needs more than its part wraps, it is never shrunk.
struct ForgeShareRow: Layout {
    let shares: [Double]
    var spacing: CGFloat = 2
    /// The least a part gets, so a sliver stays visible; the others give way for it.
    var minimum: CGFloat = 0

    func widths(_ total: CGFloat) -> [CGFloat] {
        let usable = max(0, total - spacing * CGFloat(max(0, shares.count - 1)))
        let sum = max(shares.reduce(0, +), 1e-9)
        let raw = shares.map { max(minimum, usable * CGFloat($0 / sum)) }
        let taken = raw.reduce(0, +)
        return taken > usable && taken > 0 ? raw.map { $0 * usable / taken } : raw
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let height = zip(subviews, widths(width)).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let parts = widths(bounds.width)
        let heights = zip(subviews, parts).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }
        // Centred in height when the row is taller than its parts (the bars under a dot).
        let y = bounds.minY + max(0, (bounds.height - (heights.max() ?? 0)) / 2)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() where index < parts.count {
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                          proposal: .init(width: parts[index], height: heights[index]))
            x += parts[index] + spacing
        }
    }
}
#endif
