#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// The navigation round of 2026-12-17 (package F): every function has one home and one page. This file holds the
// pieces every tab shares: the header's buttons, the "All in <tab>" list at the foot of each tab, the quiet
// "From the Lab" note and the few pages the round needed (the vitals against the usual, one strength session).

/// The plus in every tab's header. A closure in the environment never compares equal, so it is wrapped as the
/// coach's opener is, and each pass of the tab shell does not redraw every page that reads it.
struct ForgeLogOpener: Equatable {
    let open: () -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { true }
    func callAsFunction() { open() }
}

extension EnvironmentValues {
    /// Opens the Add entry sheet from a tab's header; set once by the tab shell.
    @Entry var forgeOpenLog: ForgeLogOpener? = nil
}

/// The buttons every tab's header carries (decision 11): search, plus and the coach, the bell on Today only. The
/// gear is `ForgeLargeHeader`'s own and opens the "You" page. One view, so the five headers cannot drift apart.
struct ForgeTabActions: View {
    let tab: ForgeTab
    let page: CoachEntryPage.Kind
    /// The day the page shows, `yyyy-MM-dd`, for the coach.
    var day: String? = nil
    @Environment(\.forgeOpenLog) private var openLog

    var body: some View {
        if tab == .today { ForgeBellButton() }
        ForgeSearchButton()
        if let openLog {
            Button {
                HelpTour.mark(.logEntry, coachAvailable: CoachFeaturePrefs.isEnabled)
                openLog()
            } label: {
                ForgeHeaderIcon(symbol: "plus", prominent: true)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add entry"))
        }
        ForgeCoachButton(page: page, day: day)
    }
}

// MARK: - All in <tab>

/// One row of a tab's "All in" list: a page by the route its stack already knows, or an action of the tab itself.
struct ForgeAllInEntry: Identifiable {
    enum Target {
        case forge(ForgeRoute)
        case tab(TabRoute)
        case more(MoreDestination)
        case action(() -> Void)
    }
    let title: String
    let subtitle: String
    let symbol: String
    let target: Target
    /// The topic whose colour the symbol takes.
    let topic: MenuTopic
    /// A Lab feature: the row says so before its subtitle.
    var lab = false
    /// A free hue in place of the topic's, where another row of the same list already shows that colour.
    var hue: AppleInspiredColorRole? = nil
    var id: String { title }
}

struct ForgeAllInGroup: Identifiable {
    /// Nil for a short list that needs no headings.
    let title: String?
    let entries: [ForgeAllInEntry]
    var id: String { title ?? entries.first?.title ?? "" }
}

/// "All in <tab>" (package F, item 6): everything a tab holds, one tap each, as one quiet list at the foot of its
/// start page. Each tab builds its groups below; this view only draws them, so the five lists look alike.
struct ForgeAllInFooter: View {
    let tab: ForgeTab
    let groups: [ForgeAllInGroup]
    /// Whole titles, one key each, so a language can word "All in" per tab.
    private var title: LocalizedStringKey {
        switch tab {
        case .today: return "All in Today"
        case .training: return "All in Training"
        case .sleep: return "All in Sleep"
        case .health: return "All in Health"
        case .nutrition: return "All in Nutrition"
        }
    }

