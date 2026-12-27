#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore

// The redesign's grouped Settings pages (navigation proposal, 2026-11): one entry where there used to be
// several. Each row opens the page that already holds those controls, so no setting moves or disappears;
// only the index gets shorter.

/// Strap: the one entry for the strap (navigation round 2026-12-17): syncing its history, the connection,
/// recording and battery, what it does on a double-tap, the devices and heart-rate sharing. Before, these were
/// four rows in Settings, and "Sync now" stood only on the Health Monitor.
struct ForgeStrapSettingsView<DeviceRow: View>: View {
    @ViewBuilder var deviceRow: () -> DeviceRow
    @EnvironmentObject private var watch: WatchSessionBridge

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SyncStatusSection()
                SettingsView(embedded: [.strap])
                PowerSavingView(embedded: true)
                SettingsList {
                    link(.settingsPage(.strapActions), SettingsPage.strapActions.menuIcon, "Strap Actions",
                         subtitle: Text(SettingsPage.strapActions.subtitle))
<<<<<<< HEAD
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
=======
                    link(.devices, SettingsIcon("sensor.tag.radiowaves.forward", topic: .device), "Devices",
                         subtitle: Text("Strap, chest strap, ring, Apple Watch"))
>>>>>>> v13.2.0-dx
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

    private func link(_ destination: MoreDestination, _ icon: SettingsIcon, _ title: LocalizedStringKey,
                      subtitle: Text) -> some View {
        NavigationLink(value: destination) {
            ForgeHubRowLabel(icon: icon, title: Text(title), subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }
}

/// Data sources: the imports and readers that feed NOOP and where the steps come from. The devices themselves are
/// under Strap.
struct ForgeDevicesSourcesView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(StepsSource.defaultsKey) private var stepsSourceRaw = StepsSource.automatic.rawValue
    @AppStorage(HealthWearableSourceSettings.preferredKey) private var wearableRaw = HealthWearableSource.automatic
    @EnvironmentObject private var health: HealthKitBridge
    @UnobservedAppModel private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
<<<<<<< HEAD
                SettingsList {
                    link(.devices, "sensor.tag.radiowaves.forward.fill", .blue, Text("Devices"))
                }
                SettingsListGroup(title: "Bring in history") {
                    link(.dataSources, "square.and.arrow.down.fill", .indigo, Text("Imports"))
                    link(.appleHealth, "heart.fill", .red, Text(verbatim: "Apple Health"))
                    link(.fusedRecord, "square.stack.3d.up.fill", .purple, Text("Values by source"))
=======
                // Devices are one tap from Strap, their one home (navigation round 2026-12-17).
                SettingsListGroup(title: "Bring in history") {
                    // Apple Health holds the water topic here, so the imports take indigo.
                    link(.dataSources, SettingsIcon("square.and.arrow.down.fill", hue: .indigo), Text("Imports"))
                    link(.appleHealth, SettingsIcon("heart.fill", topic: .water), Text(verbatim: "Apple Health"))
                    link(.miBand, SettingsIcon("figure.walk.motion", topic: .device), Text(verbatim: "Mi Band"))
                    link(.fusedRecord, SettingsIcon("square.stack.3d.up.fill", topic: .coach), Text("Values by source"))
>>>>>>> v13.2.0-dx
                }
                wearablePicker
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

    private func link(_ destination: MoreDestination, _ icon: SettingsIcon, _ title: Text,
                      info: Text? = nil) -> some View {
        NavigationLink(value: destination) {
            SettingsLinkLabel(icon: icon, title: title, info: info)
        }
        .buttonStyle(.plain)
    }

    /// Which wearable NOOP reads from Apple Health in place of a strap (`HealthWearableSource`): automatic or one
    /// the last sync found. Shown only when more than one wrote to Health. A pick reads that wearable's history
    /// again. The Android twin is `WearableFromCard`.
    @ViewBuilder private var wearablePicker: some View {
        let found = HealthWearableSourceSettings.candidates().filter { $0.kind != .phone }
        if found.count > 1 {
            SettingsListGroup(title: "Wearable",
                              info: Text("NOOP reads one wearable from Apple Health so two never mix. Automatic keeps the one that measured the most nights. A change reads that wearable's history again.")) {
                Picker(selection: $wearableRaw) {
                    Text("Automatic").tag(HealthWearableSource.automatic)
                    ForEach(found, id: \.key) { source in Text(verbatim: source.name).tag(source.key) }
                } label: {
                    Text("Wearable")
                }
                .pickerStyle(.menu)
                .padding(.vertical, NoopMetrics.space1)
            }
            .onChange(of: wearableRaw) { _, _ in
                Task {
                    await HealthSyncRefreshCoordinator.run(
                        sync: { await health.sync() },
                        refresh: { await model.refreshAfterAppleHealthSync(authorized: health.auth == .authorized) })
                }
            }
        }
    }

    /// The steps choices on offer. No strap, no strap count: that choice is left out while the Apple Watch is the
    /// active device.
    private var stepsSourceOptions: [(value: String, label: Text)] {
        var options: [(value: String, label: Text)] = [(StepsSource.automatic.rawValue, Text("Automatic"))]
        if !repo.activeDeviceIsAppleWatch { options.append((StepsSource.strap.rawValue, Text("Strap"))) }
        options.append((StepsSource.phone.rawValue, Text(verbatim: "Apple Health")))
        return options
    }

    /// Where the daily steps come from (`StepsSource`), read by the one steps resolver. A new choice rebuilds the
    /// AgeLess weeks, the only stored values that read steps, and refreshes the screens.
    private var stepsSourcePicker: some View {
        SettingsListGroup(title: "Steps from",
                          info: repo.activeDeviceIsAppleWatch ? Text("Automatic takes the count Apple Health holds.")
                                                              : Text("Automatic takes the strap's count first, then the phone's.")) {
            SettingsSegments(options: stepsSourceOptions, selection: $stepsSourceRaw)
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
