import SwiftUI
import StrandDesign

/// The new design's head of a Settings page, as iOS Settings opens its own pages: the page's symbol on a
/// coloured tile, centred, with one plain line on what the page is for. The tile carries the same colour
/// as the page's row in the Settings index, so the row and the page it opens read as one thing.
struct SettingsPageBanner: View {
    let page: SettingsPage

    var body: some View {
        // On the iPhone the page's picture sits beside its title (`.settingsPagePicture`), so the head takes
        // no room of its own and the first setting starts right under the title.
        #if os(macOS)
        SettingsSymbolBanner(symbol: page.icon, tint: page.forgeTint, text: Text(page.subtitle))
        #else
        EmptyView()
        #endif
    }
}

/// The same head for a page below a Settings page (Test Centre, Data sources): the symbol and colour are
/// handed in because such a page has no row of its own in the Settings index.
struct SettingsSymbolBanner: View {
    let symbol: String
    let tint: Color
    let text: Text

    var body: some View {
        VStack(spacing: NoopMetrics.space3) {
            // The menu rows' tile, grown for a page head.
            MenuSymbolTile(symbol: symbol, tint: tint, size: 60, followsColourSwitch: false)
            text
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, NoopMetrics.space4)
        .padding(.bottom, NoopMetrics.space2)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The page's colour for its row tiles, and its name beside the back button (new design only).
    @ViewBuilder
    func settingsPageStyle(_ page: SettingsPage) -> some View {
        if NoopVisualStyle.skin == .forge {
            environment(\.settingsTint, page.forgeTint)
                .environment(\.settingsInlineTitle, true)
        } else {
            self
        }
    }
}

extension SettingsPage {
    /// The tile colour of this page in the new design, in the Settings index and on the page's own rows.
    /// System colours, one per page, so a page is found by its colour; alerts keep red as iOS does.
    var forgeTint: Color {
        switch self {
        case .profile: return .pink
        case .goals, .training: return .green
        case .coach, .siri: return .purple
        case .strap, .batteryRecording, .help: return .blue
        case .strapActions, .todayTrends: return .orange
        case .appearance, .about: return .cyan
        case .languageUnits, .lab: return .indigo
        case .notifications: return .red
        case .dataBackup: return .teal
        case .calculations: return .mint
        }
    }

    /// The page's row symbol in the Settings index, in the colour of its topic. The index shows every page on
    /// one screen and no colour may repeat there, so a page whose topic another row already holds names a free
    /// hue, chosen per row below.
    var menuIcon: SettingsIcon {
        switch self {
        case .training: return SettingsIcon(icon, topic: .training)
        case .coach: return SettingsIcon(icon, topic: .coach)
        // Appearance is a device topic, but the watch and Language rows hold blue in the index.
        case .appearance: return SettingsIcon(icon, hue: .cyan)
        // Optional cards on Today: no topic of its own; yellow is free in the index.
        case .todayTrends: return SettingsIcon(icon, hue: .yellow)
        case .languageUnits: return SettingsIcon(icon, topic: .device)
        // Alerts keep red, as iOS draws them; no heart row sits in the index.
        case .notifications: return SettingsIcon(icon, hue: .red)
        // Siri keeps the pink of its own orb; no body row sits in the index (the profile row shows the photo).
        case .siri: return SettingsIcon(icon, hue: .pink)
        case .dataBackup: return SettingsIcon(icon, topic: .water)
        // Calculations belong to the coach's topic, which the Coach row holds; indigo is free.
        case .calculations: return SettingsIcon(icon, hue: .indigo)
        case .help: return SettingsIcon(icon, topic: .journal)
        // The project page is documentation too, but Help holds brown; green is free.
        case .roadmap: return SettingsIcon(icon, hue: .green)
        // Every hue is taken by here: the lab keeps the coach's purple; the Coach row sits three groups up.
        case .lab: return SettingsIcon(icon, topic: .coach)
        // About goes grey, as iOS draws General: Help holds brown in the same group.
        case .about: return SettingsIcon(icon, topic: .neutral)
        case .profile: return SettingsIcon(icon, topic: .body)
        case .goals: return SettingsIcon(icon, topic: .goals)
        case .strap: return SettingsIcon(icon, topic: .device)
        case .batteryRecording: return SettingsIcon(icon, topic: .food)
        // Strap actions sit under the strap, which holds blue: the double-tap is a training cue.
        case .strapActions: return SettingsIcon(icon, topic: .training)
        }
    }
}
