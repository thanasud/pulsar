import SwiftUI
import StrandDesign

/// The iPhone Settings landing page: a short, searchable index instead of a wall of controls.
struct SettingsHubView: View {
    @Binding var query: String
    @EnvironmentObject private var repo: Repository

    private var matches: [SettingsSearchEntry] {
        SettingsSearchCatalog.matching(query, watchActive: repo.activeDeviceIsAppleWatch)
    }

    private var matchingPages: [SettingsPage] {
        SettingsPage.allCases.filter { page in
            matches.contains(where: { $0.page == page })
        }
    }

    private var isSearching: Bool {
        !SearchMatch.tokens(query).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
            NoopLiquidGlassSearchField(
                text: $query,
                prompt: String(localized: "Search settings"),
                accessibilityLabel: String(localized: "Search settings")
            )

            if isSearching {
                searchResults
            } else {
                // A testing build from two weeks on says it may be out of date (`BuildAge`).
                if let age = BuildAge.reading(), age.stale {
                    StaleBuildNote(reading: age)
                }
                SettingsHubGroup(title: "You", pages: SettingsHubLayout.you)
                SettingsHubGroup(title: "Strap & Devices", pages: SettingsHubLayout.strapAndDevices)
                SettingsHubGroup(title: "Training & Everyday", pages: SettingsHubLayout.trainingAndEveryday)
                SettingsHubGroup(title: "Display", pages: SettingsHubLayout.display)
                SettingsHubGroup(title: "Data", pages: SettingsHubLayout.data)
                SettingsHubGroup(title: "Help", pages: SettingsHubLayout.help)
            }
        }
        #if os(iOS)
        .onChangeCompat(of: query) { LiveNotificationSettingsCard.searched = $0 }
        #endif
    }

    @ViewBuilder
    private var searchResults: some View {
        if matchingPages.isEmpty {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                Label("No settings found", systemImage: "magnifyingglass")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Try a shorter word or a section name.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NoopMetrics.space5)
            .accessibilityElement(children: .combine)
        } else {
            SettingsHubGroup(
                title: "Results",
                pages: matchingPages,
                captions: Dictionary(uniqueKeysWithValues: matchingPages.map { page in
                    let caption = matches
                        .filter { $0.page == page }
                        .map { String(localized: $0.title) }
                        .joined(separator: " · ")
                    return (page, caption)
                })
            )
        }
    }
}
