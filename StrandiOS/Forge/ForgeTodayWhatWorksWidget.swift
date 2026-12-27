#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// The journal habits that moved Charge the most, in two groups: what helps and what costs, each habit with the
/// difference in words and a bar from the left on one scale both groups share (review 2026-12-23). Two habits stay two
/// rows even where their names are close; only the journal itself merges entries. Opens What works.
struct ForgeWhatWorksWidget: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = InsightsHubViewModel()

    /// Rows per group: the card names the strongest, the page it opens lists them all.
    private static let perGroup = 2

    var body: some View {
        ForgeWidgetCard(title: String(localized: "What moves your Charge"), symbol: "sparkle.magnifyingglass",
                        tint: ForgeColor.charge, route: MoreDestination.insightsHub) {
            // A difference that rounds to nothing neither helps nor costs.
            let moving = model.ranked.filter { abs($0.delta) >= 0.5 }
            let helps = Array(moving.filter { $0.delta > 0 }.prefix(Self.perGroup))
            let costs = Array(moving.filter { $0.delta < 0 }.prefix(Self.perGroup))
            if helps.isEmpty && costs.isEmpty {
                if model.loaded {
                    ForgeTileEmpty(symbol: nil,
                                   text: model.ranked.isEmpty
                                       ? String(localized: "Answer the journal for a few weeks to see what moves your Charge.")
                                       : String(localized: "None of your habits clearly moves your Charge yet."),
                                   tint: ForgeColor.charge)
                } else {
                    ForgeLinesLoading(lines: 3)
                }
            } else {
                let widest = (helps + costs).map { abs($0.delta) }.max() ?? 1
                VStack(alignment: .leading, spacing: 12) {
                    if !helps.isEmpty {
                        group(String(localized: "Helps"), helps, tint: StrandPalette.chargeColor, widest: widest)
                    }
                    if !helps.isEmpty && !costs.isEmpty {
                        Rectangle().fill(ForgeColor.separator).frame(height: 0.5).accessibilityHidden(true)
                    }
                    if !costs.isEmpty {
                        group(String(localized: "Costs"), costs, tint: StrandPalette.effortColor, widest: widest)
                    }
                }
            }
        }
        .task(id: repo.reloadKeyWithCaches(.daily, .series, .journal)) { await model.load(repo: repo) }
    }

    private func group(_ title: String, _ rows: [InsightsHubViewModel.Mover], tint: Color, widest: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            ForEach(rows) { row($0, tint: tint, widest: widest) }
        }
    }

    private func row(_ r: InsightsHubViewModel.Mover, tint: Color, widest: Double) -> some View {
        // The stored difference in Charge points, adjusted for the day's strain, sleep and weekend.
        let points = Int(abs(r.delta).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name(r)
                    Spacer(minLength: 8)
                    amount(points)
                }
                VStack(alignment: .leading, spacing: 2) {
                    name(r)
                    amount(points)
                }
            }
            GeometryReader { geo in
                Capsule().fill(tint).frame(width: max(6, geo.size.width * CGFloat(abs(r.delta) / max(widest, 1))))
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ r: InsightsHubViewModel.Mover) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: r.look.symbol)
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(r.look.tint)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            Text(verbatim: r.name).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .multilineTextAlignment(.leading)
        }
    }

    private func amount(_ points: Int) -> some View {
        Text(String(localized: "\(points) Charge points"))
            .font(ForgeFont.rowLabel.monospacedDigit())
            .foregroundStyle(ForgeColor.text)
    }
}
#endif
