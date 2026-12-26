#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// Pushes inside the redesign's Settings sheet that are not a `MoreDestination`.
enum ForgeSettingsRoute: Hashable {
    /// The full former More index (every screen, with search). No longer listed in Settings, where the one
    /// search covers every screen; kept as a route for deep links.
    case allFeatures
    /// How Charge, Effort and Rest are scored: the guide and the model, as one page.
    case scoringGuide
    /// The grouped Strap page and the Devices and data sources page.
    case strap
    case devicesSources
    /// How the watch app opens and how workouts run on it; listed only with a paired watch.
    case appleWatch
    /// Grouped Settings pages introduced to keep the Settings index short.
    case alerts
    case look
    case data
    case help
}

/// The redesign's Settings (opened from the profile photo): profile and strap first, then the existing
/// Settings pages grouped as in the prototype. Every row opens a page that already exists
/// (`MoreDestination.settingsPage`), so this is a new index, not new settings.
struct ForgeSettingsView<DeviceRow: View>: View {
    /// False when pushed from the "You" page: the back button leads there, so no close button beside it.
    var closes = true
    @ViewBuilder var deviceRow: () -> DeviceRow

    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachEnabled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.space5) {
                searchBar
                SettingsList {
                    NavigationLink(value: MoreDestination.settingsPage(.profile)) {
                        HStack(spacing: SettingsListMetrics.gap) {
                            ProfileAvatarView(imageData: profile.avatarImageData, size: SettingsListMetrics.tile,
                                              fallbackTint: ForgeColor.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? String(localized: "Your profile") : profile.name)
                                    .font(.system(.body, weight: .medium)).foregroundStyle(ForgeColor.text)
                                Text(SettingsPage.profile.subtitle)
                                    .font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(.footnote, weight: .semibold))
                                .foregroundStyle(ForgeColor.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    NavigationLink(value: ForgeSettingsRoute.strap) {
                        ForgeStrapRow()
                    }
                    .buttonStyle(.plain)
                }
                // Goals live on the "You" page since 2026-12-05; one home, not two.
                SettingsList {
                    pageRow(.training)
                    pageRow(.coach, value: coachEnabled ? String(localized: "On") : String(localized: "Off"))
                    hubRow(.alerts, icon: SettingsPage.notifications.icon, tint: SettingsPage.notifications.forgeTint,
                           title: "Alerts and shortcuts", subtitle: "Alerts, reminders and Siri")
                }
                SettingsList {
                    hubRow(.look, icon: SettingsPage.appearance.icon, tint: SettingsPage.appearance.forgeTint,
                           title: "Look and language", subtitle: "Theme, Today cards, language and units")
                    hubRow(.data, icon: SettingsPage.dataBackup.icon, tint: SettingsPage.dataBackup.forgeTint,
                           title: "Data and scores", subtitle: "Backup, Apple Health, storage and calculations")
                    hubRow(.help, icon: SettingsPage.help.icon, tint: SettingsPage.help.forgeTint,
                           title: "Help and about", subtitle: "Guides, diagnostics and version")
                }
            }
            .padding(.horizontal, NoopMetrics.screenPadding)
            .padding(.top, NoopMetrics.space2)
            .padding(.bottom, NoopMetrics.space6)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .settingsHeader("Settings", close: closes ? { dismiss() } : nil)
    }

    /// Settings search, in the reading order before the categories.
    private var searchBar: some View {
        NavigationLink(value: ForgeRoute.search) {
            HStack(spacing: NoopMetrics.space2) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                Text("Search").lineLimit(1)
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

    /// A page's row: its name and, in grey under it, what the page holds (`SettingsPage.subtitle`, the same
    /// line the Settings search shows, so the two never describe a page differently).
    private func pageRow(_ page: SettingsPage, title: LocalizedStringKey? = nil, value: String? = nil) -> some View {
        NavigationLink(value: MoreDestination.settingsPage(page)) {
            ForgeHubRowLabel(icon: SettingsIcon(page.icon, tint: page.forgeTint),
                             title: title.map { Text($0) } ?? Text(page.title),
                             subtitle: Text(page.subtitle), value: value)
        }
        .buttonStyle(.plain)
    }

    private func hubRow(_ route: ForgeSettingsRoute, icon: String, tint: Color,
                        title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        NavigationLink(value: route) {
            ForgeHubRowLabel(icon: SettingsIcon(icon, tint: tint),
                             title: Text(title),
                             subtitle: Text(subtitle))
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

/// The strap's row at the head of the index with its state under the name. Its own view, so the strap's
/// ticks redraw only this row. The state is the one strap battery status (`StrapBatteryStatusReader`)
/// the battery page and the strap settings show, so this row cannot claim a level they do not.
private struct ForgeStrapRow: View {
    var body: some View {
        StrapBatteryStatusReader { status, _ in
            row(status)
        }
    }

    private func row(_ status: StrapBatteryStatus) -> some View {
        let fraction = status.strapIsActive ? status.percent.map { CGFloat($0 / 100) } : nil
        return HStack(spacing: SettingsListMetrics.gap) {
            ZStack {
                Circle().strokeBorder(ForgeColor.fill, lineWidth: NoopMetrics.space1)
                if let fraction {
                    // Full colour for a level from the live link; a level from an earlier link is drawn
                    // quieter, so the ring never looks like a current reading it is not.
                    Circle().trim(from: 0, to: fraction)
                        .stroke(ForgeColor.charge.opacity(status.isLive ? 1 : 0.4),
                                style: StrokeStyle(lineWidth: NoopMetrics.space1, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(NoopMetrics.spaceHalf)
                }
            }
            .frame(width: SettingsListMetrics.tile, height: SettingsListMetrics.tile)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Strap").font(.system(.body, weight: .medium)).foregroundStyle(ForgeColor.text)
                Text(StrapBatteryCopy.summary(status)).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(ForgeColor.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}
#endif
