#if os(iOS)
import SwiftUI
import StrandDesign

/// The redesign's one search (prototype board "Search"): metrics, screens and settings in one list, with
/// the last searches kept on this iPhone. Metrics come from `MetricCatalog`, settings from
/// `SettingsSearchCatalog`, screens from `AppPages`, the table Android's search reads too.
struct ForgeSearchView: View {
    @EnvironmentObject private var repo: Repository
    @State private var query = ""
    @AppStorage("forge.search.recent") private var recentRaw = ""
    @FocusState private var focused: Bool
    @State private var scrolledPast = false
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeEnabled = false
    /// Daily rhythm is found only while its Lab switch is on and the strap can feed it (`RhythmAgeFeature.isShown`).
    @State private var dailyRhythmShown = false
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var cycleHidden = false
    /// What Health's list shows (`ForgeHealthAllIn`) is what the search finds.
    private var switches: AppPages.Switches {
        AppPages.Switches(cycle: !cycleHidden && (cycleEnabled || profile.cycleAwarenessApplies), ageless: HealthspanFeature.isEnabled,
                          dailyRhythm: dailyRhythmShown, beatToBeat: !repo.activeDeviceIsAppleWatch, coach: CoachFeaturePrefs.isEnabled)
    }

    /// Where a screen result goes. Each case pushes the value its stack already knows.
    enum Target: Hashable {
        case forge(ForgeRoute)
        case tab(TabRoute)
        case more(MoreDestination)

        /// The same page as an "All in" row's target.
        var entry: ForgeAllInEntry.Target {
            switch self {
            case .forge(let r): return .forge(r)
            case .tab(let r): return .tab(r)
            case .more(let r): return .more(r)
            }
        }
    }

    struct Screen: Identifiable {
        let id: AppPages.ID
        let title: String
        let place: String
        let symbol: String
        let target: Target
        let keywords: [String]
    }

    /// Every page of the app by the words a person would type, from the table both phones share (`AppPages`).
    static func screens(_ switches: AppPages.Switches = AppPages.Switches()) -> [Screen] {
        AppPages.searchable(switches).compactMap { id in
            guard let target = id.target else { return nil }
            return Screen(id: id, title: AppPages.title(id), place: AppPages.place(id), symbol: id.symbol, target: target,
                          keywords: AppPages.keywords(id))
        }
    }

