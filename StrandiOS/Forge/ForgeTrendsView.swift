#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// The Trends page, which answers one question: how am I developing? (Rebuilt 2026-12-23.) One range for the whole
/// page, then the answer in words, the three scores over that range with what happened in it, what changed beyond the
/// usual, this week's HRV, the slow values over a year, the week's pattern and the calendar. Under them the weeks one
/// by one, back to the first day held.
///
/// The parts down to the week's pattern are shared with the Mac (`TrendsPageSections`) and worded once with Android
/// (`TrendsPageModel`). Nothing here is recalculated: every figure is a stored value or a mean of stored values.
struct ForgeTrendsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @Environment(\.colorScheme) private var colorScheme

    @StateObject private var store = TrendsPageStore(kept: ForgeTrendsView.kept?.page)
    @State private var range: TrendsView.Range = Self.opening
    @State private var effortFromDayBefore = false
    @State private var calendarMode: CalendarMode = .charge
    /// The wear calendar's days, classified by the core from stored tables once the view is chosen.
    @State private var wearDays: [WearCalendar.Day] = []
    @State private var weekOffset = 0
    @State private var showingReport = false
    @State private var scrolledPast = false
    /// The stored days before the app's live window (`repo.days`, the last 120 days), read once per refresh
    /// (`TrendHistoryRead`), so the weeks and the calendar reach back to the first day held.
    @State private var olderDays: [DailyMetric] = ForgeTrendsView.kept?.olderDays ?? []

    private static let opening = TrendsView.Range.quarter

    /// What the page last read in this run, kept in memory (`ForgeLastValues`), so opened again it draws at once.
    private struct Kept {
        var olderDays: [DailyMetric] = []
        /// The page of the range it opens on.
        var page: TrendsPageModel?
    }

    private static var kept: Kept? { ForgeLastValues.value(ForgeLastValues.dayKey("trends")) }

    private static func keep(_ change: (inout Kept) -> Void) {
        var k = kept ?? Kept()
        change(&k)
        ForgeLastValues.keep(k, ForgeLastValues.dayKey("trends"))
    }

    /// All stored days, oldest first: the older history, then the live window, which wins its own days.
    /// Put together once per change of either part (an unchanged array compares by its storage), not at every one of
    /// the many places on this page that ask for it.
    private var history: [DailyMetric] {
        let live = repo.days
        guard !olderDays.isEmpty else { return live }
        if memo.live != live || memo.older != olderDays {
            memo.live = live
            memo.older = olderDays
            memo.history = olderDays + live
        }
        return memo.history
    }

    /// What the page derives from its history, kept between redraws. A class, so storing into it never asks for
    /// another redraw.
    @State private var memo = Memo()
    private final class Memo {
        var older: [DailyMetric] = []
        var live: [DailyMetric] = []
        var history: [DailyMetric] = []
        var oldestWeek: (key: String, offset: Int)?
        var digest: (key: String, traits: RestTraitLookup, value: WeeklyDigest)?
        var digestOf: [DailyMetric] = []
        var calendarOf: [DailyMetric] = []
        var calendarDays: [RecoveryDay] = []
    }
    /// The day picked with "Jump to date" (a day key), shown as its own card in "Week by week"; nil for none.
    @State private var jumpDay: String?
    /// The day tapped in the Charge calendar, named under it with the way to its page.
    @State private var calendarDay: String?
    /// The year letter opened on demand (`YearLetterDelivery.onDemand`), and the note when the year has too few days.
    @State private var yearLetter: AppMessage?
    @State private var yearLetterMissing = false
    @State private var yearLetterLoading = false
    @Namespace private var rangeSpace

    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// The ranges offered, in words rather than the letters of the old bar. Two years only where the history reaches
    /// past one (`TrendLongView.offersTwoYears`).
    private var ranges: [TrendsView.Range] {
        let longer = TrendLongView.offersTwoYears(earliestDay: history.first?.day, today: Repository.localDayKey(Date()))
        return [.week, .month, .quarter, .half, .year] + (longer ? [.twoYears] : []) + [.all]
    }

    private var question: TrendsPageStore.Question {
        TrendsPageStore.question(range: range, effortFromDayBefore: effortFromDayBefore, effortScaleRaw: effortScaleRaw,
                                 unitSystemRaw: unitSystemRaw, temperatureRaw: temperatureRaw)
    }

    private struct PageKey: Equatable { let question: TrendsPageStore.Question; let data: Repository.DataReloadKey }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForgeDetailHeader(overline: Self.rangeSentence(range), title: String(localized: "Trends"),
                                  scrolledPast: $scrolledPast)
                if history.isEmpty {
                    emptyState
                } else {
                    rangePicker
                    if let page = store.page {
                        TrendsPageSections(page: page, effortFromDayBefore: $effortFromDayBefore)
                    } else {
                        ForgePageLoading(cards: 3)
                    }
                    calendarSection
                    weekSection
                    moreSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: String(localized: "Trends"), showsTitle: scrolledPast)
        .toolbar {
            if !history.isEmpty { ToolbarItem(placement: .topBarTrailing) { shareMenu } }
        }
        .refreshable { await repo.refresh() }
        .sheet(isPresented: $showingReport) { TrendsReportSheet(days: repo.days) }
        .fullScreenCover(item: $yearLetter) { letter in
            CoachLetterView(message: letter, onClose: { yearLetter = nil })
        }
        .alert(Text("Not enough days yet"), isPresented: $yearLetterMissing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A letter about your year needs at least \(YearReview.soFarMinimumDays) days with data in this year.")
        }
        .task(id: PageKey(question: question, data: TrendsPageStore.key(repo))) {
            let asked = question, isOpening = range == Self.opening && !effortFromDayBefore
            await store.load(asked, repo: repo)
            guard !Task.isCancelled, isOpening, let page = store.page else { return }
            Self.keep { $0.page = page }
        }
        .task(id: "\(repo.refreshSeq)") {
            guard let older = await Self.readOlderDays(repo: repo), !Task.isCancelled else { return }
            olderDays = older
            Self.keep { $0.olderDays = older }
        }
        .task(id: "\(calendarMode.rawValue)-\(repo.refreshSeq)-\(range.rawValue)") {
            guard calendarMode == .worn else { return }
            await prepareWearDays()
        }
    }

    /// The stored days before the live window, nil when there is no live window or no store yet.
    private static func readOlderDays(repo: Repository) async -> [DailyMetric]? {
        guard let first = repo.days.first?.day, let store = await repo.storeHandle() else { return nil }
        return await TrendHistoryRead.days(reader: repo.storeReader(store), before: first)
    }

    // MARK: Range

    static func rangeSentence(_ r: TrendsView.Range) -> String {
        if r == .twoYears { return String(localized: "Last 2 years") }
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
        case .twoYears: return String(localized: "2 years")
        case .all: return String(localized: "All")
        }
    }

    /// One track of six equal segments in words, the chosen one raised in the page's accent, as Apple Health
    /// sets its ranges. Short labels so all six fit a phone's width at every text size up to the large ones.
    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach(ranges) { r in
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
                        .tapArea(5)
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
        case .twoYears: return String(localized: "2 yrs")
        default: return rangeLabel(r)
        }
    }

    // MARK: Share

    /// The page's two exports in one place: the week shown under "Week by week" as a picture, and the report over a
    /// range of its own.
    private var shareMenu: some View {
        Menu {
            Button(action: shareWeek) { Label("Share recap", systemImage: "photo") }
                .disabled(weekDigest.isEmpty)
            Button { showingReport = true } label: { Label("Export trends report", systemImage: "doc.richtext") }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    private func shareWeek() {
        let page = WeeklyDigestContent(digest: weekDigest, compact: true, showsHeader: true)
            .frame(width: 380).padding(24)
            .background(StrandPalette.surfaceBase)
            .environment(\.colorScheme, colorScheme)
        TrendsReportRenderer.exportPNG(page: page, suggestedName: "noop-recap-\(weekAnchorDay).png")
    }

    // MARK: Calendar

    /// The calendar's two views over the same days: each day's Charge, or whether the strap was worn.
    enum CalendarMode: String, CaseIterable, Identifiable {
        case charge, worn
        var id: String { rawValue }
    }

    /// How many days back the calendar reaches: the past year, or all history on All.
    private var calendarSpan: Int { max(range.days ?? history.count, 365) }

    /// Classifies the calendar's days with the core (`WearCalendar`) from the daily rows already in memory and
    /// the days a stored workout started on. No raw samples are read.
    private func prepareWearDays() async {
        let span = calendarSpan
        let metrics = Array(history.suffix(span))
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
                        Text(verbatim: DomainTheme.charge.productName).tag(CalendarMode.charge)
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
                        YearHeatStrip(days: chargeCalendarDays, onSelect: { calendarDay = Self.dayParser.string(from: $0) })
                            .padding(.vertical, 2).padding(.trailing, 16)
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
                    if let day = calendarDay {
                        ForgeCalendarDayRow(day: day, charge: history.last { $0.day == day }?.recovery)
                    } else {
                        ForgeScoreDayHint()
                    }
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
        let shown = Array(history.suffix(calendarSpan))
        if memo.calendarOf != shown {
            memo.calendarOf = shown
            memo.calendarDays = shown.compactMap { d in
                Self.dayParser.date(from: d.day).map { RecoveryDay(date: $0, score: d.recovery) }
            }
        }
        return memo.calendarDays
    }

    /// The line over the calendar: days with a Charge, or days worn and how many of them were active.
    private var calendarCaption: String {
        switch calendarMode {
        case .charge:
            let counted = history.suffix(calendarSpan).filter { $0.recovery != nil }.count
            return String(localized: "\(counted) days with a Charge")
        case .worn:
            let t = WearCalendar.tally(wearDays)
            guard !wearDays.isEmpty else { return String(localized: "Reading your days…") }
            return t.wornTotal == 0 ? String(localized: "No days worn yet")
                : String(localized: "\(t.wornTotal) of \(wearDays.count) days worn · \(t.active) active")
        }
    }

    // MARK: Week by week

    private var minWeekOffset: Int {
        guard let earliest = history.first?.day else { return 0 }
        let key = "\(earliest)|\(Repository.localDayKey(Date()))|\(TrainingPreferences.firstWeekday)"
        if let known = memo.oldestWeek, known.key == key { return known.offset }
        let offset = Self.weeksBack(to: earliest)
        memo.oldestWeek = (key, offset)
        return offset
    }

    private static func weeksBack(to earliest: String) -> Int {
        guard let earliestStart = WeeklyDigestEngine.weekStart(containing: earliest, firstWeekday: TrainingPreferences.firstWeekday),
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

    /// The shown week's digest reads every stored day, so it is kept until the days, the week, the sleep traits or the
    /// Effort scale change.
    private var weekDigest: WeeklyDigest {
        let days = history, anchor = weekAnchorDay
        let key = "\(anchor)|\(repo.refreshSeq)|\(effortScaleRaw)|\(TrainingPreferences.firstWeekday)"
        if let known = memo.digest, known.key == key, known.traits == repo.restTraits, memo.digestOf == days { return known.value }
        let digest = WeeklyDigestSource.digest(from: days, anchorDay: anchor, restTraits: repo.restTraits)
        memo.digest = (key, repo.restTraits, digest)
        memo.digestOf = days
        return digest
    }

    /// Any week back to the first one held: its three means, how its goals went and its days, with the
    /// arrows beside the week's name. Sharing it is in the page's menu.
    private var weekSection: some View {
        let digest = weekDigest
        let atOldest = weekOffset <= minWeekOffset, atNewest = weekOffset >= 0
        return VStack(alignment: .leading, spacing: 12) {
            ForgeSectionTitle(title: "Week by week")
            // The week's name between its arrows stands above the cards it steers, not in a card of its own:
            // the digest and the days are cards already, and a card around them nested one in the other.
            HStack(spacing: 8) {
                weekArrow("chevron.left", label: "Previous week", disabled: atOldest) {
                    weekOffset = max(minWeekOffset, weekOffset - 1)
                    jumpDay = nil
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
                    jumpDay = nil
                }
            }
            jumpRow
            if let jumpDay { dayCard(jumpDay) }
            if digest.isEmpty {
                Text("No readings this week").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
            } else {
                WeeklyDigestContent(digest: digest, compact: true, showsHeader: false, liquidRings: true,
                                    afterScores: AnyView(GoalsReviewBlock(period: .week, anyDay: digest.weekStart)),
                                    showsDetail: false)
                TrendsWeekByDay(days: history, weekStart: digest.weekStart, importedSleep: repo.importedSleep,
                                restTraits: repo.restTraits, effortScale: effortScale)
            }
        }
        .animation(.snappy, value: weekOffset)
    }

    /// "Jump to date": any day from the first one held to today. The week below moves to the week that holds it
    /// (`TrendLongView.weekOffset`) and the day itself shows as its own card.
    @ViewBuilder private var jumpRow: some View {
        if let firstKey = history.first?.day, let first = StoreReader.localDay(fromKey: firstKey) {
            let today = Date()
            HStack(spacing: 10) {
                DatePicker(selection: Binding(get: { jumpDay.flatMap(StoreReader.localDay(fromKey:)) ?? today },
                                              set: { jump(to: Repository.localDayKey($0)) }),
                           in: min(first, today)...today, displayedComponents: .date) {
                    Text("Jump to date").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                }
                .tint(ForgeColor.accent)
                if jumpDay != nil {
                    Button("Today") {
                        jumpDay = nil
                        weekOffset = 0
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func jump(to day: String) {
        weekOffset = TrendLongView.weekOffset(to: day, today: Repository.localDayKey(Date()),
                                              firstWeekday: TrainingPreferences.firstWeekday,
                                              earliestDay: history.first?.day)
        jumpDay = day
    }

    /// The picked day as it was stored: its three scores, the night and the two heart signals, each a dash where the
    /// day holds none.
    private func dayCard(_ key: String) -> some View {
        let day = history.first { $0.day == key }
        let date = StoreReader.localDay(fromKey: key) ?? Date()
        // The scores and the night open their page on that day.
        let pages: [ScoreDay.Kind?] = [.charge, .effort, .rest, .rest, nil, nil]
        let figures: [(String, String)] = [
            (DomainTheme.charge.productName, day?.recovery.map { "\(Int($0.rounded()))" } ?? "–"),
            (DomainTheme.effort.productName, day?.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) } ?? "–"),
            (DomainTheme.rest.productName, store.restByDay[key].map { "\(Int($0.rounded()))" } ?? "–"),
            (String(localized: "Time asleep"), day?.totalSleepMin.flatMap { $0 > 0 ? AppMessageText.clock($0) : nil } ?? "–"),
            (String(localized: "HRV"), day?.avgHrv.map { "\(Int($0.rounded())) ms" } ?? "–"),
            (String(localized: "Resting heart rate"), day?.restingHr.map { "\($0) bpm" } ?? "–"),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(AppLanguage.activeLocale)))
                .font(.system(.headline)).foregroundStyle(ForgeColor.text)
            if day == nil, store.restByDay[key] == nil {
                Text("Nothing was recorded on this day.").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 3),
                          alignment: .leading, spacing: 12) {
                    // By position: the Rest score keeps its product name; the hours are "Time asleep".
                    ForEach(Array(figures.enumerated()), id: \.offset) { index, figure in
                        let (label, value) = figure
                        ForgeScoreDayLink(kind: pages[index], day: key) {
                            Text(verbatim: value).font(ForgeFont.figure(20)).foregroundStyle(ForgeColor.text)
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(verbatim: label).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func weekArrow(_ symbol: String, label: LocalizedStringKey, disabled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(.subheadline, weight: .bold))
                .foregroundStyle(disabled ? ForgeColor.tertiary : ForgeColor.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(StrandPalette.surfaceRaised.opacity(disabled ? 0.4 : 0.9)))
                .contentShape(Circle())
                .tapArea(4)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(label))
    }

    // MARK: More

    private var moreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForgeSectionTitle(title: "More")
            ForgeGroup {
                NavigationLink(value: MoreDestination.explore) {
                    ForgeRow(systemImage: AppPages.ID.allMetrics.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.allMetrics), subtitle: String(localized: "One by one, over any time"))
                }
                .buttonStyle(.plain)
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.compare) {
                    ForgeRow(systemImage: AppPages.ID.compare.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.compare), subtitle: String(localized: "Two measures side by side"))
                }
                .buttonStyle(.plain)
                ForgeRowDivider(inset: 56)
                TrainingHistoryLink(focus: .all) {
                    ForgeRow(systemImage: "calendar.badge.clock", tint: StrandPalette.effortColor,
                             title: String(localized: "Training history"),
                             subtitle: String(localized: "Strength, cardio and session load over months and years"))
                }
                ForgeRowDivider(inset: 56)
                Button { Task { await openYearLetter() } } label: {
                    ForgeRow(systemImage: "calendar.badge.checkmark", tint: ForgeColor.accent,
                             title: String(localized: "Your year"),
                             subtitle: String(localized: "A letter about the year, from what Forge stored"))
                }
                .buttonStyle(.plain)
                .disabled(yearLetterLoading)
            }
        }
    }

    /// The year letter on demand (`YearLetterDelivery.onDemand`): this year, the year before early in January, or a
    /// note when the year holds too few days.
    private func openYearLetter() async {
        yearLetterLoading = true
        defer { yearLetterLoading = false }
        if let letter = await YearLetterDelivery.onDemand(repo: repo) { yearLetter = letter } else { yearLetterMissing = true }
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

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
#endif
