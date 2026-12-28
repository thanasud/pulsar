#if os(iOS)
import SwiftUI
import WhoopStore
import StrandDesign
import StrandAnalytics
import StrandCore

/// The redesign's Health tab (design A, 13.6.0): one card of the five nightly vitals, then one row per page
/// (heart, body, mind, and the long view). The cycle stays when it is on. The old "All in Health" list is the
/// stored `areas` section and draws nothing, because every page it named now has its own row.
///
/// The vitals come from the shared vitals snapshot (`ForgeVitalsReadout`, built on `BodyVitalSigns.readings`,
/// the resolver the shipped Health screen draws its tiles from), the same one Today's tiles and the heart page's
/// bands read, so no two screens can disagree on a value, its night or whether it is in range.
struct ForgeHealthView: View {
    let onProfile: () -> Void
    var onAsk: (String) -> Void = { _ in }
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal
    /// Not read here: they redraw the tab when the wearer changes units, which re-keys the vitals snapshot.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    private var healthspanEnabled: Bool { HealthspanFeature.isEnabled }
    @State private var healthspan: HealthspanWeek?
    /// The AgeLess week has been read once: until then its card and tile load, they do not count "first nights".
    @State private var healthspanRead = false
    /// The vitals every Forge screen shows, resolved once per refresh and day (`ForgeVitalsReadout`).
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    /// Whether an update is recalculating stored analysis: the head then says so instead of "No readings yet".
    @EnvironmentObject private var engine: IntelligenceEngine
    @ObservedObject private var tileStore = ForgeVitalTileStore.shared
    @AppStorage(ForgeVitalTileStore.columnsKey) private var tileColumnsRaw = 2
    @State private var editingTiles = false
    @ObservedObject private var layoutStore = ForgePageLayoutStore.health
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeEnabled = false
    /// Daily rhythm's door, by `RhythmAgeFeature.isShown`.
    @State private var showDailyRhythm = false
    @State private var tilePick: ForgeVitalTilePick?
    /// Every vital the shared snapshot knows, empty ones included: a chosen tile shows "–" rather than vanishing.
    private var allReadings: [BodyVitalReading] { vitals.snapshot?.readings ?? [] }

    /// What the snapshot is keyed on: the data refresh, the logical day and the reader's units.
    private var vitalsKey: ForgeVitalsReadout.Key { vitals.key(repo: repo, now: Date()) }

    /// The vitals snapshot is built from the loaded store for the current key: until then the tiles are loading,
    /// not empty (W2-7). A snapshot built before the store's first refresh holds no rows.
    private var vitalsCurrent: Bool { repo.loaded && vitals.snapshot?.key == vitalsKey }

    /// Design A: HRV, resting heart rate, breathing, blood oxygen, skin temperature.
    private static let vitalOrder = ["hrv", "rhr", "resp", "spo2", "skin"]
    /// "areas" ("All in Health") draws nothing now, so it is excluded from Arrange and cannot be the last visible section.
    private static let arrangeableSections = ["vitals", "cycle", "longTerm"]

