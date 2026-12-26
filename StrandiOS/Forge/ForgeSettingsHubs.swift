#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore

// The redesign's grouped Settings pages (navigation proposal, 2026-11): one entry where there used to be
// several. Each row opens the page that already holds those controls, so no setting moves or disappears;
// only the index gets shorter.

/// Strap: the connection, recording and battery and heart-rate sharing on one page, with what the strap
/// does on a double-tap one tap further. Before, these were three top-level Settings rows.
struct ForgeStrapSettingsView<DeviceRow: View>: View {
    @ViewBuilder var deviceRow: () -> DeviceRow
    @EnvironmentObject private var watch: WatchSessionBridge

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsView(embedded: [.strap])
                PowerSavingView(embedded: true)
                SettingsList {
                    link(.settingsPage(.strapActions), SettingsPage.strapActions.icon, "Strap Actions",
                         subtitle: Text(SettingsPage.strapActions.subtitle))
                    NavigationLink(value: ForgeSettingsRoute.devicesSources) {
                        ForgeHubRowLabel(icon: SettingsIcon("arrow.triangle.branch", tint: .teal),
                                         title: Text("Data sources"),
                                         subtitle: Text("Devices, imports and where steps come from"))
                    }
                    .buttonStyle(.plain)
                    if watch.hasPairedWatch {
                        NavigationLink(value: ForgeSettingsRoute.appleWatch) {
                            ForgeHubRowLabel(icon: SettingsIcon("applewatch", tint: .orange),
                                             title: Text("Apple Watch"),
                                             subtitle: Text("Start page, zones, splits, animations"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                SettingsView(embedded: [.heartRateSharing])
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .blue)
        .settingsHeader("Strap")
    }

    private func link(_ destination: MoreDestination, _ symbol: String, _ title: LocalizedStringKey,
                      subtitle: Text) -> some View {
        NavigationLink(value: destination) {
            ForgeHubRowLabel(icon: SettingsIcon(symbol), title: Text(title), subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }
}

/// Devices and data sources: everything that feeds NOOP and where the steps come from.
struct ForgeDevicesSourcesView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(StepsSource.defaultsKey) private var stepsSourceRaw = StepsSource.automatic.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsList {
                    link(.devices, "sensor.tag.radiowaves.forward.fill", .blue, Text("Devices"))
                }
                SettingsListGroup(title: "Bring in history") {
                    link(.dataSources, "square.and.arrow.down.fill", .indigo, Text("Imports"))
                    link(.appleHealth, "heart.fill", .red, Text(verbatim: "Apple Health"))
                    link(.fusedRecord, "square.stack.3d.up.fill", .purple, Text("Values by source"))
                }
                stepsSourcePicker
                SettingsView(embedded: [.steps])
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .teal)
        .settingsHeader("Data sources")
    }

    private func link(_ destination: MoreDestination, _ symbol: String, _ tint: Color, _ title: Text,
                      info: Text? = nil) -> some View {
        NavigationLink(value: destination) {
            SettingsLinkLabel(icon: SettingsIcon(symbol, tint: tint), title: title, info: info)
        }
        .buttonStyle(.plain)
    }

    /// Where the daily steps come from (`StepsSource`), read by the one steps resolver. A new choice rebuilds the
    /// AgeLess weeks, the only stored values that read steps, and refreshes the screens.
    private var stepsSourcePicker: some View {
        SettingsListGroup(title: "Steps from",
                          info: Text("Automatic takes the strap's count first, then the phone's.")) {
            SettingsSegments(options: [
                (StepsSource.automatic.rawValue, Text("Automatic")),
                (StepsSource.strap.rawValue, Text("Strap")),
                (StepsSource.phone.rawValue, Text(verbatim: "Apple Health")),
            ], selection: $stepsSourceRaw)
            .padding(.vertical, NoopMetrics.space1)
            .accessibilityLabel(Text("Steps from"))
        }
        .onChange(of: stepsSourceRaw) { _, _ in
            Task {
                if let store = await repo.storeHandle() {
                    try? await DailyAnalysis.deleteHealthspanWeeks(store: store, deviceId: repo.deviceId)
                }
                await intelligence.analyzeRecent(allowDayReuse: false)
                await repo.refresh()
            }
        }
    }
}

/// Alerts and shortcuts: notifications and Siri & Shortcuts on one page.
struct ForgeAlertsSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsList {
                    link(.notifications, title: "Alerts and reminders")
                    link(.siri)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .red)
        .settingsHeader("Alerts and shortcuts")
    }

    private func link(_ page: SettingsPage, title: LocalizedStringKey? = nil) -> some View {
        NavigationLink(value: MoreDestination.settingsPage(page)) {
            ForgeHubRowLabel(icon: SettingsIcon(page.icon, tint: page.forgeTint),
                             title: title.map { Text($0) } ?? Text(page.title),
                             subtitle: Text(page.subtitle))
        }
        .buttonStyle(.plain)
    }
}

/// Look and language: Appearance link with the colour profile, then Today cards, language and units.
struct ForgeLookSettingsView: View {
    @AppStorage(NoopVisualStyle.ForgeColorProfile.storageKey) private var profileRaw = NoopVisualStyle.ForgeColorProfile.colorful.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsList {
                    NavigationLink(value: SettingsPage.appearance) {
                        ForgeHubRowLabel(icon: SettingsIcon(SettingsPage.appearance.icon,
                                                            tint: SettingsPage.appearance.forgeTint),
                                         title: Text(SettingsPage.appearance.title),
                                         subtitle: Text(SettingsPage.appearance.subtitle),
                                         value: profileValue)
                    }
                    .buttonStyle(.plain)
                }
                SettingsView(embedded: [.todayCards, .language, .units])
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .cyan)
        .settingsHeader("Look and language")
    }

    private var profileValue: String {
        switch NoopVisualStyle.ForgeColorProfile.resolve(profileRaw) {
        case .colorful: return String(localized: "Colorful")
        case .stone: return String(localized: "Stone")
        case .slate: return String(localized: "Slate")
        case .sage: return String(localized: "Sage")
        case .ember: return String(localized: "Ember")
        }
    }
}

/// Data and scores: Calculations and Lab links, then backup and data connections.
struct ForgeDataSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsList {
                    link(.calculations)
                    link(.lab)
                }
                SettingsView(embedded: [.backup, .dataConnections])
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .teal)
        .settingsHeader("Data and scores")
    }

    private func link(_ page: SettingsPage) -> some View {
        NavigationLink(value: page) {
            ForgeHubRowLabel(icon: SettingsIcon(page.icon, tint: page.forgeTint),
                             title: Text(page.title),
                             subtitle: Text(page.subtitle))
        }
        .buttonStyle(.plain)
    }
}

/// Help and about: guides, diagnostics and about cards on one page.
struct ForgeHelpSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsView(embedded: [.guides, .diagnostics, .about])
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .blue)
        .settingsHeader("Help and about")
    }
}

/// How NOOP scores: the guide in words and the model working on this iPhone, as two tabs of one page.
/// Before, the guide was "How scores work" in Settings and the model "How Scoring Works" in More.
struct ForgeHowScoresView: View {
    let onClose: () -> Void
    @State private var part = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Part", selection: $part) {
                Text("Explained").tag(0)
                Text("Your model").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if part == 0 {
                ScoringGuideView(onClose: onClose)
            } else {
                IntelligenceView()
            }
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(Text("How NOOP scores"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
