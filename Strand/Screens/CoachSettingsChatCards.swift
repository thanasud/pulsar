import SwiftUI
import AVFoundation
import StrandDesign

// Cards of the regrouped Coach settings (COACH_CHAT_PLAN.md, part C) that live outside the large
// `CoachSettingsView`: the chat page, voice and photos under privacy, what the provider understands, the
// daily limit, the coach's language, and the Coach entry on Today, which moved to Today's settings.

/// How Coach shows on Today: the master switch for its entries, the portrait, banner and floating
/// button. Moved here from the Coach settings, since it is about the Today page.
struct CoachTodayEntrySettings: View {
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleHealthColors = AppleInspiredColorsPrefs.defaultEnabled
    @AppStorage(CoachEntryPrefs.bannerKey) private var coachBannerEnabled = true
    @AppStorage(CoachEntryPrefs.floatingButtonKey) private var coachFloatingButtonEnabled = true
    @AppStorage(CoachEntryPrefs.uiEnabledKey) private var coachUIEnabled = true
    @AppStorage(CoachEntryPrefs.todayAvatarKey) private var todayAvatar = true
    @AppStorage(CoachButtonCorner.storageKey) private var fabCornerRaw = CoachButtonCorner.bottomTrailing.rawValue
    @AppStorage(CoachButtonCorner.lockedKey) private var fabLocked = false

    var body: some View {
        VStack(spacing: 16) {
            coachVisibilityBar
            coachEntryBar
        }
    }

    // MARK: - Coach UI master switch (#R7) — hides the home-surface entry points, keeps card/background AI

    private var coachVisibilityBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $coachUIEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show Coach on Today")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("Turn off to hide the Coach card and floating button. Per-metric “Ask coach” and the AI that writes your card summaries keep working.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .appleInspiredTint("coach")

                if coachUIEnabled {
                    Divider().overlay(StrandPalette.hairline)
                    Toggle(isOn: $todayAvatar) {
                        HStack(spacing: 10) {
                            CoachAvatarView(size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Show coach avatar")
                                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                                Text("Use your coach’s picture on the Today entry instead of a plain icon.")
                                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .appleInspiredTint("coach")
                }
            }
        }
    }

    // MARK: - Coach entry preference (iOS: card vs. draggable floating button vs. both)

    @ViewBuilder private var coachEntryBar: some View {
        #if os(iOS)
        if coachUIEnabled {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "hand.tap")
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.settings.entry") : StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Coach entry")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("How you open Coach from Today — pick any combination.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                // The banner and floating button remain independently selectable.
                Toggle(isOn: $coachBannerEnabled) {
                    Text("Banner")
                    Text("A full-width card in Today's card list, movable via Arrange Today")
                }
                .accessibilityLabel("Coach entry: banner")
                Toggle(isOn: $coachFloatingButtonEnabled) {
                    Text("Floating button")
                    Text("A draggable button that floats over every screen")
                }
                .accessibilityLabel("Coach entry: floating button")

                // Button placement only matters when the floating button is actually shown.
                if coachFloatingButtonEnabled {
                    Divider().overlay(StrandPalette.hairline)
                    buttonPlacementControls
                }
            }
        }
        }
        #else
        EmptyView()
        #endif
    }

    #if os(iOS)
    /// Pin the floating button to one of four chrome-clear corners, or lock it where it is. Four tappable
    /// icons rather than a Picker: a segmented Picker can't show a no-corner-selected state for a dragged button.
    @ViewBuilder private var buttonPlacementControls: some View {
        let corner = CoachButtonCorner(rawValue: fabCornerRaw) ?? .bottomTrailing
        VStack(alignment: .leading, spacing: 8) {
            Text("Button position").strandOverline()
            HStack(spacing: 8) {
                ForEach(CoachButtonCorner.pickable) { c in
                    let active = c == corner
                    Button {
                        withAnimation(StrandMotion.interactive) { fabCornerRaw = c.rawValue }
                    } label: {
                        Image(systemName: c.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(active ? .white : StrandPalette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous)
                                    .fill(active ? StrandPalette.accent : StrandPalette.surfaceInset)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: CoachRadius.field, style: .continuous)
                                    .strokeBorder(StrandPalette.hairline, lineWidth: active ? 0 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(LocalizedStringKey(c.label)))
                    .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                }
            }
            // Both branches resolved via String(localized:) rather than left as a literal ternary (#P14):
            // the pinned branch embeds `corner.label`, a fixed-set English computed property, and a plain
            // Text(String) never performs a catalog lookup — so without pre-resolving it here, the label
            // itself would ride along in English even once the surrounding sentence translates.
            Text(corner == .custom
                 ? String(localized: "Dragged freely — tap a corner to pin it. Corners stay clear of the tab bar and header.")
                 : String(localized: "Pinned: \(corner.label.localizedCatalogValue). Drag the button anytime to place it freely."))
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(isOn: $fabLocked) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lock position")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Stops the button moving if you brush it. Tapping still opens Coach.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .appleInspiredTint("coach")
        }
    }
    #endif
}

