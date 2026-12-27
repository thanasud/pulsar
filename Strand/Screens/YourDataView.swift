import SwiftUI
import StrandDesign
import StrandCore

/// "Your data" (Settings › Data & backup): what the strap records and why, where it is kept, every way
/// anything can leave the device with its current state and a way to its setting, and what NOOP does not
/// do. Reads only stored preferences, never the database, so it opens at once. The states come from one
/// resolver in the core (`DataExits`), so this page and Android cannot describe the same setting twice
/// in two ways.
///
/// Analysis migration required: no. A page that presents settings; no derived value changes.
struct YourDataView: View {
    @EnvironmentObject private var coach: AICoachEngine
    #if os(iOS)
    @EnvironmentObject private var health: HealthKitBridge
    #endif
    @AppStorage(CoachDataAccessMode.expertChosenKey) private var expertAccessChosen = false
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    @EnvironmentObject private var repo: Repository
    /// The one switch kept in the database, where both phones and a backup find it.
    @State private var weatherOn = false

    var body: some View {
        ScreenScaffold(title: "Your data",
                       subtitle: "What NOOP records, where it is kept and every way it can leave.") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                recordsGroup
                whereGroup
                exitsGroup
                // A sideloaded build near the end of its signing: back up before installing it again (package E).
                ReinstallReminderLine()
                keepGroup
                notGroup
            }
        }
        .pagePicture("hand.raised.fill", accent: "lock.fill", tint: .teal)
        .onAppear { Task { await readWeather() } }
    }

    private func readWeather() async {
        guard let store = await repo.storeHandle() else { return }
        weatherOn = await RaceWeatherKeeper.consent(store) == true
    }

    // MARK: - What is recorded

    private var recordsGroup: some View {
        SettingsListGroup(title: "What the strap records") {
            fact("heart.fill", Text("Heart rate"),
                 Text("For Effort, your heart rate zones and your resting heart rate."))
            fact("waveform.path.ecg", Text("Time between beats"),
                 Text("How much it varies tells how rested you are. Charge and sleep stages rest on it."))
            fact("figure.walk", Text("Movement"),
                 Text("For sleep and wake times, steps and workouts."))
            fact("thermometer.medium", Text("Skin temperature"),
                 Text("For changes in your temperature at night."))
            fact("drop.fill", Text("Blood oxygen"),
                 Text("Read at night. It is shown, never used in a score."))
            fact("square.and.pencil", Text("What you log"),
                 Text("Journal, food, weight, workouts and health records, for your goals and what goes with your scores."))
        }
    }

    // MARK: - Where it lives

    private var whereGroup: some View {
        SettingsListGroup(title: "Where it is kept") {
            fact("iphone", Text("On \(Platform.deviceNounPhrase)"),
                 Text("Everything is stored in NOOP's own database on this device."))
            fact("server.rack", Text("No NOOP server"),
                 Text("There is none. Nothing is uploaded to NOOP, because there is nowhere to upload it."))
            fact("externaldrive.fill", Text("Deleting NOOP deletes it"),
                 Text("Keep a backup if you want your history to outlast the app."))
        }
    }

    // MARK: - Ways out

    private var inputs: DataExitInputs {
        var given = DataExitInputs(
            coachEnabled: coachFeatureEnabled,
            coachConnected: coach.isConfigured,
            coachRunsOnSchedule: CoachBriefScheduler.isEnabled || CoachCheckIn.isEnabled,
            backupFolderChosen: FolderBackup.folderLabel() != nil,
            autoBackup: FolderBackup.autoEnabled,
            hevyConnected: HevyCredentials.isConnected,
            hevyAutoSync: HevySyncState.isEnabled,
<<<<<<< HEAD
            projectSharing: false,
            updateCheck: UpdateWatch.isEnabled)
=======
            projectSharing: ProjectSharing.standard.isOn,
            updateCheck: UpdateWatch.isEnabled,
            weather: weatherOn)
