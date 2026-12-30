#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore

// The redesign's grouped Settings pages (navigation proposal, 2026-11): one entry where there used to be
// several. Each row opens the page that already holds those controls, so no setting moves or disappears;
// only the index gets shorter.

/// Strap and devices: syncing the strap's history, its battery, the connection, recording, what it does on a double-tap,
/// the other devices and heart-rate sharing. With a watch as the source the strap's own parts are left out.
struct ForgeStrapSettingsView: View {
    @EnvironmentObject private var watch: WatchSessionBridge

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StrapOnly { SyncStatusSection() }
                SettingsList {
                    StrapOnly {
                        NavigationLink(value: TabRoute.battery) {
                            ForgeHubRowLabel(icon: SettingsIcon("battery.75percent", topic: .food), title: Text("Battery"),
                                             subtitle: Text("Level, time left and charging"))
                        }
                        .buttonStyle(.plain)
                        link(.settingsPage(.strapActions), SettingsPage.strapActions.menuIcon, Text(verbatim: AppPages.title(.automations)),
                             subtitle: Text(SettingsPage.strapActions.subtitle))
                    }
                    link(.devices, SettingsIcon("sensor.tag.radiowaves.forward", topic: .device), Text(verbatim: AppPages.title(.devices)),
                         subtitle: Text("Strap, chest strap, ring, Apple Watch"))
                    if watch.hasPairedWatch {
                        NavigationLink(value: ForgeRoute.settings(.appleWatch)) {
                            ForgeHubRowLabel(icon: SettingsIcon("applewatch", hue: .indigo),
                                             title: Text(verbatim: ForgeSettingsPage.appleWatch.title),
                                             subtitle: Text(verbatim: ForgeSettingsPage.appleWatch.subtitle))
                        }
                        .buttonStyle(.plain)
                    }
                }
                StrapOnly {
                    SettingsView(embedded: [.strap])
                    PowerSavingView(embedded: true)
                    SettingsView(embedded: [.heartRateSharing])
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .blue)
        .settingsHeader("Strap and devices")
    }

    private func link(_ destination: MoreDestination, _ icon: SettingsIcon, _ title: Text, subtitle: Text) -> some View {
        NavigationLink(value: destination) {
            ForgeHubRowLabel(icon: icon, title: title, subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }
}

/// Data and backup: what feeds Rhova and where the steps come from, the backup, and the wearer's data to export or delete.
struct ForgeDataSettingsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(StepsSource.defaultsKey) private var stepsSourceRaw = StepsSource.automatic.rawValue
    @AppStorage(HealthWearableSourceSettings.preferredKey) private var wearableRaw = HealthWearableSource.automatic
    @EnvironmentObject private var health: HealthKitBridge
    @UnobservedAppModel private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsView(embedded: [.dataConnections])
                SettingsList {
                    NavigationLink(value: MoreDestination.intervalsICU) {
                        ForgeHubRowLabel(icon: SettingsIcon("figure.run", topic: .training), title: Text(verbatim: AppPages.title(.intervalsICU)),
                                         subtitle: Text("Workouts and wellness, both ways"))
                    }
                    .buttonStyle(.plain)
                }
                SettingsView(embedded: [.backup])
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
        .settingsHeader("Data and backup")
    }

    /// Which wearable NOOP reads from Apple Health in place of a strap (`HealthWearableSource`): automatic or one
    /// the last sync found. Shown only when more than one wrote to Health. A pick reads that wearable's history
    /// again. The Android twin is `WearableFromCard`.
    @ViewBuilder private var wearablePicker: some View {
        let found = HealthWearableSourceSettings.candidates().filter { $0.kind != .phone }
        if found.count > 1 {
            SettingsListGroup(title: "Wearable",
                              info: Text("Rhova reads one wearable from Apple Health so two never mix. Automatic keeps the one that measured the most nights. A change reads that wearable's history again.")) {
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

/// How scores are worked out: the model and its guide, the calculation's own settings, where each value came from and
/// the Lab.
struct ForgeScoresSettingsView: View {
    var body: some View {
        ScrollView {
            SettingsList {
                NavigationLink(value: ForgeRoute.settings(.scoringModel)) {
                    ForgeHubRowLabel(icon: ForgeSettingsPage.scoringModel.icon, title: Text(verbatim: ForgeSettingsPage.scoringModel.title),
                                     subtitle: Text(verbatim: ForgeSettingsPage.scoringModel.subtitle))
                }
                .buttonStyle(.plain)
                link(.calculations)
                NavigationLink(value: MoreDestination.fusedRecord) {
                    ForgeHubRowLabel(icon: SettingsIcon("square.stack.3d.up.fill", topic: .device), title: Text(verbatim: AppPages.title(.valuesBySource)),
                                     subtitle: Text("Which device or import each value came from"))
                }
                .buttonStyle(.plain)
                link(.lab)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .environment(\.settingsTint, .mint)
        .settingsHeader("How scores are worked out")
    }

    private func link(_ page: SettingsPage) -> some View {
        NavigationLink(value: MoreDestination.settingsPage(page)) {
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

/// How the scores are made: the model working on this iPhone and the guide in words, as two tabs of one page.
struct ForgeHowScoresView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var part = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Part", selection: $part) {
                Text("Your model").tag(0)
                Text("Explained").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if part == 0 {
                IntelligenceView()
            } else {
                ScoringGuideView(onClose: { dismiss() }, showsHeader: false)
            }
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(Text("Your scoring model"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
