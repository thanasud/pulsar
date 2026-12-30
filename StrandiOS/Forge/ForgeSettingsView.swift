#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandAnalytics

/// The pages of Settings, once: the index draws its rows from it and the search lists the same names, so a page
/// cannot be called one thing in one place and another in the next.
enum ForgeSettingsPage: String, CaseIterable, Identifiable, Hashable, Codable {
    case profile, strap
    case notifications, coach, siri, look
    case training, nutrition, sleep
    case data, scores, help
    /// Behind "Strap and devices", listed only with a paired watch.
    case appleWatch
    /// Behind "How scores are worked out": the model on this iPhone and the guide in words.
    case scoringModel

    var id: String { rawValue }

    /// The index, in its groups.
    static let groups: [[Self]] = [[.profile, .strap], [.notifications, .coach, .siri, .look],
                                   [.training, .nutrition, .sleep], [.data, .scores, .help]]

    var title: String {
        switch self {
        case .profile: return String(localized: "Profile")
        case .strap: return String(localized: "Strap and devices")
        case .notifications: return String(localized: "Notifications")
        case .coach: return String(localized: "Coach settings")
        case .siri: return AppPages.title(.siri)
        case .look: return String(localized: "Look and language")
        case .training: return AppPages.title(.trainingSettings)
        case .nutrition: return AppPages.title(.foodData)
        case .sleep: return String(localized: "Sleep settings")
        case .data: return String(localized: "Data and backup")
        case .scores: return String(localized: "How scores are worked out")
        case .help: return String(localized: "Help and about")
        case .appleWatch: return String(localized: "Apple Watch")
        case .scoringModel: return AppPages.title(.scoringModel)
        }
    }

    var subtitle: String {
        switch self {
        case .profile: return String(localized: "Age, height, heart rate zones")
        case .strap: return String(localized: "Connection, battery, watch and other devices")
        case .notifications: return String(localized: "What may buzz you, and when")
        case .coach: return String(localized: "Name, model and tone")
        case .siri: return String(localized: "Log by voice")
        case .look: return String(localized: "Colours, units, text")
        case .training: return String(localized: "Sets, rest timers and weights")
        case .nutrition: return String(localized: "Targets, food sources, reminders")
        case .sleep: return String(localized: "Sleep need and naps")
        case .data: return String(localized: "Apple Health, backup, export, delete")
        case .scores: return String(localized: "Recovery, strain and sleep")
        case .help: return String(localized: "Guides, reporting a problem and version")
        case .appleWatch: return String(localized: "Start page, zones, splits, animations")
        case .scoringModel: return String(localized: "What your scores are made of")
        }
    }

    var symbol: String {
        switch self {
        case .profile: return "person.crop.circle"
        case .strap: return "sensor.tag.radiowaves.forward"
        case .notifications: return "bell.badge.fill"
        case .coach: return "sparkles"
        case .siri: return "mic.fill"
        case .look: return "circle.lefthalf.filled"
        case .training: return "dumbbell.fill"
        case .nutrition: return "fork.knife"
        case .sleep: return "moon.zzz.fill"
        case .data: return "externaldrive.fill"
        case .scores: return "function"
        case .help: return "questionmark.circle.fill"
        case .appleWatch: return "applewatch"
        case .scoringModel: return "brain.head.profile"
        }
    }

    /// No colour stands twice in the index.
    var icon: SettingsIcon {
        switch self {
        case .profile: return SettingsIcon(symbol, topic: .body)
        case .strap, .appleWatch: return SettingsIcon(symbol, topic: .device)
        case .notifications: return SettingsIcon(symbol, hue: .red)
        case .coach, .scoringModel: return SettingsIcon(symbol, topic: .coach)
        case .siri: return SettingsIcon(symbol, hue: .pink)
        case .look: return SettingsIcon(symbol, hue: .cyan)
        case .training: return SettingsIcon(symbol, topic: .training)
        case .nutrition: return SettingsIcon(symbol, topic: .food)
        case .sleep: return SettingsIcon(symbol, topic: .sleep)
        case .data: return SettingsIcon(symbol, topic: .water)
        case .scores: return SettingsIcon(symbol, hue: .mint)
        case .help: return SettingsIcon(symbol, topic: .journal)
        }
    }

    /// The words the search finds the page by, old names among them. The settings inside a page have their own
    /// entries (`SettingsSearchCatalog`).
    var keywords: [String] {
        switch self {
        case .profile: return ["you", "profile and settings", "name", "photo"]
        case .strap: return AppPages.keywords(.strap) + AppPages.keywords(.powerSaving) + ["strap", "power saving", "devices"]
        case .notifications: return ["alerts", "reminders", "quiet hours"]
        case .coach: return ["AI Coach", "API key", "tone"]
        case .siri: return AppPages.keywords(.siri)
        case .look: return ["appearance", "theme", "language", "units", "Today cards"]
        case .training: return AppPages.keywords(.trainingSettings)
        case .nutrition: return AppPages.keywords(.foodData)
        case .sleep: return ["sleep need", "nap check", "naps", "bedtime"]
        case .data: return ["your data", "data and scores", "storage", "import", "export", "delete", "steps"]
        case .scores: return ["calculations", "lab", "how Rhova scores", "data and scores"]
        case .help: return ["guides", "diagnostics", "version", "what's new", "where things moved"]
        case .appleWatch: return ["watch"]
        case .scoringModel: return AppPages.keywords(.scoringModel)
        }
    }