>>>>>>> v13.2.0-dx
        #if os(iOS)
        given.healthWriteBack = health.auth == .authorized
        given.shortcutsExport = UserDefaults.standard.bool(forKey: ShortcutHealthExport.enabledKey)
        #endif
        return given
    }

    private var exitsGroup: some View {
        // Nothing goes to a project from Pulsar; the shared core still lists that way out.
        let routes = DataExits.all(inputs).filter { $0.exit != .projectSharing }
        return SettingsListGroup(title: "Every way data can leave",
                                 note: Text("Each one is a choice you made. Nothing here is on because of an account, because there is none.")) {
            ForEach(routes, id: \.exit) { route in
                exitRow(route.exit, route.state)
            }
        }
    }

    /// Each route opens its own setting. Destination links rather than values: this page is itself pushed
    /// by a destination link (the Data & backup row), and a value appended above such a page can drop it.
    @ViewBuilder
    private func exitRow(_ exit: DataExit, _ state: DataExitState) -> some View {
        let label = exitLabel(exit, state)
        switch exit {
        case .coach: link(label) { SettingsPageDestination(page: .coach, belowDeclaringScreen: true) }
        case .backupFolder: link(label) { BackupSyncView() }
        case .healthWriteBack: link(label) { AppleHealthView() }
        case .shortcutsExport:
            #if os(iOS)
            link(label) { ShortcutExportSettingsView() }
            #else
            label
            #endif
        case .hevy: link(label) { DataSourcesView() }
        case .updateCheck: link(label) { SettingsPageDestination(page: .about, belowDeclaringScreen: true) }
<<<<<<< HEAD
        // The exports by hand sit on the page this one was opened from.
        case .manualExport, .projectSharing: label
=======
        case .weather:
            #if os(iOS)
            link(label) { WeatherSettingsView() }
            #else
            label
            #endif
        // The readable export of everything; the backup file itself sits on the Backup page.
        case .manualExport: link(label) { ExportEverythingView() }
>>>>>>> v13.2.0-dx
        }
    }

    private func link<Destination: View>(_ label: YourDataExitLabel,
                                         @ViewBuilder _ destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) { label.chevron() }
            .buttonStyle(.plain)
    }

    /// Most ways out are the water topic (data that moves), so each takes its own hue here: no colour twice on
    /// the page.
    private func exitLabel(_ exit: DataExit, _ state: DataExitState) -> YourDataExitLabel {
        switch exit {
        case .coach:
            return YourDataExitLabel(symbol: "sparkles", title: Text("AI coach"), detail: coachDetail, state: state)
        case .backupFolder:
            return YourDataExitLabel(symbol: "folder.fill", hue: .cyan, title: Text("Backup folder"),
                                     detail: Text("A full backup to the folder you chose. If that folder syncs to a cloud, the file goes there too."),
                                     state: state)
        case .healthWriteBack:
            return YourDataExitLabel(symbol: "heart.text.square.fill", topic: .water, title: Text("Apple Health"),
                                     detail: Text("Your strap's sleep, heart rate and workouts are written into Health on this device. Health may sync them to your iCloud if you allowed that there."),
                                     state: state)
        case .shortcutsExport:
            return YourDataExitLabel(symbol: "square.and.arrow.up.fill", hue: .indigo, title: Text("Shortcuts export"),
                                     detail: Text("A file a Shortcut reads to bring your strap data into Apple Health."),
                                     state: state)
        case .hevy:
            return YourDataExitLabel(symbol: "dumbbell.fill", topic: .training, title: Text("Hevy"),
                                     detail: Text("Your lifting log is fetched from Hevy with your own key."),
                                     state: state)
        case .projectSharing:
            return YourDataExitLabel(symbol: "hand.thumbsup.fill", hue: .yellow, title: Text("Taking part in the project"),
                                     detail: Text("Thumbs, wishes, problem reports and motion recordings, each only when you send it."),
                                     state: state)
        case .updateCheck:
            return YourDataExitLabel(symbol: "arrow.down.circle.fill", hue: .mint, title: Text("Update check"),
                                     detail: Text("Once a day NOOP reads the newest version number. Nothing about you is sent."),
                                     state: state)
        case .weather:
            return YourDataExitLabel(symbol: "cloud.sun.fill", hue: .blue, title: Text("Weather"),
                                     detail: Text("A place rounded to about 10 km and dates go to Open-Meteo. Nothing about you is sent."),
                                     state: state)
        case .manualExport:
            return YourDataExitLabel(symbol: "square.and.arrow.up", hue: .green, title: Text("Export and CSV"),
                                     detail: Text("A file you save or share yourself, from Data & backup."),
                                     state: state)
        }
    }

    /// The coach's line names how much it may read, from the same access level the coach settings write.
    private var coachDetail: Text {
        guard coach.dataConsent else {
            return Text("Only with your own key. Health data is not shared; it reads only the question you type.")
        }
        let level: Text
        switch CoachDataAccessMode.shown(for: coach.toolConsent.enabled, expertChosen: expertAccessChosen) {
        case .essentials: level = Text("Essentials")
        case .personal: level = Text("Personal")
        case .deepInsights: level = Text("Deep insights")
        case .expert: level = Text("Expert")
        }
        return Text("Only with your own key, and only what you allow. Privacy level: \(level).")
    }

    // MARK: - Take it with you, or start over

    /// The two things a person may want to do with all of it at once: take it along as readable files, or
    /// remove it from this device (package E, decision 4 of 2026-12-17).
    private var keepGroup: some View {
        SettingsListGroup(title: "All of it at once") {
            NavigationLink(destination: ExportEverythingView()) {
                // Water by topic, which Apple Health holds on this page; brown is free.
                SettingsLinkLabel(icon: SettingsIcon("doc.zipper", hue: .brown), title: Text("Export everything"),
                                  info: Text("Every kind of record as a file you can open, in one ZIP."))
            }
            .buttonStyle(.plain)
            #if os(iOS)
            NavigationLink(destination: DeleteEverythingView()) {
                SettingsLinkLabel(icon: SettingsIcon("trash"),
                                  title: Text("Delete everything on \(Platform.deviceNounPhrase)")
                                      .foregroundColor(StrandPalette.statusCritical),
                                  info: Text("Strap data, logs, coach and settings. NOOP starts again with setup."))
            }
            .buttonStyle(.plain)
            #endif
        }
    }

    // MARK: - What NOOP does not do

    private var notGroup: some View {
        SettingsListGroup(title: "What NOOP does not do") {
            fact("person.crop.circle.badge.xmark", Text("No account"),
                 Text("No sign-in, no email, no profile anywhere but here."))
            fact("person.2.slash", Text("No comparison with others"),
                 Text("No rankings and no feeds. Your numbers are measured against your own."))
            fact("stethoscope", Text("No diagnosis"),
                 Text("NOOP describes your numbers. It does not judge them medically."))
            fact("eye.slash.fill", Text("No ads and no tracking"),
                 Text("No analytics and no crash reports that call home."))
        }
    }

    // MARK: - Rows

    private func fact(_ symbol: String, _ title: Text, _ detail: Text) -> some View {
        HStack(alignment: .top, spacing: SettingsListMetrics.gap) {
            SettingsTile(icon: SettingsIcon(symbol))
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.system(.body))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                detail
                    .settingsCaption()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One way out: its tile, name and one plain sentence, and its state at the end.
private struct YourDataExitLabel: View {
    let symbol: String
    /// The symbol's topic, or a free hue where its topic's colour is already on the page (`SettingsIcon`).
    var topic: MenuTopic? = nil
    var hue: AppleInspiredColorRole? = nil
    let title: Text
    let detail: Text
    let state: DataExitState
    var showsChevron = false

    var body: some View {
        HStack(alignment: .center, spacing: SettingsListMetrics.gap) {
            SettingsTile(icon: SettingsIcon(symbol, topic: topic, hue: hue))
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.system(.body))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                detail
                    .settingsCaption()
            }
            Spacer(minLength: NoopMetrics.space2)
            stateText
                .font(StrandFont.footnote.weight(.semibold))
                .foregroundStyle(stateColor)
                .multilineTextAlignment(.trailing)
                .fixedSize()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var stateText: Text {
        switch state {
        case .off: return Text("Off")
        case .whenYouAct: return Text("When you act")
        case .automatic: return Text("On")
        }
    }

    private var stateColor: Color {
        switch state {
        case .off: return StrandPalette.textTertiary
        case .whenYouAct: return StrandPalette.textSecondary
        case .automatic: return StrandPalette.statusPositive
        }
    }

    func chevron() -> YourDataExitLabel {
        var copy = self
        copy.showsChevron = true
        return copy
    }
}
