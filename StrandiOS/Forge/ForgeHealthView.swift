#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// The redesign's Health tab (reordered 2026-12-05): the vitals against the wearer's own range first, then the
/// cycle when it is on, the long view (AgeLess, the week as rings into Trends, the weekly report) and the three
/// areas that have no tab of their own (heart, body, mind).
///
/// The vitals come from the shared vitals snapshot (`ForgeVitalsReadout`, built on `BodyVitalSigns.readings`,
/// the resolver the shipped Health screen draws its tiles from), the same one Today's tiles and the heart page's
/// bands read, so no two screens can disagree on a value, its night or whether it is in range.
struct ForgeHealthView: View {
    let onProfile: () -> Void
    var onAsk: (String) -> Void = { _ in }
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeEnabled = false

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    /// Not read here: they redraw the tab when the wearer changes units, which re-keys the vitals snapshot.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    private var healthspanEnabled: Bool { HealthspanFeature.isEnabled }
    @State private var healthspan: HealthspanWeek?
    /// Whether the week above has been looked up, so "not yet" is never shown for "still reading".
    @State private var healthspanRead = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var restByDay: [String: Double] = [:]
    /// The vitals every Forge screen shows, resolved once per refresh and day (`ForgeVitalsReadout`).
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    /// Whether an update is recalculating stored analysis: the head then says so instead of "No readings yet".
    @EnvironmentObject private var engine: IntelligenceEngine
    @ObservedObject private var tileStore = ForgeVitalTileStore.shared
    @AppStorage(ForgeVitalTileStore.columnsKey) private var tileColumnsRaw = 2
    @State private var editingTiles = false
    @ObservedObject private var layoutStore = ForgePageLayoutStore.health
    @State private var tilePick: ForgeVitalTilePick?
    /// Every vital the shared snapshot knows, empty ones included: a chosen tile shows "–" rather than vanishing.
    private var allReadings: [BodyVitalReading] { vitals.snapshot?.readings ?? [] }

    /// What the snapshot is keyed on: the data refresh, the logical day and the reader's units.
    private var vitalsKey: ForgeVitalsReadout.Key { vitals.key(repo: repo, now: Date()) }

    private static func ordered(_ all: [BodyVitalReading]) -> [BodyVitalReading] {
        all
            // The raw optical reading is an experimental instrument; an empty one is noise on this tab.
            .filter { !($0.key == "spo2raw" && $0.value == nil) }
            // The prototype's order: HRV, resting heart rate, blood oxygen, breathing, then the rest.
            .sorted { Self.order($0.key) < Self.order($1.key) }
    }

    private func vitalTile(_ r: BodyVitalReading, compact: Bool = false) -> some View {
        // A value that is not from last night names its night beside the name, quietly: "HRV · from 3 Dec". The
        // same line Today's tile prints, from the same snapshot and day.
        let name = compact ? r.label : Self.plainLabel(r)
        // A blank tile names its last figure and night ("Last 55 ms · 28 Nov") rather than only a dash; with no
        // stored figure it stays quiet, since the head above already names the last reading.
        let line = (r.value == nil && r.lastKnownText == nil) ? nil : vitals.snapshot.flatMap { s in
            ForgeVitalsReadout.recencyLine(s.recency(r.key), todayKey: s.todayKey, lastKnown: r.lastKnownText)
        }
        return NavigationLink(value: TabRoute.metric(BodyVitalSigns.catalogKey(for: r.key))) {
            // Three to a row leave no room for the state words; the hero above still names what is out.
            ForgeMetricTile(label: name, value: r.value.map(r.format), unit: r.unit,
                            trend: r.sparkline, tint: r.metricColor,
                            badge: compact ? nil : badge(r), minHeight: compact ? 96 : 132, note: line)
        }
        .buttonStyle(LiquidPressStyle())
    }

    private static func order(_ key: String) -> Int {
        ["hrv", "rhr", "spo2", "resp", "skin", "spo2raw"].firstIndex(of: key) ?? 99
    }

