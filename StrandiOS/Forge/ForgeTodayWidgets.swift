#if os(iOS)
import SwiftUI
import StrandTraining
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// MARK: - Widgets on Today (board "TodayWFew", 2026-11)
//
// Tiles between the rings and the timeline, or after it. A first set comes on its own; the wearer adds from a
// small gallery and reorders or removes them in place, and picks two or three to a row for the phone in hand.
// Small tiles are the Liquid Today metric tile; wide tiles are the app's own cards (Training load, Goals,
// Energy), unchanged, so a widget never shows a number differently from the page it opens.

/// What a Forge card or page read last, held in memory for the app's life (instant figures, 2026-12-18). A card
/// built again (a tab switch, the tile area redrawn, a page opened a second time) starts from it and draws its
/// figure on the first frame, then reads again behind it; nothing is written to disk, so a cold start still shows
/// the card's loading look until its first read. Keys that belong to one day carry that day (`dayKey`), so a new
/// morning never starts from yesterday's figure. Presentation only: the value is the one the card's own read
/// produced, never a second way of working it out.
@MainActor enum ForgeLastValues {
    private static var values: [String: Any] = [:]
    /// The strap the kept values were read for, and where the active one is asked (`follow`).
    private static var owner: String?
    private static weak var repo: Repository?

    /// Ties what is kept to `repo`'s active strap. Called by the tab shell before its tabs are built.
    static func follow(_ repo: Repository) { self.repo = repo }

    static func value<T>(_ key: String) -> T? {
        forgetIfOtherStrap()
        return values[key] as? T
    }

    /// Keeps `value` under `key`; nil forgets what was kept. What the same card kept on another day goes: it is never
    /// asked for again (`dayKey`), and the app stays in memory for weeks while it listens to the strap.
    static func keep<T>(_ value: T?, _ key: String) {
        forgetIfOtherStrap()
        if let bar = key.lastIndex(of: "|") {
            let name = key[...bar]
            for old in values.keys where old != key && old.hasPrefix(name) { values[old] = nil }
        }
        values[key] = value
    }

    /// Another strap's figures are never shown: when the active strap moved, everything kept is forgotten.
    private static func forgetIfOtherStrap() {
        guard let id = repo?.deviceId, id != owner else { return }
        if owner != nil { values.removeAll() }
        owner = id
    }

    /// `name` for the logical day now, so a kept value of another day is never found.
    nonisolated static func dayKey(_ name: String, now: Date = Date()) -> String {
        name + "|" + Repository.logicalDayKey(now)
    }
}

/// One widget the wearer placed on Today.
struct ForgeTodayWidget: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case measure, trainingLoad, goals, energy, water, liveHeart, momentum, lastNight, weekPlan, coachNote, ageless, lastWorkout
        case cycle, tonight, breathe, nextSession, changes, whatWorks, strap, dietGoal
        /// The day's eating against its goal, with the macros (owner, 2026-11-18).
        case nutrition
        /// Today's heart rate since midnight, with last night's sleep band and the day's workouts.
        case dayHeart
        /// Seven nights as bars against the usual (owner, 2026-12-23).
        case sleepWeek
    }

    var id = UUID()
    var kind: Kind
    /// For a measure: the catalog key and the preferred source.
    var key: String? = nil
    var source: String? = nil
    /// Live heart rate and AgeLess: a full-width card (the curve, the age line) instead of a small tile.
    var wide: Bool? = nil
    /// A tile over two columns (2) instead of one; nil or 1 is one column.
    var span: Int? = nil
    /// A measure tile without its thirty-day line: the figure alone, set larger (owner, 2026-12-04).
    var numbersOnly: Bool? = nil

    /// Measures that exist ONLY across the whole row (2026-11-18): Charge, Effort and Rest.
    ///
    /// The three rings stand directly above them and already say today's number. A small tile repeating
    /// it would be the same fact twice on one screen; across the row, with its thirty days, the tile says
    /// something the rings do not. The set is derived from the metrics, in the shared folder, where it is
    /// tested against the ones the seed refuses to carry.
    static let wholeRowMeasures = ForgeTodayTileSeed.wholeRowMeasures

    /// Whether this is one of those three.
    var isWholeRowMeasure: Bool { kind == .measure && Self.wholeRowMeasures.contains(key ?? "") }

    /// Cards that can be drawn over TWO COLUMNS, each saying the two facts the owner's table gives it
    /// (2026-11-19): last night's hours and its span, tonight's bedtime and its alarm, the latest session's
    /// length and sport, the day's burn with its resting and active parts.
    ///
    /// Two columns, never one. A card has no change chip and no sparkline, so it can never meet the floor
    /// a SMALL tile has to meet, and a single figure on a square was exactly what the owner rejected the
    /// evening before. Over two columns it says two things, which is what that size is for.
    ///
    /// Goals, training load, the cycle and the diet goal are not here: their figure lives inside a shared
    /// section or behind an enum that needs its own form, and a size control offering a size nothing can
    /// draw is worse than no control. The rest carry a sentence or an action, and a shortened sentence is
    /// not a smaller fact.
    static let shrinkableCards: Set<Kind> = [.lastNight, .tonight, .lastWorkout, .energy, .nutrition]

    var isWide: Bool {
        switch kind {
        case .measure: return isWholeRowMeasure || wide == true
        case .water, .breathe, .strap: return false
        case .liveHeart, .ageless: return wide == true
        // A card that can shrink starts wide and STAYS wide unless the wearer shrank it: `wide` is nil on
        // every tile placed before today, and reading nil as "small" would have rearranged their Today
        // overnight, which is the one thing this release promised not to do.
        default: return Self.shrinkableCards.contains(kind) ? (wide ?? true) : true
        }
    }

    /// How much of a row the widget takes, as the editor switches it.
    enum Size: Hashable { case small, medium, wide }

    /// A shrinkable card is never small: it has two facts, not one, and two columns is where they fit.
    var size: Size {
        if isWide { return .wide }
        if Self.shrinkableCards.contains(kind) { return .medium }
        return span == 2 ? .medium : .small
    }

    /// The narrow size a shrinkable card is drawn at, or nil while it is wide.
    var compactSize: TileSize? {
        switch size {
        case .wide: return nil
        case .medium: return .medium
        case .small: return .small
        }
    }

    /// Kinds drawn as a tile: they come small or over two columns, and some also across the row.
    ///
    /// A whole-row measure answers false: it has one size, so a size control on it would be a button that
    /// does nothing, and a control that does nothing says something untrue about the thing it sits on.
    var resizable: Bool {
        if isWholeRowMeasure { return false }
        switch kind {
        case .measure, .water, .breathe, .strap, .liveHeart, .ageless: return true
        default: return Self.shrinkableCards.contains(kind)
        }
    }

    /// The size after one tap on the size control: small, two columns, then the whole row where the kind
    /// has a card for it, then small again.
    var nextSize: Size {
        switch size {
        case .small: return .medium
        // A measure grows across the row too since 2026-11-18, where it draws its thirty days.
        case .medium: return (kind == .liveHeart || kind == .ageless || kind == .measure
                              || Self.shrinkableCards.contains(kind)) ? .wide : .small
        // A card has only the two sizes, so its control goes back to two columns rather than to a small
        // form it does not have.
        case .wide: return Self.shrinkableCards.contains(kind) ? .medium : .small
        }
    }
}

extension ForgeTodayWidget {
    /// The widget an onboarding tile places (`OnboardingTile`), or nil for a kind this build cannot draw.
    init?(onboarding tile: OnboardingTile) {
        guard let kind = Kind(rawValue: tile.widgetKind) else { return nil }
        if kind == .measure {
            guard let key = tile.measureKey, let source = tile.measureSource else { return nil }
            self.init(kind: .measure, key: key, source: source)
        } else {
            self.init(kind: kind)
        }
    }
}

/// The wearer's widgets, oldest first, kept as JSON in UserDefaults.
@MainActor
final class ForgeTodayWidgetStore: ObservableObject {
    static let key = "forge.today.widgets"
    static let shared = ForgeTodayWidgetStore()
    /// True: the tiles start after the timeline instead of under the rings.
    static let belowTimelineKey = "forge.today.tilesBelowTimeline"
    /// False: Today shows no timeline, only the rings and the tiles.
    static let showsTimelineKey = "forge.today.showsTimeline"
    /// Set once the first set of tiles was placed, so removing them all stays removed.
    private static let seededKey = "forge.today.widgetsSeeded"
    /// Set once the cycle card, fixed on Today until 2026-11-08, became a widget for those who saw it.
    private static let cycleSeededKey = "forge.today.cycleWidgetSeeded"

