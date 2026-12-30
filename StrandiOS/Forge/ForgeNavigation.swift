#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// The navigation round of 2026-12-17 (package F): every function has one home and one page. This file holds the
// pieces every tab shares: the header's buttons, each page's symbol and route, the quiet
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

/// The four controls every tab's header carries, named and in the same place everywhere: Search, Log, Coach (while it
/// is on) and Settings.
struct ForgeTabActions: View {
    let page: CoachEntryPage.Kind
    /// The day the page shows, `yyyy-MM-dd`, for the coach.
    var day: String? = nil
    let onSettings: () -> Void
    @Environment(\.forgeOpenLog) private var openLog

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            NavigationLink(value: ForgeRoute.search) { ForgeHeaderIcon(symbol: "magnifyingglass", label: "Search") }
                .accessibilityLabel(Text("Search"))
            if let openLog {
                Button {
                    HelpTour.mark(.logEntry, coachAvailable: CoachFeaturePrefs.isEnabled)
                    openLog()
                } label: {
                    ForgeHeaderIcon(symbol: "plus", label: "Log", prominent: true)
                }
                .accessibilityLabel(Text("Log"))
            }
            ForgeCoachButton(page: page, day: day)
            Button(action: onSettings) { ForgeHeaderIcon(symbol: "gearshape", label: "Settings") }
                .accessibilityLabel(Text("Settings"))
        }
        .buttonStyle(.plain)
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
        case .dayLog: return "list.bullet.clipboard"
        case .achievements: return "medal"
        case .exercises: return "figure.strengthtraining.functional"
        case .programs: return "square.stack"
        case .trainingImport: return "square.and.arrow.up.on.square"
        case .arrangeToday, .allMetrics: return "square.grid.2x2"
        case .trainingStudio: return "wand.and.stars"
        case .race: return "flag.checkered"
        case .weekPlan, .weeklyReport: return "calendar"
        case .routines: return "list.bullet.rectangle"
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
        case .appleHealth: return "heart.text.square"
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
        case .siri: return "mic"
        }
    }

    var target: ForgeSearchView.Target {
        switch self {
        case .charge: return .forge(.charge)
        case .momentum: return .more(.momentum)
        case .messages: return .forge(.inbox)
        case .trainingStudio: return .forge(.trainingStudio)
        case .race: return .forge(.race)
        case .weekPlan: return .forge(.weekPlan)
        case .routines: return .forge(.routines)
        case .exercises: return .forge(.exercises)
        case .programs: return .forge(.programs)
        case .trainingImport: return .forge(.trainingImport)
        case .dayLog: return .forge(.dayLog)
        case .achievements: return .forge(.achievements)
        case .arrangeToday: return .forge(.arrangeToday)
        case .goals: return .tab(.goals)
        case .workouts: return .forge(.workouts)
        case .strength: return .forge(.strength)
        case .muscles: return .forge(.muscles)
        case .endurance: return .tab(.cardio)
        case .trainingLoad: return .tab(.trainingLoad)
        case .fitness: return .forge(.fitnessProgress)
        case .energyDay: return .tab(.energy)
        case .energyPlan: return .forge(.calorieGoal)
        case .water: return .tab(.hydration)
        case .alarms: return .more(.alarms)
        case .addSleep: return .tab(.sleepAdd())
        case .jetLag: return .forge(.jetLag)
        case .vitals: return .forge(.vitalBands)
        case .live: return .forge(.heart(.live))
        case .heartDay: return .forge(.heart(.day))
        case .heartRhythm: return .forge(.heart(.rhythm))
        case .weight: return .tab(.weight)
        case .body: return .more(.body)
        case .healthRecords: return .more(.labBook)
        case .cycle: return .forge(.cycle)
        case .stress: return .tab(.stress)
        case .mood: return .forge(.mood)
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
        case .scoringModel: return .forge(.settings(.scoringModel))
        case .valuesBySource: return .more(.fusedRecord)
        case .devices: return .more(.devices)
        case .dataSources: return .more(.dataSources)
        case .strap, .powerSaving: return .forge(.settings(.strap))
        case .backup: return .more(.backupSync)
        case .automations: return .more(.settingsPage(.strapActions))
        case .intervalsICU: return .more(.intervalsICU)
        case .appleHealth: return .more(.appleHealth)
        case .siri: return .forge(.settings(.siri))
        case .trainingSettings: return .forge(.settings(.training))
        case .foodData: return .forge(.settings(.nutrition))
        }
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
