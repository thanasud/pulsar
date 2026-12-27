import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// The Trends page's own parts, the same on the iPhone and the Mac: the answer in one line, the three scores over the
/// range, what changed, the slow values and the week's pattern. Every word and figure comes from `TrendsPageModel`.
/// Around them each platform keeps its header, range control and the parts it had before.
struct TrendsPageSections: View {
    let page: TrendsPageModel
    /// Strain drawn one day later, so it stands above the Recovery it came before.
    @Binding var effortFromDayBefore: Bool

    var body: some View {
        TrendsAnswer(page: page)
        TrendsThreadCard(page: page, effortFromDayBefore: $effortFromDayBefore)
        TrendsChangesSection(page: page)
        // The week's HRV reading of the HRV page, here as well (issue 143).
        if !page.hrvNights.isEmpty {
            HRVWeekCard(nights: page.hrvNights.map { (day: $0.day, value: $0.value) }, today: page.lastDay,
                        tint: TrendIllustration.color("hrv"))
        }
        TrendsSlowSection(page: page)
        TrendsWeekdaySection(page: page)
    }
}

/// One card of the page on the surface of the platform's other cards.
struct TrendsCard<Content: View>: View {
    var padding: CGFloat = NoopMetrics.cardPadding
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
        if NoopVisualStyle.skin == .forge {
            content().frame(maxWidth: .infinity, alignment: .leading).forgeCard(padding: padding)
        } else {
            NoopCard(padding: padding, content: content)
        }
        #else
        NoopCard(padding: padding, content: content)
        #endif
    }
}

private struct TrendsHeading: View {
    let title: LocalizedStringKey
    var body: some View {
        #if os(iOS)
        ForgeSectionTitle(title: title)
        #else
        ForgeSectionHeading(title)
        #endif
    }
}

private struct TrendsRowDivider: View {
    var body: some View { Divider().overlay(StrandPalette.hairline).padding(.leading, NoopMetrics.cardPadding) }
}

private struct TrendsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(StrandFont.footnote.weight(.semibold))
            .foregroundStyle(StrandPalette.textTertiary).accessibilityHidden(true)
    }
}

// MARK: - The answer

