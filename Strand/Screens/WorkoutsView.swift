import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore
import Foundation
import StrandCore

// MARK: - Workouts
//
// The activity log, instrument-grade and uniform. Built ONLY from the locked Noop
// component system (NoopMetrics / NoopCard / StatTile / SectionHeader /
// SegmentedPillControl / SourceBadge) so every card, tile and row lines up:
//
//  • a range pill (7D / 30D / 90D / 1Y / All) that filters the loaded sessions,
//  • a LazyVGrid of summary StatTiles (count / time / calories / distance / most-active),
//  • an "ACTIVITY BREAKDOWN" LazyVGrid of per-sport NoopCards — identical internal layout,
//  • an "ALL SESSIONS" NoopCard containing fixed-height rows (date · sport · dur · HR · kcal · dist · source).
//
// No custom card heights, paddings, colours or surfaces — uniformity is the bar.

/// "Delete" for an imported session: the second step says where the session stays. Empty for every other source.
struct ImportedWorkoutDeleteMenu: View {
    let row: WorkoutRow
    let remove: () -> Void

    var body: some View {
        if let source = WorkoutSource.removableImport(row.source) {
            Divider()
            Menu("Delete") {
                Section {
                    Button("Delete from Rhova", role: .destructive, action: remove)
                } header: {
                    switch source {
                    case WorkoutSource.healthConnectSource:
                        Text("It stays in Health Connect. Rhova will not import it again.")
                    case WorkoutSource.hevySource:
                        Text("It stays in Hevy. Rhova removes its sets too and will not import it again.")
                    case "lifting":
                        Text("Your file is not changed. Rhova removes its sets too and will not import this session again.")
                    case "activity-file":
                        Text("Your file is not changed. Rhova will not import this session again.")
                    default:
                        Text("It stays in Apple Health. Rhova will not import it again.")
                    }
                }
            }
        }
    }
}

/// A delete that would take a workout with several parts along, waiting for the wearer's yes: the list shows such an
/// evening as one row, so one tap would remove every match in it.
struct WorkoutRemoval {
    let workouts: Int
    let parts: Int
    let remove: () -> Void

    /// Runs `remove` straight away, or hands it to `ask` when one of the rows has several parts.
    @MainActor static func run(_ rows: [WorkoutRow], repo: Repository, ask: @escaping (WorkoutRemoval) -> Void,
                               remove: @escaping () -> Void) {
        Task {
            var counts: [Int] = []
            for row in rows { counts.append(await repo.workoutParts(of: row).count) }
            if counts.contains(where: { $0 > 1 }) {
                ask(WorkoutRemoval(workouts: rows.count, parts: counts.reduce(0, +), remove: remove))
            } else {
                remove()
            }
        }
    }
}

