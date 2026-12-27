#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// The last seven days against the seven before: the word for it and the measures that moved most with their before and
/// now. How many measures got better or worse is counted on Trends, which the card opens (review 2026-12-23).
struct ForgeChangesWidget: View {
    @EnvironmentObject private var repo: Repository
    /// The comparison as the last read found it, kept for the next build of the card (`ForgeLastValues`).
    @State private var rows: [TrendsChangeSummary.Row] = ForgeLastValues.value(ForgeLastValues.dayKey("changes.rows")) ?? []
    @State private var loaded = (ForgeLastValues.value(ForgeLastValues.dayKey("changes.rows")) as [TrendsChangeSummary.Row]?) != nil

    var body: some View {
        ForgeWidgetCard(title: String(localized: "What changed"), symbol: "arrow.left.arrow.right", tint: ForgeColor.charge,
                        route: TabRoute.trends, bodyOpens: false) {
            if rows.isEmpty {
                if loaded {
                    ForgeTileEmpty(symbol: nil, text: String(localized: "Not enough days yet. After two weeks this shows what moved."),
                                   tint: ForgeColor.charge)
                } else {
                    // Still reading: the headline's and the rows' places (W2-7).
                    ForgeLinesLoading(lines: 3)
                }
            } else {
                let head = TrendsChangeSummary.headline(rows)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: head.title).font(.system(.title3, weight: .bold)).foregroundStyle(ForgeColor.text)
                    Text(verbatim: head.detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The measures that moved, each opening its own page.
                let moved = rows.filter { $0.verdict == .better || $0.verdict == .worse }.prefix(3)
                VStack(spacing: 0) {
                    ForEach(Array(moved.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5).accessibilityHidden(true) }
                        NavigationLink(value: TabRoute.metricSourced(key: row.key, source: row.source)) { moverRow(row) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .task(id: repo.reloadKeyWithCaches(.daily, .series, .sleep)) {
            let read = await TrendsChangeSummary.rows(repo: repo, span: 7)
            guard !Task.isCancelled else { return }
            rows = read
            loaded = true
            ForgeLastValues.keep(read, ForgeLastValues.dayKey("changes.rows"))
        }
    }

    private func moverRow(_ row: TrendsChangeSummary.Row) -> some View {
        let verdict = row.verdict == .better ? StrandPalette.chargeColor : StrandPalette.effortColor
        return HStack(spacing: 12) {
            TrendsChangeSummary.categoryMark(TrendIllustration.symbol(row.key, up: row.change > 0),
                                             tint: TrendIllustration.color(row.key), size: 28)
            // The name over its change, so a long name ("Resting Heart Rate") and two values both fit.
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.title).font(.system(.subheadline, weight: .medium)).foregroundStyle(ForgeColor.text).lineLimit(2)
                Text(verbatim: "\(row.before) → \(row.now)").font(ForgeFont.caption.monospacedDigit())
                    .foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: row.change > 0 ? "arrow.up" : "arrow.down").font(.system(size: 11, weight: .bold))
                .foregroundStyle(verdict)
                .accessibilityLabel(Text(verbatim: row.verdict == .better ? String(localized: "better") : String(localized: "worse")))
            Image(systemName: "chevron.right").font(.system(.caption2, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
#endif