    var body: some View {
        let shown = groups.filter { !$0.entries.isEmpty }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForgeSectionTitle(title: title)
                ForEach(shown) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = group.title {
                            Text(title).font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
                                .padding(.horizontal, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForgeGroup {
                            ForEach(Array(group.entries.enumerated()), id: \.element.id) { i, e in
                                if i > 0 { ForgeRowDivider(inset: ForgeRowDivider.menuInset) }
                                row(e)
                            }
                        }
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private func row(_ e: ForgeAllInEntry) -> some View {
        // Each symbol on the menu tile in its topic's colour (menu colours, 2026-12-18).
        let role = e.hue ?? e.topic.role
        let label = ForgeRow(systemImage: e.symbol, tint: role.color,
                             title: e.title,
                             subtitle: e.lab ? String(localized: "From the Lab · \(e.subtitle)") : e.subtitle,
                             compact: true, menuRole: role)
        switch e.target {
        case .forge(let r): NavigationLink(value: r) { label }.buttonStyle(.plain)
        case .tab(let r): NavigationLink(value: r) { label }.buttonStyle(.plain)
        case .more(let r): NavigationLink(value: r) { label }.buttonStyle(.plain)
        case .action(let run): Button(action: run) { label }.buttonStyle(.plain)
        }
    }
}

/// What the iPhone adds to the shared page table (`AppPages`): each page's symbol and the route that opens it. A page
/// added to the table does not compile here until it has both.
extension AppPages.ID {
    var symbol: String {
        switch self {
        case .charge: return "bolt.heart"
        case .momentum: return "bolt.horizontal"
        case .messages: return "bell"
        case .arrangeToday, .allMetrics: return "square.grid.2x2"
        case .trainingStudio: return "wand.and.stars"
        case .race: return "flag.checkered"
        case .weekPlan, .weeklyReport: return "calendar"
        case .routines, .whatNoopReads: return "list.bullet.rectangle"
        case .goals: return "flag"
        case .workouts, .intervalsICU: return "figure.run"
        case .strength: return "dumbbell"
        case .muscles: return "figure.strengthtraining.traditional"
        case .endurance: return "figure.run.circle"
        case .trainingLoad: return "chart.bar"
        case .fitness, .trends: return "chart.line.uptrend.xyaxis"
        case .trainingSettings, .foodData: return "slider.horizontal.3"
        case .energyDay: return "flame"
        case .energyPlan: return "target"
        case .water: return "drop"
        case .alarms: return "alarm"
        case .addSleep: return "plus"
        case .jetLag: return "airplane"
        case .vitals: return "heart"
        case .live: return "waveform.path.ecg"
        case .heartDay: return "chart.xyaxis.line"
        case .ecg, .appleHealth: return "heart.text.square"
        case .heartRhythm: return "waveform.path"
        case .weight: return "scalemass"
        case .body: return "figure.stand"
        case .healthRecords: return "testtube.2"
        case .cycle: return "drop.circle"
        case .stress: return "bolt.heart"
        case .mood: return "face.smiling"
        case .breathe: return "wind"
        case .ageless: return "hourglass"
        case .dailyRhythm: return "sun.and.horizon"
        case .whatWorks: return "lightbulb"
        case .compare: return "arrow.left.arrow.right"
        case .food: return "fork.knife"
        case .journal: return "book.closed"
        case .coach: return "bubble.left.and.text.bubble.right"
        case .scoringModel: return "brain.head.profile"
        case .valuesBySource, .dataSources: return "square.stack.3d.up"
        case .devices, .strap: return "sensor.tag.radiowaves.forward"
        case .powerSaving: return "battery.25percent"
        case .backup: return "externaldrive"
        case .automations: return "bolt"
        case .selfHostedPush: return "arrow.up.forward.app"
        case .testCentre: return "stethoscope"
        case .miBand: return "figure.walk.motion"
        case .siri: return "mic"
        }
    }

    /// Nil for an action, which its tab hands over (`ForgeAllIn.groups`).
    var target: ForgeSearchView.Target? {
        switch self {
        case .charge: return .forge(.charge)
        case .momentum: return .more(.momentum)
        case .messages: return .forge(.inbox)
        case .trainingStudio: return .forge(.trainingStudio)
        case .race: return .forge(.race)
        case .weekPlan: return .forge(.weekPlan)
        case .routines: return .more(.training)
        case .goals: return .tab(.goals)
        case .workouts: return .forge(.workouts)
        case .strength: return .forge(.strength)
        case .muscles: return .forge(.muscles)
        case .endurance: return .tab(.cardio)
        case .trainingLoad: return .tab(.trainingLoad)
        case .fitness: return .forge(.fitnessProgress)
        case .energyDay: return .tab(.energy)
        case .energyPlan: return .more(.energyPlan)
        case .water: return .tab(.hydration)
        case .alarms: return .more(.alarms)
        case .jetLag: return .forge(.jetLag)
        case .vitals: return .forge(.vitalBands)
        case .live: return .more(.live)
        case .heartDay: return .tab(.fullDayChart)
        case .ecg: return .more(.ecg)
        case .heartRhythm: return .more(.rhythm)
        case .weight: return .tab(.weight)
        case .body: return .more(.body)
        case .healthRecords: return .more(.labBook)
        case .cycle: return .forge(.cycle)
        case .stress: return .tab(.stress)
        case .mood: return .tab(.metricSourced(key: "mood", source: "noop-mood"))
        case .breathe: return .more(.breathe)
        case .ageless: return .forge(.ageless)
        case .trends: return .tab(.trends)
        case .weeklyReport: return .forge(.weeklyReport)
        case .dailyRhythm: return .more(.rhythmAge)
        case .whatWorks: return .more(.insightsHub)
        case .allMetrics: return .more(.explore)
        case .compare: return .more(.compare)
        case .food: return .forge(.food)
        case .journal: return .more(.insights)
        case .coach: return .more(.coach)
        case .scoringModel: return .more(.intelligence)
        case .valuesBySource: return .more(.fusedRecord)
        case .devices: return .more(.devices)
        case .dataSources: return .more(.dataSources)
        case .strap: return .more(.settingsPage(.strap))
        case .powerSaving: return .more(.settingsPage(.batteryRecording))
        case .backup: return .more(.backupSync)
        case .automations: return .more(.automations)
        case .intervalsICU: return .more(.intervalsICU)
        case .selfHostedPush: return .more(.selfHostedPush)
        case .testCentre: return .more(.testCentre)
        case .whatNoopReads: return .more(.noopLimitations)
        case .appleHealth: return .more(.appleHealth)
        case .miBand: return .more(.miBand)
        case .siri: return .more(.siriShortcuts)
        case .arrangeToday, .trainingSettings, .foodData, .addSleep: return nil
        }
    }
}

/// A tab's "All in" list: the rows both phones share (`AppPages.list`), with this phone's symbols and routes.
enum ForgeAllIn {
    /// `actions` are the rows the tab itself carries out: its sheets, and a page it presents in its own way.
    static func groups(_ tab: AppPages.Tab, _ switches: AppPages.Switches = AppPages.Switches(),
                       actions: [AppPages.ID: () -> Void] = [:]) -> [ForgeAllInGroup] {
        AppPages.list(tab, switches).map { group in
            ForgeAllInGroup(title: group.title, entries: group.rows.compactMap { row in
                let target: ForgeAllInEntry.Target
                if let action = actions[row.id] {
                    target = .action(action)
                } else if let page = row.id.target {
                    target = page.entry
                } else {
                    return nil
                }
                return ForgeAllInEntry(title: AppPages.title(row.id), subtitle: row.subtitle, symbol: row.id.symbol, target: target,
                                       topic: MenuTopic(rawValue: row.topic.rawValue) ?? .neutral, lab: row.lab,
                                       hue: row.hue.flatMap { AppleInspiredColorRole(rawValue: $0.rawValue) })
            })
        }
    }
}

/// Health's list with the switches it reads. Its own view so a Lab switch flipped elsewhere redraws only this list.
struct ForgeHealthAllIn: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeEnabled = false
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var cycleHidden = false
    /// Daily rhythm's door, by `RhythmAgeFeature.isShown`: read once per refresh, not on every redraw.
    @State private var dailyRhythm = false

    var body: some View {
        ForgeAllInFooter(tab: .health, groups: ForgeAllIn.groups(.health, AppPages.Switches(
            cycle: !cycleHidden && (cycleEnabled || profile.cycleAwarenessApplies),
            ageless: HealthspanFeature.isEnabled,
            dailyRhythm: dailyRhythm, beatToBeat: !repo.activeDeviceIsAppleWatch)))
            // empty-card: Health's groups always hold entries
            .task(id: "\(repo.refreshSeq)|\(rhythmAgeEnabled)") {
                dailyRhythm = RhythmAgeFeature.isShown(repo: repo, enabled: rhythmAgeEnabled)
            }
    }
}

/// Today's list. "Messages" asks the bell to open (`presentUpdatesInbox`), so the inbox has one presenter.
struct ForgeTodayAllIn: View {
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        ForgeAllInFooter(tab: .today, groups: ForgeAllIn.groups(.today, actions: [
            .messages: { router.presentUpdatesInbox = true }, .arrangeToday: { router.presentTodayCustomization = true },
        ]))
    }
}

/// The inbox as a page, for search (decision 5): the same `UpdatesInboxView` the bell opens, so letters and app
/// messages stay one list. It carries its own header and close button.
struct ForgeInboxPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        UpdatesInboxView(onClose: { dismiss() })
            .toolbar(.hidden, for: .navigationBar)
    }
}

