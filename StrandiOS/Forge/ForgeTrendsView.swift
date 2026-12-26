#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// The redesign's Trends page (rebuilt 2026-12-05). One range for the whole page, chosen once at the top, then
/// in order: what moved over that range, the three scores in one chart you switch between, the two heart
/// signals, the other measures that moved, the week you can step through, the Charge calendar, and the
/// history and export at the foot.
///
/// The page shows each figure once. The scores and heart signals carry their own averages and changes, so the
/// list of other measures leaves them out; every change comes from `TrendsChangeSummary.rows`, the same
/// resolver Today's widget reads, so a chip and the summary above it cannot disagree.
struct ForgeTrendsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @Environment(\.colorScheme) private var colorScheme

    @State private var range: TrendsView.Range = .quarter
    @State private var score: Score = .charge
    @State private var metrics: [String: TrendsView.ResolvedMetric] = [:]
    /// How much stored data stands behind each prepared measure, counted once with the metrics and the same
    /// clock (`DataBasis.count`), so the line under a chart and the chart cannot disagree.
    @State private var basis: [String: DataBasis] = [:]
    @State private var calendarMode: CalendarMode = .charge
    /// The wear calendar's days, classified by the core from stored tables once the view is chosen.
    @State private var wearDays: [WearCalendar.Day] = []
    @State private var metricsKey: String?
    @State private var restByDay: [String: Double] = [:]
    @State private var rows: [TrendsChangeSummary.Row] = []
    @State private var rowsLoaded = false
    @State private var weekOffset = 0
    @State private var showingReport = false
    @State private var scrolledPast = false
    @Namespace private var rangeSpace

    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.trendChartStyleKey) private var trendChartStyleRaw = TrendChartStyle.line.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// The ranges offered, in words rather than the letters of the old bar.
    private static let ranges: [TrendsView.Range] = [.week, .month, .quarter, .half, .year, .all]

    /// The comparison span of the summary: the chosen range against the same span before it. All history has
    /// no span before it, so it compares the last year with the year before.
    private var span: Int { min(range.days ?? 365, 365) }

    /// The measures shown with their own chart or tile above, left out of "Other measures" below.
    private static let shownAbove: Set<String> = ["recovery", "strain", "hrv", "rhr"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForgeDetailHeader(overline: Self.rangeSentence(range), title: String(localized: "Trends"),
                                  scrolledPast: $scrolledPast)
                if repo.days.isEmpty {
                    emptyState
                } else {
                    rangePicker
                    overview
                    scoreCard
                    heartSignals
                    otherMeasures
                    weekSection
                    calendarSection
                    moreSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: String(localized: "Trends"), showsTitle: scrolledPast)
        .refreshable { await repo.refresh() }
        .sheet(isPresented: $showingReport) { TrendsReportSheet(days: repo.days) }
        .task(id: "\(repo.refreshSeq)") {
            let series = await repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource)
            restByDay = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
            metricsKey = nil
            await prepareMetrics()
        }
        .task(id: "\(range.rawValue)") { await prepareMetrics() }
        .task(id: "\(calendarMode.rawValue)-\(repo.refreshSeq)-\(range.rawValue)") {
            guard calendarMode == .worn else { return }
            await prepareWearDays()
        }
        .task(id: "\(repo.refreshSeq)-\(span)") {
            let loaded = await TrendsChangeSummary.rows(repo: repo, span: span)
            guard !Task.isCancelled else { return }
            rows = loaded
            rowsLoaded = true
        }
    }

    private func prepareMetrics() async {
        let key = "\(repo.refreshSeq)-\(repo.days.count)-\(range.rawValue)-\(restByDay.count)"
        guard metricsKey != key else { return }
        let days = repo.days, rest = restByDay, range = self.range, now = Date()
        let firstWeekday = TrainingPreferences.firstWeekday
        let (prepared, counted) = await runUnescalated { () -> ([String: TrendsView.ResolvedMetric], [String: DataBasis]) in
            let prepared = TrendsView.prepare(days: days, rest: rest, range: range, now: now)
            return (prepared, Self.countBasis(of: prepared, now: now, firstWeekday: firstWeekday))
        }
        guard !Task.isCancelled else { return }
        metrics = prepared
        basis = counted
        metricsKey = key
    }

    /// Each prepared measure's data basis over the window it actually shows (the widened one when the chosen
    /// range held nothing), ending today on the same clock the points were prepared with.
    nonisolated private static func countBasis(of prepared: [String: TrendsView.ResolvedMetric], now: Date,
                                          firstWeekday: Int) -> [String: DataBasis] {
        let today = Repository.localDayKey(now)
        let keyFormatter = DateFormatter()
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.timeZone = TimeZone(identifier: "UTC")
        keyFormatter.dateFormat = "yyyy-MM-dd"
        return prepared.mapValues { metric in
            // Trend points are dated at UTC midnight of their banked day (`HostedTrendData`), so the day key
            // comes back out in UTC.
            DataBasis.count(dayKeys: metric.points.map { keyFormatter.string(from: $0.date) }, today: today,
                            windowDays: metric.effective.days, firstWeekday: firstWeekday)
        }
    }

    /// The quiet basis line for a prepared measure, or nil before it was counted.
    private func basisLine(_ seriesKey: String, catalogKey: String) -> String? {
        basis[seriesKey].map { DataBasisWording.line($0, key: catalogKey) }
    }

    // MARK: Range

    static func rangeSentence(_ r: TrendsView.Range) -> String {
        guard let n = r.days else { return String(localized: "All history") }
        return String(localized: "Last \(n) days")
    }

    private static func rangeLabel(_ r: TrendsView.Range) -> String {
        switch r {
        case .week: return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .quarter: return String(localized: "3 months")
        case .half: return String(localized: "6 months")
        case .year: return String(localized: "Year")
        case .all: return String(localized: "All")
        }
    }

    /// One track of six equal segments in words, the chosen one raised in the page's accent, as Apple Health
    /// sets its ranges. Short labels so all six fit a phone's width at every text size up to the large ones.
    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach(Self.ranges) { r in
                let on = r == range
                Button {
                    withAnimation(.snappy) { range = r }
                } label: {
                    Text(Self.rangeShort(r))
                        .font(.system(.footnote, weight: on ? .bold : .semibold))
                        .foregroundStyle(on ? ForgeColor.onAccent : ForgeColor.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if on { Capsule().fill(ForgeColor.accent).matchedGeometryEffect(id: "range", in: rangeSpace) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(Self.rangeLabel(r)))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(StrandPalette.surfaceRaised.opacity(0.72)))
        .sensoryFeedback(.selection, trigger: range)
    }

    private static func rangeShort(_ r: TrendsView.Range) -> String {
        switch r {
        case .quarter: return String(localized: "3 mo.")
        case .half: return String(localized: "6 mo.")
        default: return rangeLabel(r)
        }
    }

    // MARK: Overview

    /// What the range came to in one line, the measure behind it, what that move means, and how many measures
    /// moved which way as one bar. Washed in Charge when more got better, in Effort when more got worse.
    private var overview: some View {
        let better = rows.filter { $0.verdict == .better }
        let worse = rows.filter { $0.verdict == .worse }
        let (title, detail) = TrendsChangeSummary.headline(rows)
        let top = TrendsChangeSummary.lead(rows)
        let wash: Color? = better.count > worse.count ? ForgeColor.charge
            : worse.count > better.count ? ForgeColor.effort : nil
        return VStack(alignment: .leading, spacing: 12) {
            Text("Compared with the \(span) days before")
                .font(.system(.subheadline, weight: .medium)).foregroundStyle(ForgeColor.secondary)
            if rows.isEmpty {
                Text(rowsLoaded ? String(localized: "No data yet") : String(localized: "Reading your history…"))
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title).font(.system(.title2, weight: .bold)).foregroundStyle(ForgeColor.text)
                    Text(verbatim: detail).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let top {
                        Text(verbatim: top.meaning).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .accessibilityElement(children: .combine)
                tally(better: better.count, worse: worse.count, total: rows.count)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16, wash: wash)
    }

    private func tally(better: Int, worse: Int, total: Int) -> some View {
        let steady = total - better - worse
        let parts: [(Int, Color)] = [(better, ForgeColor.charge), (worse, ForgeColor.effort),
                                     (steady, ForgeColor.tertiary.opacity(0.45))]
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let shown = parts.filter { $0.0 > 0 }
                let gap: CGFloat = 3
                let usable = geo.size.width - gap * CGFloat(max(0, shown.count - 1))
                HStack(spacing: gap) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                        Capsule().fill(part.1)
                            .frame(width: max(8, usable * CGFloat(part.0) / CGFloat(max(1, total))))
                    }
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            HStack(spacing: 16) {
                tallyLabel(better, Text("better"), ForgeColor.charge)
                tallyLabel(worse, Text("worse"), ForgeColor.effort)
                tallyLabel(steady, Text("steady"), ForgeColor.tertiary)
                Spacer(minLength: 0)
            }
        }
    }

    private func tallyLabel(_ n: Int, _ word: Text, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(verbatim: "\(n)").font(.system(.footnote, weight: .semibold).monospacedDigit())
                .foregroundStyle(ForgeColor.text)
            word.font(.system(.footnote)).foregroundStyle(ForgeColor.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Scores

    enum Score: String, CaseIterable, Identifiable {
        case charge, effort, rest
        var id: String { rawValue }
        var title: String {
            switch self {
            case .charge: WeeklyMetric.charge.label
            case .effort: WeeklyMetric.effort.label
            case .rest: WeeklyMetric.rest.label
            }
        }
        var color: Color {
            switch self {
            case .charge: StrandPalette.chargeColor
            case .effort: StrandPalette.effortColor
            case .rest: StrandPalette.restColor
            }
        }
        /// The prepared series and the catalog key its detail page opens.
        var seriesKey: String { switch self { case .charge: "recovery"; case .effort: "strain"; case .rest: "rest" } }
        var metricKey: String { switch self { case .charge: "recovery"; case .effort: "strain"; case .rest: "sleep_performance" } }
    }

    private func format(_ s: Score) -> (Double) -> String {
        switch s {
        case .effort: { UnitFormatter.effortDisplay($0, scale: effortScale) }
        default: { "\(Int($0.rounded()))" }
        }
    }

    /// The three scores in one card: switch between them with the capsules on top. The chosen score's average
    /// over the range, its move against the span before, and its line, as weekly averages from three months on
    /// so a quarter reads as a shape rather than a comb.
    private var scoreCard: some View {
        let pts = metrics[score.seriesKey]?.points ?? []
        let fmt = format(score)
        let weekly = showsWeekly
        let shown = line(pts)
        let rangeY: ClosedRange<Double> = score == .effort
            ? HostedTrendData.valueRange(pts, fallback: 0...100, pad: 0.12) : 0...106
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(Score.allCases) { s in
                    let on = s == score
                    Button { withAnimation(.snappy) { score = s } } label: {
                        HStack(spacing: 6) {
                            Circle().fill(s.color).frame(width: 8, height: 8)
                            Text(verbatim: s.title)
                                .font(.system(.subheadline, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? ForgeColor.text : ForgeColor.secondary)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 34)
                        .background(Capsule().fill(on ? s.color.opacity(0.18) : Color.clear))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            if let avg = mean(pts) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: fmt(avg))
                        .font(ForgeFont.rounded(40, .semibold)).monospacedDigit()
                        .foregroundStyle(ForgeColor.text)
                        .contentTransition(.numericText())
                    Text("average").font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                    Spacer(minLength: 8)
                    changeBadge(for: score)
                }
            }
            if pts.isEmpty, metricsKey != nil {
                // Nothing stored for this score at all: say what is missing rather than draw an empty curve.
                Text(DataBasisWording.emptyState(key: score.seriesKey))
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(ForgeCardSurface(radius: ForgeRadius.inner))
            } else if shown.count >= 2 {
                TrendChart(points: shown, gradient: Self.gradient(score.color), valueRange: rangeY,
                           showsArea: true, showsBars: TrendChartStyle(rawValue: trendChartStyleRaw) == .bar,
                           height: 190, valueFormat: fmt, accessibilityLabel: mean(pts).map(fmt) ?? "",
                           nowCapColor: score.color)
                    .id("\(score.rawValue)-\(range.rawValue)")
                    .transition(.opacity)
            } else {
                Text("Not enough data for this window.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(ForgeCardSurface(radius: ForgeRadius.inner))
            }
            if !pts.isEmpty {
                let parts = [weekly && shown.count >= 2 ? String(localized: "Weekly averages") : nil,
                             basisLine(score.seriesKey, catalogKey: score.seriesKey)].compactMap { $0 }
                if !parts.isEmpty {
                    Text(verbatim: parts.joined(separator: " · "))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                }
            }
            NavigationLink(value: TabRoute.metric(score.metricKey)) {
                HStack {
                    Text("More about \(score.title)").font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(ForgeColor.accent)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .sensoryFeedback(.selection, trigger: score)
    }

    /// The score's move as a small badge: up or down, by how much, and whether that is good. Charge and Effort
    /// read the summary's own rows; Rest, which the summary does not carry, goes through the same resolver
    /// (`TrendWindow`) over the same two spans.
    @ViewBuilder private func changeBadge(for s: Score) -> some View {
        let change: (relative: Double, good: Bool?)? = {
            switch s {
            case .charge, .effort:
                guard let row = rows.first(where: { $0.key == s.seriesKey }) else { return nil }
                let good: Bool? = row.verdict == .better ? true : row.verdict == .worse ? false : nil
                return (row.change, row.verdict == .steady ? nil : good)
            case .rest:
                let cal = Calendar.current
                let today = cal.startOfDay(for: Date())
                guard let cut = cal.date(byAdding: .day, value: -span, to: today),
                      let start = cal.date(byAdding: .day, value: -2 * span, to: today),
                      let moved = TrendWindow.change(of: restByDay.map { (key: $0.key, value: $0.value) },
                                                     after: Repository.localDayKey(start),
                                                     cut: Repository.localDayKey(cut),
                                                     minimumReadings: TrendWindow.minimumReadings(forSpan: span)),
                      let rel = moved.relative else { return nil }
                return (rel, abs(rel) < 0.02 ? nil : rel > 0)
            }
        }()
        if let change {
            let pct = Int((abs(change.relative) * 100).rounded())
            let color: Color = change.good == true ? ForgeColor.chargeInk
                : change.good == false ? ForgeColor.effortInk : ForgeColor.secondary
            HStack(spacing: 4) {
                Image(systemName: pct == 0 ? "equal" : change.relative > 0 ? "arrow.up" : "arrow.down")
                    .font(.system(size: 11, weight: .bold))
                Text(verbatim: "\(pct) %")
            }
            .font(.system(.subheadline, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 10).frame(minHeight: 28)
            .background(Capsule().fill(color.opacity(0.12)))
            .fixedSize()
            .accessibilityLabel(Text("Change: \(pct) %"))
        }
    }

    // MARK: Heart signals

    /// Heart rate variability and resting heart rate side by side, each with its range average and line. In
    /// the colours the change list gives them, so a measure keeps one colour across the page.
    private var heartSignals: some View {
        let hrv = metrics["hrv"]?.points ?? []
        let rhr = metrics["rhr"]?.points ?? []
        return VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "Heart")
            HStack(alignment: .top, spacing: 10) {
                NavigationLink(value: TabRoute.metric("hrv")) {
                    ForgeMetricTile(label: String(localized: "HRV"),
                                    value: mean(hrv).map { "\(Int($0.rounded()))" }, unit: "ms",
                                    trend: line(hrv).map(\.value), tint: TrendIllustration.color("hrv"),
                                    badge: moveBadge("hrv") ?? emptyBadge("hrv", hrv), minHeight: 120)
                }
                .buttonStyle(LiquidPressStyle())
                NavigationLink(value: TabRoute.metric("rhr")) {
                    ForgeMetricTile(label: String(localized: "Resting heart rate"),
                                    value: mean(rhr).map { "\(Int($0.rounded()))" }, unit: "bpm",
                                    trend: line(rhr).map(\.value), tint: TrendIllustration.color("rhr"),
                                    badge: moveBadge("rhr") ?? emptyBadge("rhr", rhr), minHeight: 120)
                }
                .buttonStyle(LiquidPressStyle())
            }
            .fixedSize(horizontal: false, vertical: true)
            if let basisText = heartBasisLine(hrv: hrv, rhr: rhr) {
                Text(verbatim: basisText)
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// A heart tile with nothing stored says so on its badge, so the tile never shows a bare dash alone.
    private func emptyBadge(_ key: String, _ pts: [TrendPoint]) -> (text: String, tone: ForgeBadge.Tone)? {
        guard pts.isEmpty, metricsKey != nil else { return nil }
        return (DataBasisWording.line(.empty, key: key), .neutral)
    }

    /// One quiet line under both heart tiles: said once when both rest on the same basis, else per measure.
    private func heartBasisLine(hrv: [TrendPoint], rhr: [TrendPoint]) -> String? {
        guard !hrv.isEmpty || !rhr.isEmpty,
              let h = basisLine("hrv", catalogKey: "hrv"), let r = basisLine("rhr", catalogKey: "rhr") else { return nil }
        if h == r { return String(localized: "Both: \(h)") }
        var parts: [String] = []
        if !hrv.isEmpty { parts.append(String(localized: "HRV: \(h)")) }
        if !rhr.isEmpty { parts.append(String(localized: "Resting heart rate: \(r)")) }
        return parts.joined(separator: " · ")
    }

    /// A heart signal's move over the range from the summary's own row, as the tile's badge: the measure is
    /// left out of the list below, so this is the one place its change is said.
    private func moveBadge(_ key: String) -> (text: String, tone: ForgeBadge.Tone)? {
        guard let row = rows.first(where: { $0.key == key }) else { return nil }
        let pct = Int((abs(row.change) * 100).rounded())
        switch row.verdict {
        case .steady: return (String(localized: "Steady"), .neutral)
        case .better: return ((row.change > 0 ? "↑ " : "↓ ") + "\(pct) %", .good)
        case .worse: return ((row.change > 0 ? "↑ " : "↓ ") + "\(pct) %", .attention)
        case .neutral: return ((row.change > 0 ? "↑ " : "↓ ") + "\(pct) %", .neutral)
        }
    }

    // MARK: Other measures

    /// Every other measure the summary reads, in one grouped card: those that moved first with their before
    /// and after, then the steady ones in one line. A tap opens the measure.
    @ViewBuilder private var otherMeasures: some View {
        let others = rows.filter { !Self.shownAbove.contains($0.key) }
        let moved = others.filter { $0.verdict != .steady }
        let steady = others.filter { $0.verdict == .steady }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForgeSectionTitle(title: "Other measures")
                ForgeGroup {
                    ForEach(Array(moved.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { ForgeRowDivider(inset: 60) }
                        NavigationLink(value: TabRoute.metricSourced(key: row.key, source: row.source)) {
                            measureRow(row)
                        }
                        .buttonStyle(.plain)
                    }
                    if !steady.isEmpty {
                        if !moved.isEmpty { ForgeRowDivider(inset: 16) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "equal.circle.fill")
                                .foregroundStyle(ForgeColor.tertiary)
                                .accessibilityHidden(true)
                            Text("Holding steady: \(steady.map(\.title).formatted(.list(type: .and)))")
                                .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                    }
                }
            }
        }
    }

    private func measureRow(_ row: TrendsChangeSummary.Row) -> some View {
        let tint = TrendIllustration.color(row.key)
        let color: Color = row.verdict == .better ? ForgeColor.chargeInk
            : row.verdict == .worse ? ForgeColor.effortInk : ForgeColor.secondary
        let pct = Int((abs(row.change) * 100).rounded())
        return HStack(spacing: 12) {
            Image(systemName: TrendIllustration.symbol(row.key, up: row.change > 0))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(Circle().fill(tint.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.title).font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    .lineLimit(1)
                Text(verbatim: "\(row.before) → \(row.now)").font(.system(.subheadline).monospacedDigit())
                    .foregroundStyle(ForgeColor.secondary).lineLimit(1).minimumScaleFactor(0.8)
                // The recent span's readings: the "now" figure above rests on these.
                Text(verbatim: DataBasisWording.line(DataBasis.count(readings: row.values.count - row.split), key: row.key))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                Image(systemName: row.change > 0 ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .bold))
                Text(verbatim: "\(pct) %")
            }
            .font(.system(.footnote, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 8).frame(minHeight: 24)
            .background(Capsule().fill(color.opacity(0.12)))
            .fixedSize()
            Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Week by week

    private var minWeekOffset: Int {
        guard let earliest = repo.days.first?.day,
              let earliestStart = WeeklyDigestEngine.weekStart(containing: earliest, firstWeekday: TrainingPreferences.firstWeekday),
              let thisStart = WeeklyDigestEngine.weekStart(containing: Repository.localDayKey(Date()), firstWeekday: TrainingPreferences.firstWeekday)
        else { return 0 }
        var off = 0, start = thisStart
        while start > earliestStart && off > -520 {
            start = WeeklyDigestEngine.addDays(start, -7)
            off -= 1
        }
        return off
    }

    private var weekAnchorDay: String { WeeklyDigestEngine.addDays(Repository.localDayKey(Date()), weekOffset * 7) }

    private var weekTitle: String {
        switch weekOffset {
        case 0: String(localized: "This week")
        case -1: String(localized: "Last week")
        default: String(localized: "\(-weekOffset) weeks ago")
        }
    }

    /// Any week back to the first one held: its three means, how its goals went and its days, with the
    /// arrows beside the week's name and sharing as a small button, not a slab under the card.
    private var weekSection: some View {
        let digest = WeeklyDigestSource.digest(from: repo.days, anchorDay: weekAnchorDay, restTraits: repo.restTraits)
        let atOldest = weekOffset <= minWeekOffset, atNewest = weekOffset >= 0
        return VStack(alignment: .leading, spacing: 12) {
            ForgeSectionTitle(title: "Week by week")
            // The week's name between its arrows stands above the cards it steers, not in a card of its own:
            // the digest and the days are cards already, and a card around them nested one in the other.
            HStack(spacing: 8) {
                weekArrow("chevron.left", label: "Previous week", disabled: atOldest) {
                    weekOffset = max(minWeekOffset, weekOffset - 1)
                }
                VStack(spacing: 2) {
                    Text(verbatim: weekTitle).font(.system(.headline)).foregroundStyle(ForgeColor.text)
                    Text(verbatim: "\(weeklyDigestRangeLabel(digest)) · \(String(localized: "\(digest.daysWithData)/7 days"))")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity)
                weekArrow("chevron.right", label: "Next week", disabled: atNewest) {
                    weekOffset = min(0, weekOffset + 1)
                }
            }
            if digest.isEmpty {
                Text("No readings this week").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
            } else {
                WeeklyDigestContent(digest: digest, compact: true, showsHeader: false, liquidRings: true,
                                    afterScores: AnyView(GoalsReviewBlock(period: .week, anyDay: digest.weekStart)),
                                    showsDetail: false)
                TrendsWeekByDay(days: repo.days, weekStart: digest.weekStart, importedSleep: repo.importedSleep,
                                restTraits: repo.restTraits, effortScale: effortScale)
                Button {
                    let page = WeeklyDigestContent(digest: digest, compact: true, showsHeader: true)
                        .frame(width: 380).padding(24)
                        .background(StrandPalette.surfaceBase)
                        .environment(\.colorScheme, colorScheme)
                    TrendsReportRenderer.exportPNG(page: page, suggestedName: "noop-recap-\(weekAnchorDay).png")
                } label: {
                    Label("Share recap", systemImage: "square.and.arrow.up")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.snappy, value: weekOffset)
    }

    private func weekArrow(_ symbol: String, label: LocalizedStringKey, disabled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(.subheadline, weight: .bold))
                .foregroundStyle(disabled ? ForgeColor.tertiary : ForgeColor.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(StrandPalette.surfaceRaised.opacity(disabled ? 0.4 : 0.9)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(label))
    }

    // MARK: Calendar

    /// The calendar's two views over the same days: each day's Charge, or whether the strap was worn.
    enum CalendarMode: String, CaseIterable, Identifiable {
        case charge, worn
        var id: String { rawValue }
    }

    /// How many days back the calendar reaches: the past year, or all history on All.
    private var calendarSpan: Int { max(range.days ?? repo.days.count, 365) }

    /// Classifies the calendar's days with the core (`WearCalendar`) from the daily rows already in memory and
    /// the days a stored workout started on. No raw samples are read.
    private func prepareWearDays() async {
        let span = calendarSpan
        let metrics = Array(repo.days.suffix(span))
        guard let first = metrics.first?.day else { wearDays = []; return }
        let workouts = await repo.rawWorkoutRows(days: span + 1)
        guard !Task.isCancelled else { return }
        let workoutDays = Set(workouts.map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))) })
        let today = Repository.localDayKey(Date())
        wearDays = await runUnescalated {
            WearCalendar.days(from: first, through: max(today, metrics.last?.day ?? today),
                              metrics: metrics, workoutDays: workoutDays)
        }
    }

    /// Every day's Charge over the past year (all history on All), coloured from depleted to peaked; or, on the
    /// second view, which days the strap was worn and which of those were active.
    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: calendarMode == .charge ? "Charge calendar" : "Wear calendar")
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Text(verbatim: calendarCaption).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Picker(selection: $calendarMode) {
                        Text("Charge").tag(CalendarMode.charge)
                        Text("Worn").tag(CalendarMode.worn)
                    } label: {
                        Text("Calendar view")
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(Text("Calendar view"))
                }
                if calendarMode == .charge {
                    ScrollView(.horizontal) {
                        YearHeatStrip(days: chargeCalendarDays).padding(.vertical, 2).padding(.trailing, 16)
                    }
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(.trailing)
                    HStack(spacing: 8) {
                        Text("Depleted").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).fixedSize()
                        LinearGradient(gradient: StrandPalette.recoveryGradient, startPoint: .leading, endPoint: .trailing)
                            .frame(height: 6).clipShape(Capsule())
                            .accessibilityHidden(true)
                        Text("Peaked").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    ScrollView(.horizontal) {
                        ForgeWearStrip(days: wearDays).padding(.vertical, 2).padding(.trailing, 16)
                    }
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(.trailing)
                    .frame(minHeight: 120)
                    ForgeWearLegend()
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            .animation(.snappy, value: calendarMode)
        }
        .sensoryFeedback(.selection, trigger: calendarMode)
    }

    private var chargeCalendarDays: [RecoveryDay] {
        repo.days.suffix(calendarSpan).compactMap { d in
            Self.dayParser.date(from: d.day).map { RecoveryDay(date: $0, score: d.recovery) }
        }
    }

    /// The line over the calendar: days with a Charge, or days worn and how many of them were active.
    private var calendarCaption: String {
        switch calendarMode {
        case .charge:
            let counted = repo.days.suffix(calendarSpan).filter { $0.recovery != nil }.count
            return String(localized: "\(counted) days with a Charge")
        case .worn:
            let t = WearCalendar.tally(wearDays)
            guard !wearDays.isEmpty else { return String(localized: "Reading your days…") }
            return t.wornTotal == 0 ? String(localized: "No days worn yet")
                : String(localized: "\(t.wornTotal) of \(wearDays.count) days worn · \(t.active) active")
        }
    }

    // MARK: More

    private var moreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "More")
            ForgeGroup {
                TrainingHistoryLink(focus: .all) {
                    ForgeRow(systemImage: "calendar.badge.clock", tint: StrandPalette.effortColor,
                             title: String(localized: "Training history"),
                             subtitle: String(localized: "Strength, cardio and session load over months and years"))
                }
                ForgeRowDivider(inset: 56)
                Button { showingReport = true } label: {
                    ForgeRow(systemImage: "doc.richtext", tint: ForgeColor.accent,
                             title: String(localized: "Export trends report"),
                             subtitle: String(localized: "A one-page PDF to keep or share"))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyState: some View {
        Group {
            if repo.loaded {
                ComingSoon(what: "Trends need history to draw. Import your WHOOP export in Data Sources to see weeks, months and years instantly.",
                           action: ("Open Data Sources", { router.openDataSources() }))
            } else {
                ComingSoon.loading("Loading your history…", title: "Reading your history")
            }
        }
    }

    // MARK: Helpers

    /// From three months on a line is drawn from weekly means; shorter ranges keep every day.
    private var showsWeekly: Bool { (range.days ?? 366) >= 90 }
    private func line(_ pts: [TrendPoint]) -> [TrendPoint] { showsWeekly ? Self.weeklyMeans(pts) : pts }

    private func mean(_ pts: [TrendPoint]) -> Double? {
        pts.isEmpty ? nil : pts.map(\.value).reduce(0, +) / Double(pts.count)
    }

    private static func gradient(_ color: Color) -> Gradient {
        Gradient(stops: [.init(color: color.opacity(0.55), location: 0), .init(color: color, location: 1)])
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The points as one mean per calendar week, dated at the week's first reading. Display only: the
    /// average beside the chart is taken from the daily points.
    static func weeklyMeans(_ pts: [TrendPoint]) -> [TrendPoint] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        cal.firstWeekday = TrainingPreferences.firstWeekday
        var groups: [Date: [TrendPoint]] = [:]
        for p in pts {
            guard let start = cal.dateInterval(of: .weekOfYear, for: p.date)?.start else { continue }
            groups[start, default: []].append(p)
        }
        return groups.keys.sorted().compactMap { key in
            guard let g = groups[key], let first = g.min(by: { $0.date < $1.date }) else { return nil }
            return TrendPoint(date: first.date, value: g.map(\.value).reduce(0, +) / Double(g.count), segment: first.segment)
        }
    }
}
#endif
