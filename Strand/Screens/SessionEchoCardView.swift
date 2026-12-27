import SwiftUI
import StrandDesign
import WhoopStore

/// How the body answered a workout: its night beside the wearer's usual, and what their nights do after demanding
/// days in general (`SessionEcho`). Android draws the same card from the same words (`ForgeSessionEcho.kt`).
struct SessionEchoCardView: View {
    let card: SessionEchoCard?

    var body: some View {
        if let card {
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    Text(verbatim: card.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if let waiting = card.waiting { note(waiting) }
                    if !card.figures.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: NoopMetrics.space4) { figures(card) }
                            VStack(alignment: .leading, spacing: NoopMetrics.space3) { figures(card) }
                        }
                    }
                    if let caution = card.caution { note(caution) }
                    if let pattern = card.pattern {
                        Divider()
                        if !card.rows.isEmpty { EchoNights(card: card) }
                        if card.rows.isEmpty { note(pattern) } else {
                            Text(verbatim: pattern).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func figures(_ card: SessionEchoCard) -> some View {
        ForEach(card.figures, id: \.name) { figure in
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: figure.name).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                Text(verbatim: figure.value).font(StrandFont.title2.monospacedDigit()).foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: figure.place).font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: figure.usual).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The card for one workout; the page holds it, because a view that draws nothing yet would never start a read.
    @MainActor static func read(startTs: Int, repo: Repository) async -> SessionEchoCard? {
        let days = repo.days
        return await Task.detached(priority: .utility) { SessionEchoCard(startTs: startTs, days: days) }.value
    }
}

/// Two rows of nights, one dot each, on one axis of beats around the usual; this workout's own night as a ring.
private struct EchoNights: View {
    let card: SessionEchoCard

    /// The widest night on either side, so both rows share one scale and the usual stays in the middle.
    private var reach: Double {
        max(4, card.rows.flatMap { $0.offsets + [$0.own ?? 0] }.map(abs).max() ?? 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            Text(verbatim: card.axis).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(card.rows.enumerated()), id: \.offset) { index, row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: row.name).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    Canvas { context, size in draw(row, first: index == 0, in: &context, size: size) }
                        .frame(height: 30)
                }
            }
            HStack {
                Text(verbatim: edge(-1))
                Spacer()
                Text(verbatim: "0")
                Spacer()
                Text(verbatim: "+" + edge(1))
            }
            .font(StrandFont.footnote.monospacedDigit()).foregroundStyle(StrandPalette.textTertiary)
            if card.rows.contains(where: { $0.own != nil }) {
                HStack(spacing: 6) {
                    Circle().strokeBorder(StrandPalette.textPrimary, lineWidth: 2).frame(width: 12, height: 12)
                    Text(verbatim: card.thisNight).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
        // The sentence under the picture says what it shows.
        .accessibilityHidden(true)
    }

    private func edge(_ sign: Int) -> String {
        let beats = sign * Int(reach.rounded())
        return String(localized: "\(beats) bpm")
    }

    private func draw(_ row: SessionEchoCard.Row, first: Bool, in context: inout GraphicsContext, size: CGSize) {
        let inset: CGFloat = 7, width = size.width - inset * 2, middle = size.height / 2
        func x(_ beats: Double) -> CGFloat { inset + width * CGFloat((beats + reach) / (2 * reach)) }
        var axis = Path()
        axis.move(to: CGPoint(x: x(0), y: 0)); axis.addLine(to: CGPoint(x: x(0), y: size.height))
        context.stroke(axis, with: .color(StrandPalette.textTertiary.opacity(0.5)), lineWidth: 1)
        let tint = first ? StrandPalette.forgeTrainingAccent : StrandPalette.textSecondary
        for (index, value) in row.offsets.enumerated() {
            // Three heights, so nights with the same pulse stay apart.
            let y = middle + CGFloat(index % 3 - 1) * 7
            context.fill(Path(ellipseIn: CGRect(x: x(value) - 3, y: y - 3, width: 6, height: 6)), with: .color(tint.opacity(0.55)))
        }
        if !row.offsets.isEmpty {
            let mean = row.offsets.reduce(0, +) / Double(row.offsets.count)
            context.fill(Path(roundedRect: CGRect(x: x(mean) - 1.5, y: 1, width: 3, height: size.height - 2), cornerRadius: 1.5),
                         with: .color(tint))
        }
        if let own = row.own {
            context.stroke(Path(ellipseIn: CGRect(x: x(own) - 6, y: middle - 6, width: 12, height: 12)),
                           with: .color(StrandPalette.textPrimary), lineWidth: 2)
        }
    }
}