/// Sleep's list. "Add a sleep" asks the Sleep tab to open its add sheet (`forgeSleepAddRequest`).
struct ForgeSleepAllIn: View {
    @EnvironmentObject private var router: NavRouter

    var body: some View {
        ForgeAllInFooter(tab: .sleep, groups: ForgeAllIn.groups(.sleep, actions: [.addSleep: { router.presentSleepAdd = true }]))
    }
}

// MARK: - From the Lab

/// A quiet line under a value that a Lab switch changes on an ordinary page (decision 13): which switch, and the
/// way to it. It never explains the method; the Lab page does that beside the switch.
struct ForgeLabNote: View {
    /// The switch's name as the Lab page lists it.
    let feature: String

    var body: some View {
        NavigationLink(value: MoreDestination.settingsPage(.lab)) {
            HStack(spacing: 6) {
                Image(systemName: "flask").font(.system(.caption2, weight: .semibold)).accessibilityHidden(true)
                Text("From the Lab: \(feature)").font(ForgeFont.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(.caption2, weight: .semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(ForgeColor.secondary)
            .padding(.horizontal, 4)
            .frame(minHeight: 32)
            .tapArea(6)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the Lab, where this can be switched off."))
    }
}

/// Effort's note while "Strength in Effort" is on. Its own view, so the Effort page reads no Lab switch itself.
struct ForgeEffortLabNote: View {
    @AppStorage(PuffinExperiment.effortStrengthBonusKey) private var on = false
    var body: some View { if on { ForgeLabNote(feature: String(localized: "Strength in Effort")) } }
}

/// The vitals' note while a WHOOP 4.0's blood oxygen comes from the Lab switch, and only on a 4.0, the one strap
/// the switch acts on.
struct ForgeSpo2LabNote: View {
    @AppStorage(PuffinExperiment.whoop4Spo2CandidateKey) private var on = false
    var body: some View {
        if on, WhoopModel.persisted.deviceFamily == .whoop4 {
            ForgeLabNote(feature: String(localized: "Blood oxygen on a WHOOP 4.0"))
        }
    }
}

/// Training's note while the training-based VO₂max is on.
struct ForgeVO2LabNote: View {
    @AppStorage(PuffinExperiment.exerciseVO2maxKey) private var on = false
    var body: some View { if on { ForgeLabNote(feature: String(localized: "Training-based VO₂max")) } }
}

// MARK: - Pages

/// Each vital on its own band against the wearer's usual: what the "Heart and vitals" area page showed above its
/// tiles, now the one page behind "Your vitals" (the area pages are gone, decision 8). Reads the shared vitals
/// snapshot, so a dot inside the band here is a tile that says "In your range" on the Health tab.
struct ForgeVitalBandsPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var engine: IntelligenceEngine
    @ObservedObject private var vitals = ForgeVitalsReadout.shared
    @State private var scrolledPast = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Your vitals"), scrolledPast: $scrolledPast,
                                  picture: PagePicture(symbol: "heart.fill", accent: "waveform.path.ecg", tint: StrandPalette.liquidHeart))
                ForgeVitalBandsSection(snapshot: vitals.snapshot, recalculating: ForgeVitalsReadout.isRecalculating(engine))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: String(localized: "Your vitals"), showsTitle: scrolledPast)
        .task(id: vitals.key(repo: repo, now: Date())) { await vitals.resolve(repo: repo) }
    }
}