    private var recents: [String] { recentRaw.split(separator: "|").map(String.init).filter { !$0.isEmpty } }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Search"), scrolledPast: $scrolledPast)
                field
                if q.isEmpty {
                    recentSection
                } else {
                    results(q)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(ForgeBackground(tab: .health))
        .forgeDetailBar(title: String(localized: "Search"), showsTitle: scrolledPast)
        .onAppear { focused = true }
        .onChangeCompat(of: query) { LiveNotificationSettingsCard.searched = $0 }
        .task(id: rhythmAgeEnabled) { dailyRhythmShown = RhythmAgeFeature.isShown(repo: repo, enabled: rhythmAgeEnabled) }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(ForgeColor.secondary)
            TextField("Metrics, screens, settings", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { remember(query) }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ForgeColor.tertiary).tapArea(12) }
                    .accessibilityLabel(Text("Clear search"))
            }
        }
        .font(.system(.body))
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous).fill(ForgeColor.fill))
    }

    // MARK: Results

    @ViewBuilder private func results(_ q: String) -> some View {
        // One matcher for all three lists, in the reader's language (`SearchWords`, shared with Android).
        let words = SearchMatch.query(q)
        // "HRV" or "breathing" is in no metric's title; the More search keeps those words.
        let named = Set(MoreCatalog.matching(q).compactMap { if case .metric(let key) = $0.route { key } else { nil } })
        // Weight is one screen (`WeightDetailView`). The two catalog rows open an empty import page.
        let metrics = MetricCatalog.all.filter {
            $0.key != "weight" && (named.contains($0.key) || words.matches([$0.title, $0.category]))
        }.prefix(8)
        let pages = Self.screens(switches).filter { words.matches([$0.title] + $0.keywords) }
        // A page called what was typed stands before one that only knows the word, as on Android.
        let screens = pages.filter { $0.title.localizedCaseInsensitiveContains(q) } + pages.filter { !$0.title.localizedCaseInsensitiveContains(q) }
        let settings = SettingsSearchCatalog.matching(q, watchActive: repo.activeDeviceIsAppleWatch).prefix(6)
        if metrics.isEmpty && screens.isEmpty && settings.isEmpty {
            Text("Nothing found for “\(q)”.").font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
        }
        if !metrics.isEmpty {
            ForgeSectionTitle(title: "Metrics")
            ForgeGroup {
                ForEach(Array(metrics.enumerated()), id: \.element.id) { index, m in
                    if index > 0 { ForgeRowDivider() }
                    NavigationLink(value: TabRoute.metricSourced(key: m.key, source: m.source)) {
                        ForgeRow(systemImage: m.icon, tint: ForgeColor.charge, title: m.title, subtitle: m.sourceLabel)
                    }
                    .simultaneousGesture(TapGesture().onEnded { remember(q) })
                }
            }
            .buttonStyle(.plain)
        }
        if !screens.isEmpty {
            ForgeSectionTitle(title: "Screens")
            ForgeGroup {
                ForEach(Array(screens.enumerated()), id: \.element.id) { index, s in
                    if index > 0 { ForgeRowDivider() }
                    link(s.target) {
                        ForgeRow(systemImage: s.symbol, tint: ForgeColor.accent, title: s.title, subtitle: s.place)
                    }
                    .simultaneousGesture(TapGesture().onEnded { remember(q) })
                }
            }
            .buttonStyle(.plain)
        }
        if !settings.isEmpty {
            ForgeSectionTitle(title: "Settings")
            ForgeGroup {
                ForEach(Array(settings.enumerated()), id: \.offset) { index, entry in
                    if index > 0 { ForgeRowDivider() }
                    // The page that holds the setting, in the new design; the old settings menu is gone from search.
                    NavigationLink(value: MoreDestination.settingsPage(entry.page)) {
                        ForgeRow(systemImage: "gearshape.fill", tint: .gray, title: String(localized: entry.title),
                                 subtitle: String(localized: entry.page.title))
                    }
                    .simultaneousGesture(TapGesture().onEnded { remember(q) })
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func link<L: View>(_ target: Target, @ViewBuilder label: () -> L) -> some View {
        switch target {
        case .forge(let r): NavigationLink(value: r, label: label)
        case .tab(let r): NavigationLink(value: r, label: label)
        case .more(let r): NavigationLink(value: r, label: label)
        }
    }

    // MARK: Recent

    @ViewBuilder private var recentSection: some View {
        if !recents.isEmpty {
            ForgeSectionTitle(title: "Recent", action: ("Clear", { recentRaw = "" }))
            FlowRows(spacing: 8) {
                ForEach(recents, id: \.self) { r in
                    ForgeChip(title: r) { query = r }
                }
            }
        } else {
            VStack(spacing: 14) {
                CoachPicture(main: "magnifyingglass", accentA: "sparkle", accentB: "star.fill", tint: ForgeColor.accent)
                    .frame(width: CoachPictureSize.large, height: CoachPictureSize.large)
                Text("Search for a metric like HRV, a screen like Workouts, or a setting like the alarm.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
    }

    private func remember(_ q: String) {
        let term = q.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        recentRaw = ([term] + recents.filter { $0.caseInsensitiveCompare(term) != .orderedSame }).prefix(8).joined(separator: "|")
    }
}
/// The magnifier every redesigned tab carries in its header: one search for metrics, screens and settings.
struct ForgeSearchButton: View {
    var body: some View {
        NavigationLink(value: ForgeRoute.search) {
            Image(systemName: "magnifyingglass")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(ForgeColor.text)
                .frame(width: 36, height: 36)
                .forgeGlassCapsule()
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Search"))
    }
}
#endif