    var body: some View {
        let all = allReadings
        let readings = Self.ordered(all)
        let scored = readings.filter { $0.banding.band != .noData && $0.key != "spo2raw" }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForgeLargeHeader(title: "Health", onProfile: onProfile) {
                        ForgeCoachButton(page: .health, day: Repository.logicalDayKey(Date()))
                        ForgeSearchButton()
                    }
                    .id("forge-health-top")
                    // Everything on the page follows the vitals, so it waits for them and arrives in one piece.
                    LoadingFade(loaded: vitals.snapshot != nil && repo.loaded) {
                        PageLoading(what: "Reading your vitals…", title: "Your vitals",
                                    symbol: "heart.fill", minHeight: 560)
                    } content: {
                        VStack(alignment: .leading, spacing: 14) {
                            // The sections in the wearer's order, arranged by holding one (package 9). The vitals' tiles keep
                            // their own hold, which edits the tiles; the vitals' head arranges the page.
                            if layoutStore.arranging {
                                ForgeArrangeBoard(store: layoutStore)
                            } else {
                                let sections = layoutStore.layout.visible
                                if !sections.contains("vitals") { ForgeLiveReadingsRow() }
                                ForEach(sections, id: \.self) { section in
                                    healthSection(section, readings: readings, scored: scored, all: all)
                                }
                                ForgeArrangeFoot(store: layoutStore)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 6)
                .padding(.bottom, 130)
            }
            .scrollIndicators(.hidden)
            .forgeDemoScrollAnchor()
            .onChange(of: scrollToTopSignal) { _, _ in
                withAnimation(.smooth) { proxy.scrollTo("forge-health-top", anchor: .top) }
            }
        }
        .background(ForgeBackground(tab: .health))
        .overlay { ForgeStatusBarScrim(tab: .health) }
        .refreshable { await ForgeConnectedRefresh.shared.pull(); await repo.refresh() }
        .overlay(alignment: .top) { ForgeRefreshStrips() }
        .sheet(item: $tilePick) { pick in tilePicker(pick) }
        .task(id: repo.days.count) { await load() }
        .task(id: vitalsKey) { await vitals.resolve(repo: repo) }
        .task(id: "\(repo.refreshSeq)|\(healthspanEnabled)") {
            guard healthspanEnabled, let sex = HealthspanEngine.Sex(profileValue: profile.sex) else {
                healthspan = nil
                healthspanRead = true
                return
            }
            let week = await HealthspanSnapshot.latestWeek(repo: repo, age: profile.exactAge, sex: sex)
            guard !Task.isCancelled else { return }
            healthspan = week
            healthspanRead = true
        }
    }

    /// One arrangeable section of the page, by the name `PageSectionLayout` stores.
    @ViewBuilder private func healthSection(_ section: String, readings: [BodyVitalReading], scored: [BodyVitalReading],
                                            all: [BodyVitalReading]) -> some View {
        switch section {
        case "vitals":
            // One head for the vitals (owner, 2026-12-05): how many sit in the wearer's range, and the tiles straight
            // under it. The chip list that named each vital a second time is gone, as is "last night": the tiles
            // carry their own state, and the night itself lives on Sleep.
            VStack(alignment: .leading, spacing: 14) {
                vitalsHead.forgeArrangeHold(layoutStore)
                if let off = scored.first(where: { $0.banding.band == .outOfRange }) {
                    offRangeCard(off).forgeArrangeHold(layoutStore).softCardTransition()
                }
                ForgeLiveReadingsRow()
                vitalTiles(readings, all: all)
            }
            .animation(NoopMotion.gated(NoopMotion.card, reduced: reduceMotion),
                       value: scored.first(where: { $0.banding.band == .outOfRange })?.key)
        case "cycle":
            // The cycle at a glance, only while cycle tracking is on.
            ForgeCycleSummaryCard().forgeArrangeHold(layoutStore)
        case "longTerm":
            // Where the body stands over months: AgeLess when it is on, then the last week as rings (the way into
            // Trends), then the read-backs.
            VStack(alignment: .leading, spacing: 14) {
                ForgeSectionTitle(title: "Long term")
                if healthspanEnabled {
                    // Its own read may take longer; until it is in, the card's place is kept, not its "first nights".
                    LoadingFade(loaded: healthspanRead) {
                        PageLoading(what: "Reading your AgeLess age…", title: "AgeLess", symbol: "hourglass", minHeight: 190)
                    } content: {
                        ForgeAgeLessHero(week: healthspan)
                    }
                }
                weekInRings
                longTermLinks
            }
            .forgeArrangeHold(layoutStore)
        case "areas":
            // The three areas that have no tab of their own. Fitness, Sleep and the old "More" tile are gone:
            // Training and Sleep are tabs, and Explore and Compare live on the profile page.
            VStack(alignment: .leading, spacing: 14) {
                ForgeSectionTitle(title: "Areas")
                HStack(alignment: .top, spacing: 10) {
                    ForEach([ForgeFocusArea.vitals, .body, .mind]) { area in
                        NavigationLink(value: ForgeRoute.focus(area)) { ForgeAreaTile(area: area) }
                            .buttonStyle(LiquidPressStyle())
                    }
                }
            }
            .forgeArrangeHold(layoutStore)
        default:
            EmptyView()
        }
    }

