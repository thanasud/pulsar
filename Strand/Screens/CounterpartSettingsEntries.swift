import SwiftUI
import StrandDesign

/// The ways into the counterpart pages (plan "lebendig", 2026-12-17): how much Forge may say on its own, from the
/// Notifications page, and what it learned from the wearer's answers, beside "Your data". Destination links like
/// `yourDataEntry`, so no route or deep link has to learn about the pages.
struct CounterpartSettingsEntry<Destination: View>: View {
    let symbol: String
    /// The entry's topic, or a free hue where the topic's colour is already on its page (`SettingsIcon`).
    let topic: MenuTopic
    var hue: AppleInspiredColorRole? = nil
    let title: LocalizedStringKey
    let caption: LocalizedStringKey
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        SettingsList {
            NavigationLink { destination() } label: {
                HStack(spacing: 8) {
                    HStack(alignment: .center, spacing: SettingsListMetrics.gap) {
                        SettingsTile(icon: SettingsIcon(symbol, topic: topic, hue: hue))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(.body))
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text(caption)
                                .settingsCaption()
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle())
            .accessibilityElement(children: .combine)
        }
    }
}

extension CounterpartSettingsEntry where Destination == LearnedAboutYouView {
    /// "What Forge learned", beside "Your data".
    static var learned: CounterpartSettingsEntry {
        CounterpartSettingsEntry(symbol: "lightbulb.fill", topic: .coach, title: "What Forge learned",
                                 caption: "What your answers taught the app, and how to correct it.") {
            LearnedAboutYouView()
        }
    }
}

extension CounterpartSettingsEntry where Destination == ConversationDialView {
    /// "How much should Forge say?"
    static var dial: CounterpartSettingsEntry {
        CounterpartSettingsEntry(symbol: "text.bubble.fill", topic: .coach, title: "How much should Forge say?",
                                 caption: "Quiet, important only, or a companion. Each voice on its own.") {
            ConversationDialView()
        }
    }
}