struct TrendsAnswer: View {
    let page: TrendsPageModel

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(verbatim: page.headline).font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if !page.headlineNote.isEmpty {
                Text(verbatim: page.headlineNote).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NoopMetrics.space1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Over time and balance

struct TrendsThreadCard: View {
    let page: TrendsPageModel
    @Binding var effortFromDayBefore: Bool
    @State private var showsBalance = false
    @State private var point: Int?
    @State private var week: Int?

    private static let colors = [StrandPalette.chargeColor, StrandPalette.effortColor, StrandPalette.restColor]

    var body: some View {
        TrendsCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                Picker(selection: $showsBalance) {
                    Text("Over time").tag(false)
                    Text("Balance").tag(true)
                } label: {
                    Text("Chart")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if showsBalance { balance } else { overTime }
            }
        }
        .onChange(of: page) { _ in
            // Another range has other points; an index of the old one would name the wrong day.
            point = nil
            week = nil
        }
    }

    @ViewBuilder private var overTime: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            // One line of fixed place: what is drawn, or the point under the finger.
            readout(selected: point.flatMap { page.points.indices.contains($0) ? page.points[$0] : nil }.map { p in
                (p.when, ([p.read] + named(at: point)).joined(separator: " · "))
            }, resting: (page.range, page.averaging))
            TrendsThreadChart(page: page, selection: $point)
        }
        if let day = page.importDay { importNote(day) }
        if let note = page.scaleNote { caption(note) }
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            ForEach(Array(page.averages.enumerated()), id: \.offset) { index, average in
                NavigationLink(value: average.link.route) { averageColumn(average, Self.colors[index]) }
                    .buttonStyle(.plain)
            }
        }
        Divider().overlay(StrandPalette.hairline)
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text(verbatim: page.nextMorning).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let basis = page.nextMorningBasis { caption(basis) }
            if page.offersDayBefore {
                Toggle(isOn: $effortFromDayBefore) {
                    Text("Show Effort from the day before").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                }
                .tint(StrandPalette.accent)
                .padding(.top, NoopMetrics.space1)
            }
        }
    }

    @ViewBuilder private var balance: some View {
        if page.balance.isEmpty {
            Text("Once 28 days have a Charge, your weekly balance shows here.")
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                readout(selected: week.flatMap { page.balance.indices.contains($0) ? page.balance[$0] : nil }.map { ($0.read, nil) },
                        resting: (page.balance.count == 1 ? String(localized: "1 week") : String(localized: "\(page.balance.count) weeks"), nil))
                TrendsBalanceChart(page: page, selection: $week)
            }
            VStack(spacing: NoopMetrics.space2) {
                ForEach(page.zones, id: \.zone) { zone in
                    HStack(spacing: NoopMetrics.space2) {
                        Circle().fill(TrendsBalanceChart.color(zone.zone)).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(verbatim: zone.label).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: NoopMetrics.space2)
                        Text(verbatim: "\(zone.count)").monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                    }
                    .font(StrandFont.subhead)
                    .accessibilityElement(children: .combine)
                }
            }
            caption(page.balanceNote)
        }
    }

    /// The events on the chosen point, so one whose name found no room above the plot is named here.
    private func named(at index: Int?) -> [String] {
        guard let index else { return [] }
        return page.markers.filter { $0.index <= index && index <= $0.endIndex }.map(\.label)
    }

    private func readout(selected: (String, String?)?, resting: (String, String?)) -> some View {
        let shown = selected ?? resting
        return VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
            Text(verbatim: shown.0).font(StrandFont.caption.weight(.semibold)).foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: shown.1 ?? " ").font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityHidden(true)
    }

    private func averageColumn(_ average: TrendsPageModel.Average, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: average.name).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: average.value).font(StrandFont.number(28)).foregroundStyle(StrandPalette.textPrimary)
                if let change = average.change {
                    Text(verbatim: change).font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
                        .accessibilityLabel(Text("Change: \(change)"))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: average.basis).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func importNote(_ day: String) -> some View {
        let date = TrendLongView.epochDay(day).map { Date(timeIntervalSince1970: TimeInterval($0) * 86_400) }
        #if os(iOS)
        if let date { ForgeImportedHistoryEndNote(day: date) }
        #else
        if date != nil {
            HStack(spacing: NoopMetrics.space2) {
                Text("From here calculated by Forge").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                Text(verbatim: TrendsPageModel.Words.day(day, year: true)).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            .accessibilityElement(children: .combine)
        }
        #endif
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - What changed

struct TrendsChangesSection: View {
    let page: TrendsPageModel
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            TrendsHeading(title: "What changed")
            TrendsCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if let none = page.noChange {
                        Text(verbatim: none).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true).padding(NoopMetrics.cardPadding)
                    }
                    ForEach(Array(page.changes.enumerated()), id: \.element.link.key) { index, change in
                        if index > 0 { TrendsRowDivider() }
                        NavigationLink(value: change.link.route) { row(change) }
                            .buttonStyle(.plain)
                    }
                    if !page.measures.isEmpty {
                        TrendsRowDivider()
                        allMeasures
                    }
                }
            }
        }
    }

    private func row(_ change: TrendsPageModel.Change) -> some View {
        HStack(spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                Text(verbatim: change.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                Text(verbatim: change.now).font(StrandFont.number(22)).foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: change.sentence).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: NoopMetrics.space2)
            TrendsRowLine(values: change.history, reference: change.reference).frame(width: 84, height: 40)
            TrendsChevron()
        }
        .padding(NoopMetrics.cardPadding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: change.spoken))
        .accessibilityAddTraits(.isButton)
    }

    /// Every measure with its value before and now, folded away: the page's answer is the three rows above.
    private var allMeasures: some View {
        VStack(spacing: 0) {
            Button { withAnimation(StrandMotion.interactive) { showsAll.toggle() } } label: {
                HStack {
                    Text("All measures").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.down").font(StrandFont.footnote.weight(.semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .rotationEffect(.degrees(showsAll ? 180 : 0)).accessibilityHidden(true)
                }
                .padding(.horizontal, NoopMetrics.cardPadding).frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsAll ? Text("Expanded") : Text("Collapsed"))
            if showsAll {
                ForEach(page.measures, id: \.link.key) { measure in
                    TrendsRowDivider()
                    NavigationLink(value: measure.link.route) {
                        HStack(spacing: NoopMetrics.space3) {
                            VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                                Text(verbatim: measure.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                Text(verbatim: measure.basis).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                            Spacer(minLength: NoopMetrics.space2)
                            Text(verbatim: measure.before.map { "\($0) → \(measure.now)" } ?? measure.now)
                                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
                                .multilineTextAlignment(.trailing)
                            TrendsChevron()
                        }
                        .padding(.horizontal, NoopMetrics.cardPadding).padding(.vertical, NoopMetrics.space3)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Long-term and the week's pattern

struct TrendsSlowSection: View {
    let page: TrendsPageModel

    var body: some View {
        if !page.slow.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                TrendsHeading(title: "Long-term")
                TrendsCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(page.slow.enumerated()), id: \.element.link.key) { index, slow in
                            if index > 0 { TrendsRowDivider() }
                            NavigationLink(value: slow.link.route) { row(slow) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func row(_ slow: TrendsPageModel.Slow) -> some View {
        HStack(spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                Text(verbatim: slow.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: slow.value).font(StrandFont.number(22)).foregroundStyle(StrandPalette.textPrimary)
                    Text(verbatim: slow.when).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: slow.sentence).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: NoopMetrics.space2)
            TrendsRowLine(values: slow.months).frame(width: 84, height: 40)
            TrendsChevron()
        }
        .padding(NoopMetrics.cardPadding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: slow.spoken))
        .accessibilityAddTraits(.isButton)
    }
}

struct TrendsWeekdaySection: View {
    let page: TrendsPageModel
    @State private var chosen = 0
    private static let colors = [StrandPalette.chargeColor, StrandPalette.effortColor, StrandPalette.restColor]

    var body: some View {
        if page.weekdays.indices.contains(chosen) {
            let week = page.weekdays[chosen]
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                TrendsHeading(title: "Patterns")
                TrendsCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                        Picker(selection: $chosen) {
                            ForEach(page.weekdays.indices, id: \.self) { Text(verbatim: page.weekdays[$0].name).tag($0) }
                        } label: {
                            Text("Average by weekday")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                            Text("Average by weekday").font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            Text(verbatim: week.sentence).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        TrendsWeekdayBars(days: week.days, color: Self.colors[chosen])
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: "\(String(localized: "Average by weekday")), \(week.name)"))
                            .accessibilityValue(Text(verbatim: week.spoken))
                            .chartAudio(String(localized: "Average by weekday"),
                                        [SpokenSeries.placed(week.days.enumerated().compactMap { index, day in
                                            day.value.map { (at: Double(index), when: day.label, value: $0) }
                                        }, name: week.name)], as: .number())
                    }
                }
            }
        }
    }
}
