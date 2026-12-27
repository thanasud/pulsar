import SwiftUI
import StrandDesign

/// The year letter as a page (2026-12-23, the owner found its paragraphs hard to read): the year large, four key
/// figures, then an area each for sleep, Charge and training with a bar per month on a labelled scale, the biggest
/// change and the goals. Words and figures are the core's (`YearLetterPage`); nothing is computed here. Android draws the
/// same page (`YearLetterBody` in `YearLetterPage.kt`).
struct YearLetterPageView: View {
    let page: YearLetterPage
    /// Who writes and when, under the year.
    let from: String
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            tiles
            ForEach(page.sections, id: \.id) { section($0) }
            if let change = page.change { changeCard(change) }
            if !page.goals.isEmpty {
                card { ForEach(page.goals, id: \.label) { factRow($0) } }
            }
            Text(page.basis)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(page.heading)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(page.year)
                    .font(StrandFont.rounded(56, weight: .light)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                CoachAvatarView(size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text(from)
                        .font(StrandFont.subhead.weight(.semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text(date, format: .dateTime.day().month(.wide).year())
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 4)
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(page.tiles, id: \.label) { tile in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tile.label)
                        .font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text(tile.value)
                        .font(StrandFont.rounded(30, weight: .regular)).monospacedDigit()
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(surface)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func section(_ section: YearLetterPage.Section) -> some View {
        card {
            HStack(alignment: .firstTextBaseline) {
                Text(section.title)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let chart = section.chart {
                    Text(chart.caption)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            if let chart = section.chart { YearLetterBars(chart: chart, tint: Self.tint(section.id)) }
            ForEach(section.facts, id: \.label) { factRow($0) }
        }
    }

    private func factRow(_ fact: YearLetterPage.Fact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(fact.label)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let detail = fact.detail {
                    Text(detail)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(fact.value)
                .font(StrandFont.rounded(17, weight: .medium)).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func changeCard(_ change: YearLetterPage.Change) -> some View {
        card {
            VStack(alignment: .leading, spacing: 1) {
                Text(change.title)
                    .font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                Text(change.measure)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            HStack(spacing: 14) {
                changeEnd(change.from, month: change.fromMonth, unit: change.unit)
                Image(systemName: "arrow.right")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                changeEnd(change.to, month: change.toMonth, unit: change.unit)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func changeEnd(_ value: String, month: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(StrandFont.rounded(30, weight: .regular)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(unit)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Text(month)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(surface)
    }

    private var surface: some View {
        RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous).fill(StrandPalette.surfaceRaised)
    }

    private static func tint(_ id: String) -> Color {
        switch id {
        case "sleep": return StrandPalette.restColor
        case "charge": return StrandPalette.chargeColor
        default: return StrandPalette.effortColor
        }
    }
}

/// A bar per month on a scale with three marks; the highest month in full colour. A month without enough days is a gap.
private struct YearLetterBars: View {
    let chart: YearLetterPage.Chart
    let tint: Color
    private static let height: CGFloat = 120

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        line
                        Spacer(minLength: 0)
                        line
                        Spacer(minLength: 0)
                        line
                    }
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(Array(chart.bars.enumerated()), id: \.offset) { _, bar in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(tint.opacity(bar.highest ? 1 : 0.5))
                                // Opaque underneath, so the scale's middle line stays behind the bars.
                                .background(StrandPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .frame(maxWidth: 24)
                                .frame(height: bar.share.map { max(3, Self.height * $0) } ?? 0)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: Self.height)
                HStack(spacing: 5) {
                    ForEach(Array(chart.bars.enumerated()), id: \.offset) { _, bar in
                        Text(bar.label)
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(Array(chart.axis.enumerated()), id: \.offset) { index, mark in
                    if index > 0 { Spacer(minLength: 0) }
                    Text(mark)
                        .font(StrandFont.caption).monospacedDigit()
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: Self.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: chart.spoken))
    }

    private var line: some View {
        Rectangle().fill(StrandPalette.hairline).frame(height: 1)
    }
}