/// One logged strength session, opened from the Strength page's recent list: its own analysis, not the old
/// strength overview (package F, item 3). Matches the strap's workout row by the same overlap rule the
/// Strength page uses, so the heart rate joins in when the strap covered the window.
struct ForgeStrengthSessionHost: View {
    let workoutId: String
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = StrengthModel()
    @State private var looked = false

    var body: some View {
        Group {
            if let summary = model.summaries.first(where: { $0.workoutId == workoutId }),
               let breakdown = model.breakdown(for: workoutId) {
                StrengthSessionDetailView(breakdown: breakdown, matchedRow: model.matchedRow(for: summary),
                                          source: model.source(for: workoutId), embedded: true)
            } else if looked {
                Text("This session is no longer stored.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForgePageLoading(cards: 3).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .background(ForgeBackground(tab: .training))
        .task {
            await model.load(repo: repo)
            looked = true
        }
    }
}

// MARK: - Plus › Sleep

extension View {
    /// The Sleep tab opens its own "Add a sleep" sheet when Plus › Sleep or the tab's list asks for it, so the
    /// old sleep page is no longer the way to add one.
    func forgeSleepAddRequest(_ editor: SleepNightEditor) -> some View {
        modifier(ForgeSleepAddRequest(editor: editor))
    }
}

private struct ForgeSleepAddRequest: ViewModifier {
    @ObservedObject var editor: SleepNightEditor
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter

    func body(content: Content) -> some View {
        content
            .onChange(of: router.presentSleepAdd) { _, asked in if asked { consume() } }
            // The tab may be drawn for the first time by the very request that selects it.
            .onAppear { if router.presentSleepAdd { consume() } }
    }

    private func consume() {
        router.presentSleepAdd = false
        let anchor = Date()
        let day = Repository.localDayKey(anchor)
        let hasMain = repo.sleeps.contains {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))) == day
        }
        editor.startAdding(dayStart: anchor, hasMainSleep: hasMain)
    }
}
#endif