/// One settings card in the Coach pages' look: a symbol, a title, what it does, and its control.
private struct CoachSettingCard<Control: View>: View {
    let symbol: String
    let title: Text
    let detail: Text
    @ViewBuilder let control: () -> Control

    var body: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: symbol)
                        .foregroundStyle(StrandPalette.accent)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        title.font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        detail.font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                control()
            }
        }
    }
}

/// The Chat page: reading aloud and its voice, suggestions, how long chats are kept, and every chat as
/// one text.
struct CoachChatSettingsCards: View {
    @EnvironmentObject var coach: AICoachEngine
    @ObservedObject private var identityStore = CoachIdentityStore.shared
    @AppStorage(CoachChatPrefs.autoReadAloudKey) private var autoReadAloud = false
    @AppStorage(CoachChatPrefs.voiceIdentifierKey) private var voiceIdentifier = ""
    @AppStorage(CoachChatPrefs.showSuggestionsKey) private var showSuggestions = true
    @AppStorage(CoachChatPrefs.keepDaysKey) private var keepDays = 0
    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        CoachSettingCard(symbol: "speaker.wave.2.fill", title: Text("Read replies aloud"),
                         detail: Text("Every reply can be read aloud from its speaker symbol. Switch this on to hear each new reply without tapping. The voice is your phone's own; nothing is sent.")) {
            Toggle("Read every new reply aloud", isOn: $autoReadAloud)
                .font(StrandFont.subhead)
                .appleInspiredTint("coach")
            HStack {
                Text("Voice").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                Picker("Voice", selection: $voiceIdentifier) {
                    Text("Automatic").tag("")
                    ForEach(voices, id: \.identifier) { voice in
                        Text(Self.voiceName(voice)).tag(voice.identifier)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            Button {
                CoachSpeaker.shared.speak(UUID(), text: String(localized: "Hello, I am \(identityStore.identity.name). This is how I sound."))
            } label: {
                Label("Hear a sample", systemImage: "play.circle")
                    .font(StrandFont.footnote.weight(.semibold))
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.accent)
            .padding(.vertical, -6)
        }
        .task { voices = CoachSpeaker.voicesForCoachLanguage() }

        CoachSettingCard(symbol: "text.bubble", title: Text("Suggestions"),
                         detail: Text("Questions to start from in an empty chat and after each reply.")) {
            Toggle("Show suggestions", isOn: $showSuggestions)
                .font(StrandFont.subhead)
                .appleInspiredTint("coach")
        }

        CoachSettingCard(symbol: "clock.arrow.circlepath", title: Text("Keep chats"),
                         detail: Text("Older chats are deleted from this device. Pinned chats always stay.")) {
            Picker("Keep chats", selection: $keepDays) {
                ForEach(CoachChatPrefs.keepDaysChoices, id: \.self) { days in
                    Text(Self.keepLabel(days)).tag(days)
                }
            }
            .pickerStyle(.segmented)
        }

        CoachSettingCard(symbol: "square.and.arrow.up", title: Text("Export all chats"),
                         detail: Text("Every saved chat as one text file, to keep or to read elsewhere. Private chats are never part of it.")) {
            ShareLink(item: coach.exportAllConversations(coachName: identityStore.identity.name)) {
                Label("Export", systemImage: "square.and.arrow.up")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.accent)
            }
            .disabled(coach.conversations.allSatisfy { $0.isPrivate || $0.messages.isEmpty })
        }
    }

    static func keepLabel(_ days: Int) -> LocalizedStringKey {
        switch days {
        case 0: return "Always"
        case 30: return "30 days"
        case 90: return "90 days"
        default: return "1 year"
        }
    }

    static func voiceName(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return voice.name + " · " + String(localized: "Premium")
        case .enhanced: return voice.name + " · " + String(localized: "Enhanced")
        default: return voice.name
        }
    }
}

