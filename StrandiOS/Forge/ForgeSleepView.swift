#if os(iOS)
import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// The redesign's Sleep tab (2026-11), told as one story (owner, 2026-11-28): last night with arrows to the nights
/// before (Rest and time asleep), the night in detail (its curve, stages and what shaped it), tonight (bedtime,
/// sleep balance, alarm, marks) and the weeks (history, body clock, the week's sleep goal). Each figure appears
/// once. The full Sleep screen (edits, naps, marks, customisation) stays one tap away so nothing is lost.
///
/// Reads the SAME `SleepPresentationStore` model the shipped Sleep screen draws, so both agree.
struct ForgeSleepView: View {
    let onProfile: () -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    /// Only handed on: watching it redrew this whole page with every heart rate.
    @UnobservedAppModel private var appModel: AppModel
    @Environment(\.sleepPresentationStore) private var sceneSleepStore
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    @Environment(\.dashboardIsActive) private var isActive
    private var sleepStore: SleepPresentationStore { sceneSleepStore ?? repo.sleepPresentation }
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    /// The presentation this page read for the current revision. Until it lands the page draws the one the store
    /// already holds (`peekPresentation`), so a re-open shows the night on its first frame instead of a blank page.
    @State private var readPresentation: SleepPresentation?
    /// The data `readPresentation` was read from, so a night further back is read again when it changes.
    @State private var presentationRevision: SleepPresentationRevision?
    private var presentation: SleepPresentation? { readPresentation ?? sleepStore.peekPresentation(repo: repo) }
    private var model: SleepModel? { presentation?.model }
    /// 0 = the latest night; 1 the one before, and so on (the arrows above the tiles).
    @State private var nightOffset = 0
    @State private var pickingNight = false
    /// The night offset whose editor should open once that night is on screen (an add refused for lying on
    /// top of it).
    @State private var pendingEdit: Int?
    @State private var shownNight: Night?
    /// The offset of the night on screen; behind `nightOffset` while the next one is being read.
    @State private var shownOffset = 0
    /// Rest by wake day as the stored series gives it. A night it has not reached yet reads the figure memory
    /// already holds (`restValue`), so the head never waits on this read.
    @State private var restSeries: [(day: String, value: Double)] = []
    @State private var historyRange: HistoryRange = .month
    @ObservedObject private var layoutStore = ForgePageLayoutStore.sleep
    @State private var historyMetric: SleepTrendMetric = .hours
    /// Regularity by wake day: seeded from memory on appear (`memoryConsistencyByDay`), then the 400-day series.
    @State private var consistencyByDay: [String: Double] = [:]
    @State private var readDone = false
    /// The page has read its nights, or holds the ones it read before. A read over the store before its first refresh
    /// finds no nights, which is not yet "No night recorded".
    private var loaded: Bool { (readDone && repo.loaded) || presentation?.model != nil }
    /// The felt nights against the measured ones with "With your answer from yesterday", only on the day after a
    /// morning answer fed that comparison (wave 3, `AnswerEchoText.sleepFelt`; Android asks `learned.answerNote`).
    @State private var feltLine: AnswerEchoText.FeltLine?
    /// "After your correction: Rest 78 instead of 71" for the night that woke on `day`, said once after the corrected
    /// night was scored again (`SleepCorrectionEcho`; Android asks `sleep.correctionEcho`).
    @State private var correctionNote: CorrectionNote?
    /// The three pages of the Sleep tab (design A, 5.1): Last night, Tonight, History.
    enum Page: String, CaseIterable, Identifiable {
        case lastNight, tonight, history
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .lastNight: return "Last night"
            case .tonight: return "Tonight"
            case .history: return "History"
            }
        }
    }

    static func defaultPage(now: Date = Date(), calendar: Calendar = .current) -> Page {
        let hour = calendar.component(.hour, from: now)
        return (hour >= 18 || hour < 4) ? .tonight : .lastNight
    }

    /// Initial page from Plan 5.1: from 18:00 onward show Tonight; before 18:00 (including 00:00–03:59)
    /// show Last night once a session ended after the prior evening (18:00 yesterday), otherwise Tonight.
    static func initialPage(latestWakeTs: Int?, now: Date, calendar: Calendar = .current) -> Page {
        let hour = calendar.component(.hour, from: now)
        if hour >= 18 { return .tonight }
        let startOfToday = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let cutoff = calendar.date(byAdding: .hour, value: 18, to: yesterday) ?? yesterday
        if let latestWakeTs, Date(timeIntervalSince1970: TimeInterval(latestWakeTs)) > cutoff {
            return .lastNight
        }
        return .tonight
    }

    private static let lastNightSections: Set<String> = ["stages", "night", "details", "week"]
    private static let lastNightOrder: [String] = ["stages", "night", "details", "week"]

    @State private var page: Page = ForgeSleepView.defaultPage()
    @State private var didChooseInitialPage = false
    @State private var pageScroll = ForgePagerScroll()
    @State private var pageShift: CGFloat = 0
    @State private var windDownOn = WindDownNudge.isEnabled
    @State private var showWindDownDeniedAlert = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct CorrectionNote: Equatable {
        let day: String
        let line: String
    }

    enum HistoryRange: String, CaseIterable, Identifiable {
        case week, month, year
        var id: String { rawValue }
        var days: Int { switch self { case .week: 7; case .month: 30; case .year: 365 } }
        var label: LocalizedStringKey { switch self { case .week: "Week"; case .month: "Month"; case .year: "Year" } }
    }

    /// Load key without `repo.refreshSeq`, so an unchanged sync does not reload the Sleep tab (5.7).
    private struct SleepLoadKey: Equatable {
        let isActive: Bool
        let sequence: [Int]
        let sleepEdits: Int
        let source: String
        let loaded: Bool
        let timeZone: String
        let offset: Int
        let day: String
        let dayCycle: String
        /// The counters move before `refresh()` has filled these, so a read keyed on the counters alone keeps old rows.
        let days: [DailyMetric]
        let sleeps: [CachedSleepSession]
    }

    private var loadKey: SleepLoadKey {
        SleepLoadKey(
            isActive: isActive,
            sequence: repo.reloadKey(.sleep, .daily, .series).counters,
            sleepEdits: repo.sleepPresentationRevision,
            source: repo.deviceId,
            loaded: repo.loaded,
            timeZone: TimeZone.current.identifier,
            offset: TimeZone.current.secondsFromGMT(),
            day: Repository.localDayKey(Date()),
            dayCycle: UserDefaults.standard.string(forKey: DayCycleMode.storageKey) ?? "",
            days: repo.days,
            sleeps: repo.sleeps
        )
    }

    private var revision: SleepPresentationRevision { SleepPresentationRevision(repo: repo) }
    private var night: Night? { shownNight ?? model?.night }
    private var waitsForNight: Bool { nightOffset != shownOffset }
    private var wakeKey: String? { night.map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.session.endTs))) } }
    private var nightRow: DailyMetric? { wakeKey.flatMap { key in repo.days.last(where: { $0.day == key }) } }
    /// The need every sleep card names: the one the Rest score and the debt ledger use.
    private var need: Double { SleepModel.currentNeedMin(days: repo.days, restTraits: repo.restTraits) }
    /// The active night's need (consistent across the page, 5.5).
    private var activeNeed: Double {
        if let night { return ForgeNightNeed.needMin(night, repo: repo) }
        return need
    }
    /// The night editor, its undo and the nap delete confirmation, shared with the full Sleep screen.
    @StateObject private var editor = SleepNightEditor()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForgeLargeHeader(title: "Sleep", page: .sleep, day: wakeKey, onProfile: onProfile)
                        .id("forge-sleep-top")
                    Picker("Page", selection: Binding(get: { page }, set: { turn(to: $0) })) {
                        ForEach(Page.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    ZStack(alignment: .top) {
                        switch page {
                        case .lastNight:
                            lastNightPage
                                .transition(.fadeIn)
                        case .tonight:
                            tonight
                                .transition(.fadeIn)
                        case .history:
                            history
                                .transition(.fadeIn)
                        }
                    }
                    .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: page)
                    .padding(.horizontal, 16)
                    .offset(x: pageShift)
                }
                .padding(.top, 6)
                .padding(.bottom, 130)
                .modifier(ForgePagerScrollReader(scroll: pageScroll))
                .id("forge-sleep-content")
            }
            .scrollIndicators(.hidden)
            .forgeDemoScrollAnchor()
            .simultaneousGesture(pageSwipe, including: page == .lastNight && layoutStore.arranging ? .subviews : .all)
            .sensoryFeedback(.selection, trigger: page)
            .onChange(of: page) { _, new in
                let share = pageScroll.share(of: Self.index(of: new))
                Task { @MainActor in
                    proxy.scrollTo("forge-sleep-content", anchor: UnitPoint(x: 0.5, y: share))
                }
            }
            .onChange(of: scrollToTopSignal) { _, _ in
                withAnimation(.smooth) { proxy.scrollTo("forge-sleep-top", anchor: .top) }
            }
        }
        .background(ForgeBackground(tab: .sleep))
        .overlay { ForgeStatusBarScrim(tab: .sleep) }
        .refreshable { await ForgeConnectedRefresh.shared.pull(); await repo.refresh() }
        .overlay(alignment: .top) { ForgeRefreshStrips() }
        .sleepNightEditing(editor)
        .forgeSleepAddRequest(editor)
        .alert(String(localized: "Notifications are off"), isPresented: $showWindDownDeniedAlert) {
            Button(String(localized: "Open Settings")) { NotificationAccess.openSettings() }
            Button(String(localized: "Not now"), role: .cancel) {}
        } message: {
            Text("Turn on notifications for NOOP in Settings to get your wind-down reminder.")
        }
        // An add refused for lying on top of a stored sleep offers that sleep. This page browses one night
        // at a time, so it moves to the night that holds the onset and opens the editor there.
        .onChange(of: editor.jumpToSleepStart) { target in
            guard let target else { return }
            // Cleared FIRST, whatever happens next: a jump dropped because the page had not loaded used to
            // leave the value set, and `onChange` then never fired again for the same sleep.
            editor.jumpToSleepStart = nil
            guard let groups = presentation?.groups,
                  let index = groups.firstIndex(where: { $0.contains { $0.effectiveStartTs == target } })
            else { return }
            page = .lastNight
            // The night in the way is often the one already on screen. Setting the offset it already holds
            // restarts nothing, so the editor has to be opened here rather than waited for.
            if index == shownOffset, !waitsForNight {
                if let night = shownNight ?? model?.night { editor.edit(night) }
            } else {
                pendingEdit = index
                nightOffset = index
            }
        }
        .onAppear {
            // The history's regularity from memory, on the first frame; the series below tops it up.
            if consistencyByDay.isEmpty { consistencyByDay = memoryConsistencyByDay }
            windDownOn = WindDownNudge.isEnabled
        }
        .task(id: loadKey) {
            guard isActive else { return }
            // The 400-day series reach further back than memory; they top the in-memory figures up and are read
            // beside the presentation, not after it.
            async let series = repo.exploreSeries(keys: ["sleep_performance", "sleep_consistency"],
                                                  source: Repository.whoopSource, days: 400)
            // A refresh during the read refuses it, and may leave `loadKey` as it was: ask again under the new key.
            for _ in 0..<3 where !Task.isCancelled {
                let key = revision
                guard let p = try? await sleepStore.presentation(repo: repo, revision: key) else { continue }
                readPresentation = p
                presentationRevision = key
                nightOffset = min(nightOffset, max(p.groups.count - 1, 0))
                if !didChooseInitialPage {
                    didChooseInitialPage = true
                    page = Self.initialPage(latestWakeTs: p.model?.night.session.endTs, now: Date())
                }
                break
            }
            readDone = true
            let read = await series
            guard !Task.isCancelled else { return }
            restSeries = read["sleep_performance"] ?? []
            consistencyByDay = memoryConsistencyByDay.merging(Self.byDay(read["sleep_consistency"] ?? [])) { _, series in series }
        }
        .task(id: "\(isActive)|\(wakeKey ?? "")|\(repo.reloadKey(.sleep, .daily))") {
            guard isActive else { return }
            // Yesterday's morning answer beside the comparison it fed, and a corrected night's before and after.
            guard let store = await repo.storeHandle() else { return }
            let reader = repo.storeReader(store)
            feltLine = await AnswerEchoText.sleepFelt(reader: reader)
            if let day = wakeKey, let line = await AnswerEchoText.takeCorrectionLine(reader: reader, day: day) {
                correctionNote = CorrectionNote(day: day, line: line)
            }
        }
        .task(id: NightRequest(isActive: isActive, offset: nightOffset, revision: presentationRevision)) {
            guard isActive else { return }
            let offset = nightOffset
            var next: Night?
            // A sync that wrote nothing still moves the store's key (`refreshSeq`), and the store then refuses the old
            // one, so the arrows stopped working: read under the current key first. Setting it restarts this task.
            if offset > 0, presentationRevision != revision {
                let key = revision
                if let p = try? await sleepStore.presentation(repo: repo, revision: key) {
                    readPresentation = p
                    presentationRevision = key
                    return
                }
            }
            if offset > 0, let presentation, let key = presentationRevision {
                next = try? await sleepStore.night(offset: offset, presentation: presentation, repo: repo, revision: key)
                // A newer tap or newer data has its own read coming; revert arrows if the revision moved mid-read.
                guard !Task.isCancelled else { return }
                guard key == revision, next != nil else { nightOffset = shownOffset; pendingEdit = nil; return }
            }
            if offset == 0 && shownOffset == 0 {
                shownNight = next
            } else {
                withAnimation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion)) {
                    shownNight = next
                    shownOffset = offset
                }
            }
            // The night asked for is on screen now, so the editor can open on it.
            if pendingEdit == offset, let night = next ?? model?.night {
                pendingEdit = nil
                editor.edit(night)
            }
        }
    }

    private struct NightRequest: Equatable {
        let isActive: Bool
        let offset: Int
        let revision: SleepPresentationRevision?
    }

    private var nightLoadingOutline: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ForgeColor.fill)
                .frame(height: 44)
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ForgeColor.fill)
                        .frame(width: 96, height: 14)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(ForgeColor.fill)
                        .frame(width: 140, height: 40)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ForgeColor.fill)
                        .frame(width: 168, height: 14)
                }
                Spacer(minLength: 8)
                Circle()
                    .stroke(ForgeColor.fill, lineWidth: 10)
                    .frame(width: 84, height: 84)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous)
                .fill(ForgeColor.card)
                .frame(height: 120)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Reading your sleep history"))
    }

    // MARK: Figures in memory

    private static func byDay(_ series: [(day: String, value: Double)]) -> [String: Double] {
        Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    /// Each night's regularity from memory in the series' own order: the computed figure, an imported one over it.
    private var memoryConsistencyByDay: [String: Double] {
        // The stored traits still carry a night the wearer deleted; the series hides it, so this does too.
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Repository.suppressedSleepWakeDaysDefaultsKey) ?? [])
        var out = repo.restTraits.consistencyPctByDay
        for (day, figures) in repo.importedSleep { if let v = figures.consistencyPct { out[day] = v } }
        return out.filter { !hidden.contains($0.key) }
    }

    // MARK: Answers

    /// The felt nights against the measured ones, with the answer that fed them named under it.
    private func feltCard(_ line: AnswerEchoText.FeltLine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: line.text).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: line.note).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Pages

    private static func index(of page: Page) -> Int { Page.allCases.firstIndex(of: page) ?? 0 }

    private func turn(to next: Page) {
        guard next != page else { return }
        pageScroll.leave(Self.index(of: page))
        page = next
    }

    /// One page per swipe, matching `ForgeTrainingView`. Side-scrolling charts/pickers opt out via
    /// `.forgeKeepsSideSwipe()`.
    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onEnded { value in
                guard !ForgeSideSwipeKeepers.keep(value.startLocation),
                      let next = PageSwipe.target(page: Self.index(of: page), count: Page.allCases.count,
                                                  dx: value.translation.width, dy: value.translation.height) else { return }
                ForgePagerScroll.turned()
                turn(to: Page.allCases[next])
                guard !reduceMotion else { return }
                pageShift = value.translation.width < 0 ? 48 : -48
                Task { @MainActor in withAnimation(.snappy) { pageShift = 0 } }
            }
    }

    // MARK: Last night page (design A)

    @ViewBuilder private var lastNightPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let model, let night {
                let now = Date()
                let isLastNight = Repository.isLastNight(endTs: night.session.endTs, now: now)
                nightNavigator(night, isLastNight: isLastNight, now: now)
                Group {
                    ForgeSleepHead(night: night,
                                   overline: isLastNight ? String(localized: "Asleep last night") : String(localized: "Sleep duration"),
                                   rest: restValue(), gap: ForgeNightNeed.gap(night, repo: repo),
                                   typicalAsleepMin: summaryFacts(night).typicalAsleepMin,
                                   typicalNights: summaryFacts(night).typicalAsleepNights,
                                   latestWakeTs: model.night.session.endTs, showsStatus: loaded)
                    if let saved = editor.saved, saved.isMissing(from: night) {
                        Text(saved.line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondaryOnPicture)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = correctionNote, note.day == wakeKey {
                        Text(note.line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondaryOnPicture)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if nightOffset == 0, let feltLine { feltCard(feltLine) }
                }
                .opacity(waitsForNight ? ForgeOpacity.waiting : 1)
                .animation(NoopMotion.gated(StrandMotion.fade, reduced: reduceMotion), value: waitsForNight)
            } else if loaded {
                SleepFreshnessNote(latestWakeTs: model?.night.session.endTs) { words in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: words.symbol).font(.headline).foregroundStyle(ForgeColor.accent)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(words.title).font(.headline).foregroundStyle(ForgeColor.text)
                                if let message = words.message {
                                    Text(message).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                        if words.status != .syncing, words.status != .calculating { StrapSyncButton() }
                    }
                    .forgeCard()
                }
                ForgeTabHero(overline: String(localized: "Last night"),
                             headline: String(localized: "No night recorded yet"))
                addSleepRow(endTs: Int(Date().timeIntervalSince1970))
            } else {
                nightLoadingOutline
            }
            SleepUndoStrip(editor: editor)
            if layoutStore.arranging {
                SleepArrangeBoard(store: layoutStore, allowed: Self.lastNightOrder, tint: ForgeColor.rest)
            } else {
                let lastNightVisible = layoutStore.layout.visible.filter { Self.lastNightSections.contains($0) }
                ForEach(lastNightVisible, id: \.self) { section in
                    sleepSection(section).forgeArrangeHold(layoutStore)
                        .id(section)
                }
                if !lastNightVisible.isEmpty {
                    ForgeArrangeHint()
                }
                ForgeArrangeFoot(store: layoutStore)
            }
            if let night {
                addSleepRow(endTs: night.session.endTs)
            }
        }
    }

    // MARK: Night navigation

    /// The wake day of every night the arrows page through, newest first, in the order `nightOffset` counts them.
    private var nightWakeDays: [String] {
        (presentation?.groups ?? []).map { group in
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(group.map(\.endTs).max() ?? 0)))
        }
    }

    private func nightNavigator(_ night: Night, isLastNight: Bool, now: Date) -> some View {
        let edited = night.editGroup.contains(where: \.userEdited)
        return HStack {
            Button { showNight(nightOffset + 1) } label: {
                Image(systemName: "chevron.left").font(.system(.body, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(ForgeColor.fill))
                    .contentShape(Circle())
            }
            .disabled(nightOffset >= (presentation?.groups.count ?? 0) - 1)
            .accessibilityLabel(Text("Previous night"))
            Spacer()
            // Heading updates in place without cross-fade overlap (T2-S7).
            Text(verbatim: isLastNight ? nightDays(night) : nightDate(night, now: now))
                .font(StrandFont.subhead.weight(.semibold))
                .transaction { $0.animation = nil }
                .multilineTextAlignment(.center)
                .foregroundStyle(ForgeColor.text)
                .frame(minWidth: NoopButtonMetrics.minHitTarget, minHeight: NoopButtonMetrics.minHitTarget)
                .contentShape(Rectangle())
                .onTapGesture { pickingNight = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text(verbatim: ScoreDayText.pick))
            Spacer()
            // Edit pencil on the right side of the night header (design A, 5.2).
            Button { editor.edit(night) } label: {
                Image(systemName: edited ? "pencil.circle.fill" : "pencil")
                    .font(edited ? .title3 : .system(.body, weight: .semibold))
                    .foregroundStyle(ForgeColor.restInk)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(ForgeColor.fill))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Edit sleep times"))
            if nightOffset > 0 {
                Button { showNight(nightOffset - 1) } label: {
                    Image(systemName: "chevron.right").font(.system(.body, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(ForgeColor.fill))
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text("Next night"))
            }
        }
        .foregroundStyle(ForgeColor.text)
        .sheet(isPresented: $pickingNight) {
            ForgeDayPickerSheet(day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs))),
                                firstDay: nightWakeDays.last, onPick: { day in
                // The night of that morning, else the last one before it, else the first.
                if let index = nightWakeDays.firstIndex(where: { $0 <= day }) ?? nightWakeDays.indices.last { nightOffset = index }
            })
        }
    }

    private func showNight(_ offset: Int) {
        guard offset >= 0, offset < presentation?.groups.count ?? 0 else { return }
        StrandHaptic.selection.play()
        nightOffset = offset
    }

    // MARK: Head

    /// Use the same dated calculation as Today's ring. A series point can lag a correction,
    /// and a carried score for a different wake date belongs only on Today.
    private func restValue() -> Double? {
        guard let day = wakeKey else { return nil }
        let current = TodaySnapshot.make(repo: repo, now: Date(), restSeries: restSeries)
        if current.restDay == day { return current.rest }
        return TodaySnapshot.restValue(day: day, days: repo.days,
                                       importedPct: repo.importedSleep[day]?.performancePct,
                                       restTraits: repo.restTraits) ?? restSeries.last(where: { $0.day == day })?.value
    }

    /// The wake date of a historical night, including the year when browsing across New Year.
    private func nightDate(_ night: Night, now: Date) -> String {
        let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .locale(AppLanguage.activeLocale)
        return wake.formatted(Calendar.current.isDate(wake, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// The night's figures through `NightSummaryFacts`, the resolver the old screen's "Stage breakdown" header
    /// reads; the head and the night card both take theirs from here.
    private func summaryFacts(_ night: Night) -> NightSummaryFacts.Facts {
        NightSummaryFacts.read(
            night: NightSummaryFacts.Night(inBedMin: night.timeInBed, asleepMin: night.stages.asleep,
                                           deepMin: night.stages.deep, remMin: night.stages.rem,
                                           storedEfficiency: night.session.efficiency),
            days: repo.days)
    }

    // MARK: Tonight

    /// The night ahead is planned from the LOGICAL day (rolling at 04:00), as Today's tile reads it: at 01:00 the
    /// alarm that rings next is this morning's (review 2026-12-17). `ForgeToday.plannedBedtime` applies the rollover
    /// itself, so the card hands it the plain time; shifting it here as well moved the night a day back between 04:00
    /// and 08:00 (review 2026-12-18). The alarm is the one that will ring (`NextStrapAlarm`), not the planned wake.
    private var tonightCard: some View {
        let now = Date()
        let bed = ForgeToday.plannedBedtime(now: now)
        return NavigationLink(value: MoreDestination.alarms) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "moon.fill")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(ForgeColor.rest)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(ForgeColor.rest.opacity(ForgeOpacity.wash)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Bedtime").font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        Text("for full recovery").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    Spacer()
                    if let bed {
                        Text(bed, format: .dateTime.hour().minute().locale(AppClock.formattingLocale))
                            .font(ForgeFont.figure(26))
                            .foregroundStyle(ForgeColor.restInk)
                    }
                }
                Rectangle().fill(ForgeColor.separator).frame(height: 0.5)
                ForgeComingNightAlarm { alarmText in
                    Text("Need **\(ForgeTodayView.hoursMinutes(need)) h** · alarm \(alarmText)")
                        .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
    }

    /// "Sat to Sun": the two weekdays the night spans, or the one when it began after midnight.
    private func nightDays(_ night: Night) -> String {
        let start = night.onsetDate
        let end = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(AppLanguage.activeLocale)
        if Calendar.current.isDate(start, inSameDayAs: end) {
            return end.formatted(Date.FormatStyle.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
        }
        return String(localized: "\(start.formatted(style)) to \(end.formatted(style))")
    }

    // MARK: Night

    private func nightCard(_ night: Night) -> some View {
        let edited = night.editGroup.contains(where: \.userEdited)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(Repository.isLastNight(endTs: night.session.endTs, now: Date()) ? "Last night" : "This night")
                    .font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                Spacer()
                // The same editor the full Sleep screen opens, here in place.
                Button { editor.edit(night) } label: {
                    // The plain pencil, as Android draws it: the outlined circle at this size read as a no-entry
                    // sign (design critique 2026-11-28). An edited night keeps the filled badge.
                    Image(systemName: edited ? "pencil.circle.fill" : "pencil")
                        .font(edited ? .title3 : .system(.body, weight: .semibold))
                        .foregroundStyle(ForgeColor.restInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Edit sleep times"))
            }
            if night.stages.total > 0 {
                // The stages themselves are drawn once, in the lanes above (`ForgeStageLanes`); this card keeps the
                // night's figures.
                nightFigures(night)
            } else {
                Text("No sleep stages for this night.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            }
            recordNotes(night)
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// Where the night came from and how much of it was measured (`NightRecord`, which Android reads through the core's
    /// night): the old Sleep screen said both, and without them a night seen in part read as a whole one and an
    /// imported night as one the strap measured (review 2026-12-17). Nothing here changes a figure.
    @ViewBuilder private func recordNotes(_ night: Night) -> some View {
        let group = SleepView.mainNightGroup(night.sourceBlocks, habitualMidsleepSec: night.habitualMidsleepSec)
        let rows = group.isEmpty ? night.sourceBlocks : group
        let record = NightRecord.completeness(group: rows, asleepMin: night.stages.asleep,
                                              typicalAsleepMin: summaryFacts(night).typicalAsleepMin)
        let source = NightRecord.source(deviceIds: rows.map(\.deviceId))
        VStack(alignment: .leading, spacing: 8) {
            if let pct = record.partialPercent {
                recordNote(chip: String(localized: "Partly recorded"), symbol: "circle.lefthalf.filled",
                           text: String(localized: "Only \(pct)% of this night has stage data. The stage totals cover only that part of the night."))
            }
            switch record.sparse {
            case .prominent:
                recordNote(chip: String(localized: "May be incomplete"), symbol: "exclamationmark.circle",
                           text: String(localized: "Your strap recorded little movement overnight, so this night may read short. Make sure the strap fully synced; the figures are kept as they are."))
            case .subtle:
                Text("Movement was patchy this night, so the stages are a rough estimate.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .none:
                EmptyView()
            }
            if let source {
                Label(Self.sourceText(source), systemImage: Self.sourceSymbol(source))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func recordNote(chip: String, symbol: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForgeStateChip(text: chip, symbol: symbol, tint: ForgeColor.effortInk)
            Text(text).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The heart rate around this night, over the same group of blocks the card above draws.
    private func nightHeartRate(_ night: Night) -> some View {
        let group = SleepView.mainNightGroup(night.sourceBlocks, habitualMidsleepSec: night.habitualMidsleepSec)
        let onset = group.isEmpty ? night.session.effectiveStartTs : SleepNight.onsetTs(group)
        let wake = group.last?.endTs ?? night.session.endTs
        return ForgeNightHeartRateCard(onset: onset, wake: wake)
    }

    /// The night's source in the wearer's words.
    static func sourceText(_ source: NightRecord.Source) -> String {
        switch source {
        case .whoopImport: return String(localized: "From your WHOOP export")
        case .deviceStages: return String(localized: "Stages as your Oura ring recorded them")
        case .onDevice: return String(localized: "Worked out on this phone from your strap's data")
        }
    }

    static func sourceSymbol(_ source: NightRecord.Source) -> String {
        switch source {
        case .whoopImport: return "square.and.arrow.down"
        case .deviceStages: return "circle.circle"
        case .onDevice: return "iphone"
        }
    }

    /// Time in bed, efficiency, and how much of the night was restorative against the wearer's usual. Time
    /// asleep and its usual lead the page in the head (`ForgeSleepHead`), from the same facts.
    ///
    /// The page had the last two only as percentage rings, and the hours only in the Highlights carousel
    /// and only when a stage was ten minutes off the usual. A tester asked for them back (2026-11-19):
    /// the figures were reachable only through Health, Sleep, Sleep details, which is three taps away
    /// from the page that is about last night. The numbers are `NightSummaryFacts`', the same resolver
    /// the old screen's "Stage breakdown" header reads, so the two cards cannot state different hours
    /// for one night.
    @ViewBuilder private func nightFigures(_ night: Night) -> some View {
        let facts = summaryFacts(night)
        // An Oura night's stages are the ring's own classification, not NOOP's approximation, and the
        // old screen says so in its own words; a night without the stager's segments gets neither line.
        let caption = (night.realSegments?.count ?? 0) >= 2
            ? (repo.activeDeviceIsOura ? String(localized: "raw on-device stages")
               : repo.activeDeviceIsAppleWatch ? String(localized: "stages from your Apple Watch")
               : String(localized: "stages approximate (on-device)"))
            : nil
        VStack(alignment: .leading, spacing: 10) {
            Text(caption.map {
                String(localized: "\(Self.durationText(facts.inBedMin)) in bed · \(Self.percentText(facts.efficiencyPct)) efficiency · \($0)")
            } ?? String(localized: "\(Self.durationText(facts.inBedMin)) in bed · \(Self.percentText(facts.efficiencyPct)) efficiency"))
                .font(ForgeFont.caption)
                .foregroundStyle(ForgeColor.secondary)
            HStack(alignment: .top, spacing: 16) {
                figure(String(localized: "Restorative sleep"), minutes: facts.restorativeMin,
                       typical: facts.typicalRestorativeMin, typicalNights: facts.typicalRestorativeNights,
                       tint: StrandPalette.sleepStageColor(.rem))
                Spacer(minLength: 0)
            }
        }
    }

    private func figure(_ label: String, minutes: Double, typical: Double?, typicalNights: Int,
                        tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.durationText(minutes)).font(ForgeFont.figure(26)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(.caption, weight: .semibold)).foregroundStyle(ForgeColor.text)
            if let typical {
                Text(Self.usualText(typical, nights: typicalNights))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "8:13 h": every length on the page in one form, as the summary tiles and the stage rows write it
    /// (owner, 2026-11-28; "8h 13m" beside "8:00 h" read as two different measures).
    static func durationText(_ minutes: Double) -> String {
        // Through the catalogue's "%@ h", so Russian reads "ч" and Chinese "小时", as the old "7ч 47м" did.
        String(localized: "\(ForgeTodayView.hoursMinutes(minutes)) h")
    }

    /// "usually 7:40 h, from 12 nights": a usual says how many nights it stands on, so one of five nights is not
    /// stated as firmly as one of thirty (`NightSummaryFacts` counts them with the same floor as the mean).
    static func usualText(_ minutes: Double, nights: Int) -> String {
        guard nights > 0 else { return String(localized: "usually \(durationText(minutes))") }
        return String(localized: "usually \(durationText(minutes)), from \(nights) nights")
    }

    static func percentText(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
    }

    /// Adding a sleep NOOP never recorded: a night it missed, or a nap. It sits under the night it would
    /// join, because that is where someone is standing when they notice the gap.
    private func addSleepRow(endTs: Int) -> some View {
        Button {
            let anchor = Date(timeIntervalSince1970: TimeInterval(endTs))
            let day = Repository.localDayKey(anchor)
            let hasMain = repo.sleeps.contains {
                Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))) == day
            }
            editor.startAdding(dayStart: anchor, hasMainSleep: hasMain)
        } label: {
            Label(AppPages.title(.addSleep), systemImage: "plus")
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(ForgeColor.restInk)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Capsule().fill(ForgeColor.fill))
        }
        .buttonStyle(.plain)
    }

    // MARK: Naps

    /// The day's blocks outside the main night, each removable when it was detected wrongly. The delete, its
    /// confirmation and its undo are the shared night editor's, as on the full Sleep screen.
    @ViewBuilder private func naps(_ night: Night) -> some View {
        // One nap rule with the Today timeline, the Coach's context and Android (owner, 2026-11-11):
        // `SleepNight.naps` — a block off the main night that the wearer entered, or that has ten minutes
        // of sleep in it (an unstaged block: ten minutes of span).
        let main = SleepView.mainNightGroup(night.sourceBlocks, habitualMidsleepSec: presentation?.habitualMidsleepSec)
        let blocks = SleepNight.naps(night.sourceBlocks, mainGroup: main)
        if !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForgeSectionTitle(title: "Naps")
                VStack(spacing: 0) {
                    ForEach(Array(blocks.enumerated()), id: \.element.startTs) { index, nap in
                        if index > 0 { Rectangle().fill(ForgeColor.separator).frame(height: 0.5) }
                        napRow(nap)
                    }
                }
                .forgeCard(radius: ForgeRadius.card, padding: 16)
            }
        }
    }

    private func napRow(_ nap: CachedSleepSession) -> some View {
        let decoded = SleepNight.segments(nap.stagesJSON, sessionStart: nap.effectiveStartTs)
        let stageMinutes = decoded?.minutes ?? SleepNight.minutes(nap.stagesJSON)
        let hasAsleep = (stageMinutes?.asleep ?? 0) > 0
        let intervals = hasAsleep ? (decoded?.intervals ?? []) : []
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "powersleep")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(ForgeColor.rest)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(Night.clockString(nap.effectiveStartTs)) – \(Night.clockString(nap.endTs))")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                if hasAsleep, let m = stageMinutes {
                    Text("\(ForgeNightNeed.durationWords(Int(m.asleep.rounded()))) asleep")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    if !intervals.isEmpty {
                        napStageStrip(intervals: intervals, span: max(1, TimeInterval(nap.endTs - nap.effectiveStartTs)))
                    }
                    Text("Deep \(Int(m.deep.rounded())) min · REM \(Int(m.rem.rounded())) min")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                } else {
                    Text(ForgeTodayView.hoursMinutes(Double(nap.endTs - nap.effectiveStartTs) / 60))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    Text("No stages for this nap")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            Spacer(minLength: 8)
            Button { editor.napPendingDelete = nap } label: {
                Image(systemName: "trash")
                    .font(.system(.body))
                    .foregroundStyle(ForgeColor.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Delete nap"))
        }
    }

    private func napStageStrip(intervals: [SleepNight.Interval], span: TimeInterval) -> some View {
        let total = max(span, intervals.map(\.end).max() ?? 1)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ForgeColor.text.opacity(0.06))
                ForEach(Array(intervals.enumerated()), id: \.offset) { _, iv in
                    if let stage = SleepStage(rawValue: iv.stage) {
                        Rectangle()
                            .fill(StrandPalette.sleepStageColor(stage))
                            .frame(width: max(1, CGFloat((iv.end - iv.start) / total) * geo.size.width),
                                   height: geo.size.height)
                            .offset(x: CGFloat(iv.start / total) * geo.size.width)
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    // MARK: Sections

    /// One arrangeable section of the page, by the name `PageSectionLayout` stores.
    @ViewBuilder private func sleepSection(_ section: String) -> some View {
        switch section {
        case "week":
            if let wakeKey, let night {
                ForgeSleepWeekStrip(wakeDay: wakeKey, days: repo.days, needMin: ForgeNightNeed.needMin(night, repo: repo),
                                    shownAsleepMin: night.stages.asleep)
            }
        case "stages":
            if let night, night.stages.total > 0 { ForgeStageLanes(night: night) }
        case "night":
            if let night {
                VStack(alignment: .leading, spacing: 14) {
                    recordNotes(night)
                    naps(night)
                }
            }
        case "details":
            if let model, let night {
                VStack(alignment: .leading, spacing: 14) {
                    if night.stages.total > 0 { shapedSummaryCard(model: model, night: night) }
                    nightFourFigures(night)
                    nightHeartRate(night)
                }
            }
        case "tonight": tonight
        case "history": history
        default: EmptyView()
        }
    }

    // MARK: Design A "What held back and what helped" + four figures (5.2)

    private func shapedSummaryCard(model: SleepModel, night: Night) -> some View {
        let upToNight = repo.days.filter { $0.day <= (wakeKey ?? "") }
        let needMin = ForgeNightNeed.needMin(night, repo: repo)
        let bedtimes = repo.sleeps.filter { $0.endTs <= night.session.endTs }
        let consistency = SleepModel.consistencySeries(days: upToNight, sleeps: bedtimes, importedSleep: repo.importedSleep).series.last
        let efficiency = ForgeNightBreakdown.efficiency(night)

        let asleepDelta: Double? = needMin > 0 ? night.stages.asleep - needMin : nil
        let consistencyDelta: Double? = {
            guard let c = consistency, let t = model.consistency.typical else { return nil }
            return c - t
        }()
        let efficiencyDelta: Double? = {
            guard let e = efficiency, let t = model.efficiency.typical else { return nil }
            return e - t
        }()

        func verdict(_ delta: Double?, threshold: Double = 2) -> (text: String, color: Color)? {
            guard let delta else { return nil }
            if delta < -threshold { return (String(localized: "holds back"), ForgeColor.effortInk) }
            if delta > threshold { return (String(localized: "helps"), ForgeColor.chargeInk) }
            return (String(localized: "usual"), ForgeColor.secondary)
        }

        return VStack(spacing: 0) {
            shapedSummaryRow(
                title: String(localized: "Time asleep"),
                subtitle: String(localized: "Need \(Self.durationText(needMin))"),
                value: Self.durationText(night.stages.asleep),
                verdict: verdict(asleepDelta, threshold: 10)
            )
            if let consistency {
                ForgeRowDivider(inset: 0)
                shapedSummaryRow(
                    title: String(localized: "Steady bedtime"),
                    subtitle: model.consistency.typical.map { String(localized: "Usual \(Self.percentText($0))") } ?? "",
                    value: Self.percentText(consistency),
                    verdict: verdict(consistencyDelta)
                )
            }
            if let efficiency {
                ForgeRowDivider(inset: 0)
                shapedSummaryRow(
                    title: String(localized: "Efficiency"),
                    subtitle: model.efficiency.typical.map { String(localized: "Usual \(Self.percentText($0))") } ?? "",
                    value: Self.percentText(efficiency),
                    verdict: verdict(efficiencyDelta)
                )
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func shapedSummaryRow(title: String, subtitle: String, value: String, verdict: (text: String, color: Color)?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: value).font(ForgeFont.figure(17)).foregroundStyle(ForgeColor.text)
                if let verdict {
                    Text(verbatim: verdict.text).font(ForgeFont.caption.weight(.medium)).foregroundStyle(verdict.color)
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func nightFourFigures(_ night: Night) -> some View {
        let row = nightRow
        let defaults = UserDefaults.standard
        let prefer = SkinTempDisplay.Kind(rawValue: defaults.string(forKey: UnitPrefs.skinTempDisplayKey) ?? "") ?? .absolute
        let skinTemp: String = SkinTempDisplay.leadReading(absC: row?.skinTempC, devC: row?.skinTempDevC, prefer: prefer).map { reading in
            let system = UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
            let unit = UnitPrefs.resolveTemperature(system: system, override: defaults.string(forKey: UnitPrefs.temperatureKey) ?? "")
            return UnitFormatter.skinTempSignalPhrase(reading.value, fahrenheit: unit == .fahrenheit, locale: AppLanguage.activeLocale)
        } ?? "–"
        return HStack(spacing: 8) {
            fourFigureCell(value: row?.avgHrv.map { "\(Int($0.rounded())) ms" } ?? "–", label: String(localized: "HRV"))
            fourFigureCell(value: row?.restingHr.map { "\($0) bpm" } ?? "–", label: String(localized: "lowest heart"))
            fourFigureCell(value: row?.respRateBpm.map { UnitFormatter.localizedMark(String(format: "%.1f", $0)) } ?? "–", label: String(localized: "breaths/min"))
            fourFigureCell(value: skinTemp, label: String(localized: "skin"))
        }
        .frame(maxWidth: .infinity)
        .forgeCard(radius: ForgeRadius.card, padding: 14)
    }

    private func fourFigureCell(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(ForgeFont.figure(16)).foregroundStyle(ForgeColor.text)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: label)
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: This night

    /// The body through the night, each figure with its last fourteen nights as bars, this night drawn
    /// full. Efficiency and breathing rate lead "What shaped the night" above, so they are not repeated
    /// here; breathing stays when that card is absent (a night without stages).
    private func nightFacts(_ m: SleepModel) -> some View {
        let row = nightRow
        let key = wakeKey ?? ""
        let recent = Array(repo.days.filter { $0.day <= key }.suffix(14))
        func series(_ f: (DailyMetric) -> Double?) -> [Double?] { recent.map(f) }
        // The same phrase the alert banner and the Health tiles use: the reader's unit and the decimals of the
        // app's language ("+0,1 °C"), where a bare `%+.1f` printed "+0.1" in every language.
        let skinTemp: (number: String, unit: String)? = row?.skinTempDevC.map { value in
            let defaults = UserDefaults.standard
            let system = UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
            let unit = UnitPrefs.resolveTemperature(system: system, override: defaults.string(forKey: UnitPrefs.temperatureKey) ?? "")
            let phrase = UnitFormatter.skinTempSignalPhrase(value, fahrenheit: unit == .fahrenheit, locale: AppLanguage.activeLocale)
            let parts = phrase.split(separator: " ", maxSplits: 1).map(String.init)
            return (parts.first ?? phrase, parts.count > 1 ? parts[1] : "")
        }
        var facts: [NightSignal] = [
            NightSignal(label: String(localized: "Wake-ups"), value: row?.disturbances.map(String.init), unit: "",
                        symbol: "eye.fill", series: series { $0.disturbances.map(Double.init) }),
            NightSignal(label: String(localized: "Resting HR at night"), value: row?.restingHr.map(String.init), unit: "bpm",
                        symbol: "heart.fill", series: series { $0.restingHr.map(Double.init) }),
            NightSignal(label: String(localized: "HRV"), value: row?.avgHrv.map { "\(Int($0.rounded()))" }, unit: "ms",
                        symbol: "waveform.path.ecg", series: series { $0.avgHrv }),
            NightSignal(label: String(localized: "Skin temperature"), value: skinTemp?.number,
                        unit: skinTemp?.unit ?? "°C", symbol: "thermometer.medium", series: series { $0.skinTempDevC }),
        ]
        if (night?.stages.total ?? 0) <= 0 {
            facts.insert(NightSignal(label: String(localized: "Breaths/min"), value: row?.respRateBpm.map { UnitFormatter.localizedMark(String(format: "%.1f", $0)) },
                                     unit: "", symbol: "lungs.fill", series: series { $0.respRateBpm }), at: 3)
        }
        // It continues "What shaped the night" right above it, so it carries no title of its own; "This night"
        // beside "Last night" and "Tonight" named three nights for one (owner, 2026-11-28).
        return VStack(alignment: .leading, spacing: 8) {
            if (night?.stages.total ?? 0) <= 0 { ForgeSectionTitle(title: "What shaped the night") }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(facts) { ForgeNightSignalTile(signal: $0, highlightLast: recent.last?.day == key) }
            }
        }
    }

    // MARK: History

    /// Hours asleep night by night with the sleep need as a dotted line, as in the prototype.
    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A menu, not a second row of tabs under Last night, Tonight and History.
            HStack {
                ForgeSectionTitle(title: "Your nights")
                Spacer(minLength: 8)
                Picker("Range", selection: $historyRange) {
                    ForEach(HistoryRange.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(ForgeColor.secondary)
            }
            SleepTrendMetricPicker(selection: $historyMetric)
            if repo.days.count > 1 {
                SleepTrendChart(metric: historyMetric, days: repo.days, consistency: consistencyByDay,
                                needHours: need / 60, rangeDays: historyRange.days)
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
            }
            if let night {
                if isActive { ForgeSleepBodyClock(night: night) }
                ForgeSimilarNightsCard(day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs))))
            }
            ForgeBedtimeRegularityCard()
            ForgeFreeDaySleepCard()
            GoalsContextCard(context: .sleep)
            if !repo.dismissedSleepManagementWindows().isEmpty {
                ForgeSleepPeriodsLink(appModel: appModel)
            }
        }
    }

    // MARK: Tonight (design A, 5.3)

    private func reminderLine(bed: Date?) -> String? {
        guard let bed else { return nil }
        let bedText = NextStrapAlarm.Style.app.format(bed)
        guard windDownOn else { return String(localized: "Off, bed at \(bedText)") }
        let at = bed.addingTimeInterval(TimeInterval(-WindDownNudge.leadMinutes * 60))
        return String(localized: "\(NextStrapAlarm.Style.app.format(at)), for bed at \(bedText)")
    }

    /// Tonight, everything about the night ahead in one place (menus 13.8.0): the alarm with its switch and what the
    /// strap says, the bedtime reminder, how much sleep is needed, tomorrow's Recovery, the marks by hand and the rest.
    private var tonight: some View {
        let now = Date()
        let bed = ForgeToday.plannedBedtime(now: now)
        let baseNeed = need
        let debtMin = model.map { max(0, -$0.sleepDebtLedger.balanceMin) } ?? 0
        let totalNeed = baseNeed + debtMin
        return VStack(alignment: .leading, spacing: 14) {
            ForgeTonightAlarmCard()

            ForgeGroup {
                HStack(spacing: 12) {
                    ForgeRow(systemImage: "moon.fill", tint: ForgeColor.rest, title: String(localized: "Bedtime reminder"),
                             subtitle: reminderLine(bed: bed), showsChevron: false)
                    Toggle("Bedtime reminder", isOn: Binding(
                        get: { windDownOn },
                        set: { on in
                            WindDownNudge.setEnabled(on) { outcome in
                                switch outcome {
                                case .scheduled: windDownOn = true
                                case .off: windDownOn = false
                                case .denied:
                                    windDownOn = false
                                    showWindDownDeniedAlert = true
                                }
                            }
                        }
                    ))
                    .labelsHidden()
                    .tint(ForgeColor.rest)
                    .padding(.trailing, 16)
                }
            }

            if let model, let presentation {
                NavigationLink {
                    ForgeSleepDebtView(groups: presentation.groups, habitualMidsleepSec: presentation.habitualMidsleepSec,
                                       napMinByDay: model.napSleepMinByDay)
                } label: {
                    ForgeGroup {
                        ForgeRow(systemImage: "clock", tint: ForgeColor.rest,
                                 title: String(localized: "You need \(Self.durationText(totalNeed))"),
                                 subtitle: debtMin >= 1
                                    ? String(localized: "\(Self.durationText(baseNeed)), plus \(Int(debtMin.rounded())) min of sleep debt")
                                    : String(localized: "No sleep debt"))
                    }
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityHint(Text("Opens your sleep debt over time"))
            }

            ForgeTomorrowChargeCard()

            SleepMarkCard()

            ForgeGroup {
                NavigationLink(value: ForgeRoute.jetLag) {
                    ForgeRow(systemImage: "airplane", tint: ForgeColor.rest, title: AppPages.title(.jetLag),
                             subtitle: String(localized: "Light and sleep times for a trip"))
                }
                ForgeRowDivider(inset: 56)
                NavigationLink(value: ForgeRoute.settings(.sleep)) {
                    ForgeRow(systemImage: "gearshape", tint: ForgeColor.secondary, title: String(localized: "Sleep settings"),
                             subtitle: ForgeSettingsPage.sleep.subtitle)
                }
            }
            .buttonStyle(LiquidPressStyle())
        }
    }
}

/// The alarm on Sleep's Tonight page: the time, whether the strap has it, and the switch. The row beneath changes it.
private struct ForgeTonightAlarmCard: View {
    @Environment(\.dashboardAppModel) private var appModel
    @EnvironmentObject private var behavior: BehaviorStore
    @EnvironmentObject private var repo: Repository

    var body: some View {
        ForgeGroup {
            HStack(spacing: 14) {
                Image(systemName: "alarm")
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(ForgeColor.rest)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                ForgeComingNightAlarm { alarmText in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: behavior.smartAlarmEnabled ? alarmText : NextStrapAlarm.Style.app.format(usualWake))
                            .font(ForgeFont.figure(38))
                            .foregroundStyle(behavior.smartAlarmEnabled ? ForgeColor.text : ForgeColor.tertiary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        if repo.activeDeviceIsAppleWatch {
                            Text(behavior.smartAlarmEnabled ? "On your Apple Watch" : "Off")
                                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        } else {
                            ForgeComingNightAlarmStatus(now: Date())
                        }
                    }
                }
                Spacer(minLength: 8)
                Toggle("Alarm", isOn: Binding(get: { behavior.smartAlarmEnabled }, set: { on in
                    guard let appModel else { return }
                    SmartAlarmView.setAlarm(on, model: appModel, watchActive: repo.activeDeviceIsAppleWatch)
                    appModel.applySmartAlarm()
                }))
                .labelsHidden()
                .tint(ForgeColor.rest)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            ForgeRowDivider(inset: 56)
            NavigationLink(value: MoreDestination.alarms) {
                ForgeRow(systemImage: "slider.horizontal.3", tint: ForgeColor.rest, title: AppPages.title(.alarms),
                         subtitle: String(localized: "Time, days, sound, light sleep test"))
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    /// The time the alarm would use when switched on.
    private var usualWake: Date {
        Calendar.current.date(bySettingHour: behavior.smartAlarmMinutes / 60, minute: behavior.smartAlarmMinutes % 60,
                              second: 0, of: Date()) ?? Date()
    }
}

/// Honest alarm truth line for the Tonight card (5.3, T2-A1):
/// "On your strap", "Not on the strap yet", "Not tonight, next Wed 06:00", or "Off".
/// Resolves through `AlarmReadback.strapTruth` without observing `LiveState` as a whole.
private struct ForgeComingNightAlarmStatus: View {
    @Environment(\.dashboardAppModel) private var appModel
    @EnvironmentObject private var behavior: BehaviorStore
    @AppStorage("alarm.rejectStreak") private var alarmRejectStreak = 0
    @AppStorage("alarm.lastArmSentEpoch") private var alarmLastArmSentEpoch = 0
    @AppStorage("alarm.lastArmAt") private var alarmLastArmAt = 0.0
    @AppStorage("alarm.lastArmDeviceId") private var alarmLastArmDeviceId = ""
    @AppStorage("alarm.lastReportedEpoch") private var alarmLastReportedEpoch = 0
    @AppStorage("alarm.lastReportedAt") private var alarmLastReportedAt = 0.0
    @AppStorage("alarm.lastReportedNoneAt") private var alarmLastReportedNoneAt = 0.0
    @AppStorage("alarm.lastReportedDeviceId") private var alarmLastReportedDeviceId = ""
    let now: Date

    private var truth: (symbol: String, text: String, tint: Color) {
        let willArm = NextStrapAlarm.willArm(whoop5Detected: appModel?.whoop5Detected ?? false)
        let expected = NextStrapAlarm.resolve(
            enabled: behavior.smartAlarmEnabled,
            willArm: willArm,
            minutes: behavior.smartAlarmMinutes,
            weekdays: behavior.smartAlarmWeekdays,
            overrides: WindDownNudge.perDayWakeOverrides,
            followsPhone: behavior.smartAlarmFollowsPhone,
            phoneAlarmEpoch: behavior.phoneAlarmEpoch,
            from: now
        ).fire
        switch AlarmReadback.strapTruth(
            enabled: behavior.smartAlarmEnabled,
            willArm: willArm,
            expected: expected,
            sentEpoch: alarmLastArmSentEpoch,
            sentAt: alarmLastArmAt,
            sentDeviceId: alarmLastArmDeviceId,
            reportedEpoch: alarmLastReportedEpoch,
            reportedAt: alarmLastReportedAt,
            noneAt: alarmLastReportedNoneAt,
            reportedDeviceId: alarmLastReportedDeviceId,
            deviceId: appModel?.ble.deviceId ?? "",
            rejectStreak: alarmRejectStreak,
            now: now
        ) {
        case .off:
            return ("bell.slash", String(localized: "Off"), ForgeColor.secondary)
        case .notTonight(let next):
            let label = NextStrapAlarm.Style.app.format(next, skeleton: "EEE", calendar: Calendar.current)
            return ("calendar", String(localized: "Not tonight, next \(label)"), ForgeColor.secondary)
        case .onStrap:
            return ("checkmark.circle.fill", String(localized: "On your strap"), ForgeColor.chargeInk)
        case .notOnStrapYet:
            return ("exclamationmark.circle.fill", String(localized: "Not on the strap yet"), ForgeColor.effortInk)
        }
    }

    var body: some View {
        let t = truth
        HStack(spacing: 8) {
            Image(systemName: t.symbol)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(t.tint)
                .accessibilityHidden(true)
            Text(verbatim: t.text)
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(t.tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Resolves the coming night's alarm text through `NextStrapAlarm` without observing `AppModel` at 1 Hz.
/// An alarm set for a later night reads "Not tonight", never "Off".
struct ForgeComingNightAlarm<Content: View>: View {
    @Environment(\.dashboardAppModel) private var appModel
    @EnvironmentObject private var behavior: BehaviorStore
    @ViewBuilder let content: (_ alarmText: String) -> Content

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            let nextFire = NextStrapAlarm.date(
                enabled: behavior.smartAlarmEnabled,
                willArm: NextStrapAlarm.willArm(whoop5Detected: appModel?.whoop5Detected ?? false),
                minutes: behavior.smartAlarmMinutes,
                weekdays: behavior.smartAlarmWeekdays,
                overrides: WindDownNudge.perDayWakeOverrides,
                followsPhone: behavior.smartAlarmFollowsPhone,
                phoneAlarmEpoch: behavior.phoneAlarmEpoch,
                from: tick.date
            )
            let alarmText: String = {
                guard behavior.smartAlarmEnabled else { return String(localized: "Off") }
                guard let nextFire else { return "–" }
                let cal = Calendar.current
                let wakeDay = cal.date(byAdding: .day, value: cal.component(.hour, from: tick.date) < 4 ? 0 : 1,
                                       to: cal.startOfDay(for: tick.date)) ?? tick.date
                if let noon = cal.date(byAdding: .hour, value: 12, to: wakeDay), nextFire < noon {
                    return NextStrapAlarm.Style.app.format(nextFire)
                }
                return String(localized: "Not tonight")
            }()
            content(alarmText)
        }
    }

    static func comingNightFire(
        enabled: Bool,
        willArm: Bool,
        minutes: Int,
        weekdays: Set<Int>,
        overrides: [Int: Int],
        followsPhone: Bool,
        phoneAlarmEpoch: Int?,
        from now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard let fire = NextStrapAlarm.date(
            enabled: enabled,
            willArm: willArm,
            minutes: minutes,
            weekdays: weekdays,
            overrides: overrides,
            followsPhone: followsPhone,
            phoneAlarmEpoch: phoneAlarmEpoch,
            from: now
        ) else { return nil }
        // Past midnight the coming morning is today's, as for someone still awake at 1 am.
        let wakeDay = calendar.date(byAdding: .day, value: calendar.component(.hour, from: now) < 4 ? 0 : 1,
                                    to: calendar.startOfDay(for: now)) ?? now
        guard let noon = calendar.date(byAdding: .hour, value: 12, to: wakeDay) else { return nil }
        return fire < noon ? fire : nil
    }
}

/// The body clock on its own: the app model it reads publishes the pulse every second, which redraws this card
/// and not the page around it (the reason `BodyClockDialSection` gives).
private struct ForgeBodyClockCard: View {
    @EnvironmentObject private var appModel: AppModel
    let actualBedHour: Double
    let actualWakeHour: Double

    var body: some View {
        if let phase = appModel.circadianPhase, phase.confidence != .unreadable {
            let clock = BodyClockDialCard(estimate: phase, actualBedHour: actualBedHour, actualWakeHour: actualWakeHour,
                                          bare: true)
            if clock.drawsDial { clock.forgeCard(radius: ForgeRadius.card, padding: 16) }
        }
    }
}

/// One body signal of the night for the "This night" grid.
struct NightSignal: Identifiable {
    let label: String
    let value: String?
    let unit: String
    let symbol: String
    /// Oldest first; the last entry is the night on screen.
    let series: [Double?]
    var id: String { label }
}

/// A night's figure large, with the nights before it as small bars: the one on screen drawn full, the
/// others faint, a missing night a dot on the baseline. The bars rise once when the tile appears.
struct ForgeNightSignalTile: View {
    let signal: NightSignal
    let highlightLast: Bool
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let present = signal.series.compactMap { $0 }
        let lo = present.min() ?? 0, hi = present.max() ?? 1
        let span = max(hi - lo, 0.0001)
        VStack(alignment: .leading, spacing: 8) {
            Label(signal.label, systemImage: signal.symbol)
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                .labelStyle(.titleAndIcon).lineLimit(2).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(signal.value ?? "–").font(ForgeFont.figure(26)).foregroundStyle(ForgeColor.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if signal.value != nil, !signal.unit.isEmpty {
                    Text(signal.unit).font(.system(.footnote, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                }
            }
            if present.count > 1 {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(signal.series.enumerated()), id: \.offset) { i, v in
                        let isLast = highlightLast && i == signal.series.count - 1
                        if let v {
                            // Scaled within the fortnight, with a floor so the lowest night still shows.
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(ForgeColor.rest.opacity(isLast ? 1 : 0.35))
                                .frame(height: (6 + 22 * (v - lo) / span) * (grown ? 1 : 0.15))
                                .frame(maxWidth: .infinity)
                        } else {
                            Circle().fill(ForgeColor.separator).frame(width: 3, height: 3).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: 28, alignment: .bottom)
                .accessibilityHidden(true)
            } else {
                Color.clear.frame(height: 28)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(signal.label))
        .accessibilityValue(Text(verbatim: spokenValue(present: present)))
        .revealWhenVisible {
            if reduceMotion { grown = true; return }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.88).delay(0.05)) { grown = true }
        }
    }

    /// The figure and, for VoiceOver, what the bars under it draw: how many nights and where this one sits among
    /// them, since the bars themselves are hidden.
    private func spokenValue(present: [Double]) -> String {
        let figure = [signal.value ?? "–", signal.unit].filter { !$0.isEmpty }.joined(separator: " ")
        guard highlightLast, present.count > 1, let last = signal.series.last ?? nil,
              let lo = present.min(), let hi = present.max(), hi > lo else { return figure }
        let place = last >= hi ? String(localized: "the highest of the last \(present.count) nights")
            : last <= lo ? String(localized: "the lowest of the last \(present.count) nights")
            : String(localized: "within the last \(present.count) nights")
        return figure + ", " + place
    }
}

/// The body clock on the Sleep page, a view of its own because it shows a value the model publishes: only this card
/// follows the model, not the page around it.
private struct ForgeSleepBodyClock: View {
    let night: Night
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        if let phase = appModel.circadianPhase, phase.confidence != .unreadable {
            let clock = BodyClockDialCard(estimate: phase,
                                          actualBedHour: SleepView.localClockHour(night.session.effectiveStartTs),
                                          actualWakeHour: SleepView.localClockHour(night.session.endTs), bare: true)
            if clock.drawsDial { clock.forgeCard(radius: ForgeRadius.card, padding: 16) }
        }
    }
}

/// Local arrange board scoped to the Last night page's sections, so `tonight`/`history` cannot keep the
/// board open after hiding every Last night card (Plan 5.9).
private struct SleepArrangeBoard: View {
    @ObservedObject var store: ForgePageLayoutStore
    let allowed: [String]
    var tint: Color = ForgeColor.rest

    private var visible: [String] {
        store.layout.visible.filter { allowed.contains($0) }
    }

    private var hidden: [String] {
        store.layout.hiddenInOrder.filter { allowed.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.rowSpacing) {
            HStack {
                Text("Arrange page").font(.headline).foregroundStyle(ForgeColor.text)
                Spacer()
                Button(String(localized: "Reset")) {
                    store.update { layout in
                        let defaults = PageSectionLayout.standard(store.page)
                        for id in allowed {
                            layout.setHidden(id, false)
                        }
                        let targetOrder = defaults.order.filter { allowed.contains($0) }
                        for (idx, target) in targetOrder.enumerated() {
                            let current = layout.order.filter { allowed.contains($0) }
                            if idx < current.count, current[idx] != target {
                                layout.move(target, onto: current[idx])
                            }
                        }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(ForgeColor.secondary)
                .padding(.trailing, NoopMetrics.space2)
                Button(String(localized: "Done")) { store.finish() }
                    .buttonStyle(.plain).font(.system(.body, weight: .semibold)).foregroundStyle(tint)
            }
            ForEach(Array(visible.enumerated()), id: \.element) { index, id in
                row(id, isHidden: false, canMoveUp: index > 0, canMoveDown: index < visible.count - 1,
                    canHide: visible.count > 1)
            }
            if !hidden.isEmpty {
                Text("Hidden").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                    .padding(.top, NoopMetrics.space2)
                ForEach(hidden, id: \.self) { id in
                    row(id, isHidden: true, canMoveUp: false, canMoveDown: false, canHide: false)
                }
            }
        }
        .onDisappear { if store.arranging { store.finish() } }
    }

    private func row(_ id: String, isHidden: Bool, canMoveUp: Bool, canMoveDown: Bool, canHide: Bool) -> some View {
        let section = ForgePageSection.of(store.page, id)
        return HStack(spacing: NoopMetrics.space3) {
            Button {
                guard isHidden || canHide else { return }
                withAnimation(.snappy) { store.update { $0.setHidden(id, !isHidden) } }
            } label: {
                Image(systemName: isHidden ? "plus.circle.fill" : "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(isHidden ? tint : (canHide ? ForgeColor.destructive : ForgeColor.tertiary))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!isHidden && !canHide)
            .accessibilityLabel(Text(isHidden ? String(localized: "Show") : String(localized: "Hide")))
            Image(systemName: section.symbol).frame(width: 24)
                .foregroundStyle(isHidden ? ForgeColor.tertiary : tint)
                .accessibilityHidden(true)
            Text(section.title).font(.system(.body, weight: .semibold))
                .foregroundStyle(isHidden ? ForgeColor.secondary : ForgeColor.text)
            Spacer()
            if !isHidden {
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.snappy) {
                            let shown = visible
                            guard let i = shown.firstIndex(of: id), i > 0 else { return }
                            store.update { $0.move(id, onto: shown[i - 1]) }
                        }
                    } label: {
                        Image(systemName: "chevron.up").frame(width: 32, height: 32)
                    }
                    .disabled(!canMoveUp)
                    .accessibilityLabel(Text("Move earlier"))
                    Button {
                        withAnimation(.snappy) {
                            let shown = visible
                            guard let i = shown.firstIndex(of: id), i + 1 < shown.count else { return }
                            store.update { $0.move(id, onto: shown[i + 1]) }
                        }
                    } label: {
                        Image(systemName: "chevron.down").frame(width: 32, height: 32)
                    }
                    .disabled(!canMoveDown)
                    .accessibilityLabel(Text("Move later"))
                }
                .buttonStyle(.plain)
                .foregroundStyle(ForgeColor.secondary)
            }
        }
        .padding(.vertical, NoopMetrics.space2)
        .padding(.horizontal, NoopMetrics.rowSpacing)
        .forgeCard(padding: 4)
        .contentShape(Rectangle())
    }
}
/// Sleep's own settings: how much sleep the scores ask for, and whether naps are looked for.
struct ForgeSleepSettingsView: View {
    @AppStorage(NapReviewPrefs.enabledKey) private var napCheck = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForgeGroup {
                    ForgeRow(systemImage: "clock", tint: ForgeColor.rest, title: String(localized: "Sleep need"),
                             subtitle: WindDownNudge.hasLearnedSleepNeed ? String(localized: "Learned from your nights")
                                : String(localized: "A usual value until Rhova has learned yours"),
                             value: ForgeSleepView.durationText(Double(WindDownNudge.sleepNeedMinutes)), showsChevron: false)
                    ForgeRowDivider(inset: 56)
                    HStack(spacing: 12) {
                        ForgeRow(systemImage: "zzz", tint: ForgeColor.rest, title: String(localized: "Look for naps after a sync"),
                                 subtitle: String(localized: "A found nap asks on Today"), showsChevron: false)
                        Toggle("Look for naps after a sync", isOn: $napCheck)
                            .labelsHidden().tint(ForgeColor.rest)
                            .padding(.trailing, 16)
                            .onChange(of: napCheck) { _, on in
                                if on { NapReviewPrefs.setHighWater(Int(Date().timeIntervalSince1970)) }
                            }
                    }
                }
            }
            .padding(16)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .settingsHeader("Sleep settings")
    }
}
#endif