#if os(iOS)
// MARK: - Tab and page across a restart

/// The open tab and each tab's pushed pages, kept in the scene's storage so they survive the system ending the app in
/// the background (item 8 of the navigation round; Android keeps both the same way, with `rememberSaveable`). Only
/// pages whose routes are `Codable` (`TabRoute`, `ForgeRoute`, `MoreDestination`) are kept, and a stack is kept only
/// up to the page before the first route marked `NotKeptAcrossLaunch` (figures of the moment, an add sheet).
enum ForgeShellMemory {
    /// The tabs whose stacks are kept: the five tab tags. Tag 4 is the "You" sheet's stack, which opens closed.
    static let keptTabs = [0, 1, 2, 3, 5]

    static func encode(_ paths: [NavigationPath]) -> Data {
        var kept: [String: NavigationPath.CodableRepresentation] = [:]
        for tab in keptTabs where paths.indices.contains(tab) && !paths[tab].isEmpty {
            if let codable = keptPart(of: paths[tab]) { kept[String(tab)] = codable }
        }
        return (try? JSONEncoder().encode(kept)) ?? Data()
    }

    /// The longest part of `path` from its root that encodes: pages are taken off the top until none of the rest
    /// refuses, so the stack ends just before its first `NotKeptAcrossLaunch` route. Nil when not even the first
    /// page can be kept.
    static func keptPart(of path: NavigationPath) -> NavigationPath.CodableRepresentation? {
        var part = path
        let encoder = JSONEncoder()
        while !part.isEmpty {
            if let codable = part.codable, (try? encoder.encode(codable)) != nil { return codable }
            part.removeLast()
        }
        return nil
    }

    /// The stored stacks laid over `paths`; a stack that no longer decodes (a route renamed since) stays at its root.
    static func decode(_ data: Data, into paths: [NavigationPath]) -> [NavigationPath] {
        guard !data.isEmpty,
              let kept = try? JSONDecoder().decode([String: NavigationPath.CodableRepresentation].self, from: data)
        else { return paths }
        var out = paths
        for (key, codable) in kept {
            guard let tab = Int(key), keptTabs.contains(tab), out.indices.contains(tab) else { continue }
            out[tab] = NavigationPath(codable)
        }
        return out
    }
}
#endif