    private static func ordered(_ all: [BodyVitalReading]) -> [BodyVitalReading] {
        all.sorted { Self.order($0.key) < Self.order($1.key) }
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
                            // One colour for the page's lines (owner, 2026-12-18), not one per vital.
                            trend: r.sparkline, tint: ForgeColor.tabTint(.health),
                            badge: compact || r.value == nil ? nil : badge(r), minHeight: compact ? 96 : 132, note: line,
                            loading: !vitalsCurrent)
        }
        .buttonStyle(LiquidPressStyle())
    }

    private static func order(_ key: String) -> Int {
        vitalOrder.firstIndex(of: key) ?? 99
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForgeLargeHeader(title: "Health", onProfile: onProfile) {
                        ForgeTabActions(tab: .health, page: .health, day: Repository.logicalDayKey(Date()))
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
                                HealthArrangeBoard(store: layoutStore, allowed: Self.arrangeableSections)
                            } else {
                                let sections = layoutStore.layout.visible.filter { Self.arrangeableSections.contains($0) }
                                ForEach(sections, id: \.self) { section in
                                    healthSection(section)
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
        .forgeShownTask(id: vitalsKey) { await vitals.resolve(repo: repo) }
        .forgeShownTask(id: "\(repo.refreshSeq)|\(rhythmAgeEnabled)") {
            showDailyRhythm = RhythmAgeFeature.isShown(repo: repo, enabled: rhythmAgeEnabled)
        }
        .forgeShownTask(id: "\(repo.reloadKey(.series, .daily, .body, .profile))|\(healthspanEnabled)") {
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
    @ViewBuilder private func healthSection(_ section: String) -> some View {
        switch section {
        case "vitals":
            // The five nightly vitals, then heart, body and mind. They travel with this section, so hiding
            // "Vitals" hides them too. "Body" and "Mind" are titles inside the section, not stored names.
            VStack(alignment: .leading, spacing: 14) {
                vitalsCard.forgeArrangeHold(layoutStore)
                ForgeHealthHomeRows()
            }
        case "cycle":
            // The cycle at a glance, only while cycle tracking is on.
            ForgeCycleSummaryCard().forgeArrangeHold(layoutStore)
        case "longTerm":
            longTermRows.forgeArrangeHold(layoutStore)
        case "areas":
            // Stored name "All in Health". Every destination it listed now has its own row above, so the
            // section stays in the arranged order and draws nothing.
            EmptyView()
        default:
            EmptyView()
        }
    }

    private struct VitalLine: Identifiable {
        let reading: BodyVitalReading
        let band: VitalReadout.UsualBand?
        var id: String { reading.key }
        /// A shown value that sits outside its band. A missing value is not "outside".
        var outside: Bool {
            guard reading.value != nil, let band else { return false }
            return !band.isInside
        }
    }

    /// All five vitals, in design order, including ones with no reading yet.
    private var vitalLines: [VitalLine] {
        guard let snapshot = vitals.snapshot else { return [] }
        return Self.vitalOrder.compactMap { key in
            guard let reading = snapshot.reading(key) else { return nil }
            return VitalLine(reading: reading, band: snapshot.bands[key])
        }
    }

    private var vitalsTitle: String {
        ForgeVitalsReadout.title(vitals.snapshot, recalculating: ForgeVitalsReadout.isRecalculating(engine))
    }

    /// "Measured last night" only when every shown figure is from last night.
    private var vitalsSubtitle: String? {
        let head = ForgeVitalsReadout.head(vitals.snapshot, recalculating: ForgeVitalsReadout.isRecalculating(engine))
        let valued = vitalLines.filter { $0.reading.value != nil }
        guard !valued.isEmpty, let snapshot = vitals.snapshot else { return head.detail }
        let lastNight = valued.allSatisfy { line in
            if case .lastNight = snapshot.recency(line.reading.key) { return true }
            return false
        }
        if lastNight { return String(localized: "Measured last night") }
        return ForgeVitalsReadout.isRecalculating(engine)
            ? String(localized: "Recalculating, so figures may still change.")
            : nil
    }

    /// One card. The title opens Your vitals. Each row opens that vital. A row outside its band goes first
    /// and keeps today's two questions. In-range rows stay one line, and their place is held even with no band.
    private var vitalsCard: some View {
        let lines = vitalLines
        let outside = lines.filter(\.outside)
        let rest = lines.filter { !$0.outside }
        return VStack(alignment: .leading, spacing: 6) {
            NavigationLink(value: ForgeRoute.vitalBands) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vitalsTitle)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let vitalsSubtitle {
                        Text(vitalsSubtitle)
                            .font(ForgeFont.caption)
                            .foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(outside) { line in outsideVital(line) }
            ForEach(rest) { line in
                NavigationLink(value: TabRoute.metric(BodyVitalSigns.catalogKey(for: line.reading.key))) {
                    compactVital(line)
                }
                .buttonStyle(.plain)
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    private func outsideVital(_ line: VitalLine) -> some View {
        let reading = line.reading
        let snapshot = vitals.snapshot
        let date = snapshot.flatMap {
            ForgeVitalsReadout.recencyLine($0.recency(reading.key), todayKey: $0.todayKey)
        }
        return VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: TabRoute.metric(BodyVitalSigns.catalogKey(for: reading.key))) {
                ForgeVitalBandRow(reading: reading, band: line.band, recencyLine: date, isAlert: true)
            }
            .buttonStyle(.plain)
            if coachFeatureEnabled {
                FlowRows(spacing: 8) {
                    ForgeChip(title: String(localized: "What's causing it?")) {
                        onAsk(String(localized: "My \(reading.label) was outside my usual range last night. What could be causing it?"))
                    }
                    ForgeChip(title: String(localized: "Should I rest?")) {
                        onAsk(String(localized: "My \(reading.label) was outside my usual range last night. Should I rest or train lighter today?"))
                    }
                }
            }
        }
    }

    /// Name, the usual band with today's dot, and the figure. A missing band keeps the row's height.
    private func compactVital(_ line: VitalLine) -> some View {
        let reading = line.reading
        return HStack(spacing: 8) {
            Text(Self.plainLabel(reading))
                .font(.subheadline)
                .foregroundStyle(ForgeColor.text)
                .frame(width: 132, alignment: .leading)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Group {
                if let band = line.band, let value = reading.value {
                    let placed = ForgeToday.place(value, low: band.low, high: band.high)
                    ForgeUsualBandTrack(position: placed.position, band: placed.band,
                                        usual: band.usualPosition(onTrack: placed.band),
                                        inside: band.isInside)
                } else {
                    Capsule().fill(ForgeColor.fill).frame(height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: reading.value.map(reading.format) ?? "–")
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                    .lineLimit(1)
                if reading.value != nil {
                    Text(verbatim: reading.unit)
                        .font(.caption)
                        .foregroundStyle(ForgeColor.secondary)
                        .lineLimit(1)
                }
            }
            // The figure keeps its whole width at large text; the track gives way.
            .fixedSize()
            .frame(minWidth: 76, alignment: .trailing)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// AgeLess, Trends and the pages that used to sit only in the foot list.
    private var longTermRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForgeSectionTitle(title: "Long term")
            ForgeGroup {
                if healthspanEnabled {
                    NavigationLink(value: ForgeRoute.ageless) {
                        ForgeRow(systemImage: AppPages.ID.ageless.symbol, tint: ForgeColor.tabTint(.health),
                                 title: AppPages.title(.ageless),
                                 value: agelessFigure?.value, unit: agelessFigure?.unit)
                    }
                    .buttonStyle(LiquidPressStyle())
                    ForgeRowDivider(inset: 56)
                }
                NavigationLink(value: TabRoute.trends) {
                    ForgeRow(systemImage: AppPages.ID.trends.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.trends),
                             subtitle: String(localized: "Last 30 days"),
                             value: recoveryAverage.map(String.init))
                }
                .buttonStyle(LiquidPressStyle())
                ForgeRowDivider(inset: 56)
                NavigationLink(value: ForgeRoute.weeklyReport) {
                    ForgeRow(systemImage: AppPages.ID.weeklyReport.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.weeklyReport))
                }
                .buttonStyle(LiquidPressStyle())
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.insightsHub) {
                    ForgeRow(systemImage: AppPages.ID.whatWorks.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.whatWorks),
                             subtitle: String(localized: "What went together with your scores"))
                }
                .buttonStyle(LiquidPressStyle())
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.explore) {
                    ForgeRow(systemImage: AppPages.ID.allMetrics.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.allMetrics))
                }
                .buttonStyle(LiquidPressStyle())
                ForgeRowDivider(inset: 56)
                NavigationLink(value: MoreDestination.compare) {
                    ForgeRow(systemImage: AppPages.ID.compare.symbol, tint: ForgeColor.tabTint(.health),
                             title: AppPages.title(.compare),
                             subtitle: String(localized: "Measures side by side"))
                }
                .buttonStyle(LiquidPressStyle())
                if showDailyRhythm {
                    ForgeRowDivider(inset: 56)
                    NavigationLink(value: MoreDestination.rhythmAge) {
                        ForgeRow(systemImage: AppPages.ID.dailyRhythm.symbol, tint: ForgeColor.tabTint(.health),
                                 title: AppPages.title(.dailyRhythm),
                                 subtitle: String(localized: "Your rhythm age"))
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
        }
    }

    /// Years younger when the healthspan age is under the chronological age. Otherwise the healthspan age.
    private var agelessFigure: (value: String, unit: String)? {
        guard healthspanRead, let week = healthspan else { return nil }
        let gap = week.result.chronologicalAge - week.result.healthspanAge
        if gap > 0.05 {
            return (HealthspanSection.years(gap), String(localized: "years younger"))
        }
        return (HealthspanSection.years(week.result.healthspanAge), String(localized: "years"))
    }

    /// Mean Charge over the last 30 stored days, the same 0–100 figure the rings draw.
    private var recoveryAverage: Int? {
        // 30 calendar days, not the last 30 stored rows, which can reach back months after a gap.
        let from = CycleSnapshot.add(-29, to: Repository.logicalDayKey(Date())) ?? ""
        let values = repo.days.filter { $0.day >= from }.compactMap(\.recovery)
        guard !values.isEmpty else { return nil }
        return Int((values.reduce(0, +) / Double(values.count)).rounded())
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

}

extension ForgeHealthView {
    /// The vitals in whole words on this tab ("Resting heart rate", not "Resting HR"): the shared labels are
    /// abbreviated for the denser shipped screens.
    static func plainLabel(_ r: BodyVitalReading) -> String {
        switch r.key {
        case "rhr": return String(localized: "Resting heart rate")
        case "resp": return String(localized: "Breathing rate")
        case "spo2": return String(localized: "Blood oxygen")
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
            return Self.plainLabel(r)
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
                                .tapArea(4)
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
                ForgeMetricTile(label: tileTitle(t, all: all), value: nil, unit: "", minHeight: compact ? 96 : 132,
                                loading: !vitalsCurrent)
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
                                minHeight: compact ? 96 : 132, loading: !healthspanRead)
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

/// Local arrange board for Health's active sections, excluding the empty `"areas"` section so it
/// cannot act as the last visible section and blank the tab.
private struct HealthArrangeBoard: View {
    @ObservedObject var store: ForgePageLayoutStore
    let allowed: [String]
    var tint: Color = ForgeColor.accent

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
#endif