extension View {
    func workoutRemovalDialog(_ removal: Binding<WorkoutRemoval?>) -> some View {
        let waiting = removal.wrappedValue
        let title: LocalizedStringKey = (waiting?.workouts ?? 1) > 1
            ? "Delete \(waiting?.workouts ?? 0) workouts?" : "Delete all \(waiting?.parts ?? 0) parts?"
        return confirmationDialog(
            title,
            isPresented: Binding(get: { removal.wrappedValue != nil }, set: { if !$0 { removal.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: waiting
        ) { asked in
            Button("Delete", role: .destructive, action: asked.remove)
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            if asked.workouts > 1 {
                Text("Some of them have several parts. Those are deleted too.")
            } else {
                Text("To remove only one part, choose Edit instead.")
            }
        }
    }
}

struct WorkoutsView: View {
    @EnvironmentObject var repo: Repository
    /// The empty state's "Open Data Sources" button routes through the shell (`NavRouter`), because
    /// neither shell exposes a selection this screen could set directly.
    @EnvironmentObject var router: NavRouter
    /// PERF (chart-invalidation): `AppModel` publishes `bpm` at ~1 Hz (AppModel.swift:202) via
    /// `@Published`, and `@EnvironmentObject` subscribes to the WHOLE object's `objectWillChange` —
    /// regardless of which properties `body` actually reads. Holding `model: AppModel` here re-ran this
    /// screen's entire ~1900-line body (chart + grids + sorting) every tick. `hrMax` and `analyzeRecent()`
    /// are the only two things this screen needs, and both live on sub-objects (`ProfileStore`,
    /// `IntelligenceEngine`) injected separately at the app root (StrandApp.swift) — neither publishes at
    /// live-tick frequency. The one genuinely `AppModel`-dependent piece ("Start Workout" / active-session
    /// state, #459) is isolated into `WorkoutStartControl`, mirroring `HealthView`'s live-observing-leaf
    /// pattern (HealthView.swift:17-22, 44-46), so a tick re-renders only that small leaf.
    @EnvironmentObject var profile: ProfileStore
    @EnvironmentObject var intelligence: IntelligenceEngine
    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    // Exercise-distance preference (#1913). Unset follows the original combined preference.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(
            system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
            override: distanceSystemRaw)
    }

    // Effort display scale (#268) — drives the effort hero's read-out. Display-only.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// All loaded sessions, newest first. Seedable for previews. #797: this holds only the rows inside the
    /// currently-LOADED window (`loadedWindowDays`), not the entire history. A 1700+-workout import made
    /// the eager all-rows read + sort fire on every `refreshSeq` bump (first paint AND every backfill
    /// slice). First paint loads a bounded window; selecting a wider range than is loaded lazily pages in
    /// the rest (`expandWindow`).
    @State private var allRows: [WorkoutRow]
    @State private var loaded: Bool
    @State private var seededInitialRange = false
    /// Current (the most recent sessions) or Archived (everything older). A view split only: archived rows
    /// stay in the database and are one tap away.
    @State private var scope: Scope = .current

    @State private var range: Range = .all
    /// #797: how many trailing days of workouts are currently LOADED into `allRows`. First paint loads
    /// `Self.firstPaintWindowDays`; picking "All" (or a range wider than this) pages the full history in on
    /// demand. nil means the full history is loaded (the user expanded to "All"). Preview rows are treated
    /// as fully loaded (nil) so the preview path is unchanged.
    @State private var loadedWindowDays: Int?
    private let usesPreviewRows: Bool

    /// Daily active-calorie totals (day "yyyy-MM-dd" → kcal) for the 13-week heatmap, loaded alongside the
    /// rows. Empty until loaded / when there's no daily-calorie data (the heatmap then hides itself).
    @State private var dailyKcal: [String: Double] = [:]
    /// Resting heart rate per local day, for pricing a session that recorded no energy of its own.
    /// Loaded once per list load rather than per row — it is a database read, and the kcal column
    /// renders for every visible session.
    @State private var restingHrByDay: [String: Double] = [:]
    @State private var peakMETByDay: [String: Double] = [:]
    /// The strap model's figure per session (`Repository.strapSessionEnergy`), for the rows that
    /// recorded none. Reloaded when the rows change and whenever the energy model republishes.
    @State private var strapEnergyByKey: [String: Double] = [:]

    /// Local `yyyy-MM-dd` formatter for the heatmap's day keys + "today" anchor (matches the stored keys).
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private func todayDayString() -> String { Self.dayFormatter.string(from: Date()) }

    /// #797: trailing-day window the FIRST workouts read is bounded to, so first paint never sorts a
    /// multi-thousand-workout history. Comfortably covers the default range (the tightest range with ≥2
    /// sessions, almost always ≤90 days); a wider pick pages the rest in via `expandWindow`. 400 days
    /// covers the 1Y range plus headroom.
    static let firstPaintWindowDays = 400

    // iPhone (.compact) can't fit the labelled "Add workout" button beside the 5-segment range pill —
    // the button got crushed into a tall sliver (#234/#339). Stack them there; iPad/Mac keep one row.
    #if os(iOS)
    @Environment(\.horizontalSizeClass) var hSizeClass
    #endif

    /// Read here so `recoveryLegend`'s swatch can match what `WorkoutRecoveryTrendChart` draws — the
    /// chart reads the same value independently, and a legend that disagreed with its chart would be
    /// worse than no legend. Outside the `#if os(iOS)` above: the recovery card is cross-platform.
    @Environment(\.noopDifferentiateWithoutColor) private var differentiateWithoutColor

    /// The add/edit sheet target: `.some(nil)` = add a new workout, `.some(row)` = edit `row`,
    /// `nil` = sheet closed. Wrapped in Identifiable so `.sheet(item:)` can drive presentation.
    @State private var sheet: WorkoutSheetTarget?
    @State var removal: WorkoutRemoval?

    /// The read-only detail screen target — a tapped session. Drives a `.sheet(item:)` separate from
    /// the add/edit sheet so a primary tap (detail) and the ••• menu (edit) never collide. (#410)
    @State private var detail: WorkoutDetailTarget?

    /// A specific workout's natural key (`selectionKey`) to auto-open on arrival, threaded from
    /// `TabRoute.workoutDetail` — Today's "Latest Workouts" tiles push straight to one session instead
    /// of landing on the bare list. Consumed (and cleared) the first time `allRows` loads.
    @State private var pendingDetailKey: String?

    /// A transient one-line note shown after a manual save / relabel for a sport that already has a
    /// solid/building ActivityCost entry — "Sessions like this usually …" (#439). Auto-clears.
    @State private var postLogNote: String?

    /// #516: eligible workouts in the visible 7/30/90-day window, calculated from recorded HR. Wider
    /// workout ranges intentionally keep this trend capped at 90 days so opening a deep history never
    /// launches hundreds of raw-HR reads.
    @State private var recoveryTrend: [WorkoutRecoveryTrendPoint] = []

    // MARK: - Filters + selection (#64)

    /// Filter beyond the time range: a displayed-sport key (nil = all), an origin class (nil = all), and
    /// a free-text search over the displayed sport. Pure `WorkoutFilter` applies them after the window cut.
    @State private var sportFilter: String?
    @State private var sourceFilter: WorkoutSource?
    @State private var searchText = ""
    /// Analysis migration required: no. Advanced filters are merely disclosed on demand.
    @State private var showingFilters = false

    /// Multi-select + merge mode. `selectionMode` toggles the leading checkmarks + the toolbar strip;
    /// `selected` holds the natural keys ("startTs|sport") of the chosen rows. Only MANUAL / DETECTED rows
    /// are selectable (imported history is read-only and can never be merged or bulk-deleted).
    @State var selectionMode = false
    @State var selected: Set<String> = []
    /// When every selected row is a bare detected bout, the merge has no sport to keep — this drives a
    /// small confirm sheet asking the user to name the merged session.
    @State var mergeSportPrompt: MergeSportTarget?
    /// The shared undo bar (decision 7, 2026-12-17): a deleted session leaves the list at once and is deleted when
    /// the bar goes. `hiddenKeys` holds the natural keys waiting on it; every read of the rows leaves them out.
    @StateObject var undo = ForgeUndoQueue()
    @State var hiddenKeys: Set<String> = []
    /// Several sessions picked for deletion, asked about before they go (`UndoDelete.needsConfirmation`).
    @State var confirmingBulkDelete: [WorkoutRow] = []

    /// The selection key for a row (its natural key). Stable across a reload so the checkmarks persist.
    func selectionKey(_ row: WorkoutRow) -> String { "\(row.startTs)|\(row.sport)" }

    /// Wraps the pending merge inputs so a `.sheet(item:)` can present the "name the merged session" prompt
    /// (used only when every selected row is detected, so there's no sport to inherit).
    struct MergeSportTarget: Identifiable {
        let rows: [WorkoutRow]
        let id = UUID()
    }

    /// Wraps the optional edited row so `.sheet(item:)` can present add (editing == nil) or edit.
    private struct WorkoutSheetTarget: Identifiable {
        let editing: WorkoutRow?
        /// True for "Duplicate as manual": the form pre-fills FROM a read-only row, but the save is a pure
        /// ADD. The pre-fill row is not a stored manual row, so it must never travel on as `replacing:` —
        /// it carries the ORIGINAL's natural key while claiming source "manual", and the repository would
        /// take that as an edit and retire the row it was copied from. An imported row is never passed as
        /// `replacing`; this is what makes that true.
        var isCopy = false
        let id = UUID()
    }

    /// Wraps a tapped row so `.sheet(item:)` can present its detail screen.
    private struct WorkoutDetailTarget: Identifiable {
        let row: WorkoutRow
        let id = UUID()
    }

    init(previewRows: [WorkoutRow]? = nil, openDetailKey: String? = nil) {
        _allRows = State(initialValue: previewRows ?? [])
        _loaded = State(initialValue: previewRows != nil)
        // Preview-seeded rows are treated as the full history (nil window) so the preview path never pages.
        _loadedWindowDays = State(initialValue: previewRows != nil ? nil : Self.firstPaintWindowDays)
        usesPreviewRows = previewRows != nil
        _pendingDetailKey = State(initialValue: openDetailKey)
    }

    var body: some View {
        // Compute the windowed (unscoped) rows ONCE per body evaluation and thread them into both the
        // session list below AND the HR-recovery trend `.task(id:)` further down this modifier chain.
        // SwiftUI re-runs `body` on hover/animation/1Hz HR ticks; `sessions(for:)` was independently
        // re-derived by `windowRows` here AND by `recoveryTrendRows` (via `recoveryTrendInputKey`, read on
        // every body pass as the `.task(id:)` argument) — the same unscoped filter run twice per pass.
        let resolved = effectiveRange
        let unscopedRows = sessions(for: resolved)
        let trendRows = recoveryTrendRows(from: unscopedRows)
        // The new design opens this page as "Manage sessions" under its own Workouts overview, so it names
        // what it holds rather than repeating that title.
        return ScreenScaffold(title: NoopVisualStyle.skin == .forge ? "Manage sessions" : "Workouts",
                       subtitle: classicOnlySubtitle("Every session, threaded together."),
                       onRefresh: { await repo.refresh() },
                       // PERF: the column ends in the full "All Sessions" log (the breakdown grid, the
                       // zones card, and a row-per-session table). On a large imported history the eager
                       // VStack built every section + the whole table up-front; the LazyVStack path (which
                       // is byte-identical layout) builds the off-screen sections/rows on demand instead.
                       lazy: true,
                       // The day-of-sky liquid backdrop, matching Today / Health / Sleep / Trends: a fixed,
                       // full-bleed time-of-day sky behind the scroll content (it does not scroll).
                       topBackground: liquidScaffoldSky()) {
            if allRows.isEmpty {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    if loaded {
                        #if os(iOS)
                        // An empty list's picture, decorative only; it lives in the iOS catalogue.
                        GoalHeroImage(name: "emptyWorkouts")
                            .frame(height: 200)
                            .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
                        #endif
                        ComingSoon(what: "No workouts yet. They come from your WHOOP and Apple Health history. Import in Data Sources to bring them in, or add one you tracked elsewhere.",
                                   action: ("Open Data Sources", { router.openDataSources() }))
                    } else {
                        ComingSoon.loading("Loading your sessions…", title: "Reading your sessions")
                    }
                    if loaded {
                        workoutActionRow
                    }
                }
            } else {
                // Compute the per-sport groups ONCE per body evaluation, then thread them into every
                // section — same idea as `unscopedRows` above, applied to the rest of the fan-out
                // (rows → sportGroups → …) that used to rebuild several times per render.
                // Current / Archived splits the LIST only. The figures above it say "last 30 days", so they
                // count the whole window, as on Android: cut to the ten newest they printed "10 sessions" for a
                // month that held more (2026-12-22).
                let windowRows = unscopedRows
                let listRows = Self.scopedRows(unscopedRows, scope: scope)
                let groups = sportGroups(from: windowRows)
                let zonesSummary = WorkoutZones.summary(from: windowRows)

                workoutActionRow
                scopeBar
                rangeBar(rows: windowRows, effectiveRange: resolved)
                if let postLogNote { postLogBanner(postLogNote) }
                if NoopVisualStyle.skin != .forge {
                    effortHero(rows: windowRows, effectiveRange: resolved, groups: groups)
                }
                if NoopVisualStyle.skin == .forge {
                    forgeSummary(rows: windowRows, effectiveRange: resolved, groups: groups)
                } else {
                    summarySection(rows: windowRows, effectiveRange: resolved, groups: groups)
                }
                analysisRow
                heatmapSection()
                breakdownSection(groups: groups, rows: windowRows)
                if let z = zonesSummary {
                    zonesSection(z, totalSessions: windowRows.count)
                }
                recoveryTrendSection
                sessionsSection(rows: listRows)
            }
        }
        // No page picture: the orange disc with its runner and badge beside the title was decoration only, and
        // the calm-chrome direction keeps coloured discs out of page heads (unslop round 2026-12-18).
        .forgeUndoBar(undo)
        // The new design's Training area: its controls in the one Training green.
        .environment(\.appleInspiredControlColor,
                     NoopVisualStyle.skin == .forge ? Color(light: "#248A3D", dark: "#30D158") : nil)
        .tint(NoopVisualStyle.skin == .forge ? Color(light: "#248A3D", dark: "#30D158") : StrandPalette.accent)
        // Keyed on the energy revision too: a correction of stored session energy (recipes AI-13 to AI-15)
        // or a re-priced day changes the rows and the heatmap without a strap refresh, and the list kept
        // showing the old figure until the next one. Likewise heart rate filled into Apple Health rows.
        .task(id: "\(repo.refreshSeq)|\(repo.energyPresentationRevision)|\(repo.workoutAnnotationRevision)") {
            guard !usesPreviewRows else { return }
            // #797: read only the currently-loaded window (bounded on first paint), not the whole history.
            let r = visible(await repo.workoutRows(days: loadedWindowDays ?? 4000))
            allRows = r
            let wasLoaded = loaded
            loaded = true
            if !wasLoaded {
                range = defaultRange(for: r)
                seededInitialRange = true
            }
            if let key = pendingDetailKey {
                if let row = r.first(where: { selectionKey($0) == key }) { openDetail(row) }
                pendingDetailKey = nil
            }
            // 13-week active-calorie heatmap: ~100 days of the energy model's active figure per day, the one
            // every active-energy surface reads. Loaded AFTER `loaded`/range are set so the secondary
            // heatmap never delays the list's first paint — the card is hidden until this populates.
            let toDay = todayDayString()
            dailyKcal = await repo.activeEnergyByDay(days: 100)
            // Bounded by the OLDEST row on screen rather than by the heatmap's 100 days: a session
            // from last spring is priced with last spring's resting rate, and the detail screen —
            // which reads that one day directly — must not arrive at a different figure for it.
            if let oldest = r.map(\.startTs).min() {
                let from = Self.dayFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(oldest)))
                restingHrByDay = await repo.restingHrByDay(fromDay: min(from, toDay), toDay: toDay)
                peakMETByDay = await repo.energyPeakMETByDay(fromDay: min(from, toDay), toDay: toDay)
            }
        }
        .task(id: "\(allRows.count)|\(allRows.first?.startTs ?? 0)|\(repo.energyPresentationRevision)") {
            guard !usesPreviewRows, loaded else { return }
            strapEnergyByKey = await repo.strapSessionEnergy(for: allRows)
        }
        .onAppear {
            // Preview-seeded rows skip `.task`; still choose a range that has data.
            if loaded && !seededInitialRange {
                range = defaultRange(for: allRows)
                seededInitialRange = true
            }
        }
        // #797: when the user picks a range wider than the bounded first-paint window (typically "All"),
        // page the full history in. A pick that fits the loaded window is a no-op. Also covers the
        // auto-widen: if the selected window is sparse and `effectiveRange` falls back to `.all`, the
        // full read is needed to show the older sessions.
        .onChange(of: range) { newRange in
            Task { await expandWindowIfNeeded(for: newRange == .all ? .all : effectiveRange) }
        }
        .task(id: recoveryTrendInputKey(rows: trendRows)) {
            await loadRecoveryTrend(rows: trendRows)
        }
        .sheet(item: $sheet) { target in
            // A copy pre-fills the form but replaces nothing — see `WorkoutSheetTarget.isCopy`.
            ManualWorkoutSheet(editing: target.editing, isCopy: target.isCopy, hrSource: repo) { parts, replacing, typedKcal in
                guard await repo.saveWorkoutParts(parts, replacing: replacing, typedKcal: typedKcal) else { return false }
                Task {
                    // An existing edit must reach the list without waiting for the full scoring pass (#1488).
                    if !replacing.isEmpty { await reload() }
                    // #598: rescore the just-added workout from the strap's HR for its window NOW, so its
                    // average / peak HR, strain and calories appear immediately (from your own strap data)
                    // instead of waiting up to 15 minutes for the next analyze tick. No-ops when the strap
                    // had no HR for that window, and never overrides a value you typed yourself.
                    // `editedWorkouts`: a workout mutation is the ONE change the per-day fingerprint cannot
                    // see. `upsertWorkouts` / `deleteWorkouts` deliberately do not mark their days changed,
                    // because the analysis pass itself deletes and re-inserts DETECTED workouts in the window
                    // it just scored — marking there would have every pass invalidate its own output. So the
                    // days this edit touches have to be re-derived by naming it, not by the fingerprint noticing.
                    await intelligence.analyzeRecent(editedWorkouts: parts + replacing)
                    await reload()
                    // Post-log note (#439): if this sport now has a solid/building recovery-cost
                    // entry, surface its personal-pattern sentence as a transient caption.
                    if let sport = parts.first?.sport { await showPostLogNote(forSport: WorkoutSource.displaySport(sport)) }
                }
                return true
            }
        }
        .sheet(item: $detail) { target in
            // These shared screens aren't hosted in a per-screen NavigationStack, so the read-only
            // detail rides its own NavigationStack inside the sheet (the Done toolbar item + iOS
            // grabber give the dismiss affordances). Mirrors HealthView presenting MetricDetailView.
            NavigationStack {
                WorkoutDetailView(row: target.row)
                    .environmentObject(repo)
            }
            #if os(iOS)
            .noopSheetPresentation(largeFirst: true)
            #else
            .frame(width: 620, height: 720)
            #endif
        }
        .workoutRemovalDialog($removal)
        // #459 / PERF: the "Start Workout" button, its active-session sheet and the sport-picker cover all
        // moved to `WorkoutStartControl`, which owns `AppModel` itself — see the comment on this screen's
        // `profile`/`intelligence` properties above for why `model` can't live here.
        // #64: name the merged session when every selected row is a bare detected bout (there's no sport
        // to inherit). Reuses the "Start a workout" named-sport picker.
        .workoutSelectionCover(item: $mergeSportPrompt) { target in
            StartWorkoutSheet(title: String(localized: "Name the merged session"),
                              subtitle: String(localized: "These sessions have no sport label yet. Pick one for the merged session."),
                              actionVerb: String(localized: "Merge")) { name in
                performMerge(target.rows, sport: name)
            }
        }
    }

    /// Present the read-only detail for a tapped row. The primary affordance; the ••• menu stays the
    /// secondary path for edit/relabel/delete.
    func openDetail(_ row: WorkoutRow) { detail = WorkoutDetailTarget(row: row) }

    /// Re-read every source after a mutation so the screen reflects the new state immediately.
    /// Keeps the user's current range — only the initial load picks a default — and the auto-widen
    /// (`effectiveRange`) still covers a now-empty window.
    func reload() async {
        allRows = visible(await repo.workoutRows(days: loadedWindowDays ?? 4000))
    }

    /// The rows without those whose delete waits on the undo bar.
    func visible(_ rows: [WorkoutRow]) -> [WorkoutRow] {
        hiddenKeys.isEmpty ? rows : rows.filter { !hiddenKeys.contains(selectionKey($0)) }
    }

    // MARK: - Heart-rate recovery trend (#516)

    /// Apply the screen's 90-day cap to the already-`sessions(for:)`-filtered `unscopedRows` `body`
    /// computes once. PERF: this used to re-derive `sessions(for: effectiveRange)` from scratch (the SAME
    /// unscoped filter `body`'s `windowRows` already ran), so a body pass — routinely once per second on
    /// a ~1 Hz HR tick before the `WorkoutStartControl` isolation above — filtered `allRows` twice.
    /// Reusing the caller's rows removes the second pass; taking them as a parameter (rather than a
    /// computed property reading `effectiveRange` again) is what makes the reuse possible.
    private func recoveryTrendRows(from unscopedRows: [WorkoutRow]) -> [WorkoutRow] {
        guard let last = latestTs else { return [] }
        let cutoff = last - 90 * 86_400
        return unscopedRows.filter { $0.startTs >= cutoff }.sorted { $0.startTs < $1.startTs }
    }

    /// Stable task identity: changing the range/filter/rows or HRmax cancels and rebuilds the trend.
    private func recoveryTrendInputKey(rows: [WorkoutRow]) -> String {
        "\(repo.refreshSeq)|\(profile.hrMax)|" + rows.map { "\($0.startTs):\($0.endTs)" }.joined(separator: ",")
    }

    private var recoveryTrendCaption: String {
        if let days = effectiveRange.days, days <= 90 { return effectiveRange.caption }
        return String(localized: "last 90 days")
    }

    private func loadRecoveryTrend(rows: [WorkoutRow]) async {
        guard !usesPreviewRows else { recoveryTrend = []; return }
        var built: [WorkoutRecoveryTrendPoint] = []
        for row in rows {
            if Task.isCancelled { return }
            if let result = await repo.workoutHeartRateRecovery(
                from: row.startTs, to: row.endTs, maxHR: Double(profile.hrMax),
                source: row.source) {
                built.append(WorkoutRecoveryTrendPoint(startTs: row.startTs, result: result))
            }
        }
        guard !Task.isCancelled else { return }
        recoveryTrend = built
    }

    @ViewBuilder private var recoveryTrendSection: some View {
        if !recoveryTrend.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("Recovery Trend", overline: "Heart-rate recovery · \(recoveryTrendCaption)",
                              trailing: recoveryTrend.count == 1
                                ? String(localized: "1 workout")
                                : String(localized: "\(recoveryTrend.count) workouts"))
                NoopCard(tint: StrandPalette.metricRose) {
                    VStack(alignment: .leading, spacing: 12) {
                        WorkoutRecoveryTrendChart(points: recoveryTrend)
                            .frame(height: NoopMetrics.chartHeight)
                        HStack(spacing: 16) {
                            recoveryLegend("1 min", color: StrandPalette.metricRose, seriesIndex: 0)
                            recoveryLegend("2 min", color: StrandPalette.metricCyan, seriesIndex: 1)
                            recoveryLegend("5 min", color: StrandPalette.metricPurple, seriesIndex: 2)
                        }
                        Divider().overlay(StrandPalette.hairline)
                        Text("Each line shows how many beats per minute your heart rate changed after exercise. Only high-intensity workouts with recorded post-workout heart rate are included.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// A legend swatch that shows whatever the chart is actually drawing: a dot by default, and a
    /// short stroke in this series' dash pattern once the reader has asked for a non-colour encoding.
    /// A legend that kept showing three identical dots would leave the dashed lines unexplained.
    private func recoveryLegend(_ label: LocalizedStringKey, color: Color, seriesIndex: Int) -> some View {
        HStack(spacing: 5) {
            if differentiateWithoutColor {
                DashSwatch(color: color, dash: ChartDifferentiation.dashPattern(seriesIndex: seriesIndex))
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(label).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
        }
    }

    /// #797: page the FULL workout history in when the user selects a range wider than the bounded
    /// first-paint window. Idempotent: once expanded (`loadedWindowDays == nil`) it never re-reads here.
    /// Only a pick of `.all` (or a future range exceeding the loaded window) triggers the one-time full
    /// read, so the common 7D/30D/90D/1Y interactions stay on the already-loaded bounded set.
    private func expandWindowIfNeeded(for picked: Range) async {
        guard !usesPreviewRows, loadedWindowDays != nil else { return }
        // A bounded range that fits inside what's already loaded needs no wider read.
        if let pickedDays = picked.days, pickedDays <= (loadedWindowDays ?? 0) { return }
        loadedWindowDays = nil
        allRows = visible(await repo.workoutRows(days: 4000))
    }

    // MARK: - Post-log activity-cost note (#439)

    /// After a manual save / relabel, look up whether `sport` has a solid/building ActivityCost entry
    /// (n ≥ minSessions) and, if so, show its plain-English sentence as a transient caption that
    /// auto-clears. Copy is "usually"/"personal pattern" framed (`ActivityCostText`) — never a
    /// law. Computes off the freshly reloaded sessions + the merged daily Charge.
    private func showPostLogNote(forSport sport: String) async {
        let costs = InsightsView.computeActivityCosts(workouts: allRows, days: repo.days)
        guard let match = ActivityCostRead.cost(of: sport, in: costs) else {
            await MainActor.run { postLogNote = nil }
            return
        }
        let sentence = ActivityCostText.card(match)
        await MainActor.run { withAnimation(.easeOut(duration: 0.2)) { postLogNote = sentence } }
        // Auto-dismiss after a few seconds (transient caption, not a permanent card).
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        await MainActor.run {
            if postLogNote == sentence { withAnimation(.easeOut(duration: 0.2)) { postLogNote = nil } }
        }
    }

    /// The transient "personal pattern" caption — an Effort-tinted frosted strip with a chart glyph.
    private func postLogBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StrandPalette.effortColor)
                .accessibilityHidden(true)
            Text(text)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(NoopMetrics.space3)
        .background(StrandPalette.effortColor.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous)
            .strokeBorder(StrandPalette.effortColor.opacity(0.22), lineWidth: 1))
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    // MARK: - Row actions (edit · relabel · dismiss · delete)

    func editWorkout(_ row: WorkoutRow, isCopy: Bool = false) {
        sheet = WorkoutSheetTarget(editing: row, isCopy: isCopy)
    }

    func relabel(_ row: WorkoutRow, to sport: String) {
        Task {
            await repo.relabelDetected(row, sport: sport)
            await reload()
            await showPostLogNote(forSport: WorkoutSource.displaySport(sport))
        }
    }

    func dismiss(_ row: WorkoutRow) {
        WorkoutRemoval.run([row], repo: repo, ask: { removal = $0 }) {
            Task { await repo.deleteWorkout(row); await reload() }
        }
    }

    func delete(_ row: WorkoutRow) {
        WorkoutRemoval.run([row], repo: repo, ask: { removal = $0 }) { deleteWithUndo([row]) }
    }

    /// One session or several leave the list at once and are deleted when the undo bar goes (decision 7,
    /// 2026-12-17). Undo shows them as they were, since nothing was written; a delete that fails brings back
    /// what was not deleted and says so.
    func deleteWithUndo(_ rows: [WorkoutRow]) {
        guard !rows.isEmpty else { return }
        let keys = Set(rows.map(selectionKey))
        hiddenKeys.formUnion(keys)
        allRows = visible(allRows)
        let label: String
        if rows.count == 1, let row = rows.first {
            let day = Date(timeIntervalSince1970: TimeInterval(row.startTs))
                .formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.activeLocale))
            label = "\(WorkoutSource.displaySport(row.sport)), \(day)"
        } else {
            label = String(localized: "\(rows.count) workouts")
        }
        undo.offer(String(localized: "Deleted: \(label)"),
                   failure: rows.count == 1 ? String(localized: "Not deleted. Your workout is still there.")
                                            : String(localized: "Not deleted. Your workouts are still there."),
                   undo: {
                       hiddenKeys.subtract(keys)
                       Task { await reload() }
                   },
                   commit: {
                       let kept = await commitDelete(rows)
                       hiddenKeys.subtract(keys)
                       await reload()
                       return kept.isEmpty
                   })
    }

    /// Deletes the rows for good. The row goes first and its GPS route only after it (#524: no route is left
    /// orphaned, and a row that could not be deleted keeps its route). Answers the rows that were not deleted.
    private func commitDelete(_ rows: [WorkoutRow]) async -> [WorkoutRow] {
        let kept = await repo.bulkDeleteWorkouts(rows)
        if kept.count < rows.count {
            // Re-derive the day the deletion touched. This path used to rescore only by accident: it did
            // not ask for one, and the next `analyzeRecent` from anywhere happened to re-derive every day
            // because reuse was off by default. With reuse ON (`IntelligenceEngine.dayReuseDefault`) that
            // accident is gone — the day's fingerprint has not moved, since workout mutations deliberately
            // do not mark it (see the note on the manual-save path) — so the deletion has to say so itself,
            // or the day would keep scoring a workout that is no longer there.
            await intelligence.analyzeRecent(editedWorkouts: rows)
        }
        return kept
    }

    func removeImport(_ row: WorkoutRow) {
        Task {
            guard await repo.removeImportedWorkout(row) else { return }
            await reload()
            await intelligence.analyzeRecent(allowDayReuse: false)
            await reload()
        }
    }

    /// Common sports offered when re-labelling a detected bout (keeps the menu short and honest —
    /// the user can fine-tune via Edit afterwards).
    static let relabelSports = ["Running", "Walking", "Cycling", "Strength Training",
                                        "Swimming", "Rowing", "Yoga", "HIIT",
                                        "CrossFit", "Hiking", "Tennis"]

    // MARK: - Range control

    /// Current / Archived. Sits above the range bar because it is the coarser cut: it decides WHICH rows
    /// the range then narrows.
    ///
    /// Always shown, including when everything still fits in Current. A segment that appeared only once a
    /// wearer crossed ten sessions would shift the whole screen down the first time it did, and an empty
    /// Archived tab answers "where did my older workouts go" plainly: nothing is hidden yet.
    private var scopeBar: some View {
        Picker("Scope", selection: $scope) {
            ForEach(Scope.allCases) { s in Text(s.label).tag(s) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 2)
    }

    private func rangeBar(rows: [WorkoutRow], effectiveRange: Range) -> some View {
        let fellBack = effectiveRange != range
        let caption = rangeCaption(rows: rows, effectiveRange: effectiveRange, fellBack: fellBack)
        return VStack(alignment: .leading, spacing: 8) {
            SegmentedPillControl(
                Range.allCases,
                selection: $range,
                fillsAvailableWidth: true
            ) { $0.label }
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showingFilters.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: filter.isActive
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                    Text(filterButtonTitle)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showingFilters ? 180 : 0))
                }
                .font(StrandFont.subhead)
                .foregroundStyle(filter.isActive ? StrandPalette.effortColor : StrandPalette.textSecondary)
                .padding(.horizontal, NoopMetrics.space3)
                .frame(minHeight: 44)
                .background(StrandPalette.surfaceInset,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingFilters ? "Expanded" : "Collapsed")
            if showingFilters {
                filterBar.transition(.opacity.combined(with: .move(edge: .top)))
            }
            Text(caption)
                .font(StrandFont.footnote)
                .foregroundStyle(fellBack ? StrandPalette.statusWarningForeground : StrandPalette.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(caption)
        }
    }

    private var filterButtonTitle: String {
        var count = 0
        if sportFilter != nil { count += 1 }
        if sourceFilter != nil { count += 1 }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        return count == 0 ? String(localized: "Filters") : String(localized: "Filters (\(count))")
    }

    /// #64: filter controls beside the range pill — a Sport menu, a Source menu, and a search field, with
    /// an "×" clear chip that appears only when a filter is active. Present on both size classes / both
    /// platforms. The predicate is the pure `WorkoutFilter`; these controls only drive its state.
    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                filterMenu(
                    title: sportFilter ?? String(localized: "All sports"),
                    active: sportFilter != nil,
                    a11y: String(localized: "Filter by sport")
                ) {
                    Button(String(localized: "All sports")) { sportFilter = nil }
                    Divider()
                    ForEach(availableSports, id: \.self) { s in
                        Button(s) { sportFilter = s }
                    }
                }
                .frame(maxWidth: .infinity)
                filterMenu(
                    title: sourceFilter.map(Self.sourceFilterLabel) ?? String(localized: "All sources"),
                    active: sourceFilter != nil,
                    a11y: String(localized: "Filter by source")
                ) {
                    Button(String(localized: "All sources")) { sourceFilter = nil }
                    Divider()
                    ForEach(Self.sourceFilterOptions, id: \.self) { opt in
                        Button(Self.sourceFilterLabel(opt)) { sourceFilter = opt }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            HStack(alignment: .center, spacing: NoopMetrics.space2) {
                NoopLiquidGlassSearchField(text: $searchText,
                                           prompt: String(localized: "Search sport"))
                if filter.isActive {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            sportFilter = nil; sourceFilter = nil; searchText = ""
                        }
                    } label: {
                        Label(String(localized: "Clear"), systemImage: "xmark.circle.fill")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel(String(localized: "Clear filters"))
                }
            }
        }
    }

    /// A pill-styled filter menu: the current selection as its label, tinted the Effort colour when a
    /// filter is active so the user can see at a glance that the list is narrowed.
    private func filterMenu<Content: View>(title: String, active: Bool, a11y: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Text(title).font(StrandFont.footnote).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(active ? StrandPalette.effortColor : StrandPalette.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                (active ? StrandPalette.effortColor.opacity(0.14) : StrandPalette.surfaceInset.opacity(0.6)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(a11y)
        .accessibilityValue(title)
    }

    /// The origin classes offered in the Source filter (imported + on-device), in a stable menu order.
    private static let sourceFilterOptions: [WorkoutSource] =
        [.whoop, .apple, .detected, .manual, .hevy, .lifting, .activityFile, .oura]

    /// The Source-filter menu label for an origin class (matches the row source badges).
    private static func sourceFilterLabel(_ c: WorkoutSource) -> String {
        switch c {
        case .whoop:        return String(localized: "Whoop")
        case .apple:        return String(localized: "Apple")
        case .detected:     return String(localized: "Detected")
        case .manual:       return String(localized: "Manual")
        // Not a filter option of its own: `WorkoutFilter.filterClass` files it under Detected.
        case .confirmed:    return String(localized: "Detected")
        case .hevy:         return String(localized: "Hevy")
        case .lifting:      return String(localized: "Lifting")
        case .activityFile: return String(localized: "File")
        case .oura:         return String(localized: "Oura")
        }
    }

    /// Opens the add sheet (editing == nil). Present on the populated screen and the empty state so a
    /// user with no imports can still log a session.
    private var addWorkoutButton: some View {
        NoopButton("Add workout", systemImage: "plus", kind: .secondary, fullWidth: true) {
            sheet = WorkoutSheetTarget(editing: nil)
        }
        .accessibilityLabel("Add a workout")
    }

    /// Equal-width primary actions share the same content width as every card below them. Side by side
    /// when both labels fit; stacked otherwise, so a longer language ("Workout hinzufügen") is never cut
    /// to "Workout hinz…".
    /// #459 / PERF: the live-workout button is `WorkoutStartControl`, a leaf that owns `AppModel` itself
    /// so this screen doesn't have to — see the comment on `profile`/`intelligence` above.
    private var workoutActionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.rowSpacing) {
                WorkoutStartControl()
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                addWorkoutButton
                    .fixedSize()
                    .frame(maxWidth: .infinity)
            }
            VStack(spacing: NoopMetrics.rowSpacing) {
                WorkoutStartControl()
                addWorkoutButton
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The latest session start.
    private var latestTs: Int? { allRows.map(\.startTs).max() }

    /// The active filter (#64), composed once. Sport / source / search all apply AFTER the window cut,
    /// so the effort hero, tiles, breakdown, zones and list all read one filtered set.
    private var filter: WorkoutFilter {
        WorkoutFilter(sport: sportFilter, sourceClass: sourceFilter, search: searchText)
    }

    /// Sessions inside a given range counted back from now, then passed through the active filter. `.all` = all.
    /// Counted back from the newest session until 2026-12-22, which printed "8 sessions, last 7 days" nine days
    /// after the last one. An old log still resolves: an empty window widens and says so (`effectiveRange`).
    /// Which slice of the history the list is showing.
    ///
    /// A VIEW split, never a delete. Archived rows stay in the database untouched and are one tap away,
    /// which is the whole reason the request for "keep the last 10 and auto-delete the rest" is answered
    /// this way instead: NOOP has no server and no cloud copy, so pruning real training history would be
    /// irreversible, and hiding it costs nothing.
    enum Scope: String, CaseIterable, Identifiable {
        case current, archived
        var id: String { rawValue }
        /// `LocalizedStringKey` rather than `String`, because this is only ever handed to `Text`, so the
        /// resolution belongs to the view environment.
        ///
        /// The sibling enums on other screens return `String(localized:)` instead, which is equally correct
        /// for a value that has to be a String. What is NOT correct, and is what this property shipped as
        /// first, is a BARE literal returned as a String: it renders in English forever, and the i18n gate
        /// does not catch it, because a literal in that position is not somewhere the scanner looks. The
        /// gate flagged the Picker's "Scope" key and said nothing about these two, which are the words
        /// actually printed on the tabs.
        var label: LocalizedStringKey { self == .current ? "Current" : "Archived" }
    }

    /// How many of the most recent sessions "Current" holds.
    static let currentScopeCount = 10

    /// Split rows into the most recent `currentCount` and everything older.
    ///
    /// Pure and order-preserving: membership is decided by ranking on `startTs`, but the rows come back in
    /// the order they arrived, so the caller's sort still decides what the screen shows. Ranking rather
    /// than comparing against a cutoff timestamp is what makes ties safe: two sessions that start in the
    /// same second cannot both sneak past a threshold and hand "Current" an eleventh row.
    ///
    /// Applied AFTER the range and sport filters, so each tab means "the 10 most recent of what you are
    /// currently looking at" rather than silently showing an empty Current when a filter excludes the
    /// newest sessions.
    nonisolated static func scopedRows(_ rows: [WorkoutRow], scope: Scope,
                                       currentCount: Int = currentScopeCount) -> [WorkoutRow] {
        guard rows.count > currentCount else { return scope == .current ? rows : [] }
        let key: (WorkoutRow) -> String = { "\($0.startTs)|\($0.sport)" }
        let newest = Set(rows.sorted { $0.startTs > $1.startTs }.prefix(currentCount).map(key))
        return rows.filter { scope == .current ? newest.contains(key($0)) : !newest.contains(key($0)) }
    }

    private func sessions(for r: Range) -> [WorkoutRow] {
        let windowed: [WorkoutRow]
        if let days = r.days {
            let cutoff = Int(Date().timeIntervalSince1970) - days * 86_400
            windowed = allRows.filter { $0.startTs >= cutoff }
        } else {
            windowed = allRows
        }
        // Deliberately NOT scoped. This feeds the HR-recovery trend (a 90-day analysis) and the
        // auto-widen probe as well as the list, and cutting those to the ten most recent sessions would
        // quietly change what they measure. The Current/Archived split is applied to the LIST rows only.
        return filter.apply(windowed)
    }

    /// The set of displayed-sport names present across ALL loaded rows, for the sport-filter menu.
    /// Ordered by frequency (desc) so the common sports sit at the top.
    private var availableSports: [String] {
        var counts: [String: Int] = [:]
        for r in allRows { counts[WorkoutSource.displaySport(r.sport), default: 0] += 1 }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    /// The range actually shown: the SELECTED range when it holds ≥1 session, else
    /// the smallest LARGER range that does — so switching ranges stays visibly
    /// distinct and only an empty window widens.
    private var effectiveRange: Range {
        guard !allRows.isEmpty else { return range }
        for r in range.widening where !sessions(for: r).isEmpty { return r }
        return .all
    }

    /// "N sessions · <range>" near the control, flagging an auto-widen. Appends "· filtered" (#64) when a
    /// sport/source/search filter is narrowing the list. Takes the already-resolved range / windowed rows
    /// so `body` computes them once.
    private func rangeCaption(rows: [WorkoutRow], effectiveRange: Range, fellBack: Bool) -> String {
        guard loaded, !allRows.isEmpty else { return "—" }
        let n = rows.count
        let suffix = filter.isActive ? String(localized: " · filtered") : ""
        if fellBack {
            return (n == 1
                ? String(localized: "1 session · sparse, widened to \(effectiveRange.caption)")
                : String(localized: "\(n) sessions · sparse, widened to \(effectiveRange.caption)")) + suffix
        }
        return (n == 1
            ? String(localized: "1 session · \(effectiveRange.caption)")
            : String(localized: "\(n) sessions · \(effectiveRange.caption)")) + suffix
    }

    /// Pick the tightest range that still holds ≥2 sessions; otherwise show All.
    private func defaultRange(for source: [WorkoutRow]) -> Range {
        let now = Int(Date().timeIntervalSince1970)
        for r in Range.allCases where r.days != nil {
            let cutoff = now - (r.days ?? 0) * 86_400
            if source.filter({ $0.startTs >= cutoff }).count >= 2 { return r }
        }
        return .all
    }

    // MARK: - Effort hero (typical effort on a flat Reset card)

    /// Design Reset hero for the windowed range: the typical session Effort on the clean flat ring
    /// (GlowRing, bloom OFF), on a flat opaque Reset card — NO scenic backdrop float — with the session
    /// count + total time alongside. The ring reads the AVERAGE per-session strain (the stored 0–100
    /// Effort axis, mirroring the Today effort ring); the headline number is shown on the user's scale.
    @ViewBuilder
    private func effortHero(rows: [WorkoutRow], effectiveRange: Range, groups: [SportGroup]) -> some View {
        let strains = rows.compactMap(\.strain)
        let avgStrain = strains.isEmpty ? 0 : strains.reduce(0, +) / Double(strains.count)
        let totalTimeH = rows.compactMap(\.durationS).reduce(0, +) / 3600.0
        NoopCard(padding: 20, tint: StrandPalette.effortColor) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    effortHeroGauge(avgStrain: avgStrain, hasData: !strains.isEmpty)
                    effortHeroStats(rows: rows, effectiveRange: effectiveRange,
                                    groups: groups, totalTimeH: totalTimeH)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .center, spacing: 16) {
                    effortHeroGauge(avgStrain: avgStrain, hasData: !strains.isEmpty)
                    effortHeroStats(rows: rows, effectiveRange: effectiveRange,
                                    groups: groups, totalTimeH: totalTimeH)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private func effortHeroGauge(avgStrain: Double, hasData: Bool) -> some View {
        // The signature liquid gauge: a filling `LiquidVessel` tinted Effort with the typical effort
        // counting up over it — the SAME hero language Today's score cells, the Sleep Rest hero and the
        // Trends headline use. The vessel fills to value/max on the user's selected Effort scale; the big
        // number is the same `effortDisplay` read-out the old ring showed.
        let diameter: CGFloat = 168
        let scaleMax: Double = effortScale == .whoop ? 21 : 100
        let displayValue = UnitFormatter.effortValue(avgStrain, scale: effortScale)
        let fraction = max(0, min(1, displayValue / scaleMax))
        VStack(spacing: 18) {
            Text("TYPICAL EFFORT")
                .font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                .foregroundStyle(StrandPalette.effortColor)
            if hasData {
                ZStack {
                    // Hero vessel → animated (this is one of the page's live gauges, like the Sleep Rest
                    // hero and the Today score cells). Reduce-Motion falls back to the static frame inside
                    // LiquidVessel itself.
                    LiquidVessel(value: fraction, tint: StrandPalette.effortColor, animated: true)
                        .frame(width: diameter, height: diameter)
                    VStack(spacing: 0) {
                        // `displayValue` is already on the selected scale (0–100 or 0–21), so the count-up
                        // interpolates it straight to one decimal — no re-scaling in the format closure.
                        CountUpText(
                            value: displayValue,
                            format: { UnitFormatter.localizedMark(String(format: "%.1f", $0)) },
                            font: StrandFont.rounded(46),
                            color: StrandPalette.textPrimary
                        )
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 1)
                        Text(effortScale == .whoop ? "of 21" : "of 100")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .allowsHitTesting(false)   // taps fall through to the vessel → splash
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Typical effort \(UnitFormatter.effortDisplay(avgStrain, scale: effortScale))"))
            } else {
                // No strain data in the window — an empty vessel (posed, no fill) with a centred "No data",
                // the honest liquid analogue of the old empty ring.
                ZStack {
                    LiquidVessel(value: 0, tint: StrandPalette.effortColor, animated: false)
                        .frame(width: diameter, height: diameter)
                    Text("No data")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.7).fixedSize()
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Typical effort, no data"))
            }
        }
    }

    @ViewBuilder
    private func effortHeroStats(rows: [WorkoutRow], effectiveRange: Range,
                                 groups: [SportGroup], totalTimeH: Double) -> some View {
        let modal = modalSport(from: groups)
        VStack(alignment: .leading, spacing: 12) {
            Text("Effort this \(effectiveRange.heroWord)")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            HStack(spacing: NoopMetrics.gap) {
                heroCountStat(String(localized: "Sessions"), value: Double(rows.count),
                              format: { "\(Int($0.rounded()))" }, tint: StrandPalette.effortColor)
                heroStat(String(localized: "Active"), String(localized: "\(oneDecimal(totalTimeH))h"), tint: StrandPalette.textPrimary)
                heroStat(String(localized: "Top sport"), modal.count > 0 ? "\(modal.count)×" : "—",
                         tint: StrandPalette.effortBright)
            }
            Text(modal.count > 0
                 ? "Mostly \(WorkoutSource.localizedDisplaySport(modal.sport)) (\(effectiveRange.caption))."
                 : "Logged sessions across \(effectiveRange.caption).")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heroStat(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                .foregroundStyle(StrandPalette.textSecondary)
            Text(value).font(StrandFont.number(20))
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A hero stat whose number ticks up to its value on appear/change — the NOOP signature for a big
    /// count. Same layout as `heroStat`; used for the plain session count.
    private func heroCountStat(_ title: String, value: Double,
                               format: @escaping (Double) -> String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(StrandFont.overline).tracking(StrandFont.overlineTracking)
                .foregroundStyle(StrandPalette.textSecondary)
            CountUpText(value: value, format: format, font: StrandFont.number(20), color: tint)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Summary tiles (uniform 104pt StatTiles)

    // MARK: - Active-calorie heatmap (last 13 weeks)
    //
    // A GitHub-contribution-style grid of daily active calories: columns = weeks (Monday-first), rows =
    // weekdays, cell shade = that day's burn vs the window max. The bucketing is the pure cross-platform
    // `ActivityHeatmap` (parity with the Kotlin twin); this is just the SwiftUI renderer. Hidden entirely
    // when there's no daily-calorie data yet.
    @ViewBuilder
    private func heatmapSection() -> some View {
        let grid = ActivityHeatmap.build(values: dailyKcal, today: todayDayString())
        if !grid.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                SectionHeader("Active calories", overline: "Last 13 weeks")
                NoopCard(tint: StrandPalette.effortColor) {
                    VStack(alignment: .leading, spacing: 12) {
                        // Quarter total + current streak. Both come from the pure builder; the streak
                        // reuses the same "day(s) in a row" copy as the Settings streak (no new string).
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(grouped(grid.total))
                                .font(StrandFont.number(24)).foregroundStyle(StrandPalette.textPrimary)
                            Text(String(localized: "KCAL"))   // reuses the miniStat/colHeader unit label
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                            Spacer(minLength: 8)
                            if grid.streak > 0 {
                                Text("\(grid.streak)").font(StrandFont.number(15))
                                    .foregroundStyle(StrandPalette.effortColor)
                                Text(grid.streak == 1 ? "day in a row" : "days in a row")
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        Canvas { ctx, size in drawHeatmap(ctx, size: size, grid: grid, today: todayDayString()) }
                        .aspectRatio(13.0 / 7.6, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Active-calorie heatmap, last 13 weeks"))
                        HStack(spacing: 4) {
                            Text("Less").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            ForEach(0..<5, id: \.self) { lvl in
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(heatColor(lvl))
                                    .frame(width: 10, height: 10)
                            }
                            Text("More").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        }
                    }
                }
            }
        }
    }

    /// Renders the heatmap into the Canvas: a left gutter of weekday labels (Mon/Wed/Fri/Sun) and a top
    /// row of month labels (drawn where the month changes), then the cells. Labels use the LOCALIZED
    /// calendar symbols so they translate for free and carry no hardcoded literals.
    private func drawHeatmap(_ ctx: GraphicsContext, size: CGSize, grid: ActivityHeatmap.Grid, today: String) {
        let cols = grid.columns.count
        guard cols > 0 else { return }
        let gap: CGFloat = 3
        let leftInset: CGFloat = 20   // weekday gutter
        let topInset: CGFloat = 14    // month row
        let cell = min((size.width - leftInset - gap * CGFloat(cols - 1)) / CGFloat(cols),
                       (size.height - topInset - gap * 6) / 7)
        guard cell > 0 else { return }
        let labelFont = StrandFont.caption
        let labelColor = StrandPalette.textTertiary

        // Weekday gutter: Mon/Wed/Fri/Sun. `veryShortWeekdaySymbols` is Sunday-first, so row r (Mon-first)
        // maps to symbol (r + 1) % 7.
        // Resolve + colour via the Canvas shading (macOS 13 compatible — `Text.foregroundStyle`
        // returning Text is macOS 14+, but a resolved text's `shading` is available here).
        func label(_ s: String) -> GraphicsContext.ResolvedText {
            var t = ctx.resolve(Text(s).font(labelFont))
            t.shading = .color(labelColor)
            return t
        }
        let wd = Calendar.current.veryShortWeekdaySymbols
        if wd.count == 7 {
            for r in stride(from: 0, to: 7, by: 2) {
                let y = topInset + CGFloat(r) * (cell + gap) + cell / 2
                ctx.draw(label(wd[(r + 1) % 7]), at: CGPoint(x: 0, y: y), anchor: .leading)
            }
        }

        // Month row: label a column when its month differs from the previous one.
        let months = Calendar.current.shortMonthSymbols
        var lastMonth = -1
        for c in 0..<cols {
            guard let day = grid.columns[c].first(where: { $0.day != nil })?.day,
                  let m = Int(day.dropFirst(5).prefix(2)), m >= 1, m <= 12 else { continue }
            if m != lastMonth {
                lastMonth = m
                let x = leftInset + CGFloat(c) * (cell + gap)
                ctx.draw(label(months[m - 1]), at: CGPoint(x: x, y: 0), anchor: .topLeading)
            }
        }

        // Cells; today's cell gets an outline so "where am I" reads at a glance (mirrors #222).
        for c in 0..<cols {
            let col = grid.columns[c]
            for r in 0..<7 {
                let rect = CGRect(x: leftInset + CGFloat(c) * (cell + gap),
                                  y: topInset + CGFloat(r) * (cell + gap),
                                  width: cell, height: cell)
                let path = Path(roundedRect: rect, cornerRadius: cell * 0.24)
                ctx.fill(path, with: .color(heatColor(col[r].level)))
                if col[r].day == today {
                    ctx.stroke(path, with: .color(StrandPalette.textPrimary), lineWidth: 1.5)
                }
            }
        }
    }

    /// Level (0 = no data, 1...4 by intensity) → the amber calorie ramp.
    private func heatColor(_ level: Int) -> Color {
        switch level {
        case 0: return StrandPalette.surfaceInset
        case 1: return StrandPalette.metricAmber.opacity(0.28)
        case 2: return StrandPalette.metricAmber.opacity(0.52)
        case 3: return StrandPalette.metricAmber.opacity(0.78)
        default: return StrandPalette.metricAmber
        }
    }

    private func summarySection(rows: [WorkoutRow], effectiveRange: Range, groups: [SportGroup]) -> some View {
        let totalCount = rows.count
        let totalTimeH = rows.compactMap(\.durationS).reduce(0, +) / 3600.0
        let totalKcal = rows.compactMap(\.energyKcal).reduce(0, +)
        // Only POSITIVE distances count as "has distance" (a strap-detected sport with no GPS/manual
        // distance is nil, and an explicit 0 is not a real distance) — matches `distanceLabel`'s `m > 0`
        // guard on the per-workout rows. When nothing in the window has distance, the tile shows "–"
        // instead of a misleading "0.0 km covered" (#reddit: rugby read as data loss).
        let distancesM = rows.compactMap(\.distanceM).filter { $0 > 0 }
        let totalKmRaw = distancesM.reduce(0, +) / 1000.0
        let modal = modalSport(from: groups)

        return LazyVGrid(columns: tileColumns, alignment: .leading, spacing: NoopMetrics.gap) {
            StatTile(label: "Total Workouts",
                     value: "\(totalCount)",
                     caption: effectiveRange.caption,
                     accent: StrandPalette.effortColor)
            StatTile(label: "Total Time",
                     value: String(localized: "\(oneDecimal(totalTimeH))h"),
                     caption: String(localized: "active"),
                     accent: StrandPalette.textPrimary)
            StatTile(label: "Total Calories",
                     value: grouped(totalKcal),
                     caption: "kcal",
                     accent: StrandPalette.metricAmber)
            StatTile(label: "Total Distance",
                     value: distancesM.isEmpty ? "–" : UnitFormatter.distanceFromKilometers(totalKmRaw, system: distanceUnitSystem),
                     caption: String(localized: "covered"),
                     accent: StrandPalette.metricCyan)
            StatTile(label: "Most Active",
                     value: modal.sport,
                     caption: modal.count > 0
                         ? (modal.count == 1 ? String(localized: "1 session") : String(localized: "\(modal.count) sessions"))
                         : nil,
                     accent: StrandPalette.textPrimary)
        }
    }

    /// The new design's summary: the window's session count as the one large figure, counting up as the window
    /// changes, then time, energy and distance in one row and the most frequent sport under it. The same
    /// figures as `summarySection`, read off the same rows, in one card instead of five coloured tiles.
    private func forgeSummary(rows: [WorkoutRow], effectiveRange: Range, groups: [SportGroup]) -> some View {
        let totalTimeH = rows.compactMap(\.durationS).reduce(0, +) / 3600.0
        let totalKcal = rows.compactMap(\.energyKcal).reduce(0, +)
        let distancesM = rows.compactMap(\.distanceM).filter { $0 > 0 }
        let totalKmRaw = distancesM.reduce(0, +) / 1000.0
        let modal = modalSport(from: groups)
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CountUpText(value: Double(rows.count), format: { "\(Int($0.rounded()))" },
                                font: StrandFont.rounded(48, weight: .bold), color: StrandPalette.textPrimary)
                    // The word only for a plural: no language's singular has to be cut out of "1 session".
                    if rows.count != 1 {
                        Text(String(localized: "sessions"))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Text(effectiveRange.caption)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Divider().overlay(StrandPalette.hairline)
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    forgeFigure(String(localized: "\(oneDecimal(totalTimeH))h"), String(localized: "active"))
                    forgeFigure(grouped(totalKcal), "kcal")
                    forgeFigure(distancesM.isEmpty ? "–" : UnitFormatter.distanceFromKilometers(totalKmRaw, system: distanceUnitSystem),
                                String(localized: "covered"))
                }
                if modal.count > 0 {
                    HStack(spacing: 6) {
                        Text("Most active").foregroundStyle(StrandPalette.textSecondary)
                        Text(verbatim: WorkoutSource.localizedDisplaySport(modal.sport)).foregroundStyle(StrandPalette.textPrimary).fontWeight(.semibold)
                        Text(modal.count == 1 ? String(localized: "1 session") : String(localized: "\(modal.count) sessions"))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    .font(StrandFont.subhead)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func forgeFigure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(StrandFont.rounded(22, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(caption).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Analysis hand-off
    //
    // This list answers "when did I train". The two analysis screens answer "what was it made of", and
    // both were previously reachable only from a menu on iOS and nowhere at all in the macOS sidebar. A
    // row here is where someone actually stands when that question occurs to them.

    private var analysisRow: some View {
        // Side by side, or one under the other where the text size leaves half a width too little room.
        let pair = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: NoopMetrics.rowSpacing))
            : AnyLayout(HStackLayout(spacing: NoopMetrics.rowSpacing))
        return VStack(spacing: NoopMetrics.rowSpacing) {
            pair {
                analysisLink(title: String(localized: "Strength"),
                             subtitle: String(localized: "sets, muscles, records"),
                             icon: "dumbbell.fill", tint: StrandPalette.strengthColor) { StrengthView() }
                analysisLink(title: String(localized: "Cardio"),
                             subtitle: String(localized: "pace, distance, load"),
                             icon: "figure.run.circle.fill", tint: StrandPalette.cardioColor) { CardioView() }
            }
            // The taller of the two sets the height of both.
            .fixedSize(horizontal: false, vertical: true)
            analysisLink(title: String(localized: "Training Load"),
                         subtitle: String(localized: "strength and cardio vs your baseline"),
                         icon: "gauge.with.dots.needle.67percent", tint: StrandPalette.effortColor) { TrainingLoadView() }
        }
    }

    /// A CLOSURE-based link, not a `TabRoute` value.
    ///
    /// This screen is itself a pushed destination, and the stack that pushed it decides which value
    /// types resolve: the Today stacks register `tabRouteDestinations()`, the More tab's stack registers
    /// only `MoreDestination`. A value link therefore worked from one entry point and was silently
    /// INERT from the other — the tap simply did nothing, which is exactly what happened the first time
    /// this was tried. `TabRoute`'s own note says deeper links stay closure-based for this reason.
    private func analysisLink<Destination: View>(
        title: String, subtitle: String, icon: String, tint: Color? = nil,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            NoopCard(padding: 12) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint ?? StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(subtitle).font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                            // Wraps: "Sätze, Muskeln, Rekorde" does not fit half a width on one line.
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .strandPressable()
        .accessibilityLabel("\(title): \(subtitle)")
    }

    // MARK: - Activity breakdown (per-sport NoopCards, identical layout)

    private func breakdownSection(groups: [SportGroup], rows: [WorkoutRow]) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Activity Breakdown",
                          overline: "By sport",
                          trailing: groups.count == 1
                              ? String(localized: "1 sport")
                              : String(localized: "\(groups.count) sports"))
            LazyVGrid(columns: breakdownColumns, alignment: .leading, spacing: NoopMetrics.gap) {
                ForEach(groups) { g in
                    // This sport's own sessions, so the card can carry an HR-zone mini-bar.
                    sportCard(g, zones: WorkoutZones.summary(from: rows.filter { $0.sport == g.sport }))
                }
            }
        }
    }

    private func sportCard(_ g: SportGroup, zones: WorkoutZones.Summary?) -> some View {
        // Frosted Effort-tinted card with the sport glyph in the Effort world, an HR-zone mini-bar when
        // the sessions carry imported zones, and the bright "now" end-cap on its busiest zone.
        NoopCard(tint: StrandPalette.effortColor) {
            VStack(alignment: .leading, spacing: 12) {
                // Identical header for every card.
                HStack(spacing: 10) {
                    Image(systemName: sportIcon(g.sport))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StrandPalette.effortColor)
                        .frame(width: 22, alignment: .center)
                    Text(WorkoutSource.localizedDisplaySport(g.sport))
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(g.count)")
                        .font(StrandFont.number(15))
                        .foregroundStyle(StrandPalette.effortBright)
                }
                if let zones { zoneMiniBar(zones) }
                Divider().overlay(StrandPalette.hairline)
                // Identical 4-up stat strip for every card.
                HStack(spacing: 0) {
                    miniStat(String(localized: "SESSIONS"), "\(g.count)")
                    miniStat(String(localized: "TIME"), String(localized: "\(oneDecimal(g.totalTimeH))h"))
                    miniStat(String(localized: "KCAL"), grouped(g.totalKcal), tint: StrandPalette.metricAmber)
                    miniStat(String(localized: "AVG/SESS"), String(localized: "\(Int(g.avgTimePerSessionMin.rounded()))m"))
                }
            }
        }
    }

    /// A slim proportional HR-zone bar for one sport's sessions — the zone colours, with the busiest
    /// zone carrying a crisp bright end-cap stroke so the card reads as a chart, not a flat strip. No glow.
    private func zoneMiniBar(_ z: WorkoutZones.Summary) -> some View {
        let busiest = z.minutes.indices.max(by: { z.minutes[$0] < z.minutes[$1] }) ?? 0
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(StrandPalette.hrZoneColor(i + 1))
                        .frame(width: max(0, CGFloat(z.minutes[i] / max(z.totalMinutes, 0.001)) * geo.size.width))
                        .overlay {
                            if i == busiest {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .strokeBorder(StrandPalette.textPrimary.opacity(0.85), lineWidth: 1.5)
                            }
                        }
                }
            }
        }
        .frame(height: 8)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Heart-rate zone split: \((1...5).map { String(localized: "zone \($0) \(Int((z.minutes[$0 - 1] / max(z.totalMinutes, 0.001) * 100).rounded())) percent") }.joined(separator: ", "))"))
    }

    private func miniStat(_ label: String, _ value: String, tint: Color = StrandPalette.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).strandOverline()
            Text(value)
                .font(StrandFont.number(15))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - HR zones (imported per-workout zone split, one card)

    private func zonesSection(_ z: WorkoutZones.Summary, totalSessions: Int) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("HR Zones",
                          overline: "Whoop import",
                          trailing: totalSessions == 1
                              ? String(localized: "\(z.sessionsWithZones) of 1 session")
                              : String(localized: "\(z.sessionsWithZones) of \(totalSessions) sessions"))
            NoopCard(tint: StrandPalette.effortColor) {
                VStack(alignment: .leading, spacing: 12) {
                    // Proportional stacked bar — same construction as SleepView's stage bar, with the
                    // busiest zone carrying a crisp bright end-cap stroke so it reads as a chart. No glow.
                    let busiest = z.minutes.indices.max(by: { z.minutes[$0] < z.minutes[$1] }) ?? 0
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(0..<5, id: \.self) { i in
                                Rectangle()
                                    .fill(StrandPalette.hrZoneColor(i + 1))
                                    .frame(width: max(0, CGFloat(z.minutes[i] / z.totalMinutes) * geo.size.width))
                                    .overlay {
                                        if i == busiest {
                                            Rectangle()
                                                .strokeBorder(StrandPalette.textPrimary.opacity(0.85), lineWidth: 1.5)
                                        }
                                    }
                            }
                        }
                    }
                    .frame(height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "Heart-rate zone split: \((1...5).map { String(localized: "zone \($0) \(Int((z.minutes[$0 - 1] / z.totalMinutes * 100).rounded())) percent") }.joined(separator: ", "))"))
                    Divider().overlay(StrandPalette.hairline)
                    // 5-up stat strip, identical rhythm to the sport cards' miniStat row.
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { i in
                            zoneStat(i + 1, minutes: z.minutes[i], total: z.totalMinutes)
                        }
                    }
                    Text("Share of imported zone time, duration-weighted across sessions (approximate).")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    private func zoneStat(_ zone: Int, minutes: Double, total: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(StrandPalette.hrZoneColor(zone))
                    .frame(width: 9, height: 9)
                Text("Z\(zone)" as String).strandOverline()
            }
            Text("\(Int((minutes / max(total, 0.001) * 100).rounded()))%")
                .font(StrandFont.number(15))
                .foregroundStyle(StrandPalette.textPrimary)
            Text(zoneTimeLabel(minutes))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Aggregation

    private struct SportGroup: Identifiable {
        let sport: String
        let count: Int
        let totalTimeS: Double
        let totalKcal: Double
        var id: String { sport }
        var totalTimeH: Double { totalTimeS / 3600.0 }
        var avgTimePerSessionMin: Double { count > 0 ? (totalTimeS / Double(count)) / 60.0 : 0 }
    }

    /// Sessions grouped by sport, ordered by count (desc), then total time.
    /// Takes the already-windowed rows so `body` builds the groups exactly once.
    private func sportGroups(from rows: [WorkoutRow]) -> [SportGroup] {
        var bySport: [String: (count: Int, time: Double, kcal: Double)] = [:]
        for r in rows {
            var acc = bySport[r.sport] ?? (0, 0, 0)
            acc.count += 1
            acc.time += r.durationS ?? 0
            acc.kcal += r.energyKcal ?? 0
            bySport[r.sport] = acc
        }
        return bySport
            .map { SportGroup(sport: $0.key, count: $0.value.count,
                              totalTimeS: $0.value.time, totalKcal: $0.value.kcal) }
            .sorted { ($0.count, $0.totalTimeS) > ($1.count, $1.totalTimeS) }
    }

    /// The most-frequent sport (modal), derived from the already-built groups.
    private func modalSport(from groups: [SportGroup]) -> (sport: String, count: Int) {
        guard let top = groups.first else { return ("–", 0) }
        return (top.sport, top.count)
    }

    // MARK: - Range model

    private enum Range: CaseIterable, Hashable {
        case week, month, quarter, year, all
        var label: String {
            switch self {
            case .week:    return String(localized: "7D")
            case .month:   return String(localized: "30D")
            case .quarter: return String(localized: "90D")
            case .year:    return String(localized: "1Y")
            case .all:     return String(localized: "All")
            }
        }
        var caption: String {
            switch self {
            case .week:    return String(localized: "last 7 days")
            case .month:   return String(localized: "last 30 days")
            case .quarter: return String(localized: "last 90 days")
            case .year:    return String(localized: "last year")
            case .all:     return String(localized: "all time")
            }
        }
        /// A short noun for the effort hero's "Effort this …" headline.
        var heroWord: String {
            switch self {
            case .week:    return String(localized: "week")
            case .month:   return String(localized: "month")
            case .quarter: return String(localized: "quarter")
            case .year:    return String(localized: "year")
            case .all:     return String(localized: "log")
            }
        }
        /// Trailing-window length in days, or nil for "all".
        var days: Int? {
            switch self {
            case .week:    return 7
            case .month:   return 30
            case .quarter: return 90
            case .year:    return 365
            case .all:     return nil
            }
        }
        /// This range plus every LARGER range, ascending — the auto-expand search
        /// order when the selected window holds zero sessions.
        var widening: [Range] {
            let order: [Range] = [.week, .month, .quarter, .year, .all]
            guard let i = order.firstIndex(of: self) else { return [.all] }
            return Array(order[i...])
        }
    }

    // MARK: - Formatting

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        return f
    }()

    // The "jmm" skeleton respects the device's 12-/24-hour setting (#337): "4:34 PM" where 12-hour is
    // preferred, "16:34" where 24-hour is — instead of forcing 24-hour on everyone (matches TodayView).
    /// #1821: routed through AppClock so the Clock format setting reaches this label. Was a `static
    /// let`, which would have frozen the reader's choice at first use until the app relaunched.
    private static var timeFmt: DateFormatter { AppClock.hourMinuteFormatter() }

    func dateLabel(_ ts: Int) -> String {
        Self.dateFmt.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
    private func timeLabel(_ ts: Int) -> String {
        Self.timeFmt.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    /// "HH:mm–HH:mm" when the row carries a real end, start-only otherwise (#157).
    func timeRangeLabel(_ start: Int, _ end: Int) -> String {
        end > start ? "\(timeLabel(start))-\(timeLabel(end))" : timeLabel(start)
    }

    /// Time in one zone, to the nearest minute. Only a whole session is at least one minute long.
    private func zoneTimeLabel(_ minutes: Double) -> String {
        let whole = Int(minutes.rounded())
        return whole > 0 ? durationLabel(minutes * 60) : String(localized: "\(whole)m")
    }
    func durationLabel(_ s: Double?) -> String {
        guard let s, s > 0 else { return "–" }
        let totalMinutes = WorkoutDuration.displayedMinutes(seconds: s)
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h > 0 { return String(localized: "\(h)h \(m)m") }
        return String(localized: "\(m)m")
    }

    /// #64: the duration label, or nil when there's no duration to show — so the compact row's summary
    /// line can omit the field entirely rather than printing a bare "–".
    func durationLabelOrNil(_ s: Double?) -> String? {
        guard let s, s > 0 else { return nil }
        return durationLabel(s)
    }

    func distanceLabel(_ m: Double?) -> String {
        guard let m, m > 0 else { return "–" }
        return UnitFormatter.distanceFromMeters(m, system: distanceUnitSystem)
    }

    private func oneDecimal(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) }

    /// This row's energy: what it recorded, else what its average heart rate implies, else what the
    /// activity usually costs. Shared with the detail screen so one session cannot read two figures.
    func resolvedEnergy(_ row: WorkoutRow) -> WorkoutEnergyEstimate.Resolved? {
        WorkoutEnergyDisplay.resolve(row, profile: Repository.analyticsProfile(profile),
                                     hrMax: Double(profile.hrMax), restingHrByDay: restingHrByDay,
                                     strapKcalByKey: strapEnergyByKey, peakMETByDay: peakMETByDay)
    }

    private func grouped(_ v: Double) -> String {
        Self.intFmt.string(from: NSNumber(value: Int(v.rounded()))) ?? "\(Int(v.rounded()))"
    }
    private static let intFmt: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    // MARK: - Sport icons

    // Sport → SF Symbol now lives in StrandDesign (`sportSymbol`) so the Today HR
    // overview annotates workouts with the same icons. Thin forwarder keeps call sites.
    func sportIcon(_ sport: String) -> String { sportSymbol(sport) }

    // MARK: - Row + column metrics (uniform)

    enum RowMetrics {
        static let headerHeight: CGFloat = 34
        static let rowHeight: CGFloat = 46   // every session row is exactly this tall
    }

    enum ColWidth {
        static let date: CGFloat = 96
        static let sport: CGFloat = 160
        static let duration: CGFloat = 70
        static let hr: CGFloat = 64
        static let kcal: CGFloat = 70
        static let dist: CGFloat = 72
        static let effort: CGFloat = 64   // #796 per-session Effort column
        static let source: CGFloat = 80
        static let action: CGFloat = 36   // trailing "•••" per-row actions menu
    }
}


#if DEBUG
@MainActor
private func previewWorkoutRows() -> [WorkoutRow] {
    let now = Int(Date().timeIntervalSince1970)
    let day = 86_400
    return [
        WorkoutRow(startTs: now - day * 0 - 3600, endTs: now - day * 0,
                   sport: "Running", source: "whoop", durationS: 3600, energyKcal: 712,
                   avgHr: 152, maxHr: 178, strain: 14.2, distanceM: 10_400,
                   zonesJSON: #"{"z1":12.5,"z2":28.0,"z3":33.5,"z4":18.0,"z5":6.0}"#, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 1 - 2700, endTs: now - day * 1,
                   sport: "Strength Training", source: "whoop", durationS: 2700, energyKcal: 388,
                   avgHr: 118, maxHr: 156, strain: 9.4, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 2 - 1800, endTs: now - day * 2,
                   sport: "Cycling", source: "apple_health", durationS: 1800, energyKcal: 240,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: 12_800,
                   zonesJSON: nil, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 3 - 1500, endTs: now - day * 3,
                   sport: "Running", source: "apple_health", durationS: 1500, energyKcal: 310,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: 5_100,
                   zonesJSON: nil, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 4 - 3300, endTs: now - day * 4,
                   sport: "Cycling", source: "whoop", durationS: 3300, energyKcal: 540,
                   avgHr: 134, maxHr: 162, strain: 11.8, distanceM: 24_600,
                   // Android key shape on purpose — exercises the cross-platform parser.
                   zonesJSON: #"{"zone1":20.0,"zone2":35.0,"zone3":30.0,"zone4":10.0}"#, notes: nil, steps: nil),
        WorkoutRow(startTs: now - day * 6 - 2400, endTs: now - day * 6,
                   sport: "Yoga", source: "whoop", durationS: 2400, energyKcal: 165,
                   avgHr: 92, maxHr: 118, strain: 5.1, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil),
    ]
}

#Preview("Workouts") {
    let repo = Repository(deviceId: "preview")
    return WorkoutsView(previewRows: previewWorkoutRows())
        .environmentObject(repo)
        .environmentObject(ProfileStore())
        .environmentObject(AppModel())
        .environmentObject(LiveHeartRate())
        .environmentObject(IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "preview"))
        .frame(width: 1040, height: 940)
        .preferredColorScheme(.dark)
}

#Preview("Workouts — empty") {
    let repo = Repository(deviceId: "preview")
    return WorkoutsView(previewRows: [])
        .environmentObject(repo)
        .environmentObject(ProfileStore())
        .environmentObject(AppModel())
        .environmentObject(LiveHeartRate())
        .environmentObject(IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "preview"))
        .frame(width: 1040, height: 600)
        .preferredColorScheme(.dark)
}
#endif