    /// Pages of the shared table that are one of these, so the search names each once.
    static let standsFor: Set<AppPages.ID> = [.strap, .powerSaving, .siri, .trainingSettings, .foodData, .scoringModel]

    @ViewBuilder var destination: some View {
        switch self {
        case .profile: SettingsPageDestination(page: .profile)
        case .strap: ForgeStrapSettingsView()
        case .notifications: SettingsPageDestination(page: .notifications)
        case .coach: SettingsPageDestination(page: .coach)
        case .siri: SettingsPageDestination(page: .siri)
        case .look: ForgeLookSettingsView()
        case .training: SettingsPageDestination(page: .training)
        case .nutrition: FoodDataSettingsView(pushed: true)
        case .sleep: ForgeSleepSettingsView()
        case .data: ForgeDataSettingsView()
        case .scores: ForgeScoresSettingsView()
        case .help: ForgeHelpSettingsView()
        case .appleWatch: ForgeWatchSettingsView()
        case .scoringModel: ForgeHowScoresView()
        }
    }
}

extension SettingsPage {
    /// The iPhone's page that holds this one's settings since the menus were put together (13.8.0).
    var target: ForgeSearchView.Target {
        switch self {
        case .profile: return .forge(.settings(.profile))
        case .strap, .batteryRecording: return .forge(.settings(.strap))
        case .training: return .forge(.settings(.training))
        case .notifications: return .forge(.settings(.notifications))
        case .coach: return .forge(.settings(.coach))
        case .siri: return .forge(.settings(.siri))
        case .todayTrends, .languageUnits: return .forge(.settings(.look))
        case .dataBackup: return .forge(.settings(.data))
        case .help, .about: return .forge(.settings(.help))
        case .goals, .strapActions, .appearance, .calculations, .lab: return .more(.settingsPage(self))
        }
    }
}

/// Settings, behind the gear of every tab: one level, twelve rows, each named by what is on its page. The journal,
/// goals and achievements that stood here ("You") are on Today and on Goals.
struct ForgeSettingsView: View {
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachEnabled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.space5) {
                searchBar
                ForEach(ForgeSettingsPage.groups, id: \.self) { group in
                    SettingsList {
                        ForEach(group) { page in
                            NavigationLink(value: ForgeRoute.settings(page)) { label(page) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, NoopMetrics.screenPadding)
            .padding(.top, NoopMetrics.space2)
            .padding(.bottom, NoopMetrics.space6)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .settingsHeader("Settings", close: { dismiss() })
    }

    @ViewBuilder private func label(_ page: ForgeSettingsPage) -> some View {
        switch page {
        case .profile:
            HStack(spacing: SettingsListMetrics.gap) {
                ProfileAvatarView(imageData: profile.avatarImageData, size: SettingsListMetrics.tile,
                                  fallbackTint: ForgeColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: page.title).font(.system(.body)).foregroundStyle(ForgeColor.text)
                    Text(verbatim: page.subtitle).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        case .strap: ForgeStrapRow()
        case .coach: row(page, value: coachEnabled ? String(localized: "On") : String(localized: "Off"))
        default: row(page)
        }
    }

    private func row(_ page: ForgeSettingsPage, value: String? = nil) -> some View {
        ForgeHubRowLabel(icon: page.icon, title: Text(verbatim: page.title), subtitle: Text(verbatim: page.subtitle),
                         value: value)
    }

    private var searchBar: some View {
        NavigationLink(value: ForgeRoute.search) {
            HStack(spacing: NoopMetrics.space2) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                Text("Search every page and setting").lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(.body))
            .foregroundStyle(ForgeColor.secondary)
            .padding(.horizontal, NoopMetrics.space4)
            .frame(minHeight: NoopMetrics.controlHeight)
            .background(ForgeColor.card, in: RoundedRectangle(cornerRadius: ForgeRadius.inner))
            .overlay {
                RoundedRectangle(cornerRadius: ForgeRadius.inner)
                    .strokeBorder(ForgeColor.separator)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A row of the index: the page's icon and name, and in grey under the name what the page holds. Also used
/// by the grouped pages (`ForgeSettingsHubs`), so a link row reads the same wherever it sits.
struct ForgeHubRowLabel: View {
    let icon: SettingsIcon
    let title: Text
    let subtitle: Text
    var value: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: SettingsListMetrics.gap) {
                SettingsTile(icon: icon)
                VStack(alignment: .leading, spacing: 2) {
                    title
                        .font(.system(.body))
                        .foregroundStyle(ForgeColor.text)
                        .multilineTextAlignment(.leading)
                    subtitle
                        .font(.system(.subheadline))
                        .foregroundStyle(ForgeColor.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: SettingsListMetrics.rowHeight - 16)
        .contentShape(Rectangle())
    }
}

/// The strap's row with its state under the name. Its own view, so the strap's ticks redraw only this row. The state is
/// the one strap battery status (`StrapBatteryStatusReader`) the battery page and the strap settings show, so this row
/// cannot claim a level they do not. A watch as the source has no strap state to tell.
private struct ForgeStrapRow: View {
    @EnvironmentObject private var repo: Repository

    var body: some View {
        if repo.activeDeviceIsAppleWatch {
            label(Text(verbatim: ForgeSettingsPage.strap.subtitle))
        } else {
            StrapBatteryStatusReader { status, _ in label(Text(StrapBatteryCopy.summary(status))) }
        }
    }

    private func label(_ state: Text) -> some View {
        ForgeHubRowLabel(icon: ForgeSettingsPage.strap.icon, title: Text(verbatim: ForgeSettingsPage.strap.title), subtitle: state)
    }
}
#endif