    /// The section title and its compact summary, worded by the same resolver as the Heart page.
    private var vitalsHead: some View {
        let head = ForgeVitalsReadout.head(vitals.snapshot, recalculating: ForgeVitalsReadout.isRecalculating(engine))
        return VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text("Your vitals").font(.headline).foregroundStyle(ForgeColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(head.title)
                .font(.subheadline).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = head.detail {
                Text(detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NoopMetrics.space1)
    }

    /// The last seven days' Charge, Effort and Rest as small stacked rings under the name of the page they open:
    /// the week is the near end of Trends, so the card is its door rather than a second list row beside it.
    private var weekInRings: some View {
        let days = Array(repo.days.suffix(7))
        return NavigationLink(value: TabRoute.trends) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: NoopMetrics.space3) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ForgeColor.charge)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Trends").font(.system(.headline)).foregroundStyle(ForgeColor.text)
                        Text("Charge, Effort and Rest over months").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: NoopMetrics.space2)
                    Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.tertiary)
                }
                if !days.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Last 7 days").font(.system(.caption, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                        HStack(spacing: 0) {
                            ForEach(days, id: \.day) { d in
                                VStack(spacing: 4) {
                                    ForgeMiniRings(charge: d.recovery, effort: d.strain, rest: restByDay[d.day])
                                        .frame(width: 34, height: 34)
                                    Text(Self.weekday(d.day)).font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(12)
                    .background(ForgeCardSurface(radius: ForgeRadius.inner))
                }
            }
            // No wash: AgeLess right above already carries the green, and two green cards ran together.
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
    }

    /// The read-backs of the long view: the weekly report, and Daily rhythm while it is switched on in the Lab.
    /// Two sit side by side; one alone takes the row as a wide card.
    @ViewBuilder private var longTermLinks: some View {
        let report = ForgeLongTermTile(route: ForgeRoute.weeklyReport, symbol: "calendar", tint: ForgeColor.accent,
                                       title: String(localized: "Weekly report"), subtitle: String(localized: "Your week read back"),
                                       wide: !rhythmAgeEnabled)
        if rhythmAgeEnabled {
            HStack(alignment: .top, spacing: 10) {
                report
                ForgeLongTermTile(route: MoreDestination.rhythmAge, symbol: "sun.and.horizon", tint: ForgeColor.food,
                                  title: String(localized: "Daily rhythm"),
                                  subtitle: String(localized: "Your rhythm age from movement over the day"))
            }
        } else {
            report
        }
    }

    private static let dayKeyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func weekday(_ key: String) -> String {
        guard let date = dayKeyParser.date(from: key) else { return "" }
        return date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale))
    }

    /// The first vital outside the range, using the same comparison as the Heart page.
    private func offRangeCard(_ r: BodyVitalReading) -> some View {
        let snapshot = vitals.snapshot
        let recency = snapshot?.recency(r.key)
        let date = snapshot.flatMap {
            ForgeVitalsReadout.recencyLine($0.recency(r.key), todayKey: $0.todayKey)
        }
        return VStack(alignment: .leading, spacing: 10) {
            ForgeVitalBandRow(reading: r, band: snapshot?.bands[r.key],
                              recencyLine: date ?? (recency == .lastNight ? String(localized: "Last night") : nil),
                              isAlert: true)
            if coachFeatureEnabled {
                FlowRows(spacing: 8) {
                    ForgeChip(title: String(localized: "What's causing it?")) {
                        onAsk(String(localized: "My \(r.label) was outside my usual range last night. What could be causing it?"))
                    }
                    ForgeChip(title: String(localized: "Should I rest?")) {
                        onAsk(String(localized: "My \(r.label) was outside my usual range last night. Should I rest or train lighter today?"))
                    }
                }
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    /// The strap's blood-oxygen figure is an estimate, not a calibrated reading, and the tile says so.
    private func badge(_ r: BodyVitalReading) -> (text: String, tone: ForgeBadge.Tone) {
        if Self.isEstimate(r) { return (String(localized: "Estimated"), .neutral) }
        return (r.stateText, badgeTone(r))
    }

    /// A blood-oxygen value NOOP resolved itself is the strap's estimate: a calibrated one only arrives by import.
    static func isEstimate(_ r: BodyVitalReading) -> Bool {
        r.key == "spo2" && r.value != nil && r.source == .noopComputed
    }

    private func badgeTone(_ r: BodyVitalReading) -> ForgeBadge.Tone {
        switch r.banding.band {
        case .inRange: return .good
        case .outOfRange: return .attention
        case .noData: return .neutral
        }
    }

    private func load() async {
        let rest = await repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource, days: 14)
        restByDay = Dictionary(rest.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
    }
}

extension ForgeHealthView {
    /// The vitals in whole words on this tab ("Resting heart rate", not "Resting HR"): the shared labels are
    /// abbreviated for the denser shipped screens.
    static func plainLabel(_ r: BodyVitalReading) -> String {
        switch r.key {
        case "rhr": return String(localized: "Resting heart rate")
        case "resp": return String(localized: "Breathing rate")
        case "spo2", "spo2raw": return String(localized: "Blood oxygen")
        case "skin": return String(localized: "Skin temperature")
        default: return r.label
        }
    }
}
#endif

#if os(iOS)
extension ForgeHealthView {
    private var tileColumns: Int { KeyMetricPrefs.columns(tileColumnsRaw) }

    /// The tiles before the wearer chose any: the night's vitals in the prototype's order.
    private func defaultTiles(_ readings: [BodyVitalReading]) -> [ForgeVitalTile] {
        readings.compactMap { ForgeVitalTile(rawValue: $0.key) }
    }

    /// The tiles on show: AgeLess only while AgeLess is switched on.
    private func shownTiles(_ readings: [BodyVitalReading]) -> [ForgeVitalTile] {
        tileStore.tiles(default: defaultTiles(readings)).filter { $0 != .ageless || healthspanEnabled }
    }

    private func offeredTiles() -> [ForgeVitalTile] {
        ForgeVitalTile.allCases.filter { $0 != .ageless || healthspanEnabled }
    }

    func tileTitle(_ t: ForgeVitalTile, all: [BodyVitalReading]) -> String {
        if let r = all.first(where: { $0.key == t.rawValue }) {
            return t == .spo2raw ? r.label : Self.plainLabel(r)
        }
        switch t {
        case .ageless: return "AgeLess"
        case .vo2max: return String(localized: "VO₂ Max")
        case .weight: return String(localized: "Weight")
        case .stress: return String(localized: "Stress")
        case .steps: return String(localized: "Steps")
        default: return t.rawValue
        }
    }

    /// Rows of two or three; a short last row stretches its tiles instead of leaving a hole.
    @ViewBuilder func vitalTiles(_ readings: [BodyVitalReading], all: [BodyVitalReading]) -> some View {
        let tiles = shownTiles(readings)
        let current = tileStore.tiles(default: defaultTiles(readings))
        let rows = stride(from: 0, to: tiles.count, by: tileColumns).map { Array(tiles[$0..<min($0 + tileColumns, tiles.count)]) }
        VStack(alignment: .leading, spacing: 10) {
            if editingTiles {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Edit Vitals").font(.system(.headline)).foregroundStyle(ForgeColor.text)
                        Spacer()
                        Button { withAnimation(.snappy) { editingTiles = false } } label: {
                            Text("Done").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.onAccent)
                                .padding(.horizontal, 16).frame(minHeight: 36)
                                .background(Capsule().fill(ForgeColor.accent))
                        }
                        .buttonStyle(.plain)
                    }
                    Text("Tap a tile to swap it, drag to reorder. Up to nine tiles.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tiles per row").font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                        Picker("Tiles per row", selection: Binding(get: { tileColumns }, set: { tileColumnsRaw = $0 })) {
                            ForEach(KeyMetricPrefs.columnChoices, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
                .padding(14)
                .background(ForgeCardSurface(radius: 22))
            }
            ForEach(rows, id: \.first!.id) { row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(row) { t in tileCell(t, all: all, current: current) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if editingTiles && current.count < ForgeVitalTileStore.maxTiles {
                Button { tilePick = .add } label: {
                    Label("Add a tile", systemImage: "plus.circle.fill")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(ForgeCardSurface(radius: 22))
                }
                .buttonStyle(.plain)
            }
            if !editingTiles {
                Button { withAnimation(.snappy) { editingTiles = true } } label: {
                    Text(tiles.isEmpty ? String(localized: "Edit Vitals") : String(localized: "Hold a tile to edit the grid"))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .frame(maxWidth: .infinity, minHeight: NoopMetrics.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Edit Vitals"))
            }
        }
        .sensoryFeedback(.impact, trigger: editingTiles)
    }

    @ViewBuilder private func tileContent(_ t: ForgeVitalTile, all: [BodyVitalReading]) -> some View {
        let compact = tileColumns > 2
        if t.isVital {
            if let r = all.first(where: { $0.key == t.rawValue }) {
                vitalTile(r, compact: compact)
            } else {
                ForgeMetricTile(label: tileTitle(t, all: all), value: nil, unit: "", minHeight: compact ? 96 : 132)
            }
        } else if t == .ageless {
            NavigationLink(value: ForgeRoute.ageless) {
                ForgeMetricTile(label: "AgeLess",
                                value: healthspan.map { HealthspanSection.years($0.result.healthspanAge) },
                                unit: String(localized: "years"),
                                tint: ForgeColor.accent,
                                badge: compact ? nil : healthspan.map {
                                    let younger = $0.result.healthspanAge <= $0.result.chronologicalAge
                                    return (String(localized: "Age \(HealthspanSection.years($0.result.chronologicalAge))"),
                                            younger ? .good : .attention)
                                },
                                minHeight: compact ? 96 : 132)
            }
            .buttonStyle(LiquidPressStyle())
        } else if let m = t.measure {
            ForgeHealthMeasureTile(key: m.key, source: m.source, label: tileTitle(t, all: all), compact: compact)
        }
    }

    @ViewBuilder private func tileCell(_ t: ForgeVitalTile, all: [BodyVitalReading], current: [ForgeVitalTile]) -> some View {
        let content = tileContent(t, all: all).frame(maxWidth: .infinity)
        if editingTiles {
            content
                .allowsHitTesting(false)
                .overlay {
                    // The whole tile swaps it; the badge in the corner removes it.
                    Color.clear.contentShape(Rectangle()).onTapGesture { tilePick = .replace(t) }
                }
                .overlay(alignment: .topLeading) {
                    Button {
                        withAnimation(.snappy) { tileStore.set(current.filter { $0 != t }) }
                    } label: {
                        Image(systemName: "minus.circle.fill").font(.title2)
                            .symbolRenderingMode(.palette).foregroundStyle(.white, ForgeColor.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -14, y: -14)
                    .accessibilityLabel(Text("Remove tile"))
                }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: Text("Swap")) { tilePick = .replace(t) }
                .accessibilityAction(named: Text("Move earlier")) { shiftTile(t, by: -1, current: current) }
                .accessibilityAction(named: Text("Move later")) { shiftTile(t, by: 1, current: current) }
                .draggable(t.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first, let moved = ForgeVitalTile(rawValue: raw), moved != t else { return false }
                    var list = current.filter { $0 != moved }
                    list.insert(moved, at: list.firstIndex(of: t) ?? list.count)
                    withAnimation(.snappy) { tileStore.set(list) }
                    return true
                }
        } else {
            // Held, a tile starts the editor, as on Today; a plain tap still opens its page.
            content
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    withAnimation(.snappy) { editingTiles = true }
                })
                .accessibilityAction(named: Text("Edit Vitals")) { editingTiles = true }
        }
    }

    private func shiftTile(_ t: ForgeVitalTile, by delta: Int, current: [ForgeVitalTile]) {
        guard let from = current.firstIndex(of: t), current.indices.contains(from + delta) else { return }
        var list = current
        list.swapAt(from, from + delta)
        tileStore.set(list)
    }

    func tilePicker(_ pick: ForgeVitalTilePick) -> some View {
        let all = allReadings
        let current = tileStore.tiles(default: defaultTiles(Self.ordered(all)))
        return ForgeVitalTilePicker(pick: pick, placed: current, offered: offeredTiles(), title: { tileTitle($0, all: all) }) { chosen in
            withAnimation(.snappy) {
                switch pick {
                case .add:
                    tileStore.set(current + [chosen])
                case .replace(let old):
                    tileStore.set(current.map { $0 == old ? chosen : $0 })
                }
            }
        }
    }
}
#endif

#if os(iOS)
/// One of the three areas at the foot of the Health tab: its symbol in its colour and its name on the neutral card.
struct ForgeAreaTile: View {
    let area: ForgeFocusArea
    @ScaledMetric(relativeTo: .title2) private var markSize: CGFloat = 26

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            Image(systemName: area.symbol)
                .font(.system(size: markSize, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(area.tint)
                .frame(height: markSize + 4, alignment: .leading)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(area.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(ForgeColor.text)
                .multilineTextAlignment(.leading)
                .lineLimit(2, reservesSpace: true)
                .minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .background {
            // Neutral, the area's colour on its symbol only (calm-chrome round, 2026-12-14).
            ForgeCardSurface(radius: 22)
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(area.title))
        .accessibilityHint(Text(area.subtitle))
        .accessibilityAddTraits(.isButton)
    }
}

/// A read-back of the long view on the Health tab (weekly report, Daily rhythm): its symbol, name and one line of
/// what it holds. Beside a second one it stands as a tile; alone it takes the row with the symbol at its side.
struct ForgeLongTermTile<Route: Hashable>: View {
    /// The route in its own type: `navigationDestination(for:)` matches the value's type, so a route wrapped in
    /// `AnyHashable` found no destination and the tile did nothing when tapped (tester report 2026-12-13).
    let route: Route
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    var wide = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        NavigationLink(value: route) {
            Group {
                if wide {
                    HStack(spacing: NoopMetrics.space3) {
                        mark
                        words
                        Spacer(minLength: NoopMetrics.space2)
                        Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(ForgeColor.tertiary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        mark
                        Spacer(minLength: 0)
                        words
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
                }
            }
            .background {
                // Neutral, the colour on the symbol only (calm-chrome round, 2026-12-14).
                ForgeCardSurface(radius: 22)
            }
            .contentShape(shape)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(subtitle))
        .accessibilityAddTraits(.isButton)
    }

    private var mark: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: 28, height: 28, alignment: .leading)
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(.headline)).foregroundStyle(ForgeColor.text)
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(subtitle).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .lineLimit(2, reservesSpace: !wide)
        }
    }
}
/// "Live readings" as one slim row at the top of Health (owner 2026-12-12): it shows nothing live and streams nothing
/// itself, so opening Health never starts the strap's realtime feed. The page behind it streams as before. The live
/// pulse as a figure stays available as a Dashboard tile.
struct ForgeLiveReadingsRow: View {
    var body: some View {
        NavigationLink(value: MoreDestination.live) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ForgeColor.food)
                    .frame(width: 24, height: 30)
                    .accessibilityHidden(true)
                Text("Live readings").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(.caption, weight: .bold))
                    .foregroundStyle(ForgeColor.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The same surface as every other card on the page (it was a flat fill that read whiter than its neighbours).
            .background(ForgeCardSurface(radius: ForgeRadius.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
    }
}
#endif