/// Under Data and privacy: whether a voice message may go to the provider as audio, and what happens
/// with photos. Audio is on by default (owner, 2026-12-08); off hides the voice-message button.
struct CoachVoicePhotoPrivacyCard: View {
    @EnvironmentObject var coach: AICoachEngine
    @AppStorage(CoachChatPrefs.sendAudioKey) private var sendAudio = true

    var body: some View {
        CoachSettingCard(symbol: "waveform", title: Text("Voice messages"),
                         detail: Text(sendAudio
                                      ? "On: a voice message is sent to your provider as audio, which writes down what you said. The recording stays on this phone."
                                      : "Off: there is no voice-message button. Dictation still works on this phone without sending audio.")) {
            Toggle("Send voice messages as audio", isOn: $sendAudio)
                .font(StrandFont.subhead)
                .appleInspiredTint("coach")
            if sendAudio && !coach.providerTranscribesAudio {
                Text("\(coach.provider.displayName) does not take audio. Voice messages are written down on this phone instead.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        CoachSettingCard(symbol: "photo", title: Text("Photos"),
                         detail: Text("A photo you add to a question is sent with that one question. The chat keeps it on this phone only.")) {
            EmptyView()
        }
    }
}

/// Under Provider and model: what the chosen provider understands besides text.
struct CoachProviderCapabilitiesCard: View {
    @EnvironmentObject var coach: AICoachEngine

    var body: some View {
        CoachSettingCard(symbol: "checklist", title: Text("What \(coach.provider.displayName) understands"),
                         detail: Text("Besides text. What it cannot take is handled on this phone or not offered.")) {
            row(Text("Photos"), coach.provider.client.readsImages)
            row(Text("Voice messages"), coach.providerTranscribesAudio)
        }
    }

    private func row(_ title: Text, _ yes: Bool) -> some View {
        HStack {
            title.font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
            Spacer()
            Label(yes ? "Yes" : "No", systemImage: yes ? "checkmark.circle.fill" : "minus.circle")
                .font(StrandFont.footnote.weight(.semibold))
                .foregroundStyle(yes ? StrandPalette.statusPositive : StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Under Provider and model: at most this many questions a day, so a bill cannot run away.
struct CoachDailyLimitCard: View {
    @AppStorage(CoachChatPrefs.dailyLimitKey) private var limit = 0
    @ObservedObject private var usage = CoachUsageLog.shared

    var body: some View {
        CoachSettingCard(symbol: "gauge.with.needle", title: Text("Questions per day"),
                         detail: Text(limit == 0
                                      ? "No limit. Asked today: \(usage.dayQuestionCount)."
                                      : "At most \(limit) questions a day. Asked today: \(usage.dayQuestionCount).")) {
            Picker("Questions per day", selection: $limit) {
                ForEach(CoachChatPrefs.dailyLimitChoices, id: \.self) { value in
                    if value == 0 { Text("No limit").tag(value) } else { Text("\(value)").tag(value) }
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

/// Under Personality: the coach's own language, for its replies and for listening to dictation.
struct CoachLanguageCard: View {
    @AppStorage(CoachChatPrefs.replyLanguageKey) private var language = ""

    var body: some View {
        CoachSettingCard(symbol: "globe", title: Text("Coach language"),
                         detail: Text("The language the coach answers in and listens for. Usually the same as the app.")) {
            Picker("Coach language", selection: $language) {
                Text("Same as the app").tag("")
                ForEach(CoachChatPrefs.replyLanguageChoices, id: \.self) { tag in
                    Text(Locale.current.localizedString(forIdentifier: tag) ?? tag).tag(tag)
                }
            }
            .pickerStyle(.menu)
        }
    }
}