    @Published private(set) var widgets: [ForgeTodayWidget] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([ForgeTodayWidget].self, from: data) {
            // One age heads anything (Q32): a saved fitness or body age tile becomes the AgeLess card.
            widgets = list.map { w in
                guard w.kind == .measure, let key = w.key, TileMeasures.retiredAgeKeys.contains(key) else { return w }
                var card = w; card.kind = .ageless; card.key = nil; card.source = nil
                return card
            }
        }
        if !UserDefaults.standard.bool(forKey: Self.seededKey) {
            UserDefaults.standard.set(true, forKey: Self.seededKey)
            widgets = Self.firstTiles(selection: UserDefaults.standard.string(forKey: KeyMetricPrefs.layoutKey))
                + widgets
            save()
        }
        // The cycle card stood fixed on Today; whoever saw it keeps it, now as a widget they can remove.
        let d = UserDefaults.standard
        if !d.bool(forKey: Self.cycleSeededKey) {
            d.set(true, forKey: Self.cycleSeededKey)
            if d.bool(forKey: AppModel.cycleAwarenessKey),
               ForgeCycleAudience.applies(sex: d.string(forKey: "profile.sex") ?? "male",
                                          bodyFormulaSex: d.string(forKey: "profile.bodyFormulaSex") ?? ""),
               !widgets.contains(where: { $0.kind == .cycle }) {
                widgets.append(.init(kind: .cycle))
                save()
            }
        }
    }

    /// The tiles placed on a first run, from `ForgeTodayTileSeed` (shared, so it is tested) turned into
    /// widgets. A key the gallery does not offer is dropped rather than placed as an empty tile.
    static func firstTiles(selection: String?) -> [ForgeTodayWidget] {
        ForgeTodayTileSeed.measureKeys(selection: selection).compactMap { key in
            ForgeWidgetMeasures.all.first { $0.key == key }.map { .init(kind: .measure, key: $0.key, source: $0.source) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(widgets) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func add(_ w: ForgeTodayWidget) { widgets.append(w); save() }
    /// The onboarding's proposal, kept by the wearer, in place of whatever was placed before (round 7).
    func replace(with list: [ForgeTodayWidget]) { widgets = list; save() }
    func remove(_ id: UUID) { widgets.removeAll { $0.id == id }; save() }

    /// Flips a small or two-column measure tile between the figure with its line and the figure alone.
    func toggleNumbersOnly(_ id: UUID) {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return }
        widgets[i].numbersOnly = !(widgets[i].numbersOnly ?? false)
        save()
    }

    /// A resizable widget to its next size: small, two columns, the whole row.
    func cycleSize(_ id: UUID) {
        guard let i = widgets.firstIndex(where: { $0.id == id }) else { return }
        switch widgets[i].nextSize {
        case .small: widgets[i].wide = false; widgets[i].span = nil
        case .medium: widgets[i].wide = false; widgets[i].span = 2
        case .wide: widgets[i].wide = true; widgets[i].span = nil
        }
        save()
    }

    /// Moves `id` into the place `target` holds: a later target puts it after, an earlier one before, so a
    /// tile dragged over its neighbour swaps with it either way.
    func move(_ id: UUID, to target: UUID) {
        guard id != target, let from = widgets.firstIndex(where: { $0.id == id }),
              let to = widgets.firstIndex(where: { $0.id == target }) else { return }
        let item = widgets.remove(at: from)
        widgets.insert(item, at: to)
        save()
    }

    /// Moves `id` one place up or down the list.
    func shift(_ id: UUID, by delta: Int) {
        guard let from = widgets.firstIndex(where: { $0.id == id }) else { return }
        let to = from + delta
        guard widgets.indices.contains(to) else { return }
        widgets.swapAt(from, to)
        save()
    }

    #if DEBUG
    /// `--demo-widgets` seeds the board's set for captures.
    func seedDemoIfRequested() {
        guard CommandLine.arguments.contains("--demo-widgets") else { return }
        widgets = [
            .init(kind: .dayHeart),
            .init(kind: .tonight),
            .init(kind: .nextSession),
            .init(kind: .changes),
            .init(kind: .whatWorks),
            .init(kind: .breathe),
            .init(kind: .strap),
            .init(kind: .cycle),
            .init(kind: .ageless),
            .init(kind: .measure, key: "hrv", source: Repository.whoopSource),
            .init(kind: .measure, key: "rhr", source: Repository.whoopSource),
            .init(kind: .energy),
            .init(kind: .lastWorkout),
            .init(kind: .ageless, wide: true),
            .init(kind: .dietGoal),
            .init(kind: .momentum),
            .init(kind: .lastNight),
            .init(kind: .sleepWeek),
            .init(kind: .weekPlan),
            .init(kind: .goals),
            .init(kind: .measure, key: "weight", source: "apple-health"),
            .init(kind: .measure, key: "sleep_total_min", source: Repository.whoopSource),
            .init(kind: .trainingLoad),
        ]
    }
    #endif
}

/// The measures the gallery offers, in its order: catalog key, preferred source.
///
/// The list itself is `TileMeasures.all`, which Android reads through the core as well, so a tile's history
/// is fetched from the same place on both phones. Charge, Effort and Rest are its last three and are only
/// ever drawn across the whole row (`ForgeTodayWidget.wholeRowMeasures`): the three rings above already say
/// today's number, so a small tile would be the same fact twice, while thirty days of it is something the
/// rings do not show.
enum ForgeWidgetMeasures {
    static let all: [(key: String, source: String, section: TileMeasures.Section)] = TileMeasures.all

    /// One section of the gallery: the catalogue group and the measures offered under it.
    struct Group: Identifiable {
        let section: TileMeasures.Section
        let measures: [Measure]
        var id: TileMeasures.Section { section }
    }

    /// One row of a section.
    struct Measure: Identifiable {
        let key: String
        let source: String
        var id: String { key }
    }

    /// The gallery's sections in the catalogue's own order, each with the measures it offers.
    static var sections: [Group] {
        var out: [Group] = []
        for section in TileMeasures.Section.allCases {
            var measures: [Measure] = []
            for row in TileMeasures.all where row.section == section {
                measures.append(Measure(key: row.key, source: row.source))
            }
            if !measures.isEmpty { out.append(Group(section: section, measures: measures)) }
        }
        return out
    }

    /// What a section is called on screen. The words are the catalogue's, so a measure sits under the same
    /// heading here as on the page it opens.
    static func title(_ section: TileMeasures.Section) -> String {
        switch section {
        case .charge: return String(localized: "Charge")
        case .rest: return String(localized: "Rest")
        case .effort: return String(localized: "Effort")
        case .heart: return String(localized: "Heart")
        case .body: return String(localized: "Body")
        case .food: return String(localized: "Food")
        case .mind: return String(localized: "Mind")
        }
    }

    static func descriptor(_ key: String, _ source: String?) -> MetricDescriptor? {
        source.flatMap { MetricCatalog.metric(key: key, source: $0) } ?? MetricCatalog.all.first { $0.key == key }
    }
}

// MARK: - The widget area on Today

struct ForgeTodayWidgetArea: View {
    @Binding var editing: Bool
    @ObservedObject private var store = ForgeTodayWidgetStore.shared
    @State private var addingWidget = false
    /// The area's width, for the column widths a tile over two columns needs.
    @State private var areaWidth: CGFloat = 0
    /// The tile being moved while arranging; the others trade places with it as it passes over them.
    @State private var dragged: UUID?
    private static let gap: CGFloat = NoopMetrics.todayTileGap

    @AppStorage(KeyMetricPrefs.columnsKey) private var columnsRaw = 0
    @AppStorage(ForgeTodayWidgetStore.belowTimelineKey) private var belowTimeline = false
    @AppStorage(ForgeTodayWidgetStore.showsTimelineKey) private var showsTimeline = true
    private var healthspanEnabled: Bool { HealthspanFeature.isEnabled }
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var repo: Repository
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// At the accessibility text sizes three tiles to a row cut their figures off ("51 bp…"); two fit.
    private var columns: Int {
        let chosen = KeyMetricPrefs.columns(columnsRaw)
        return dynamicTypeSize.isAccessibilitySize ? min(chosen, 2) : chosen
    }

    /// The placed widgets on show: AgeLess only while AgeLess is switched on, the cycle only for those it is
    /// for while tracking is on, the strap's battery only while a strap is the active device, so a widget
    /// with nothing to draw never holds an empty row.
    private var shown: [ForgeTodayWidget] {
        let cycle = cycleEnabled && ForgeCycleAudience.applies(sex: profile.sex, bodyFormulaSex: profile.bodyFormulaSex)
        let watch = repo.activeDeviceIsAppleWatch
        return store.widgets.filter {
            ($0.kind != .ageless || healthspanEnabled) && ($0.kind != .cycle || cycle) && ($0.kind != .strap || !watch)
        }
    }

    /// Columns a tile takes in a row: two for a medium tile (the whole row when there are only two).
    private func span(_ w: ForgeTodayWidget) -> Int { w.size == .medium ? min(2, columns) : 1 }

    /// Tiles fill a row of two or three columns, a medium tile taking two; a wide widget takes its own row.
    private var rows: [[ForgeTodayWidget]] {
        var out: [[ForgeTodayWidget]] = []
        var pending: [ForgeTodayWidget] = []
        var used = 0
        for w in shown {
            if w.isWide {
                if !pending.isEmpty { out.append(pending); pending = []; used = 0 }
                out.append([w])
            } else {
                let n = span(w)
                if used + n > columns, !pending.isEmpty { out.append(pending); pending = []; used = 0 }
                pending.append(w)
                used += n
                if used >= columns { out.append(pending); pending = []; used = 0 }
            }
        }
        if !pending.isEmpty { out.append(pending) }
        return out
    }

    /// A tile's width in its row. A full row, and every row while arranging, keeps to the column grid so tiles
    /// line up across rows; a short last row shares the width by span instead of leaving a hole.
    private func width(_ w: ForgeTodayWidget, in row: [ForgeTodayWidget]) -> CGFloat? {
        guard areaWidth > 0, !w.isWide else { return nil }
        let units = row.reduce(0) { $0 + span($1) }
        if units >= columns || editing {
            let column = (areaWidth - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
            return (column * CGFloat(span(w)) + Self.gap * CGFloat(span(w) - 1)).rounded(.down)
        }
        let free = areaWidth - Self.gap * CGFloat(row.count - 1)
        return (free * CGFloat(span(w)) / CGFloat(units)).rounded(.down)
    }

    var body: some View {
        if editing || !shown.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if editing {
                    // On a card of its own: the picture behind it changes with the hour.
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Edit Today").font(.system(.headline)).foregroundStyle(ForgeColor.text)
                            Spacer()
                            Button { withAnimation(.snappy) { editing = false } } label: {
                                Text("Done").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.onAccent)
                                    .padding(.horizontal, 16).frame(minHeight: 36)
                                    .background(Capsule().fill(ForgeColor.accent))
                                    .tapArea(4)
                            }
                            .buttonStyle(.plain)
                        }
                        layoutChoices
                    }
                    .padding(16)
                    // The same see-through surface as every card on Today, so the editor does not stand solid.
                    .background(ForgeCardSurface(radius: 14))
                }
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: Self.gap) {
                            ForEach(row) { w in
                                cell(w)
                                    .frame(width: width(w, in: row))
                                    .frame(maxWidth: width(w, in: row) == nil ? .infinity : nil)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                // The full width on offer, whatever the tiles in it ask for: measured on a frame that takes the
                // whole proposal, so a tile's width can never feed back into the width it is computed from.
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { ($0.size.width).rounded(.down) } action: { areaWidth = $0 }
                                .sensoryFeedback(.selection, trigger: store.widgets.map(\.id))
                // Let go between tiles: the tile is already in its new place, only the faint slot clears.
                .onDrop(of: [.text], isTargeted: nil) { _ in dragged = nil; return true }
                .onChange(of: editing) { _, _ in dragged = nil }

                if editing {
                    Button { addingWidget = true } label: {
                        Label("Add a widget", systemImage: "plus.circle.fill")
                            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(ForgeCardSurface(radius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $addingWidget) { ForgeWidgetGallery() }
            .sensoryFeedback(.impact, trigger: editing)
        }
    }

    /// Two or three tiles to a row, for the phone in hand, and where the tiles start.
    private var layoutChoices: some View {
        VStack(alignment: .leading, spacing: 12) {
            layoutChoice("Tiles per row") {
                Picker("Tiles per row", selection: Binding(get: { columns }, set: { columnsRaw = $0 })) {
                    ForEach(KeyMetricPrefs.columnChoices, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
            }
            Toggle(isOn: $showsTimeline.animation(.snappy)) {
                Text("Show the timeline").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
            }
            .tint(ForgeColor.accent)
            if showsTimeline {
                layoutChoice("Tiles start") {
                    Picker("Tiles start", selection: $belowTimeline) {
                        Text("Under the rings").tag(false)
                        Text("After the timeline").tag(true)
                    }
                }
            }
        }
    }

    private func layoutChoice<Choice: View>(_ title: LocalizedStringKey, @ViewBuilder choice: () -> Choice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            choice().pickerStyle(.segmented).labelsHidden()
        }
    }

    @ViewBuilder private func cell(_ w: ForgeTodayWidget) -> some View {
        let content = ForgeTodayWidgetView(widget: w)
            .frame(maxWidth: .infinity)
        if editing {
            content
                .allowsHitTesting(false)
                .overlay(alignment: .topLeading) {
                    Button { withAnimation(.snappy) { store.remove(w.id) } } label: {
                        Image(systemName: "minus.circle.fill").font(.title2)
                            .symbolRenderingMode(.palette).foregroundStyle(.white, ForgeColor.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -14, y: -14)
                    .accessibilityLabel(Text("Remove widget"))
                }
                .overlay(alignment: .bottomTrailing) {
                    if w.kind == .measure && w.size != .wide {
                        Button { withAnimation(.snappy) { store.toggleNumbersOnly(w.id) } } label: {
                            Image(systemName: w.numbersOnly == true ? "chart.xyaxis.line" : "textformat.123")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(ForgeColor.onAccent)
                                .frame(width: 28, height: 28).background(Circle().fill(ForgeColor.accent))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: 6)
                        .accessibilityLabel(Text(w.numbersOnly == true ? "Show the line" : "Show the figure only"))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if w.resizable {
                        Button { withAnimation(.snappy) { store.cycleSize(w.id) } } label: {
                            Image(systemName: w.nextSize == .small ? "arrow.down.right.and.arrow.up.left.circle.fill" : "arrow.up.left.and.arrow.down.right.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.palette).foregroundStyle(.white, ForgeColor.accent)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .offset(x: 14, y: -14)
                        .accessibilityLabel(Text("Change size"))
                    }
                }
                .contentShape(Rectangle())
                // Held and dragged, a tile lifts; passing over another trades places with it at once, and the
                // system scrolls the page at its edges.
                .onDrag {
                    dragged = w.id
                    return NSItemProvider(object: w.id.uuidString as NSString)
                }
                .onDrop(of: [.text], delegate: ForgeWidgetDropDelegate(target: w.id, dragged: $dragged, store: store))
                // Dragging is not the only way: VoiceOver and Switch Control move a widget by action.
                .accessibilityAction(named: Text("Move earlier")) { store.shift(w.id, by: -1) }
                .accessibilityAction(named: Text("Move later")) { store.shift(w.id, by: 1) }
        } else {
            // Held, a tile starts the editor; a plain tap still opens its page.
            content
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    withAnimation(.snappy) { editing = true }
                })
                .accessibilityAction(named: Text("Customize Today")) { editing = true }
        }
    }
}


/// Arranging Today's tiles: a tile carried over another takes its place at once, so the board rearranges under
/// the finger rather than only where it is let go.
struct ForgeWidgetDropDelegate: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    let store: ForgeTodayWidgetStore

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }
        withAnimation(.snappy) { store.move(dragged, to: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

/// One widget's content.
struct ForgeTodayWidgetView: View {
    let widget: ForgeTodayWidget
    @EnvironmentObject private var repo: Repository
    @AppStorage(CardAppearancePrefs.opacityKey) private var opacityPercent = ForgeCardModifier.defaultGlassPercent
    @Environment(\.forgeSurfaceOpacity) private var surfaceOpacity

    var body: some View {
        switch widget.kind {
        case .measure: ForgeMeasureWidget(key: widget.key ?? "hrv", source: widget.source,
                                          detailed: widget.size == .medium, wide: widget.size == .wide,
                                          numbersOnly: widget.numbersOnly == true)
        case .trainingLoad: LiquidTrainingLoadSection(surfaceOpacity: surfaceOpacity ?? Double(opacityPercent) / 100, forge: true)
        // The name inside the card, as every other widget carries it.
        case .goals: GoalsTodaySection(headerOutside: false, forge: true)
        case .energy: ForgeEnergyWidget(compact: widget.compactSize)
        case .nutrition: ForgeNutritionWidget(compact: widget.compactSize)
        case .water: ForgeWaterWidget(detailed: widget.size == .medium)
        case .liveHeart:
            switch widget.size {
            case .wide: ForgeLiveHeartWideWidget()
            case .medium: ForgeLiveHeartWidget(showsCurve: true)
            case .small: ForgeLiveHeartWidget()
            }
        case .momentum: ForgeMomentumWidget()
        case .lastNight: ForgeLastNightWidget(compact: widget.compactSize)
        case .weekPlan: ForgeWeekPlanWidget()
        case .dietGoal: ForgeDietGoalWidget()
        case .coachNote: ForgeCoachNoteWidget()
        case .ageless:
            if widget.isWide { ForgeAgeLessWideWidget() } else { ForgeAgeLessWidget(detailed: widget.size == .medium) }
        case .lastWorkout: ForgeLastWorkoutWidget(compact: widget.compactSize)
        case .cycle: ForgeCycleWidget()
        case .tonight: ForgeTonightWidget(compact: widget.compactSize)
        case .breathe: ForgeBreatheWidget()
        case .nextSession: ForgeNextSessionWidget()
        case .changes: ForgeChangesWidget()
        case .whatWorks: ForgeWhatWorksWidget()
        case .strap: ForgeStrapWidget(detailed: widget.size == .medium)
        case .dayHeart: ForgeDayHeartWidget()
        case .sleepWeek: ForgeSleepWeekWidget()
        }
    }
}

/// The Liquid Today metric tile as Today's tiles draw it: neutral surface, colour on the icon and the line.
struct ForgeTodayTile: View {
    let label: String
    let symbol: String
    let value: String?
    let unit: String
    var caption: String? = nil
    /// Today against the wearer's usual value ("↘ −2", "±0"), as Liquid Today's tiles show it.
    var delta: String? = nil
    /// The move's colour: green, yellow or red by what it means for the body; grey when it has none.
    var deltaColor: Color? = nil
    let tint: Color
    var trend: [Double]? = nil
    /// No thirty-day line: the figure is set larger and the tile ends under its words.
    var numbersOnly = false
    /// The tile's first read has not finished (W2-7): without a value it draws placeholders, not "No data yet".
    var loading = false
    /// Where the value lies in the wearer's own usual range, drawn at the foot in the trend line's place.
    var usualBand: UsualMark? = nil
    /// The small picture at the foot in the trend line's place: a goal bar, the day's burn, a session's zones.
    var foot: ForgeTileFoot? = nil
    /// The goal as the tile writes it ("8.000"): beside the figure, or in three columns on the line under it.
    var goalText: String? = nil

    /// A value on its usual range, placed on the 0 to 100 track `ForgeUsualBandTrack` draws.
    struct UsualMark {
        let position: Double
        let band: ClosedRange<Double>
        let usual: Double?
        let inside: Bool

        init(value: Double, in range: VitalReadout.UsualBand) {
            let placed = ForgeToday.place(value, low: range.low, high: range.high)
            position = placed.position
            band = placed.band
            usual = range.usualPosition(onTrack: placed.band)
            inside = range.isInside
        }
    }

    @AppStorage(KeyMetricPrefs.columnsKey) private var columnsRaw = 0
    /// nil until the wearer sets Card transparency: until then close to solid, so figures stay clean.
    @AppStorage(CardAppearancePrefs.opacityKey) private var opacityPercent: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.forgeSurfaceOpacity) private var surfaceOpacity

    var body: some View {
        // Matches the area's columns: two at the accessibility text sizes, so not dense there.
        let dense = KeyMetricPrefs.columns(columnsRaw) > 2 && !dynamicTypeSize.isAccessibilitySize
        // Loading is not empty (`LoadPhase`): "No data yet" only once the read finished with nothing.
        let phase = LoadPhase.of(read: !loading, hasValue: value != nil)
        let band = value == nil || numbersOnly ? nil : usualBand
        let foot = value == nil || numbersOnly ? nil : foot
        let goalLine = goalText.map { String(localized: "of \([$0, unit].filter { !$0.isEmpty }.joined(separator: " "))") }
        let besideFigure = goalText.map { ["/ " + $0, unit].filter { !$0.isEmpty }.joined(separator: " ") }
        // Sentence case: small tracked capitals over a picture were the hardest words on the page to read.
        // An empty tile says so in a quiet line instead of a lone dash in the large figure's place.
        TodayMetricTile(label: Text(verbatim: label),
                        systemImage: symbol,
                        value: value ?? "",
                        unit: value == nil ? "" : dense ? unit : besideFigure ?? unit,
                        // A tile that knows why it is empty ("Strap not connected") says so; the rest say no data yet.
                        // While loading the caption is not drawn, only spoken.
                        caption: phase == .loading ? String(localized: "loading")
                            : value == nil
                            ? (caption ?? ((trend?.count ?? 0) > 1 && !numbersOnly ? String(localized: "Nothing yet today") : String(localized: "No data yet")))
                            : dense ? goalLine ?? caption : caption,
                        tint: tint,
                        delta: value == nil ? nil : delta,
                        deltaColor: deltaColor ?? StrandPalette.textTertiary,
                        sparkline: numbersOnly || band != nil || foot != nil ? nil : trend,
                        // One colour for every line on the page (owner, 2026-12-18); the symbol keeps the measure's.
                        sparkColor: ForgeColor.tabTint(.today),
                        sparklineHeight: numbersOnly ? nil : (dense ? 18 : 24),
                        dense: dense,
                        surfaceOpacity: surfaceOpacity ?? opacityPercent.map { Double($0) / 100 } ?? 0.92,
                        tintsSurface: false,
                        largeFigure: numbersOnly,
                        placeholder: phase == .loading)
            // On the clear space the tile keeps for its line, so a tile with a range is as tall as its neighbours.
            .overlay(alignment: .bottom) {
                if let band {
                    ForgeUsualBandTrack(position: band.position, band: band.band, usual: band.usual, inside: band.inside)
                        .padding(.horizontal, dense ? 12 : 14).padding(.bottom, dense ? 10 : 12)
                } else if let foot {
                    foot.view(tint: tint, height: dense ? 18 : 24)
                        .padding(.horizontal, dense ? 12 : 14).padding(.bottom, dense ? 10 : 12)
                }
            }
    }
}

/// The day's water against its goal. Opens the Hydration page, where drinks are added.
struct ForgeWaterWidget: View {
    /// Over two columns: the seven days against the goal instead of today's bar.
    var detailed = false
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// nil until the day's first read: the tile then has its loading look, never a "0.0 L" that reads as a real day.
    /// Kept while a later read runs, and from the last build of the tile (`ForgeLastValues`).
    @State private var totalML: Double? = ForgeLastValues.value(ForgeLastValues.dayKey("hydration.total"))
    @State private var week: [Double] = ForgeLastValues.value(ForgeLastValues.dayKey("hydration.week")) ?? []

    var body: some View {
        NavigationLink(value: TabRoute.hydration) {
            let goal = Double(repo.hydrationGoalML(profileSex: profile.sex))
            ForgeTodayTile(label: String(localized: "Hydration"), symbol: "drop.fill",
                           value: totalML.map(Self.litres),
                           unit: "L",
                           caption: detailed && average > 0 ? String(localized: "\(Self.litres(average) + " L") a day") : nil,
                           tint: StrandPalette.metricCyan,
                           trend: week.count > 1 ? week : nil,
                           loading: totalML == nil,
                           foot: detailed && week.count > 1 ? .days(week, goal: goal > 0 ? goal : nil)
                               : goal > 0 ? .share((totalML ?? 0) / goal) : nil,
                           goalText: goal > 0 ? Self.litres(goal) : nil)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: repo.reloadKey(.series)) {
            async let total = repo.hydrationTotal(day: Repository.logicalDayKey(Date()))
            async let history = repo.hydrationHistory(days: 7)
            let (read, days) = await (total, history)
            guard !Task.isCancelled else { return }
            totalML = read
            week = days.map(\.value)
            ForgeLastValues.keep(read, ForgeLastValues.dayKey("hydration.total"))
            ForgeLastValues.keep(week, ForgeLastValues.dayKey("hydration.week"))
        }
    }

    /// The week's drinks per day, over the days that have any.
    private var average: Double {
        let days = week.filter { $0 > 0 }
        return days.isEmpty ? 0 : days.reduce(0, +) / Double(days.count)
    }

    private static func litres(_ ml: Double) -> String {
        UnitFormatter.localizedMark(String(format: "%.1f", HydrationGoal.litres(fromML: ml)))
    }
}

/// A heart that beats at the rate it shows, so the figure reads as live. Still and grey without a reading.
struct ForgeBeatingHeart: View {
    let bpm: Int?
    var size: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// The gate every never-settling loop consults: when it says still, the heart stands still.
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var visible = false

    var body: some View {
        Group {
            if let bpm, bpm > 0, visible, scenePhase == .active, !motion.poseStill(reduceMotion) {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    heart(tint: StrandPalette.metricRose)
                        .scaleEffect(Self.scale(at: context.date.timeIntervalSinceReferenceDate, bpm: bpm))
                }
            } else {
                heart(tint: bpm == nil ? ForgeColor.tertiary : StrandPalette.metricRose)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func heart(tint: Color) -> some View {
        Image(systemName: "heart.fill")
            .font(.system(size: size))
            .foregroundStyle(tint)
    }

    /// Two quick swells per beat, the second smaller, as a heart sounds.
    static func scale(at time: TimeInterval, bpm: Int) -> CGFloat {
        let period = 60 / Double(max(bpm, 1))
        let phase = time.truncatingRemainder(dividingBy: period) / period
        func swell(_ from: Double, _ to: Double) -> Double {
            guard phase >= from, phase < to else { return 0 }
            return sin((phase - from) / (to - from) * .pi)
        }
        return 1 + 0.2 * swell(0, 0.16) + 0.1 * swell(0.22, 0.36)
    }
}

/// The heart rate right now as a small tile, with a heart beating at that rate. Opens the Live page. Over two
/// columns it also draws the pulse as a line: the last minute and a half while a strap or a watch session streams,
/// today's five-minute trace while nothing does.
///
/// The figure is the one live resolver's (`LiveHeartRateHub`): a streaming strap, else a running Apple Watch
/// session, else for a watch wearer the newest Apple Health reading, captioned with its age.
struct ForgeLiveHeartWidget: View {
    var showsCurve = false
    @UnobservedAppModel private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var repo: Repository
    @State private var samples: [Double] = []
    /// The source the line above was drawn from, so a switch from the strap to the watch starts a new line.
    @State private var sampleSource: LiveHeartRateSource?
    /// Today's banked trace, kept while a later read runs and from the last build of the tile.
    @State private var banked: [Double] = ForgeLastValues.value(ForgeLastValues.dayKey("liveHeart.banked")) ?? []
    private let maxSamples = 90

    private var curve: [Double]? {
        guard showsCurve else { return nil }
        let line = samples.count >= 2 ? samples : banked
        return line.count >= 2 ? line : nil
    }

    var body: some View {
        LiveHeartRateObserver(hub: model.liveHeartRate) { hub in
            NavigationLink(value: MoreDestination.live) {
                // Without a figure the tile says why instead of a dash.
                ForgeTodayTile(label: String(localized: "Live"), symbol: "waveform.path.ecg",
                               value: hub.reading.map { "\($0.bpm)" }, unit: "bpm",
                               caption: caption(hub),
                               tint: hub.reading?.source.isLive == false ? StrandPalette.textSecondary
                                                                        : StrandPalette.metricRose,
                               trend: curve)
                    .overlay(alignment: .bottomTrailing) {
                        if let bpm = hub.live?.bpm {
                            ForgeBeatingHeart(bpm: bpm)
                                .padding(12)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .buttonStyle(LiquidPressStyle())
            .onChange(of: hub.reading) { _, reading in record(reading) }
        }
        .task(id: showsCurve ? repo.refreshSeq : -1) {
            guard showsCurve else { banked = []; return }
            let now = Date()
            let read = await repo.hrBuckets(from: Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970),
                                            to: Int(now.timeIntervalSince1970), bucketSeconds: 300).map(\.bpm)
            guard !Task.isCancelled else { return }
            banked = read
            ForgeLastValues.keep(read, ForgeLastValues.dayKey("liveHeart.banked"))
        }
    }

    /// The strap's figure needs no caption (as before); a watch's says so, an Apple Health one gives its age.
    private func caption(_ hub: LiveHeartRateHub) -> String? {
        guard let reading = hub.reading else {
            if hub.wearer == .appleWatch { return String(localized: "No heart rate in the last hour") }
            return live.connected ? String(localized: "Waiting for a pulse") : String(localized: "Strap not connected")
        }
        switch reading.source {
        case .strap: return nil
        case .watch, .healthRecent: return LiveHeartRateCopy.source(reading, at: hub.resolvedAt)
        }
    }

    /// Appends a live reading to the short line; an Apple Health figure or a change of source starts it over.
    private func record(_ reading: LiveHeartRateReading?) {
        guard showsCurve else { return }
        guard let reading, reading.source.isLive else { samples.removeAll(); sampleSource = nil; return }
        if reading.source != sampleSource {
            samples.removeAll()
            sampleSource = reading.source
        }
        samples.append(Double(reading.bpm))
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
    }
}

/// The heart rate right now across the whole width, with its curve: the Live card itself, falling back to
/// today's banked trace while no strap streams.
struct ForgeLiveHeartWideWidget: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
<<<<<<< HEAD
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var banked: [HRBucket] = []

    var body: some View {
        LiquidLiveHR(tint: StrandPalette.metricRose, fallback: banked.map(\.bpm),
                     fallbackTimes: banked.map { Date(timeIntervalSince1970: TimeInterval($0.ts)) },
                     animated: !reduceMotion && visible && scenePhase == .active, headerRoute: .fullDayChart)
=======
    /// Today's banked trace, kept while a later read runs and from the last build of the card.
    @State private var banked: [HRBucket] = ForgeLastValues.value(ForgeLastValues.dayKey("liveHeart.bankedBuckets")) ?? []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Only the head opens the day: the curve under it takes the finger to be read.
            NavigationLink(value: TabRoute.fullDayChart) {
                ForgeTileHeader(symbol: "heart.fill", title: String(localized: "Live heart rate"), tint: StrandPalette.metricRose)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Opens the full-day heart rate timeline"))
            LiquidLiveHR(tint: StrandPalette.metricRose, fallback: banked.map(\.bpm),
                         fallbackTimes: banked.map { Date(timeIntervalSince1970: TimeInterval($0.ts)) },
                         animated: !reduceMotion, underTitle: true)
        }
>>>>>>> v13.2.0-dx
            .forgeCard(radius: ForgeRadius.card, padding: 16)
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .task(id: repo.derivedReload) {
                let now = Date()
                let read = await repo.hrBuckets(from: Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970),
                                                to: Int(now.timeIntervalSince1970), bucketSeconds: 300)
                guard !Task.isCancelled else { return }
                banked = read
                ForgeLastValues.keep(read, ForgeLastValues.dayKey("liveHeart.bankedBuckets"))
            }
    }
}

/// Today's stress by the hour: the stress tile's row-wide form (2026-11-18).
///
/// One of the two named exceptions to "wider means more time". Thirty daily stress figures say very
/// little; the shape of today says most of what there is to say, and the app already draws it
/// (`DaytimeLoadLine`), so this is a choice of card rather than a second way of drawing one thing.
struct ForgeStressDayWidget: View {
    @EnvironmentObject private var repo: Repository
    /// nil until today's first read: the card then holds the line's place, never "Calibrating" before it knows.
    @State private var hours: [DaytimeStress.HourPoint]? = ForgeLastValues.value(ForgeLastValues.dayKey("stress.dayHours"))

    var body: some View {
        NavigationLink(value: TabRoute.stress) {
            VStack(alignment: .leading, spacing: 10) {
                ForgeTileHeader(symbol: "bolt.fill", title: String(localized: "Stress through the day"), tint: StressRamp.calm)
                if let hours, hours.contains(where: { $0.level != nil }) {
                    DaytimeLoadLine(hours: hours)
                } else if hours == nil {
                    // Still reading: the line's place held by quiet bars (W2-7).
                    VStack(alignment: .leading, spacing: 10) {
                        LoadingBar(width: 200, height: 24)
                        LoadingBar(width: 120, height: 10)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(Text("loading"))
                } else {
                    // The honest blank, in the word the other stress cards already use: only waking hours
                    // score and an hour needs enough heart rate, so early morning is empty by
                    // construction rather than by failure.
                    ForgeTileEmpty(symbol: "clock", text: String(localized: "Calibrating"), tint: StressRamp.calm)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: repo.derivedReload) {
            let read = await StressDayCurve.today(repo: repo,
                                                  personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled)?
                .result.timeline ?? []
            guard !Task.isCancelled else { return }
            hours = read
            ForgeLastValues.keep(read, ForgeLastValues.dayKey("stress.dayHours"))
        }
    }
}

/// Which of the two narrow sizes a shrunk card is drawn at: one column, or two.
enum TileSize { case small, medium }

/// A card shrunk to its one leading figure (owner, 2026-11-18).
///
/// The rule the owner set: a card may shrink only where it HAS one leading figure, and the small form is
/// that figure with its name. A card that carries a sentence keeps its one size, because a shortened
/// sentence is not a smaller fact.
///
/// One tile for all of them, so a shrunk Training load and a shrunk Last night sit on the same grid as the
/// measures beside them rather than each inventing its own small card.
struct ForgeCardTile: View {
    let symbol: String
    let label: String
    let value: String?
    var unit: String = ""
    /// Added over two columns, where there is room for the second fact.
    var caption: String? = nil
    let tint: Color
    let route: ForgeRoute?
    var tabRoute: TabRoute? = nil
    var more: MoreDestination? = nil
    /// The card's first read has not finished: placeholders, not an empty tile (W2-7).
    var loading = false
    /// The one picture the small form keeps of its card.
    var foot: ForgeTileFoot? = nil
    /// A second figure at the right of the first, where two columns leave room for it.
    var trailing: String? = nil

    var body: some View {
        let tile = ForgeTodayTile(label: label, symbol: symbol, value: value, unit: unit,
                                  caption: caption, delta: trailing, tint: tint, loading: loading, foot: foot)
        if let route {
            NavigationLink(value: route) { tile }.buttonStyle(LiquidPressStyle())
        } else if let tabRoute {
            NavigationLink(value: tabRoute) { tile }.buttonStyle(LiquidPressStyle())
        } else if let more {
            NavigationLink(value: more) { tile }.buttonStyle(LiquidPressStyle())
        } else {
            tile
        }
    }
}

/// The way to the goal weight from the diet plan (owner, 2026-11-10), the plan page's card in small. It reads the
/// same plan, goal weight (`DietTargets.plannedGoalWeight`) and weight trend, so the two cannot disagree. Without a
/// plan it offers to make one.
struct ForgeDietGoalWidget: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(DietPlan.storageKey) private var planRaw = ""
    /// Kept while a later read runs and from the last build of the card (`ForgeLastValues`).
    @State private var progress: DietProgress.Progress? = ForgeLastValues.value(ForgeLastValues.dayKey("dietGoal.progress"))
    /// The way has been worked out once: before that a plan with a goal weight must not read "Set a goal weight".
    @State private var loaded = false
    /// Only a plan that shows its numbers needs a read; the two other lines are known from the plan alone.
    private var loading: Bool { !loaded && DietPlan.decode(planRaw).map { !$0.hideNumbers } == true }

    var body: some View {
        NavigationLink(value: ForgeRoute.food) {
            if let progress {
                DietProgressCard(progress: progress, compact: true,
                                 male: profile.sex.lowercased() == "male" ? true : profile.sex.lowercased() == "female" ? false : nil)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForgeTileHeader(symbol: "flag.checkered", title: String(localized: "Way to your goal"), tint: ForgeColor.charge)
                    if loading {
                        ForgeLinesLoading()
                    } else {
                        ForgeTileEmpty(symbol: "scalemass.fill", text: message, tint: ForgeColor.charge)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeCard(radius: ForgeRadius.card, padding: 16)
            }
        }
        .buttonStyle(.plain)
        // The weigh-ins and the energy model, not the plan alone: keyed on the plan only, a tile placed before the
        // data arrived kept "Set a goal weight" until the next launch although the plan had one.
        .task(id: DietGoalReload(plan: planRaw, derived: repo.derivedReload)) { await load() }
    }

    private struct DietGoalReload: Hashable {
        let plan: String
        let derived: Repository.DerivedReload
    }

    private var message: String {
        guard let plan = DietPlan.decode(planRaw) else { return String(localized: "Plan your diet to see your way here.") }
        if plan.hideNumbers { return String(localized: "Your plan keeps weight and numbers hidden.") }
        return String(localized: "Set a goal weight in your plan to see your way here.")
    }

    private func load() async {
        // A plan that hides weight and numbers keeps them off Today too.
        guard let plan = DietPlan.decode(planRaw), !plan.hideNumbers else {
            progress = nil
            ForgeLastValues.keep(nil as DietProgress.Progress?, ForgeLastValues.dayKey("dietGoal.progress"))
            return
        }
        let p = Repository.analyticsProfile(profile)
        let person = DietPerson(weightKg: p.weightKg, heightCm: p.heightCm > 0 ? p.heightCm : nil, age: p.age > 0 ? Int(p.age) : nil,
                                male: p.sex.lowercased() == "male" ? true : p.sex.lowercased() == "female" ? false : nil)
        let weights = await repo.weightDailyValues(days: 120).map { (day: $0.day, kg: $0.value) }
        guard !Task.isCancelled else { return }
        progress = DietProgress.resolve(plan: plan, goalWeightKg: DietTargets.plannedGoalWeight(plan, person: person),
                                        weighIns: weights)
        loaded = true
        ForgeLastValues.keep(progress, ForgeLastValues.dayKey("dietGoal.progress"))
    }
}

/// The week at a glance: one dot per day, filled where a workout happened, ringed where one is planned.
struct ForgeWeekPlanWidget: View {
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var plan = CoachPlanStore.shared
    @AppStorage("training.weekStartsOn") private var weekStartRaw = TrainingWeekStart.monday.rawValue
    /// nil until the week's first read: the card then holds its figures' places, never "0 of 7" before it knows.
    @State private var doneDays: Set<String>? = ForgeLastValues.value(ForgeLastValues.dayKey("weekPlan.done"))
    /// Days with a routine from the training plan, as the week plan page and the next-session tile count them.
    @State private var routineDays: Set<String> = ForgeLastValues.value(ForgeLastValues.dayKey("weekPlan.routines")) ?? []

    private var days: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = (TrainingWeekStart(rawValue: weekStartRaw) ?? .monday) == .monday ? 2 : 1
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? cal.startOfDay(for: Date())
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        let keys = days.map { Repository.localDayKey($0) }
        // Only this week's days count, so the figure and the strip above it say the same (the workouts of the
        // last seven days reach into last week on every day but the last).
        let done = keys.filter { doneDays?.contains($0) == true }.count
        let todayKey = Repository.localDayKey(Date())
        ForgeWidgetCard(title: String(localized: "This week's plan"), symbol: "calendar", tint: ForgeColor.effort,
                        route: ForgeRoute.weekPlan) {
            VStack(alignment: .leading, spacing: 8) {
                ForgeWeekStrip(days: zip(days, keys).map { day, key in
                    let planned = routineDays.contains(key) || plan.proposals(forDay: key).contains { $0.status.isCommitment }
                    return ForgeWeekDay(id: key, letter: day.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)),
                                        state: doneDays?.contains(key) == true ? .done : planned ? .planned : .open,
                                        isToday: key == todayKey)
                }, tint: ForgeColor.effort)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(done) days with a workout this week"))
                if doneDays == nil {
                    LoadingBar(width: 140, height: 10).padding(.vertical, 3)
                } else {
                    Text("Workouts on \(done) of 7 days").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: repo.reloadKey(.workouts, .strength, .profile)) {
            // The two reads do not depend on each other.
            async let workoutsRead = repo.workoutRows(days: 7, reconcileHrCap: 0)
            async let planRead = repo.nativeTrainingPlan()
            let (rows, trainingPlan) = await (workoutsRead, planRead)
            guard !Task.isCancelled else { return }
            let done = Set(rows.map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))) })
            // The strip used to mark only the coach's commitments, so beside the next-session tile it showed an
            // empty week while that tile listed four planned days.
            let routines = Set(days.filter { !TrainingHubModel.routines(in: trainingPlan, on: $0).isEmpty }
                .map { Repository.localDayKey($0) })
            doneDays = done
            routineDays = routines
            ForgeLastValues.keep(done, ForgeLastValues.dayKey("weekPlan.done"))
            ForgeLastValues.keep(routines, ForgeLastValues.dayKey("weekPlan.routines"))
        }
    }
}

/// Momentum on Today, drawn as what it is: the app's messages, not a measure (owner 2026-12-07). The open messages lie
/// as a stack of cards: the first one whole, with its check mark, and the next ones peeking out under it. Ticking the
/// first one off puts it away for today and the next slides up; a swipe to the left hides it from the tile only; a tap
/// on the stack fans it out. With this tile on the board, the card under the rings leaves Momentum to it, so every
/// message has one place. The Momentum page keeps every message in full.
struct ForgeMomentumWidget: View {
    @ObservedObject private var store = MomentumStore.shared
    @AppStorage(MomentumResolver.tileHiddenKey) private var tileHiddenRaw = ""
    @AppStorage(MomentumDoneToday.key) private var doneRaw = ""

    /// Momentum's own colour: the amber of its marks, so the stack reads as Momentum at a glance.
    static let identity = StrandPalette.metricAmber

    var body: some View {
        let open = MomentumDoneToday.open(store.messages, raw: doneRaw, day: Repository.logicalDayKey(Date()))
        let hidden = MomentumResolver.snoozedKinds(tileHiddenRaw)
        let rows = open.filter { !hidden.contains($0.kind.rawValue) }
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: MoreDestination.momentum) {
                ForgeTileHeader(symbol: "sparkles", title: String(localized: "Momentum"), tint: Self.identity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let first = rows.first {
                MomentumSwipeToHide(onHide: {
                    withAnimation(.snappy) { tileHiddenRaw = MomentumResolver.snoozing(first.kind, into: tileHiddenRaw) }
                }) {
                    message(first)
                }
                .id(first.kind)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                MomentumSwipeHint()
                if rows.count > 1 {
                    Divider().overlay(ForgeColor.hairline)
                    NavigationLink(value: MoreDestination.momentum) {
                        Text("\(rows.count - 1) more").font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ForgeTileEmpty(symbol: open.isEmpty && !store.messages.isEmpty ? "checkmark.circle.fill" : "sparkles",
                               text: emptyLine(open: open), tint: Self.identity)
            }
        }
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .animation(.snappy, value: rows.map(\.kind))
    }

    /// The message on the card itself: its mark and subject, the headline, the reason, and the check that puts it away
    /// for today. Swiping it away or ticking it brings the next one up.
    private func message(_ m: MomentumMessage) -> some View {
        let tint = Self.tint(m)
        // Not a link: as one, it took the swipe and opened the page instead of putting the card away (simulator,
        // 2026-12-07). The tile's head opens the Momentum page.
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: MomentumSymbol.name(for: m.kind))
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 28, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: ForgeTodayView.momentumTopic(m.kind))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    Text(m.headline)
                        .font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    withAnimation(.snappy) {
                        doneRaw = MomentumDoneToday.raw(adding: m.kind, to: doneRaw, day: Repository.logicalDayKey(Date()))
                    }
                } label: {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(ForgeColor.fill))
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.success, trigger: doneRaw)
                .accessibilityLabel(Text("Done"))
                .padding(.vertical, -4).padding(.trailing, -4)
            }
            if !m.detail.isEmpty {
                Text(m.detail)
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let delta = m.compactDelta {
                ForgeStateChip(text: delta, tint: tint)
            }
            MomentumAnswers(message: m, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Momentum's own colour for a message without a verdict; a neutral grey made the symbol look switched off.
    private static func tint(_ m: MomentumMessage) -> Color {
        m.tone == .neutral ? identity : MomentumTint.color(for: m.tone)
    }

    /// Which quiet it is: everything put away for today, or nothing to say yet.
    private func emptyLine(open: [MomentumMessage]) -> String {
        if !store.messages.isEmpty { return String(localized: "All seen for today. The Momentum page keeps them.") }
        // "Nothing stands out" is a finding; it is only said once the feed was read with days behind it.
        // Before that, or with no days at all, the card says which it is (owner, 2026-11-25).
        return store.updatedAt == nil ? String(localized: "Checking…")
            : store.recentDays.isEmpty ? String(localized: "No data yet") : String(localized: "Nothing stands out today.")
    }
}

/// A measure as the Health focus tiles draw it: its name, the latest value, the last 30 days.
struct ForgeMeasureWidget: View {
    let key: String
    let source: String?
    /// Over two columns (owner, 2026-11-11): the usual and the last 30 days' range under the figure.
    var detailed = false
    /// Across the whole row (owner, 2026-11-18): everything the two-column tile says, and under it the
    /// thirty days those words describe, drawn.
    var wide = false
    /// The figure alone, without the thirty-day line, and larger (owner, 2026-12-04).
    var numbersOnly = false
    @EnvironmentObject private var repo: Repository
    /// As stored, so a mass in kilograms. Only `leadFigure` reads these; everything else reads the scaled two below.
    /// Empty until the first read, or the last read of this measure in this run (`ForgeLastValues`, set in `init`).
    @State private var storedValues: [Double]
    @State private var storedPoints: [MeasureFacts.Point]
    @State private var metric: MetricDescriptor?
    /// Not read here: it redraws the tile when the wearer changes their units.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    /// Which scale the skin-temperature tile is on, nil for every other measure. Skin temperature is the
    /// one measure whose stored column holds two different things (#622), so the tile cannot take its
    /// unit from the catalogue: it has to say which of the two it is showing.
    @State private var skinKind: SkinTempDisplay.Kind?
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    /// How much of today was calm, for the stress tile alone (`DaytimeStress.calmShare`).
    @State private var calmShare: Double?
    /// The goal for a measure whose goal is resolved rather than stored (protein, `FoodTargets.dayGoal`),
    /// asked for in `load()` and handed to every reading below, so the tile never works one out itself.
    @State private var resolvedTarget: Double?
    /// The tile's own history has been read once (W2-7): until then an empty tile is loading, not empty.
    @State private var loaded: Bool

    /// What one measure's read found, kept in memory so the tile built again draws it on its first frame.
    private struct Kept {
        let values: [Double]
        let points: [MeasureFacts.Point]
        let skinKind: SkinTempDisplay.Kind?
        let calmShare: Double?
        let resolvedTarget: Double?
    }

    private static func memoryKey(_ key: String) -> String { ForgeLastValues.dayKey("measure." + key) }

    init(key: String, source: String?, detailed: Bool = false, wide: Bool = false, numbersOnly: Bool = false) {
        self.key = key
        self.source = source
        self.detailed = detailed
        self.wide = wide
        self.numbersOnly = numbersOnly
        let kept: Kept? = ForgeLastValues.value(Self.memoryKey(key))
        _storedValues = State(initialValue: kept?.values ?? [])
        _storedPoints = State(initialValue: kept?.points ?? [])
        _skinKind = State(initialValue: kept?.skinKind)
        _calmShare = State(initialValue: kept?.calmShare)
        _resolvedTarget = State(initialValue: kept?.resolvedTarget)
        _loaded = State(initialValue: kept != nil)
    }
    /// The wearer's calendar age, which the two ages measured in years are read against.
    @EnvironmentObject private var profile: ProfileStore
    /// The nightly vitals as the Health tab shows them (`ForgeVitalsReadout`): a vital's figure, its night and
    /// whether it may still stand as the current reading come from there, so this tile and the Health tile
    /// cannot print different values or days for the same night.
    @ObservedObject private var vitals = ForgeVitalsReadout.shared

    /// The reading key when this measure is a nightly vital, nil for every other measure.
    private var vitalKey: String? { ForgeVitalsReadout.readingKey(forMeasure: key) }

    /// Whether the tile's figure is still being read: a vital until the shared snapshot is built from the loaded
    /// store (a snapshot built before the first refresh holds no rows), every other measure until its own read.
    private var loading: Bool {
        guard vitalKey != nil else { return !loaded }
        return !(repo.loaded && vitals.snapshot?.key == vitals.key(repo: repo, now: Date()))
    }

    /// This vital's shared reading and its night; nil for other measures and until the snapshot is resolved.
    private var vitalReading: (reading: BodyVitalReading, recency: VitalReadout.Recency, todayKey: String)? {
        guard let vitalKey, let snapshot = vitals.snapshot, let r = snapshot.reading(vitalKey) else { return nil }
        return (r, snapshot.recency(vitalKey), snapshot.todayKey)
    }

    /// Where this night vital lies in the wearer's own range. Nil on the typical adult range: a tile has no room to
    /// say that a range is not theirs yet, so it keeps the trend until enough nights are in.
    private var ownBand: VitalReadout.UsualBand? {
        guard let vitalKey, let band = vitals.snapshot?.bands[vitalKey], band.result.basis == .personal,
              vitalReading?.recency.showsValue == true else { return nil }
        return band
    }

    /// "from 28 Nov" under a night total (time asleep) whose newest night is not last night, by the same recency
    /// rule and the same date words as the vitals.
    private var olderNightLine: String? {
        guard let day = storedPoints.last?.day else { return nil }
        let todayKey = vitals.snapshot?.todayKey ?? Repository.logicalDayKey(Date())
        switch VitalReadout.recency(day: day, todayKey: todayKey) {
        case .earlier(let d), .stale(let d):
            return ForgeVitalsReadout.dayText(d, todayKey: todayKey).map { String(localized: "from \($0)") }
        case .lastNight, .none:
            return nil
        }
    }

    /// "from 3 Dec" under a vital that is not from last night, "Last reading 28 Nov" under a blank one.
    private var vitalLine: String? {
        vitalReading.flatMap { ForgeVitalsReadout.recencyLine($0.recency, todayKey: $0.todayKey,
                                                              lastKnown: $0.reading.lastKnownText) }
    }

    /// This tile's goal: the resolved one where the measure has one, else the stored one. One funnel, so
    /// the goal bar, the facts line and the strip cannot each answer differently.
    private var target: Double? { resolvedTarget ?? MeasureFacts.storedTarget(forKey: key) }

    /// The history in the wearer's unit, scaled once, so the change, the range and the facts line cannot stand in
    /// kilograms beside a figure in pounds.
    private var massFactor: Double { ForgeFocusView.massFactor(metric) }
    private var values: [Double] { massFactor == 1 ? storedValues : storedValues.map { $0 * massFactor } }
    private var dayPoints: [MeasureFacts.Point] {
        massFactor == 1 ? storedPoints : storedPoints.map { .init(day: $0.day, value: $0.value * massFactor) }
    }

    var body: some View {
        let m = metric ?? ForgeWidgetMeasures.descriptor(key, source)
        if wide {
            wideBody(m)
        } else {
            tileBody(m)
        }
    }

    /// The row-wide form. One rule, said in one line: the wider it is, the more time it shows.
    ///
    /// Two measures are named exceptions, because for them thirty days is the weaker answer: last night's
    /// stages beat thirty nights of duration, and today's stress by the hour beats thirty daily figures.
    /// Both are the cards this app already draws, so the exception is a choice of card, not a second way
    /// of drawing the same thing.
    @ViewBuilder private func wideBody(_ m: MetricDescriptor?) -> some View {
        switch key {
        case "sleep_total_min": ForgeLastNightWidget()
        case "stress": ForgeStressDayWidget()
        default: wideChart(m)
        }
    }

    @ViewBuilder private func wideChart(_ m: MetricDescriptor?) -> some View {
        let unit = leadUnit(m)
        // Thirty points, which for a measure written weekly is thirty weeks: the window is counted in
        // readings, as Android counts it, so the two phones draw the same stretch of history.
        let series = Array(values.suffix(30))
        NavigationLink(value: route(m)) {
            VStack(alignment: .leading, spacing: 10) {
                ForgeTileHeader(symbol: m?.icon ?? "chart.xyaxis.line", title: Self.shortTitle(key) ?? m?.title ?? key,
                                tint: Self.tint(key))
                // No stress branch here: stress has its own row-wide card and never reaches this one.
                if let value = leadFigure(m) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: value).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                        let beside = goalText.map { ["/ " + $0, unit].filter { !$0.isEmpty }.joined(separator: " ") } ?? unit
                        if !beside.isEmpty {
                            Text(verbatim: beside).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                        }
                        Spacer(minLength: 6)
                        if let delta = Self.delta(key: key, values: values) {
                            Text(verbatim: delta).font(ForgeFont.caption.monospacedDigit()).foregroundStyle(ForgeColor.secondary)
                        }
                    }
                }
                // The caption describes the picture under it, so it is scoped to what that picture
                // covers. A day total draws its WEEK, and the usual-and-range line is read over thirty
                // readings: seven bars between 6.800 and 11.200 under "range 4.300 to 16.900" names two
                // ends a reader cannot find (2026-11-19). Those measures say the week's daily average
                // instead, which is the window the bars show AND the one thing the strip under them does
                // not already carry; every other measure draws thirty days and keeps the range, which is
                // read over exactly those thirty.
                if let line = Self.joined([vitalLine, Self.wideCaption(key: key, points: dayPoints, values: values, unit: unit)]) {
                    Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
                if Self.isDayTotal(key) {
                    // A day total asks which DAYS, so its row-wide picture is the week (owner, 2026-11-19).
                    ForgeWeekBars(points: dayPoints, today: Repository.localDayKey(Date()),
                                  goal: target, tint: Self.tint(key),
                                  height: Self.wideChartHeight)
                } else if series.count > 1 {
                    TrendChart(points: Self.points(Array(dayPoints.suffix(series.count))),
                               gradient: Gradient(colors: [Self.tint(key).opacity(0.35), Self.tint(key)]),
                               valueRange: Self.paddedRange(series),
                               showsArea: true,
                               // No second reference drawn in here. The usual and the range are already in
                               // the caption above, from one resolver; a dashed rule re-derived from the
                               // plotted values could disagree with the words right over it.
                               height: Self.wideChartHeight, showsHover: false)
                } else if loading {
                    // Still reading: the chart's place held by a quiet bar, never "not enough days" (W2-7).
                    LoadingBar(width: 120, height: 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // Short on purpose: a measure with nothing stored must not stand on Today as a tall
                    // empty card, which reads as broken rather than as empty.
                    Text("Not enough days yet").font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // The kit's floor for this size (owner, 2026-11-19): a chart and two more blocks, never
                // under five things said. Figure, change, caption and chart are four; these are the rest,
                // and they are what makes the extra room worth taking.
                ForgeFactStrip(blocks: Self.stripBlocks(key: key, points: dayPoints, values: values,
                                                        target: target))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Its own surface: the small and two-column forms get theirs from the tile, this one draws
            // its contents itself and would otherwise float on the page.
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: repo.derivedReload) { await load() }
        .task(id: vitalKey == nil ? nil : vitals.key(repo: repo, now: Date())) {
            guard vitalKey != nil else { return }
            await vitals.resolve(repo: repo)
        }
    }

    /// The measures that are a day total rather than a reading: what you did that day, not what you were.
    /// Their row-wide form draws the week as bars instead of thirty days as a line.
    ///
    /// The list lives with the facts, because the drawn window also decides which best mark the strip under
    /// it may name — seen on screen as "highest 13,729 on 26 Oct" under seven bars that begin on a Friday.
    static func isDayTotal(_ key: String) -> Bool { MeasureFacts.drawsTheWeek(forKey: key) }

    /// The drawn values with a little air above and below, so the highest and lowest day are not cut by the card.
    static func paddedRange(_ values: [Double]) -> ClosedRange<Double> {
        let low = values.min() ?? 0, high = values.max() ?? 1
        let air = max((high - low) * 0.12, 0.5)
        return (low - air)...(high + air)
    }

    /// A fixed height, not the row's: a row-wide tile has its row to itself, so nothing else is stretched
    /// by it, and the curve is then the same height on every phone instead of depending on its neighbour.
    static let wideChartHeight: CGFloat = 96

    /// The drawn window as the chart takes it, each point on the day it was actually recorded.
    ///
    /// Counted back one day per point until 2026-11-19, which is only true of a measure recorded daily.
    /// The fitness age is written weekly, so thirty of its points span seven months, and the chart dated
    /// them as thirty days: an axis reading "3 Nov to 15 Nov" under half a year of readings. Seen in the
    /// side-by-side, where Android's axis said July to November for the same tile.
    static func points(_ points: [MeasureFacts.Point]) -> [TrendPoint] {
        points.compactMap { point in
            WeightSeries.date(forDay: point.day).map { TrendPoint(date: $0, value: point.value) }
        }
    }

    /// The figure the tile leads with. Skin temperature is formatted on the scale it is actually on, so a
    /// wrist temperature reads "33.8" and a baseline move "+0.1" — never a deviation under a °C heading.
    private func leadFigure(_ m: MetricDescriptor?) -> String? {
        if vitalKey != nil {
            // The shared reading, and only while its night is inside the carry window: past it the tile is blank
            // with the date of its last reading under it, as on the Health tab.
            guard let v = vitalReading, v.recency.showsValue, let value = v.reading.value else { return nil }
            return v.reading.format(value)
        }
        if key == "stress" { return values.last.map { Self.stressWord($0) } }
        if let kind = skinKind, let v = values.last {
            return SkinTempDisplay.numberString(v, kind: kind, fahrenheit: Self.fahrenheit)
        }
        // Steps count a day that is still running: with nothing recorded today the tile says so instead of
        // standing on yesterday's total under today's date (DX23876/noop#63).
        if key == "steps", !Repository.isRunningDay(storedPoints.last?.day) { return nil }
        return m.flatMap { ForgeFocusView.format(storedValues.last, $0) }
    }

    /// Steps speak for themselves, and the word would crowd the number in a small tile; stress reads as a
    /// word ("Medium"), and "/3" beside a word said nothing. Skin temperature names its own scale.
    private func leadUnit(_ m: MetricDescriptor?) -> String {
        if let v = vitalReading { return v.reading.unit }
        if key == "steps" || key == "stress" { return "" }
        if let kind = skinKind { return SkinTempDisplay.unitSymbol(kind: kind, fahrenheit: Self.fahrenheit) }
        return m.map(ForgeFocusView.unit) ?? ""
    }

    static var fahrenheit: Bool { ForgeToday.readerTemperatureUnit == .fahrenheit }

    @ViewBuilder private func tileBody(_ m: MetricDescriptor?) -> some View {
        NavigationLink(value: route(m)) {
            ForgeTodayTile(label: Self.shortTitle(key) ?? m?.title ?? key, symbol: m?.icon ?? "chart.xyaxis.line",
                           value: leadFigure(m),
                           unit: leadUnit(m),
                           // The measure's own fact first; the usual-and-range line stays for the measures
                           // whose fact is not built yet, so nothing loses what it already said.
                           caption: caption(m),
                           delta: Self.delta(key: key, values: values),
                           deltaColor: Self.deltaTone(key: key, values: values),
                           tint: Self.tint(key),
                           trend: values.count > 1 ? Array(values.suffix(30)) : nil,
                           numbersOnly: numbersOnly,
                           loading: loading,
                           usualBand: detailed ? ownBand.flatMap { band in
                               vitalReading?.reading.value.map { .init(value: $0, in: band) } } : nil,
                           foot: goalFoot,
                           goalText: goalText)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityHint(key == "stress"
                           ? Text("Stress is estimated from your heart rate over the hours. It describes load on your body, not a judgement.")
                           : Text(verbatim: ""))
        .task(id: repo.derivedReload) { await load() }
        .task(id: vitalKey == nil ? nil : vitals.key(repo: repo, now: Date())) {
            guard vitalKey != nil else { return }
            await vitals.resolve(repo: repo)
        }
    }

    /// Steps are asked against a goal, so the tile shows the way to it: today's bar in the small form, the seven days
    /// with the goal line over two columns. Without a goal both show the seven days and claim nothing.
    private var goalFoot: ForgeTileFoot? {
        guard key == "steps", let today = storedPoints.last, Repository.isRunningDay(today.day) else { return nil }
        if !detailed, let target, target > 0 { return .share(today.value / target) }
        return .days(ForgeWeekBars.week(points: storedPoints, today: today.day).map(\.value), goal: target)
    }

    private var goalText: String? {
        guard key == "steps", let target, target > 0 else { return nil }
        return MeasureTileReading.figure(key: key, value: target)
    }

    /// What the tile says under its figure over two columns: the measure's own fact first, and the
    /// usual-and-range line for the measures whose fact is not built yet, so nothing loses what it said.
    /// Weight opens its own page (trend, forecast, dates, reports); every other measure opens its explorer.
    private func route(_ m: MetricDescriptor?) -> TabRoute {
        key == "weight" ? .weight
            : .metricSourced(key: m?.key ?? key,
                             source: MetricCatalog.detailSource(key: m?.key ?? key,
                                                                source: m?.source ?? source ?? Repository.whoopSource))
    }

    private func caption(_ m: MetricDescriptor?) -> String? {
        if vitalKey != nil {
            // Until the shared snapshot arrives the tile stays quiet rather than saying "No data yet" for a moment.
            guard let v = vitalReading else { return "" }
            // A blank vital says when it last had a reading, or the tile's own "no data" line when it never did.
            guard v.recency.showsValue, v.reading.value != nil else { return vitalLine }
            guard detailed else { return vitalLine }
            // The range is what the track under the words draws, so the words name it and nothing else.
            if let band = ownBand {
                let range = "\(v.reading.format(band.low))–\(v.reading.format(band.high)) \(v.reading.unit)"
                return Self.joined([vitalLine, String(localized: "usually \(range)")])
            }
            let facts = Self.factsLine(key: key, points: dayPoints, unit: leadUnit(m),
                                       calendarAge: profile.age > 0 ? Double(profile.age) : nil, target: target)
                ?? Self.summaryLine(key: key, values: values, unit: leadUnit(m))
            return Self.joined([vitalLine, facts])
        }
        // Time asleep is a night too: a total from an older night is dated, as the vitals beside it are, rather
        // than standing under today's name as if it were last night's.
        if key == "sleep_total_min", let line = olderNightLine {
            guard detailed else { return line }
            return Self.joined([line, Self.factsLine(key: key, points: dayPoints, unit: leadUnit(m))
                                    ?? Self.summaryLine(key: key, values: values, unit: leadUnit(m))])
        }
        // Stress is a word on the small tile, so the tile says once what the word is (owner's round, 2026-12-06):
        // an estimate from heart rate over the day, not a verdict on the wearer.
        if key == "stress", !detailed, values.last != nil { return String(localized: "From your heart rate") }
        guard detailed else { return nil }
        // Weight says what lies ahead over two columns (owner, 2026-11-26): the next date with its expected weight,
        // else the trend's weekly change, both worded by the weight page from its one snapshot. Not on the small
        // tile: there it sat beside the week's change chip, cut short, a second weekly figure next to the first.
        if key == "weight", let w = WeightWidgetSnapshot.load() {
            if let e = w.events.first { return "\(e.name): \(e.expected ?? "—") \(w.unit)" }
            if let rate = w.rateLine { return rate }
        }
        if key == "stress" {
            // What two columns add for stress (owner's table): the word alone says what today is, the
            // share says how it got there.
            return calmShare.map { share in
                String(localized: "\(share.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))) of today calm")
            } ?? String(localized: "From your heart rate")
        }
        return Self.factsLine(key: key, points: dayPoints, unit: leadUnit(m),
                              calendarAge: profile.age > 0 ? Double(profile.age) : nil, target: target)
            ?? Self.summaryLine(key: key, values: values, unit: leadUnit(m))
    }

    /// Caption parts on one line, nil when none has anything to say.
    static func joined(_ parts: [String?]) -> String? {
        let kept = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return kept.isEmpty ? nil : kept.joined(separator: " · ")
    }

    /// The change against the wearer's usual and its colour, from the reading Android shares (`MeasureTileReading`).
    static func delta(key: String, values: [Double]) -> String? { MeasureTileReading.delta(key: key, values: values) }

    /// "usually 53 bpm · range 51 to 58", from the shared `MeasureTileReading.summary`.
    /// What a tile over two columns adds, per measure (owner, 2026-11-18): a fact about the wearer's own
    /// recent past rather than the same figure over a longer span.
    ///
    /// Nil for a measure whose fact is not built yet, and the caller then keeps the usual-and-range line,
    /// so this can be filled in measure by measure without anything losing what it already said. The
    /// numbers all come from `MeasureFacts`, which Android reads too; only the words are written here.
    static func factsLine(key: String, points: [MeasureFacts.Point], unit: String,
                          calendarAge: Double? = nil, target: Double? = nil) -> String? {
        guard !points.isEmpty else { return nil }
        let facts = MeasureFacts.read(points: points, today: Repository.localDayKey(Date()), target: target,
                                      direction: MeasureFacts.direction(forKey: key))
        func figure(_ value: Double?) -> String? {
            value.map { MeasureTileReading.figure(key: key, value: $0) }
        }
        func withUnit(_ text: String) -> String {
            unit.isEmpty || unit.hasPrefix("/") ? text : "\(text) \(unit)"
        }
        switch key {
        // Day totals: the week and its daily average. Steps, the energy burned, the calories eaten.
        case "steps", "active_kcal", "calories_in", "hr_zones13_min", "hr_zones45_min":
            guard let total = figure(facts.weekTotal), let average = figure(facts.weekAverage) else { return nil }
            return String(localized: "This week \(total) · \(average) a day")
        // Protein, the one macro with a goal of its own in the core: today against that goal, and how many
        // of the week's logged days reached it. The goal is resolved rather than stored, so it arrives from
        // the caller; without one the tile still says the week, as the other day totals do.
        case "protein_g":
            guard let eaten = figure(facts.today ?? facts.lastValue) else { return nil }
            guard let goal = facts.target, let goalText = figure(goal) else {
                guard let total = figure(facts.weekTotal), let average = figure(facts.weekAverage) else { return nil }
                return String(localized: "This week \(total) · \(average) a day")
            }
            let line = String(localized: "\(eaten) of \(withUnit(goalText)) today")
            guard let reached = facts.daysAboveTarget, facts.weekDaysWithEntry > 0 else { return line }
            return line + " · " + String(localized: "\(reached) of \(facts.weekDaysWithEntry) days reached")
        // Measured now and then rather than daily, like the weigh-in: when it was taken, and which way it
        // has gone since.
        case "weight", "body_fat", "lean_mass":
            guard let days = facts.daysSinceLast else { return nil }
            let when = days <= 0 ? String(localized: "today")
                     : days == 1 ? String(localized: "yesterday")
                     : String(localized: "\(days) days ago")
            guard let change = facts.weekChange else { return String(localized: "Weighed \(when)") }
            // Signed on purpose: which way it went is the fact, and "0,4 kg" alone would not say it.
            let sign = change > 0 ? "+" : change < 0 ? "−" : "±"
            let moved = withUnit(sign + MeasureTileReading.figure(key: key, value: abs(change)))
            return String(localized: "Weighed \(when) · \(moved) this week")
        // The two measures that ARE an age: how far the body's reading sits from the wearer's own years,
        // which is what the figure is for (owner's table, 2026-11-19). Vitality is a score rather than an
        // age, whatever the table grouped it with, so it keeps the quarter's change below.
        case "fitness_age", "body_age":
            guard let age = calendarAge, let reading = facts.today ?? facts.lastValue else { return nil }
            let gap = (age - reading).rounded()
            // Plural forms, not a count beside a bare plural noun: "1 years under your age" is not a
            // sentence, and the Tools gate says so.
            let line = gap > 0 ? String(localized: "\(Int(gap)) years under your age")
                     : gap < 0 ? String(localized: "\(Int(-gap)) years over your age")
                     : String(localized: "Right at your age")
            guard let change = facts.quarterChange, let text = figure(abs(change)) else { return line }
            let sign = change > 0 ? "+" : change < 0 ? "−" : "±"
            return line + " · " + String(localized: "\(sign + text) over 90 days")
        // Measures a week cannot move: the quarter's change is the only honest fact about their recent
        // past, and it is the one the owner's table asks for (2026-11-19).
        case "vo2max", "vo2max_est", "vitality":
            guard let change = facts.quarterChange, let text = figure(abs(change)) else { return nil }
            let sign = change > 0 ? "+" : change < 0 ? "−" : "±"
            return String(localized: "\(sign + text) over 90 days")
        // Readings taken once a day: the wearer's own last seven, and the span they moved in. Two facts,
        // because two columns must add a block to the small form rather than only a line (owner,
        // 2026-11-19); the span is the one every measure of this kind can answer.
        case "hrv", "rhr", "spo2", "resp_rate", "skin_temp", "sleep_total_min", "mood", "sleep_debt_min":
            guard let average = figure(facts.weekAverage) else { return nil }
            let line = String(localized: "7-day average \(withUnit(average))")
            guard let summary = MeasureTileReading.summary(key: key, values: points.map(\.value)) else { return line }
            return line + " · " + String(localized: "range \(summary.low) to \(summary.high)")
        default:
            return nil
        }
    }

    /// The blocks under the row-wide chart, with the words each one is read in.
    ///
    /// Which blocks, and their order, come from `MeasureFacts.strip`, which Android reads through the core —
    /// so "what else does this tile say" has one answer on both phones. Only the labels are written here.
    /// A best mark is named for the direction that counts as better for the measure, so the highest HRV and
    /// the lowest resting pulse both read as what they are.
    static func stripBlocks(key: String, points: [MeasureFacts.Point], values: [Double],
                            target: Double? = nil)
        -> [(label: String, value: String, detail: String?)] {
        guard !points.isEmpty else { return [] }
        let facts = MeasureFacts.read(points: points, today: Repository.localDayKey(Date()),
                                      target: target ?? MeasureFacts.storedTarget(forKey: key),
                                      direction: MeasureFacts.direction(forKey: key))
        return MeasureFacts.strip(key: key, facts: facts, values: values).compactMap { entry in
            func counted(_ label: String) -> (label: String, value: String, detail: String?)? {
                guard let count = entry.count, let total = entry.total else { return nil }
                return (label, String(localized: "\(count) of \(total)"), nil)
            }
            switch entry.item {
            case .best:
                guard let text = entry.text else { return nil }
                let label = MeasureFacts.direction(forKey: key) == .lowerIsBetter
                    ? String(localized: "Lowest") : String(localized: "Highest")
                return (label, text, entry.day.flatMap(Self.shortDate))
            case .weekAverage:
                return entry.text.map { (String(localized: "7-day average"), $0, nil) }
            case .weekTotal:
                return entry.text.map { (String(localized: "This week"), $0, nil) }
            case .range:
                guard let low = entry.text, let high = entry.text2 else { return nil }
                return (String(localized: "Range"), "\(low)–\(high)", nil)
            case .weekChange, .quarterChange:
                guard let text = entry.text else { return nil }
                // The sign is the fact: "0,4" alone does not say which way the week went.
                let sign = (entry.count ?? 0) > 0 ? "+" : (entry.count ?? 0) < 0 ? "−" : "±"
                let label = entry.item == .weekChange
                    ? String(localized: "This week") : String(localized: "Over 90 days")
                return (label, sign + text, nil)
            case .daysOverGoal: return counted(String(localized: "Over goal"))
            case .daysWithEntry: return counted(String(localized: "Days logged"))
            case .aboveUsual: return counted(String(localized: "Above usual"))
            case .targetLeft:
                return entry.text.map { (String(localized: "Left today"), $0, nil) }
            }
        }
    }

    /// The row-wide card's caption, scoped to the window its picture draws and to what the strip under it
    /// does not already say. Thirty days of line keep the usual and the range; the week's seven bars take
    /// the daily average, because the strip beside them already carries the week's total and its best.
    static func wideCaption(key: String, points: [MeasureFacts.Point], values: [Double], unit: String) -> String? {
        // Where the strip under the chart names the range, the caption leaves it out: one card said it twice.
        guard isDayTotal(key) else {
            return summaryLine(key: key, values: values, unit: unit, namesRange: !MeasureFacts.stripNamesRange(key: key))
        }
        let facts = MeasureFacts.read(points: points, today: Repository.localDayKey(Date()))
        guard let average = facts.weekAverage else { return nil }
        let text = MeasureTileReading.figure(key: key, value: average)
        let withUnit = unit.isEmpty || unit.hasPrefix("/") ? text : "\(text) \(unit)"
        return String(localized: "\(withUnit) a day")
    }

    /// A day key as the strip writes it: day and month, no year, because every mark is inside thirty days.
    static func shortDate(_ day: String) -> String? {
        guard let date = WeightSeries.date(forDay: day) else { return nil }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    static func summaryLine(key: String, values: [Double], unit: String, namesRange: Bool = true) -> String? {
        guard let s = MeasureTileReading.summary(key: key, values: values) else { return nil }
        let usual = unit.isEmpty || unit.hasPrefix("/") ? s.usual : "\(s.usual) \(unit)"
        let line = String(localized: "usually \(usual)")
        return namesRange ? line + " · " + String(localized: "range \(s.low) to \(s.high)") : line
    }

    static func deltaTone(key: String, values: [Double]) -> Color? {
        switch MeasureTileReading.tone(key: key, values: values) {
        case .good?: return ForgeColor.chargeInk
        case .small?: return StrandPalette.statusWarningForeground
        case .large?: return StrandPalette.statusCritical
        case nil: return nil
        }
    }

    /// Stress on its 0 to 3 scale as a word: "2,2" alone said nothing without the scale beside it.
    static func stressWord(_ score: Double) -> String {
        switch StressBand(score: score) {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        }
    }

    /// The short names the Liquid Today tiles use: a catalog title is cut off in a row of three.
    private static func shortTitle(_ key: String) -> String? {
        switch key {
        case "hrv": return "HRV"
        case "rhr": return String(localized: "Rest HR")
        case "sleep_total_min": return String(localized: "Sleep")
        case "stress": return String(localized: "Stress")
        case "spo2": return "SpO₂"
        case "skin_temp": return String(localized: "Skin Temp")
        case "resp_rate": return String(localized: "Respiratory")
        case "calories_in": return String(localized: "Calories")
        default: return nil
        }
    }

    /// Each measure in the colour the Liquid Today tiles give it.
    /// WHICH colour a measure gets is decided once, in the shared table (`TileMeasures.tint`); this only
    /// says what that name is in this phone's palette.
    static func tint(_ key: String) -> Color {
        switch TileMeasures.tint(forKey: key) {
        case .charge: return StrandPalette.chargeColor
        case .effort: return StrandPalette.effortColor
        case .rest: return StrandPalette.restColor
        case .cyan: return StrandPalette.metricCyan
        case .rose: return StrandPalette.metricRose
        case .amber: return StrandPalette.metricAmber
        case .energy: return StrandPalette.energyHighlight
        }
    }

    /// The preferred source first, then any other source of the same measure that has data.
    private func load() async {
        // One door for every measure (`StoreReader.tileHistory`), and Android reads through the same one:
        // the step resolver for steps, one skin-temperature scale, the gallery's source then any other
        // catalogue source for the rest. The days travel with the values, because the facts line asks when
        // something was last recorded, not only what it was (`MeasureFacts`).
        // Read once, whichever way this returns; a read cut short by a newer one leaves the tile loading. What was
        // read is kept for the next build of the tile.
        defer {
            if !Task.isCancelled {
                loaded = true
                ForgeLastValues.keep(Kept(values: storedValues, points: storedPoints, skinKind: skinKind,
                                          calmShare: calmShare, resolvedTarget: resolvedTarget),
                                     Self.memoryKey(key))
            }
        }
        metric = ForgeWidgetMeasures.descriptor(key, source)
        let prefer = SkinTempDisplay.Kind(rawValue: skinTempDisplayRaw) ?? .absolute
        let history = await repo.tileHistory(key: key, days: TileMeasures.windowDays(forKey: key),
                                            skinTempPrefer: prefer)
        skinKind = history.skinKind
        if key == "sleep_total_min" {
            // The latest night from the resolver the Sleep tab, the timeline and the Last night card read,
            // so the tile cannot print another figure for the night they all show.
            let s = await ForgeRecentSleep.withLatestNight(history.points.map { (day: $0.day, value: $0.value) }, repo: repo)
            storedValues = s.map(\.value)
            storedPoints = s.map { .init(day: $0.day, value: $0.value) }
            return
        }
        storedValues = history.values
        storedPoints = history.points
        if MeasureFacts.resolvesItsTarget(forKey: key) {
            // Protein's goal is the day's macro goal, which only the goal resolver can answer. Asked
            // through the SAME reading the Nutrition tile loads, so the two tiles beside each other on
            // Today cannot name different protein goals.
            resolvedTarget = await ForgeNutritionReading.load(repo: repo, profile: profile)?.proteinGoal
        }
        if key == "stress" {
            // Over two columns stress says how much of today was calm (owner's table, 2026-11-19): a daily
            // figure as a word says what it is, the share of the day says how it got there. The same hours
            // the row-wide card draws, through the same resolver.
            let hours = await StressDayCurve.today(repo: repo,
                                                   personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled)?
                .result.hours
            calmShare = DaytimeStress.calmShare(hours ?? [])
        }
    }
}

/// The row of extra facts under a row-wide tile's chart: a quiet label with its figure, and a date under
/// the one figure that has one.
///
/// Up to three, side by side on one baseline, because a block that wraps onto a second line turns the strip
/// into a paragraph. Nothing is drawn when a short history answers none of them, so an empty strip costs no
/// room rather than leaving three labels over three dashes.
struct ForgeFactStrip: View {
    let blocks: [(label: String, value: String, detail: String?)]

    var body: some View {
        if !blocks.isEmpty {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(blocks.prefix(3).enumerated()), id: \.offset) { _, block in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: block.label).font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                        Text(verbatim: block.value)
                            .font(.system(.subheadline, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ForgeColor.text)
                        if let detail = block.detail {
                            Text(verbatim: detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// Seven bars, one for each day of the week ending today, with the weekday letters under them and a dashed
/// rule where there is a goal.
///
/// For a measure that is a DAY TOTAL this is the better row-wide picture than thirty days of line (owner,
/// 2026-11-19): steps, the energy burned, the water drunk and the minutes in a heart-rate zone are things
/// you do in a day, and the question is which days you did them on. A day with nothing recorded is drawn as
/// an empty slot rather than left out, so the week keeps its shape and a gap reads as a gap.
struct ForgeWeekBars: View {
    /// The series, day-keyed; only the seven days ending `today` are drawn.
    let points: [MeasureFacts.Point]
    let today: String
    let goal: Double?
    let tint: Color
    var height: CGFloat = 96

    var body: some View {
        let week = Self.week(points: points, today: today)
        let top = max(week.compactMap(\.value).max() ?? 0, goal ?? 0)
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(week, id: \.day) { slot in
                        let fraction = top > 0 ? min(1, max(0, (slot.value ?? 0) / top)) : 0
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            // Today solid, the days behind it quieter: the bar the wearer is still filling
                            // is the one being asked about.
                            .fill(tint.opacity(slot.day == today ? 1 : 0.5))
                            .frame(height: max(2, height * fraction))
                            .frame(maxWidth: .infinity)
                    }
                }
                // One dashed rule for the goal, over the bars, so "over the goal" can be seen and not
                // only read in the strip below.
                if let goal, goal > 0, top > 0 { ForgeGoalRule().offset(y: -height * CGFloat(goal / top)) }
            }
            .frame(height: height, alignment: .bottom)
            HStack(spacing: 6) {
                ForEach(week, id: \.day) { slot in
                    Text(verbatim: Self.weekdayLetter(slot.day))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// The seven day keys ending `today`, oldest first, each with its value where there is one.
    static func week(points: [MeasureFacts.Point], today: String) -> [(day: String, value: Double?)] {
        let byDay = Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        return (0..<7).reversed().map { back in
            let day = MeasureFacts.dayKey(today, minusDays: back)
            return (day: day, value: byDay[day])
        }
    }

    /// The weekday in full, for a chart read aloud.
    static func weekdayName(_ day: String) -> String {
        WeightSeries.date(forDay: day)?.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale)) ?? day
    }

    static func weekdayLetter(_ day: String) -> String {
        guard let date = WeightSeries.date(forDay: day) else { return "" }
        return String(date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)).prefix(2))
    }
}

/// AgeLess as a small tile: the AgeLess age, with the calendar age under it. Opens the AgeLess page.
struct ForgeAgeLessWidget: View {
    /// Over two columns: the years against the calendar age as the change beside the figure.
    var detailed = false
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// The week the last read found, shared with the wide card and kept for the next build of either.
    @State private var week: HealthspanWeek? = ForgeLastValues.value(ForgeAgeLessWidget.memoryKey)
    /// The first read in this run has finished: until then an empty tile is loading, not empty.
    @State private var loaded = ForgeLastValues.value(ForgeAgeLessWidget.memoryKey) as HealthspanWeek? != nil

    var body: some View {
        NavigationLink(value: ForgeRoute.ageless) {
            ForgeTodayTile(label: "AgeLess", symbol: "hourglass",
                           value: week.map { HealthspanSection.years($0.result.healthspanAge) },
                           unit: String(localized: "years"),
                           caption: week.map { String(localized: "Age \(HealthspanSection.years($0.result.chronologicalAge))") },
                           delta: detailed ? week.map { Self.gapText($0.result.healthspanAge - $0.result.chronologicalAge) } : nil,
                           deltaColor: week.map { $0.result.healthspanAge <= $0.result.chronologicalAge ? ForgeColor.chargeInk : StrandPalette.statusCritical },
                           tint: week.map { $0.result.healthspanAge <= $0.result.chronologicalAge ? ForgeColor.charge : ForgeColor.effort }
                               ?? ForgeColor.accent,
                           loading: !loaded)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: repo.reloadKey(.series, .daily, .body, .profile)) {
            let read = await ForgeAgeLessWidget.latestWeek(repo: repo, profile: profile)
            guard !Task.isCancelled else { return }
            week = read
            loaded = true
            ForgeLastValues.keep(read, Self.memoryKey)
        }
    }

    /// Where the last AgeLess week is kept in memory; the week moves rarely, so it is not tied to the day.
    static let memoryKey = "ageless.week"

    /// The AgeLess age against the calendar age as a signed change, "↘ −2.1" younger, "↗ +1.4" older.
    static func gapText(_ gap: Double) -> String {
        let n = abs(gap).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
        return abs(gap) < 0.05 ? "±0" : gap < 0 ? "↘ −\(n)" : "↗ +\(n)"
    }

    /// The week the AgeLess page opens on, read through the shipped engine; nil without a sex in the profile.
    static func latestWeek(repo: Repository, profile: ProfileStore) async -> HealthspanWeek? {
        guard let sex = HealthspanEngine.Sex(profileValue: profile.sex) else { return nil }
        return await HealthspanSnapshot.latestWeek(repo: repo, age: profile.exactAge, sex: sex)
    }
}

/// AgeLess as a full-width card: the top of the AgeLess page on its age line.
struct ForgeAgeLessWideWidget: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var week: HealthspanWeek? = ForgeLastValues.value(ForgeAgeLessWidget.memoryKey)
    /// The week has been read once; before that the card has its loading look.
    @State private var loaded = false

    var body: some View {
        ForgeAgeLessSummary(week: week, loading: !loaded)
            .task(id: repo.reloadKey(.series, .daily, .body, .profile)) {
                let read = await ForgeAgeLessWidget.latestWeek(repo: repo, profile: profile)
                guard !Task.isCancelled else { return }
                week = read
                loaded = true
                ForgeLastValues.keep(read, ForgeAgeLessWidget.memoryKey)
            }
    }
}

/// The latest session: sport, when and how long, and its Effort. Opens the workout.
struct ForgeLastWorkoutWidget: View {
    @EnvironmentObject private var repo: Repository
    /// The latest session as the last read found it, kept for the next build of the card (`ForgeLastValues`).
    @State private var row: WorkoutRow? = ForgeLastValues.value(ForgeLastWorkoutWidget.memoryKey)
    @State private var loaded = ForgeLastValues.value(ForgeLastWorkoutWidget.memoryKey) as WorkoutRow? != nil
    private static let memoryKey = "lastWorkout.row"
    /// Small: how long it was. Over two columns: the sport beside it.
    var compact: TileSize? = nil
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    var body: some View {
        Group {
            if let compact {
                ForgeCardTile(symbol: "figure.run", label: String(localized: "Latest workout"),
                              value: row.map { Self.length($0).value }, unit: row.map { Self.length($0).unit } ?? "",
                              caption: row.map { row in
                                  let name = Repository.sessionName(row, titles: repo.sessionTitles)
                                  return compact == .medium ? name + " · " + Self.when(row) : name
                              },
                              tint: ForgeColor.effort,
                              route: row.map { ForgeRoute.workout(startTs: $0.startTs, sport: $0.sport) } ?? ForgeRoute.workouts,
                              loading: !loaded,
                              foot: row.flatMap { WorkoutZones.percents($0.zonesJSON) }.map { .zones($0) },
                              trailing: compact == .medium ? row?.strain.map {
                                  DomainTheme.effort.productName + " "
                                      + ForgeToday.effortText($0, scale: UnitPrefs.resolveEffortScale(effortScaleRaw))
                              } : nil)
            } else if let row {
                ForgeWidgetCard(title: String(localized: "Latest workout"), symbol: "figure.run", tint: ForgeColor.effort,
                                route: ForgeRoute.workout(startTs: row.startTs, sport: row.sport)) { ForgeLastWorkoutCard(row: row) }
            } else {
                ForgeWidgetCard(title: String(localized: "Latest workout"), symbol: "figure.run", tint: ForgeColor.effort,
                                route: ForgeRoute.workouts) {
                    if loaded {
                        ForgeTileEmpty(symbol: "figure.run", text: String(localized: "Workouts you record or import appear here."),
                                       tint: ForgeColor.effort)
                    } else {
                        ForgeLinesLoading()
                    }
                }
            }
        }
        .task(id: repo.reloadKey(.workouts, .strength)) {
            let latest = await repo.workoutRows(days: 60, reconcileHrCap: 0).max { $0.endTs < $1.endTs }
            guard !Task.isCancelled else { return }
            row = latest
            loaded = true
            ForgeLastValues.keep(latest, Self.memoryKey)
        }
    }

    /// "56 min" under an hour, "1:12 h" from there.
    private static func length(_ row: WorkoutRow) -> (value: String, unit: String) {
        let minutes = ((row.durationS ?? Double(max(row.endTs - row.startTs, 0))) / 60).rounded()
        return minutes < 60 ? (String(Int(minutes)), String(localized: "min"))
            : (ForgeTodayView.hoursMinutes(minutes), String(localized: "h"))
    }

    private static func when(_ row: WorkoutRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
<<<<<<< HEAD
        let minutes = (row.durationS ?? Double(max(row.endTs - row.startTs, 0))) / 60
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // The sport's symbol in its colour, no square behind it (calm-chrome round, 2026-12-14).
                WorkoutTypeIcon(workoutType: row.sport, size: 22, weight: .semibold, color: tint)
                    .frame(width: 32, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Repository.sessionName(row, titles: repo.sessionTitles))
                        .font(.system(.headline)).foregroundStyle(ForgeColor.text).lineLimit(1)
                    Text(verbatim: WorkoutDayText.text(start) + " "
                         + start.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))
                         + " · " + String(localized: "\(Int(minutes)) min"))
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let strain = row.strain {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(ForgeToday.effortText(strain, scale: UnitPrefs.resolveEffortScale(effortScaleRaw)))
                            .font(ForgeFont.figure(24)).foregroundStyle(ForgeColor.text)
                        Text(DomainTheme.effort.productName).font(.system(.caption2)).foregroundStyle(ForgeColor.secondary)
                    }
                }
            }
            // Where the effort went: the heart-rate zones of the session, when it stored them.
            if let zones = WorkoutZones.percents(row.zonesJSON) {
                ForgeZoneBar(percents: zones, minutes: minutes)
            }
        }
        .accessibilityElement(children: .combine)
=======
        return LiquidTodayView.workoutDayText(start) + " "
            + start.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale))
>>>>>>> v13.2.0-dx
    }
}

/// Today's burn against a usual day: the total, one bar of its parts and each part with its figure. What was eaten is
/// the Nutrition tile's to say. Opens the Energy page.
struct ForgeEnergyWidget: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// The day's figures as the last read found them, kept while a later read runs and for the next build of the
    /// card (`ForgeLastValues`), so the ring and the small tile draw on the first frame.
    @State private var summary: DailyEnergySummary? = ForgeEnergyWidget.kept?.summary
    @State private var usual: Double? = ForgeEnergyWidget.kept?.usual
    @State private var loaded = ForgeEnergyWidget.kept != nil
    private struct Kept { let summary: DailyEnergySummary?; let usual: Double? }
    private static var kept: Kept? { ForgeLastValues.value(ForgeLastValues.dayKey("energy.today")) }
    /// Over two columns: what the day has burned, with the resting and active parts that make it up.
    ///
    /// Not what was eaten. The Nutrition tile carries the eating (owner, 2026-11-18), so the day's intake
    /// is not stated twice on one page, and Android's energy card has the same two parts to say.
    var compact: TileSize? = nil

    var body: some View {
        if let compact {
            ForgeCardTile(symbol: "flame.fill", label: String(localized: "Energy"),
                          value: summary?.totalBurnedSoFar.map(Self.whole), unit: "kcal",
                          caption: compact == .medium ? Self.partsLine(summary) : String(localized: "Burned so far"),
                          tint: StrandPalette.forgeEnergyActive, route: Optional<ForgeRoute>.none, tabRoute: TabRoute.energy,
                          loading: !loaded,
                          foot: ForgeEnergyParts(summary, usual: usual).map { .energy($0) })
                .task(id: repo.derivedReload) { await loadEnergy() }
        } else {
            full
        }
    }

    /// "Resting 1.620 · Everyday 480 · Active 480", from the same summary the full card draws its ring from.
    static func partsLine(_ summary: DailyEnergySummary?) -> String? {
        guard let summary, let resting = summary.basalBurnedSoFar, let active = summary.activeBurnedSoFar
        else { return nil }
        var parts = [String(localized: "Resting") + " " + whole(resting)]
        if let everyday = summary.everydayBurnedSoFar, everyday > 0 {
            parts.append(String(localized: "Everyday") + " " + whole(everyday))
        }
        parts.append(String(localized: "Active") + " " + whole(active))
        return parts.joined(separator: " · ")
    }

    /// Grouped as every other figure ("1.612", not "1612").
    private static func whole(_ v: Double) -> String { Int(v.rounded()).formatted(.number.locale(AppLanguage.activeLocale)) }

    @ViewBuilder private var full: some View {
        NavigationLink(value: TabRoute.energy) {
            VStack(alignment: .leading, spacing: 12) {
                ForgeTileHeader(symbol: "flame.fill", title: String(localized: "Energy"), tint: StrandPalette.forgeEnergyActive)
                if let summary, let total = summary.totalBurnedSoFar {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(verbatim: Self.whole(total)).font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                            Text(verbatim: "kcal").font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                        }
                        Text("Burned so far").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    if let parts = ForgeEnergyParts(summary, usual: usual) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForgeEnergyBar(parts: parts)
                            if let usual = parts.usual {
                                Text("Usual day \(Self.whole(usual)) kcal")
                                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }
                    VStack(spacing: 0) {
                        figure(StrandPalette.forgeEnergyResting, String(localized: "Resting"), summary.basalBurnedSoFar)
                        if let everyday = summary.everydayBurnedSoFar, everyday > 0 {
                            Divider().overlay(ForgeColor.hairline)
                            figure(StrandPalette.forgeEnergyEveryday, String(localized: "Everyday"), everyday)
                        }
                        Divider().overlay(ForgeColor.hairline)
                        figure(StrandPalette.forgeEnergyActive, String(localized: "Active"), summary.activeBurnedSoFar)
                    }
                } else if summary != nil {
                    // Nothing measured yet: one quiet line. The flame stands in the head right above.
                    ForgeTileEmpty(symbol: nil, text: String(localized: "Nothing recorded today yet."),
                                   tint: StrandPalette.forgeEnergyActive)
                } else if loaded {
                    ForgeTileEmpty(symbol: "flame.fill",
                                   text: String(localized: "Energy appears as soon as a connected source records activity."),
                                   tint: StrandPalette.forgeEnergyActive)
                } else {
                    // Still reading: the figure's, the bar's and the rows' places, never an empty card (W2-7).
                    VStack(alignment: .leading, spacing: 12) {
                        LoadingBar(width: 110, height: 24)
                        LoadingBar(width: 240, height: 10)
                        LoadingBar(width: 160, height: 10)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(Text("loading"))
                }
            }
            .forgeCard(radius: ForgeRadius.card, padding: 16)
        }
        .buttonStyle(LiquidPressStyle())
        .task(id: repo.derivedReload) { await loadEnergy() }
    }

    /// One loader for both forms, so the small tile and the card can never show different burns.
    private func loadEnergy() async {
        let today = Repository.logicalDayKey(Date())
        let all = await repo.energySummaries(days: 30, profile: Repository.analyticsProfile(profile))
        guard !Task.isCancelled else { return }
        summary = all.first { $0.day == today }
        usual = ForgeEnergyView.usualTotal(all, today: today)
        loaded = true
        ForgeLastValues.keep(Kept(summary: summary, usual: usual), ForgeLastValues.dayKey("energy.today"))
    }

    private func figure(_ color: Color, _ title: String, _ value: Double?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
            Spacer(minLength: 4)
            Text(verbatim: value.map(Self.whole) ?? "–")
                .font(.system(.subheadline).monospacedDigit()).foregroundStyle(ForgeColor.text)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Gallery

struct ForgeWidgetGallery: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ForgeTodayWidgetStore.shared
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    private var healthspanEnabled: Bool { HealthspanFeature.isEnabled }
    @EnvironmentObject private var repo: Repository
    /// Whether anything has been eaten at all, which decides if the Nutrition tile is offered.
    @State private var foodLogged = false

    var body: some View {
        NavigationStack {
            List {
                // One section per catalogue group (owner, 2026-11-18): twenty-odd measures in a single run
                // is a list nobody reads to the end.
                ForEach(ForgeWidgetMeasures.sections) { group in
                    Section {
                        ForEach(group.measures) { m in
                            if let d = ForgeWidgetMeasures.descriptor(m.key, m.source) {
                                row(symbol: d.icon, title: d.title,
                                    subtitle: ForgeTodayWidget.wholeRowMeasures.contains(m.key)
                                        ? String(localized: "Wide · its thirty days")
                                        : String(localized: "Small · the latest value and its month")) {
                                    store.add(.init(kind: .measure, key: m.key, source: m.source))
                                }
                            }
                        }
                    } header: { Text(verbatim: ForgeWidgetMeasures.title(group.section)) }
                }
                Section {
                    row(symbol: "chart.bar.fill", title: String(localized: "Training load"),
                        subtitle: String(localized: "Wide · both lanes against your usual")) { store.add(.init(kind: .trainingLoad)) }
                    row(symbol: "flag.fill", title: String(localized: "Goals"),
                        subtitle: String(localized: "Wide · this week's goals")) { store.add(.init(kind: .goals)) }
                    row(symbol: "flame.fill", title: String(localized: "Energy"),
                        subtitle: String(localized: "Wide · what you burned today and its parts")) { store.add(.init(kind: .energy)) }
                    // Offered only once something has been eaten, as the cycle card is offered only to the
                    // people it is for: an empty Nutrition tile is a goal with nothing to weigh against it.
                    if foodLogged {
                        row(symbol: "fork.knife", title: String(localized: "Nutrition"),
                            subtitle: String(localized: "Small · what is left of today")) { store.add(.init(kind: .nutrition)) }
                    }
                    row(symbol: "figure.run", title: String(localized: "Latest workout"),
                        subtitle: String(localized: "Wide · your last session and its Effort")) { store.add(.init(kind: .lastWorkout)) }
                    if healthspanEnabled {
                        row(symbol: "hourglass", title: "AgeLess",
                            subtitle: String(localized: "Small · your AgeLess age")) { store.add(.init(kind: .ageless)) }
                        row(symbol: "hourglass", title: "AgeLess",
                            subtitle: String(localized: "Wide · your AgeLess age on the age line")) { store.add(.init(kind: .ageless, wide: true)) }
                    }
                    row(symbol: "moon.fill", title: String(localized: "Last night"),
                        subtitle: String(localized: "Wide · hours asleep and bedtime")) { store.add(.init(kind: .lastNight)) }
                    row(symbol: "bed.double.fill", title: String(localized: "Sleep duration"),
                        subtitle: String(localized: "Wide · seven nights against your usual")) { store.add(.init(kind: .sleepWeek)) }
                    row(symbol: "calendar", title: String(localized: "This week's plan"),
                        subtitle: String(localized: "Wide · done and planned days")) { store.add(.init(kind: .weekPlan)) }
                    row(symbol: "mountain.2.fill", title: String(localized: "Way to your goal"),
                        subtitle: String(localized: "Wide · how far your diet plan has come")) { store.add(.init(kind: .dietGoal)) }
                    if coachFeatureEnabled {
                        row(symbol: "bubble.left.fill", title: String(localized: "Coach note"),
                            subtitle: String(localized: "Wide · the coach's latest line")) { store.add(.init(kind: .coachNote)) }
                    }
                    row(symbol: "moon.stars.fill", title: String(localized: "Tonight"),
                        subtitle: String(localized: "Wide · bedtime for a full night and the alarm")) { store.add(.init(kind: .tonight)) }
                    row(symbol: "dumbbell.fill", title: String(localized: "Next session"),
                        subtitle: String(localized: "Wide · your next planned routine, ready to start")) { store.add(.init(kind: .nextSession)) }
                    row(symbol: "chart.line.uptrend.xyaxis", title: String(localized: "What changed"),
                        subtitle: String(localized: "Wide · this week against last, in a word")) { store.add(.init(kind: .changes)) }
                    row(symbol: "lightbulb.fill", title: String(localized: "What works"),
                        subtitle: String(localized: "Wide · the habit that moves your Charge most")) { store.add(.init(kind: .whatWorks)) }
                    row(symbol: "wind", title: String(localized: "Breathe"),
                        subtitle: String(localized: "Small · two calm minutes, one tap away")) { store.add(.init(kind: .breathe)) }
                    row(symbol: "battery.75percent", title: String(localized: "Strap"),
                        subtitle: String(localized: "Small · battery and last sync")) { store.add(.init(kind: .strap)) }
                    if cycleEnabled, ForgeCycleAudience.applies(sex: profile.sex, bodyFormulaSex: profile.bodyFormulaSex) {
                        row(symbol: "drop.fill", title: String(localized: "Cycle"),
                            subtitle: String(localized: "Wide · cycle day and phase")) { store.add(.init(kind: .cycle)) }
                    }
                    row(symbol: "sparkles", title: String(localized: "Momentum"),
                        subtitle: String(localized: "Wide · what matters most right now")) { store.add(.init(kind: .momentum)) }
                    row(symbol: "drop.fill", title: String(localized: "Hydration"),
                        subtitle: String(localized: "Small · water today against your goal")) { store.add(.init(kind: .water)) }
                    row(symbol: "heart.fill", title: String(localized: "Live heart rate"),
                        subtitle: String(localized: "Small · a heart beating with your pulse")) { store.add(.init(kind: .liveHeart)) }
                    row(symbol: "waveform.path.ecg", title: String(localized: "Live heart rate"),
                        subtitle: String(localized: "Wide · your heart rate as a curve")) { store.add(.init(kind: .liveHeart, wide: true)) }
                    row(symbol: "heart.text.square.fill", title: String(localized: "Heart rate through the day"),
                        subtitle: String(localized: "Wide · the whole day, with sleep and workouts")) { store.add(.init(kind: .dayHeart)) }
                } header: { Text("Cards") }
            }
            .scrollContentBackground(.hidden)
            .background(ForgeColor.canvas.ignoresSafeArea())
            .navigationTitle(Text("Add a widget"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { foodLogged = await ForgeNutritionReading.load(repo: repo, profile: profile)?.logged ?? false }
        }
        .presentationDetents([.medium, .large])
        .solidSheet()
    }

    private func row(symbol: String, title: String, subtitle: String, add: @escaping () -> Void) -> some View {
        Button {
            add()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                    .frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(.body, weight: .semibold)).foregroundStyle(ForgeColor.text)
                    Text(subtitle).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
                Spacer(minLength: 6)
                Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(ForgeColor.accent)
            }
        }
        .listRowBackground(ForgeColor.card)
    }
}
#endif
