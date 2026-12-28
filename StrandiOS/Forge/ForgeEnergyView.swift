#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore

/// The redesign's Energy page (2026-11). One question first, "how much have I burned, against a usual day?",
/// answered by one ring: resting and active energy as two arcs, a usual day as the full circle.
/// Under it what was eaten and the balance, the day's curve against other days, the last 30 days as bars a
/// tap selects, and where the figures come from.
///
/// Every figure is the shipped engine's (`energySummaries`, `energyDayRate`, `energyReferenceRate`,
/// `intakeByDay`), loaded the way `EnergyDetailView` loads them; the curve and the calculation page are the
/// shipped views. The shipped page stays for the Liquid design.
struct ForgeEnergyView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    /// The days as the last read in this run found them (`ForgeLastValues`), so the page opened again draws its ring
    /// at once; the store and the live day are read again behind them.
    @State private var summaries: [DailyEnergySummary] = ForgeEnergyView.keptSummaries ?? [] {
        didSet { barsMemo.key = nil }
    }
    @State private var intake: [String: Double] = ForgeLastValues.value(ForgeLastValues.dayKey("energy.page.intake")) ?? [:] {
        didSet { barsMemo.key = nil }
    }
    /// The history bars, worked out once per change of the days, the intake or the chosen series: a finger moving over
    /// the chart redraws the page many times a second.
    @State private var barsMemo = BarsMemo()
    private final class BarsMemo {
        var key: String?
        var bars: [Bar] = []
    }
    /// Figures to draw: read in this visit or kept from the last one.
    @State private var loaded = ForgeEnergyView.keptSummaries != nil
    /// This visit's read has started, so a return to the page does not read twice.
    @State private var readThisVisit = false
    private static var keptSummaries: [DailyEnergySummary]? { ForgeLastValues.value(ForgeLastValues.dayKey("energy.page.summaries")) }
    @State private var refreshingToday = false
    @State private var selectedDay = Self.startDay

    /// Today; a debug build takes `-forge.energyDay yyyy-MM-dd` for captures of a finished day.
    private static var startDay: String {
        #if DEBUG
        if let day = UserDefaults.standard.string(forKey: "forge.energyDay") { return day }
        #endif
        return todayKey
    }

    /// The page's today: the LOGICAL day (`Repository.logicalDayKey`, rolling at 04:00), the day Today and its
    /// Energy tile show. The page switched at midnight, so at 01:00 Today said Sunday and this page Monday with an
    /// hour of burn (review 2026-12-17). The calendar row that starts at midnight stays out of reach until 04:00,
    /// as it does on Today: its burn is still counted, and joins the day the wearer is in once it rolls.
    private static var todayKey: String { Repository.logicalDayKey(Date()) }
    @State private var dayRate: EnergyDayRate?
    @State private var comparison = EnergyRateComparison.sevenDay
    @State private var comparisonPoints: [EnergyBurnRate.Point] = []
    @State private var comparisonCaption: String?
    @State private var comparisonUnavailable: LocalizedStringKey?
    @State private var series: Series = .burned
    @State private var chartSelection: Date?
    @State private var scrolledPast = false
    @State private var showDayPicker = false
    @State private var pickerDate = Date()
    /// The scale's look at the strap (`Repository.readScale`), read once the page has painted.
    @State private var scale: ScaleCorrectionUpdate.Snapshot? = ForgeLastValues.value(ForgeLastValues.dayKey("energy.page.scale"))

    enum Series: Hashable { case burned, eaten, balance }

    /// The window the summaries load, and so how far back a day can be chosen.
    private static let historyDays = 30

    private var isToday: Bool { selectedDay == Self.todayKey }
    private var summary: DailyEnergySummary? { summaries.last { $0.day == selectedDay } }
    private var eaten: Double? { intake[selectedDay] }
    private var earliestDate: Date {
        Calendar.current.startOfDay(for: Repository.logicalDay(Date()).addingTimeInterval(-Double(Self.historyDays - 1) * 86_400))
    }

    /// The split of active energy into movement and training, only on a day with a five-minute grid
    /// (`EnergyDetailView.breakdown`).
    private var breakdown: EnergyActiveBreakdown? {
        guard let dayRate, dayRate.hasBuckets else { return nil }
        return EnergyActiveBreakdown(activeKcal: summary?.activeBurnedSoFar, trainingFraction: dayRate.trainingFraction)
    }

    private var usualTotal: Double? { Self.usualTotal(summaries, today: Self.todayKey) }

    /// A usual day: the median total of the finished days in the window, from five of them. The page and
    /// Today's Energy tile both read it here.
    static func usualTotal(_ summaries: [DailyEnergySummary], today: String) -> Double? {
        EnergyUsualDay.total(summaries.map { (day: $0.day, total: $0.totalBurnedSoFar) }, today: today)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Energy"), scrolledPast: $scrolledPast, picture: PagePicture(symbol: "flame.fill", accent: "bolt.fill", tint: StrandPalette.forgeEnergyActive))
                dayStepper
                if !loaded {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading energy…").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
                } else if let summary {
                    hero(summary)
                    if refreshingToday && isToday {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Updating today's energy…").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        }
                    }
                    parts(summary)
                    if let scale { ForgeScaleCard(snapshot: scale) { action in
                        repo.scaleAction(action)
                        Task { await reloadAfterScale() }
                    } }
                    curve(summary)
                } else {
                    emptyCard
                }
                if loaded && !summaries.isEmpty { history }
                if loaded, let summary { calculation(summary) }
                // What to eat for the goal, one tap from what the day burned; the plan links back the same way.
                if loaded {
                    NavigationLink(value: MoreDestination.energyPlan) {
                        ForgeRow(systemImage: "target", tint: ForgeColor.secondary, title: String(localized: "Energy plan"))
                            .forgeCard(radius: ForgeRadius.card, padding: 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .health, wash: ForgeColor.energyWash))
        .forgeDetailBar(title: String(localized: "Energy"), showsTitle: scrolledPast)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ExplainerInfoButton(
                    title: String(localized: "Burned and eaten"),
                    text: String(localized: "Burned is what your body uses at rest, what sitting, standing and digesting add, and what activity adds. Eaten is what you logged. The balance between them is best read over a week, not a single day.")) {
                        ExplainerEnergyBars()
                    }
            }
        }
        .task { await loadIfNeeded() }
        .task(id: selectedDay) { await loadDay() }
        .task(id: "\(selectedDay)|\(comparison.rawValue)") { await loadComparison() }
        .onChange(of: chartSelection) { _, date in
            guard let date else { return }
            let key = Repository.localDayKey(date)
            if summaries.contains(where: { $0.day == key }) { withAnimation(.snappy) { selectedDay = key } }
        }
        .sheet(isPresented: $showDayPicker) { dayPicker }
        .sensoryFeedback(.selection, trigger: selectedDay)
    }

    // MARK: - Day

    private var dayStepper: some View {
        HStack {
            dayStep(-1, symbol: "chevron.left", label: "Previous day")
            Spacer()
            Button {
                pickerDate = WeightSeries.date(forDay: selectedDay) ?? Date()
                showDayPicker = true
            } label: {
                HStack(spacing: 6) {
                    Text(dayTitle).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Image(systemName: "calendar").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                }
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Capsule().fill(ForgeColor.card))
                .tapArea(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Choose date"))
            .accessibilityValue(Text(dayTitle))
            Spacer()
            dayStep(1, symbol: "chevron.right", label: "Next day")
        }
    }

    private var dayTitle: String {
        guard let date = WeightSeries.date(forDay: selectedDay) else { return selectedDay }
        // Today and yesterday by the logical day, as the page's today is.
        if selectedDay == Self.todayKey { return String(localized: "Today") }
        if let today = WeightSeries.date(forDay: Self.todayKey),
           let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today),
           Repository.localDayKey(yesterday) == selectedDay { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    private func dayStep(_ days: Int, symbol: String, label: LocalizedStringKey) -> some View {
        let target = WeightSeries.date(forDay: selectedDay).map { $0.addingTimeInterval(Double(days) * 86_400) }
        let allowed = target.map { Repository.localDayKey($0) <= Self.todayKey && $0 >= earliestDate } ?? false
        return Button {
            if let target { withAnimation(.snappy) { selectedDay = Repository.localDayKey(target) } }
        } label: {
            Image(systemName: symbol)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(allowed ? ForgeColor.text : ForgeColor.tertiary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .accessibilityLabel(Text(label))
    }

    private var dayPicker: some View {
        NavigationStack {
            DatePicker("Choose date", selection: $pickerDate, in: earliestDate...Repository.logicalDay(Date()),
                       displayedComponents: .date)
                .datePickerStyle(.graphical)
                .tint(ForgeColor.accent)
                .padding(.horizontal, 16)
                .navigationTitle(Text("Choose date"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            selectedDay = Repository.localDayKey(pickerDate)
                            showDayPicker = false
                        }
                    }
                }
        }
        .presentationDetents([.medium])
        .solidSheet()
    }

    // MARK: - Hero

    private func kcal(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(AppLanguage.activeLocale))
    }

    /// As the score pages open: the ring alone and centred, one sentence under it, then the day's three
    /// figures in a row (the prototype's "Energy today").
    private func hero(_ s: DailyEnergySummary) -> some View {
        let card = EnergyHeroCard(summary: s, breakdown: breakdown, eatenKcal: eaten)
        return VStack(spacing: 16) {
            ForgeEnergyRing(resting: s.basalBurnedSoFar, everyday: s.everydayBurnedSoFar,
                            active: s.activeBurnedSoFar, total: s.totalBurnedSoFar,
                            usual: usualTotal, totalText: Self.plainTotal(s), selectedDay: selectedDay)
                .frame(width: 200, height: 200)
                .padding(.top, 4)
            VStack(spacing: 4) {
                if s.totalBurnedSoFar != nil {
                    Text(isToday ? "Burned so far" : "Burned")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                }
                if let line = usualLine(s) {
                    Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            // A row of dashes says nothing the ring's "No data yet" did not.
            if s.totalBurnedSoFar != nil || eaten != nil { figures(s) }
            if let eaten, let total = s.totalBurnedSoFar {
                ForgeEnergyBalance(eaten: eaten, burned: total, isToday: isToday)
            }
            if let range = s.projectedRangeKcal, isToday {
                Label {
                    Text("By tonight about \(kcal(range.lowerBound)) to \(kcal(range.upperBound)) kcal")
                } icon: { Image(systemName: "moon.stars") }
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let likely = EnergyRange.likely(s, isToday: isToday) {
                Label {
                    Text(verbatim: likely.narrowedByScale
                         ? String(localized: "Likely \(kcal(likely.low)) to \(kcal(likely.high)) kcal, narrowed by your scale")
                         : String(localized: "Likely \(kcal(likely.low)) to \(kcal(likely.high)) kcal: no wearable knows a single body more closely"))
                } icon: { Image(systemName: "arrow.left.and.right") }
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let note = card.figurelessNote ?? card.qualityNote {
                Label(note, systemImage: "info.circle")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// The day against a usual one, in words: how far short of it or past it.
    /// The day's total without the "~" the shipped card adds: every calorie figure is an estimate, so the
    /// mark says nothing here.
    static func plainTotal(_ s: DailyEnergySummary) -> String {
        guard let total = s.totalBurnedSoFar, total.isFinite, total >= 0 else { return "–" }
        return Int(total.rounded()).formatted(.number.locale(AppLanguage.activeLocale))
    }

    private func usualLine(_ s: DailyEnergySummary) -> String? {
        guard let usualTotal, let total = s.totalBurnedSoFar, total > 0 else { return nil }
        let gap = total - usualTotal
        if abs(gap) < 50 { return String(localized: "About a usual day") }
        return gap < 0
            ? String(localized: "\(kcal(-gap)) kcal short of a usual day")
            : String(localized: "\(kcal(gap)) kcal past a usual day")
    }

    /// Resting, active and (when logged) eaten side by side, each in its colour, as the prototype's three figures.
    private func figures(_ s: DailyEnergySummary) -> some View {
        HStack(alignment: .top, spacing: 8) {
            figure(StrandPalette.forgeEnergyResting, String(localized: "Resting"), s.basalBurnedSoFar)
            // A strap day's everyday share; an Apple day has none to show (its own model splits the day).
            if let everyday = s.everydayBurnedSoFar, everyday > 0 {
                figure(StrandPalette.forgeEnergyEveryday, String(localized: "Everyday"), everyday)
            }
            figure(StrandPalette.forgeEnergyActive, String(localized: "Active"), s.activeBurnedSoFar)
            // Eaten only on a day with logged meals: a dash every day reads as a missing figure.
            if let eaten { figure(ForgeColor.charge, String(localized: "Eaten"), eaten) }
        }
    }

    private func figure(_ color: Color, _ title: String, _ value: Double?) -> some View {
        VStack(spacing: 4) {
            Text(value.map(kcal) ?? "–").font(ForgeFont.figure(22)).foregroundStyle(ForgeColor.text)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.numericText())
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(2).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous).fill(ForgeColor.canvas))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Parts

    /// Where the day's energy went, as the score pages' "Why" card: one row per part with its share as a bar.
    @ViewBuilder private func parts(_ s: DailyEnergySummary) -> some View {
        if let breakdown, let total = s.totalBurnedSoFar, total > 0 {
            ForgeSectionTitle(title: "Where it comes from")
            VStack(spacing: 0) {
                partRow(symbol: "bed.double.fill", tint: StrandPalette.forgeEnergyResting, title: String(localized: "Basal burn"),
                        value: s.basalBurnedSoFar ?? s.estimatedBMR24h, share: s.basalBurnedSoFar.map { $0 / total })
                ForgeRowDivider()
                if let everyday = s.everydayBurnedSoFar, everyday > 0 {
                    partRow(symbol: "chair.lounge.fill", tint: StrandPalette.forgeEnergyEveryday,
                            title: String(localized: "Everyday"), value: everyday, share: everyday / total)
                    ForgeRowDivider()
                }
                partRow(symbol: "figure.walk", tint: StrandPalette.forgeEnergyMovement, title: String(localized: "Daily movement"),
                        value: breakdown.movementKcal, share: breakdown.movementKcal / total)
                ForgeRowDivider()
                partRow(symbol: "dumbbell.fill", tint: StrandPalette.forgeEnergyTraining, title: String(localized: "Training"),
                        value: breakdown.trainingKcal, share: breakdown.trainingKcal / total)
            }
            .forgeCard(radius: ForgeRadius.card, padding: 0)
        }
    }

    /// What digestion cost on the day, from the food when the day was marked as fully logged (`Digestion`).
    private func digestionLine(_ s: DailyEnergySummary) -> String {
        guard let digestion = s.digestionBurnedSoFar, digestion > 0 else { return "" }
        let kcal = Int(digestion.rounded())
        return "\n\n" + (s.digestionFromLog
            ? String(localized: "Digesting this day: \(kcal) kcal, from what you logged.")
            : String(localized: "Digesting this day: about \(kcal) kcal, a tenth of the day. A day marked as fully logged counts your own food."))
    }

    private func partRow(symbol: String, tint: Color, title: String, value: Double?, share: Double?,
                         info: AnyView? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(.footnote, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 32, height: 32).background(Circle().fill(tint.opacity(ForgeOpacity.wash)))
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    if let info { info.frame(width: 28, height: 20) }
                    Spacer(minLength: 8)
                    Text(value.map(kcal) ?? "–").font(ForgeFont.figure(17)).foregroundStyle(ForgeColor.text)
                        .monospacedDigit()
                    Text(verbatim: "kcal").font(.system(.caption2, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                }
                if let share {
                    HStack(spacing: 8) {
                        ForgeShareBar(fraction: min(max(share, 0), 1), typical: nil, tint: tint)
                        Text(verbatim: share.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale)))
                            .font(.system(.caption2, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                            .monospacedDigit()
                            .frame(width: 36, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Curve

    @ViewBuilder private func curve(_ s: DailyEnergySummary) -> some View {
        if let dayRate, dayRate.hasBuckets, let start = WeightSeries.date(forDay: selectedDay).map({ Calendar.current.startOfDay(for: $0) }) {
            // The card carries its own "Burn rate" title, so no section title above it.
            EnergyBurnRateCard(dayStart: start, isToday: isToday, points: dayRate.points, bands: dayRate.bands,
                               comparison: $comparison, comparisonPoints: comparisonPoints,
                               comparisonCaption: comparisonCaption, comparisonUnavailable: comparisonUnavailable)
        } else if dayRate != nil, s.totalBurnedSoFar != nil {
            // A daily figure without a minute-by-minute record must not read as a day without activity.
            // With no figure at all the ring already says so.
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "chart.xyaxis.line").font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary)
                    .frame(width: 34, height: 34).background(Circle().fill(ForgeColor.canvas))
                VStack(alignment: .leading, spacing: 2) {
                    Text("No minute-by-minute record for this day")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text("\(EnergyProvenance.sourceLabel(s.source)) gives a daily figure, not a curve.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    // MARK: - History

    private struct Bar: Identifiable {
        let id: String
        let date: Date
        let part: String
        let value: Double
        let color: Color
    }

    /// The bars of the chosen series. Today stays out: its "so far" would read as a drop every morning.
    private var bars: [Bar] {
        let key = "\(series)|\(Self.todayKey)"
        if barsMemo.key == key { return barsMemo.bars }
        let built = makeBars()
        barsMemo.key = key
        barsMemo.bars = built
        return built
    }

    private func makeBars() -> [Bar] {
        let today = Self.todayKey
        var out: [Bar] = []
        // Finished days only: today's "so far" would read as a drop every morning, and between midnight and 04:00
        // the calendar row after it is younger still.
        for s in summaries where s.day < today {
            guard let date = WeightSeries.date(forDay: s.day) else { continue }
            switch series {
            case .burned:
                guard let total = s.totalBurnedSoFar, total > 0 else { continue }
                if let rest = s.basalBurnedSoFar, let active = s.activeBurnedSoFar, rest + active > 0 {
                    out.append(.init(id: s.day + "r", date: date, part: "resting", value: rest, color: StrandPalette.forgeEnergyResting))
                    if let everyday = s.everydayBurnedSoFar, everyday > 0 {
                        out.append(.init(id: s.day + "e", date: date, part: "everyday", value: everyday,
                                         color: StrandPalette.forgeEnergyEveryday))
                    }
                    out.append(.init(id: s.day + "a", date: date, part: "active", value: active, color: StrandPalette.forgeEnergyActive))
                } else {
                    // A summary without the split is one block rather than an invented share.
                    out.append(.init(id: s.day, date: date, part: "resting", value: total, color: StrandPalette.forgeEnergyResting))
                }
            case .eaten:
                if let e = intake[s.day] {
                    out.append(.init(id: s.day, date: date, part: "eaten", value: e, color: ForgeColor.charge))
                }
            case .balance:
                if let e = intake[s.day], let total = s.totalBurnedSoFar {
                    let b = e - total
                    out.append(.init(id: s.day, date: date, part: "balance", value: b,
                                     color: b > 0 ? ForgeColor.effort : ForgeColor.charge))
                }
            }
        }
        return out
    }

    /// From zero to a little above the tallest bar; a balance spans both sides of zero.
    private func yDomain(_ shown: [Bar]) -> ClosedRange<Double> {
        var byDay: [Date: Double] = [:]
        for bar in shown { byDay[bar.date, default: 0] += bar.value }
        let top = max(byDay.values.max() ?? 0, series == .burned ? usualTotal ?? 0 : 0)
        if series == .balance {
            let low = min(shown.map(\.value).min() ?? 0, 0), high = max(shown.map(\.value).max() ?? 0, 0)
            let pad = max(100, (high - low) * 0.12)
            return (low - pad)...(high + pad)
        }
        return 0...max(top * 1.12, 100)
    }

    private var history: some View {
        let shown = bars
        let selected = WeightSeries.date(forDay: selectedDay).map { Calendar.current.startOfDay(for: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "Last 30 days")
            if !intake.isEmpty {
                Picker("Show", selection: $series.animation(.snappy)) {
                    Text("Burned").tag(Series.burned)
                    Text("Eaten").tag(Series.eaten)
                    Text("Balance").tag(Series.balance)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 8) {
                if shown.isEmpty {
                    Text("Nothing logged in these days.").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    Chart {
                        ForEach(shown) { bar in
                            let isSelected = selected.map { Calendar.current.isDate($0, inSameDayAs: bar.date) } ?? false
                            BarMark(x: .value("Day", bar.date, unit: .day), y: .value("kcal", bar.value), width: .ratio(0.7))
                                .foregroundStyle(bar.color.opacity(selected == nil || isSelected ? 1 : 0.42))
                                .cornerRadius(3)
                        }
                        if series == .burned, let usualTotal {
                            RuleMark(y: .value("Usual", usualTotal))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(ForgeColor.secondary)
                        }
                        if series == .balance {
                            RuleMark(y: .value("Zero", 0)).foregroundStyle(ForgeColor.tertiary)
                        }
                    }
                    .chartYScale(domain: yDomain(shown))
                    // A tap on a bar opens that day; the default selection only answers a held drag.
                    .chartXSelection(value: $chartSelection)
                    .chartGesture { proxy in
                        SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
                    }
                    // Room after the last bar, so its date is not cut (T2-N8).
                    .chartXScale(range: .plotDimension(endPadding: 28))
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                            AxisGridLine().foregroundStyle(ForgeColor.tertiary.opacity(0.4))
                            AxisValueLabel {
                                if let v = value.as(Double.self) { Text(verbatim: kcal(v)) }
                            }
                        }
                    }
                    .frame(height: 190)
                    .spokenChart(series == .burned ? String(localized: "Daily energy burn")
                                 : series == .eaten ? String(localized: "Eaten") : String(localized: "Balance"),
                                 .dated(shown.map { (date: $0.date, value: $0.value) }), as: .number(unit: "kcal"),
                                 reference: series == .burned ? usualTotal.map { .usual($0) } : nil)
                    // The dashed line's key sits under the chart: a word inside the plot lands on a bar.
                    if series == .burned, let usualTotal {
                        HStack(spacing: 6) {
                            HStack(spacing: 2) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Capsule().fill(ForgeColor.secondary).frame(width: 4, height: 1.5)
                                }
                            }
                            Text("Usual day \(kcal(usualTotal)) kcal")
                                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Tap a day to open it.").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }

    // MARK: - Calculation

    private func calculation(_ s: DailyEnergySummary) -> some View {
        NavigationLink {
            EnergyCalculationView(summary: s)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.shield.fill").font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(EnergyProvenance.confidenceColor(s.confidence))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(EnergyProvenance.confidenceColor(s.confidence).opacity(ForgeOpacity.wash)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Data quality & calculation").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text(EnergyProvenance.compactLine(s) ?? EnergyProvenance.sourceLabel(s.source))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(.plain)
    }

    private var emptyCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "flame.fill").font(.title2).foregroundStyle(StrandPalette.forgeEnergyActive)
                .frame(width: 48, height: 48).background(Circle().fill(StrandPalette.forgeEnergyActive.opacity(ForgeOpacity.wash)))
            VStack(alignment: .leading, spacing: 3) {
                Text(isToday ? "Nothing recorded yet today." : "Nothing was recorded on this day.")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Text("Energy appears as soon as a connected source records activity.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    // MARK: - Loading (as `EnergyDetailView`)

    /// After an answer to the scale: the days again with or without the correction, and the card's new state.
    private func reloadAfterScale() async {
        let analyticsProfile = Repository.analyticsProfile(profile)
        summaries = await repo.energySummaries(days: Self.historyDays, profile: analyticsProfile)
        ForgeLastValues.keep(summaries, ForgeLastValues.dayKey("energy.page.summaries"))
        scale = await repo.readScale(profile: analyticsProfile)
        ForgeLastValues.keep(scale, ForgeLastValues.dayKey("energy.page.scale"))
    }

    private func loadIfNeeded() async {
        guard !readThisVisit else { return }
        readThisVisit = true
        let analyticsProfile = Repository.analyticsProfile(profile)
        // Paint from the store first; only the live day is rebuilt on entry. Kept figures stay until then.
        summaries = await repo.energySummaries(days: Self.historyDays, profile: analyticsProfile)
        if let oldest = summaries.map(\.day).min() {
            intake = await repo.intakeByDay(from: oldest, to: Self.todayKey)
            ForgeLastValues.keep(intake, ForgeLastValues.dayKey("energy.page.intake"))
        }
        loaded = true
        refreshingToday = true
        await repo.refreshWhoopEnergyModel(days: 1, profile: analyticsProfile)
        summaries = await repo.energySummaries(days: Self.historyDays, profile: analyticsProfile)
        ForgeLastValues.keep(summaries, ForgeLastValues.dayKey("energy.page.summaries"))
        refreshingToday = false
        scale = await repo.readScale(profile: analyticsProfile)
        ForgeLastValues.keep(scale, ForgeLastValues.dayKey("energy.page.scale"))
        if isToday { await loadDay() }
    }

    private func loadDay() async {
        let day = selectedDay
        let rate = await repo.energyDayRate(day: day, profile: Repository.analyticsProfile(profile))
        guard !Task.isCancelled, day == selectedDay else { return }
        dayRate = rate
    }

    private func loadComparison() async {
        let day = selectedDay
        let mode = comparison
        let analyticsProfile = Repository.analyticsProfile(profile)
        var points: [EnergyBurnRate.Point] = []
        var caption: String?
        var unavailable: LocalizedStringKey?
        if let window = mode.windowDays {
            if let reference = await repo.energyReferenceRate(before: day, windowDays: window, profile: analyticsProfile) {
                points = reference.points
                caption = String(localized: "Median of \(reference.sampleDays) of the last \(reference.windowDays) days")
            } else {
                unavailable = "Not enough fully measured days yet to show a \(window)-day average."
            }
        } else if let date = WeightSeries.date(forDay: day),
                  let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) {
            let rate = await repo.energyDayRate(day: Repository.localDayKey(previous), profile: analyticsProfile)
            points = rate.points
            if points.isEmpty { unavailable = "The day before has no minute-by-minute record." }
        }
        guard !Task.isCancelled, day == selectedDay, mode == comparison else { return }
        comparisonPoints = points
        comparisonCaption = caption
        comparisonUnavailable = unavailable
    }
}

/// The day's burn as one ring: resting, then active, on a circle that a usual day fills. A day past its
/// usual fills the ring; the page says the gap in words under it. Draws in when it comes into view and again per day.
struct ForgeEnergyRing: View {
    let resting: Double?
    /// Everyday burn between resting and active; nil or zero draws the two-part ring as before.
    var everyday: Double? = nil
    let active: Double?
    let total: Double?
    let usual: Double?
    let totalText: String
    let selectedDay: String
    /// Today's tile: a thinner ring and a smaller figure, without the share of a usual day.
    var compact = false
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var line: CGFloat { compact ? 11 : 16 }

    private var scale: Double { max(usual ?? 0, total ?? 0, 1) }
    /// Without the split the day is one arc rather than an invented share.
    private var restFraction: Double {
        guard let total, total > 0 else { return 0 }
        if let resting, let active, resting + active > 0 { return resting / scale }
        return total / scale
    }
    private var everydayFraction: Double {
        guard let resting, let active, resting + active > 0, let everyday, everyday > 0 else { return 0 }
        return everyday / scale
    }
    private var activeFraction: Double {
        guard let resting, let active, resting + active > 0 else { return 0 }
        return active / scale
    }

    var body: some View {
        ZStack {
            Circle().stroke(StrandPalette.forgeEnergyTrack, lineWidth: line)
            // The arcs alone: the glow under them went in the calm-chrome round (owner 2026-12-14), only the score
            // rings keep theirs.
            arc(from: 0, to: restFraction, color: StrandPalette.forgeEnergyResting)
            arc(from: restFraction, to: restFraction + everydayFraction, color: StrandPalette.forgeEnergyEveryday)
            arc(from: restFraction + everydayFraction, to: restFraction + everydayFraction + activeFraction,
                color: StrandPalette.forgeEnergyActive)
            if total == nil, compact {
                // The tile says it in a sentence beside the ring; the ring holds only the flame.
                Image(systemName: "flame.fill").font(.system(size: 26))
                    .foregroundStyle(StrandPalette.forgeEnergyActive.opacity(0.45))
            } else if total == nil {
                // Nothing measured yet: words in the ring rather than a dash over "kcal".
                Text("No data yet")
                    .font(compact ? ForgeFont.caption : .system(.subheadline, weight: .semibold))
                    .foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, line + 6)
            } else {
                VStack(spacing: 0) {
                    Text(verbatim: totalText)
                        .font(ForgeFont.rounded(compact ? 21 : 36, .bold)).foregroundStyle(ForgeColor.text)
                        .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(verbatim: "kcal").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                }
                .padding(.horizontal, line + 6)
            }
        }
        .padding(line / 2)
        .revealWhenVisible {
            guard !drawn else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85)) { drawn = true }
        }
        .onChange(of: selectedDay) { _, _ in
            guard !reduceMotion else { return }
            drawn = false
            withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { drawn = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Energy"))
        .accessibilityValue(Text("\(totalText) kcal"))
    }

    private func arc(from: Double, to: Double, color: Color) -> some View {
        Circle()
            .trim(from: drawn ? min(from, 1) : 0, to: drawn ? min(to, 1) : 0)
            .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

/// The scale against the strap (owner decisions 2026-11-27, Q10, Q33): its proposal with both figures, the
/// correction in use with a way to switch it off, or what the scale still needs.
struct ForgeScaleCard: View {
    /// The Apple Watch is the active device: the copy names it where it says what measured the days.
    @EnvironmentObject private var repo: Repository
    private var watch: Bool { repo.activeDeviceIsAppleWatch }
    let snapshot: ScaleCorrectionUpdate.Snapshot
    let act: (Repository.ScaleAction) -> Void

    private func kcal(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(AppLanguage.activeLocale))
    }

    private var percent: String {
        let p = Int(((snapshot.factor - 1) * 100).rounded())
        return (p > 0 ? "+" : p < 0 ? "−" : "") + "\(abs(p)) %"
    }

    /// The early look's direction in words, as the core decided it (`ScaleCorrectionUpdate.earlyWords`), never a
    /// figure to act on.
    static func earlyLook(direction: String, percent: Int, watch: Bool = false) -> String {
        if watch {
            switch direction {
            case "more": return String(localized: "First look: your scale reads about \(percent) % more than your Apple Watch. Sure only after six weeks.")
            case "less": return String(localized: "First look: your scale reads about \(percent) % less than your Apple Watch. Sure only after six weeks.")
            default: return String(localized: "First look: your scale and your Apple Watch agree so far. Sure only after six weeks.")
            }
        }
        switch direction {
        case "more": return String(localized: "First look: your scale reads about \(percent) % more than the strap. Sure only after six weeks.")
        case "less": return String(localized: "First look: your scale reads about \(percent) % less than the strap. Sure only after six weeks.")
        default: return String(localized: "First look: your scale and the strap agree so far. Sure only after six weeks.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "Your scale")
            VStack(alignment: .leading, spacing: 10) {
                switch snapshot.status {
                case "proposed":
                    if let scaleKcal = snapshot.scaleKcal, let strapKcal = snapshot.strapKcal {
                        Text(watch ? "Your weigh-ins say \(kcal(scaleKcal)) kcal a day, your Apple Watch \(kcal(strapKcal)). Adjust the watch figures to your weigh-ins?"
                                   : "Your weigh-ins say \(kcal(scaleKcal)) kcal a day, the strap \(kcal(strapKcal)). Adjust the strap to your weigh-ins?")
                            .font(.body).foregroundStyle(ForgeColor.text).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Adjust") { act(.accept) }.buttonStyle(.borderedProminent).tint(ForgeColor.accent)
                        Button("Not now") { act(.decline) }.buttonStyle(.bordered)
                    }
                case "active":
                    let since = snapshot.sinceDay.flatMap(WeightSeries.date(forDay:))?
                        .formatted(date: .abbreviated, time: .omitted) ?? ""
                    Text("Adjusted to your weigh-ins since \(since): \(percent).")
                        .font(.body).foregroundStyle(ForgeColor.text).fixedSize(horizontal: false, vertical: true)
                    if snapshot.holding {
                        Text("Paused for a few weeks: something just changed your water balance.")
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    Button("Switch off") { act(.off) }.buttonStyle(.bordered)
                case "off":
                    Text(watch ? "Off. Days show what your Apple Watch measured." : "Off. Days show what the strap measured.")
                        .font(.body).foregroundStyle(ForgeColor.text)
                    Button("Switch on again") { act(.on) }.buttonStyle(.bordered)
                default:
                    Group {
                        if snapshot.holding {
                            Text("Paused for a few weeks: something just changed your water balance.")
                        } else if snapshot.tooUncertain {
                            Text("Your weigh-ins still swing too much for a reliable figure.")
                        } else {
                            // Counters stop at their target: "28 of 21" read as a mistake.
                            Text(watch ? "Your weigh-ins can check your Apple Watch's calorie figure after six weeks: \(min(snapshot.completeDays, 21)) of 21 fully logged days, \(min(snapshot.weighIns, 10)) of 10 weigh-ins."
                                       : "Your weigh-ins can check the strap's calorie figure after six weeks: \(min(snapshot.completeDays, 21)) of 21 fully logged days, \(min(snapshot.weighIns, 10)) of 10 weigh-ins.")
                        }
                    }
                    .font(.body).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
                    if let direction = snapshot.earlyDirection, !snapshot.holding, !snapshot.tooUncertain {
                        Text(Self.earlyLook(direction: direction, percent: snapshot.earlyPercent ?? 0, watch: watch))
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
    }
}

/// Eaten against burned as one bar either side of zero: a deficit to the left, a surplus to the right,
/// with the figure over it. Read over a week rather than a day, as the explainer says.
struct ForgeEnergyBalance: View {
    let eaten: Double
    let burned: Double
    let isToday: Bool

    private var balance: Double { eaten - burned }

    var body: some View {
        let magnitude = min(abs(balance) / max(burned, 1), 1)
        let tint = balance > 0 ? ForgeColor.effort : ForgeColor.charge
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(isToday ? "Balance so far" : "Balance").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                Spacer()
                Text("\((balance > 0 ? "+" : balance < 0 ? "−" : "") + Int(abs(balance).rounded()).formatted(.number.locale(AppLanguage.activeLocale))) kcal")
                    .font(ForgeFont.figure(17)).foregroundStyle(ForgeColor.text).monospacedDigit()
            }
            GeometryReader { geo in
                let half = geo.size.width / 2
                ZStack(alignment: .leading) {
                    Capsule().fill(ForgeColor.canvas)
                    Rectangle().fill(tint)
                        .frame(width: half * magnitude)
                        .offset(x: balance > 0 ? half : half - half * magnitude)
                    Rectangle().fill(ForgeColor.text.opacity(0.6)).frame(width: 2).offset(x: half - 1)
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            HStack {
                Text("Deficit").font(.system(.caption2)).foregroundStyle(ForgeColor.tertiary)
                Spacer()
                Text("Surplus").font(.system(.caption2)).foregroundStyle(ForgeColor.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
