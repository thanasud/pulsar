// What the coach may read, memory maintenance, token usage and the connected summary of the Coach settings, split out of CoachSettingsView.swift.
// Members are internal so the rest of CoachSettingsView reaches them.

import SwiftUI
import StrandDesign
import StrandCore
import SemanticMemory

extension CoachSettingsView {
    // MARK: - What the coach may read (before a key)

    /// The level shown before anything was chosen. An untouched install holds no purposes yet; turning
    /// sharing on later grants exactly the Essentials set (`ToolConsent.load`), so that is what it shows.
    var previewAccessMode: CoachDataAccessMode {
        coach.toolConsent.enabled.isEmpty && !dataAccessExpertMode ? .essentials : shownAccessMode
    }

    /// What the chosen level lets through, from `CoachDataAccessMode.purposes`, the same table the
    /// connected Data access page writes. Expert shows the wearer's own custom set.
    var previewGranted: Set<CoachPurpose> {
        previewAccessMode.purposes ?? coach.toolConsent.enabled
    }

    /// Visible before a key is entered, so the choice of what may be read comes before the choice of
    /// provider. Choosing a level here only stores it on this device; nothing is sent, and health data
    /// still needs the separate sharing switch once connected.
    var readPreviewCard: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 12) {
                Label("What the coach may read", systemImage: "eye")
                    .font(SettingsRowFont.value.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                HStack {
                    Text("Privacy level")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    Spacer(minLength: 8)
                    Picker("Privacy level", selection: previewModeBinding) {
                        Text("Essentials").tag(CoachDataAccessMode.essentials)
                        Text("Personal").tag(CoachDataAccessMode.personal)
                        Text("Deep insights").tag(CoachDataAccessMode.deepInsights)
                        Text("Expert").tag(CoachDataAccessMode.expert)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .settingsMenuTint()
                }
                previewList(title: "Goes along when you ask",
                            items: CoachPurpose.allCases.filter { previewGranted.contains($0) }.map(previewName),
                            granted: true)
                previewList(title: "Not at this level",
                            items: CoachPurpose.allCases.filter { !previewGranted.contains($0) }.map(previewName),
                            granted: false)
                previewList(title: "Never goes along",
                            items: [Text("Raw sensor readings"), Text("Browsing your database")],
                            granted: false)
                Text("Opening this page sends nothing. Health data goes along only after you connect and turn on sharing under Privacy & data.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Choosing a preset stores its purposes; it never turns sharing itself on (`dataConsent` stays as is).
    var previewModeBinding: Binding<CoachDataAccessMode> {
        Binding(
            get: { previewAccessMode },
            set: { mode in
                // An untouched install holds nothing yet, and shows Essentials: Expert starts from what was shown.
                if mode == .expert, coach.toolConsent.enabled.isEmpty {
                    coach.toolConsent.enabled = CoachDataAccessMode.essentials.purposes ?? []
                }
                dataAccessModeBinding.wrappedValue = mode
            }
        )
    }

    @ViewBuilder
    func previewList(title: LocalizedStringKey, items: [Text], granted: Bool) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(StrandFont.footnote.weight(.semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: granted ? "checkmark" : "minus")
                            .font(StrandFont.footnote.weight(.semibold))
                            .foregroundStyle(granted ? StrandPalette.statusPositive : StrandPalette.textTertiary)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        items[i]
                            .font(StrandFont.subhead)
                            .strikethrough(!granted, color: StrandPalette.textTertiary)
                            .foregroundStyle(granted ? StrandPalette.textPrimary : StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Each purpose in everyday words, for the list above.
    func previewName(_ purpose: CoachPurpose) -> Text {
        switch purpose {
        case .coreBiometrics: return Text("Charge, sleep and today's readings")
        case .longHistory: return Text("Long-term trends, as short summaries")
        case .workouts: return Text("Workouts and heart rate zones")
        case .planning: return Text("Training plans and goals")
        case .stress: return Text("Today's stress level")
        case .logs: return Text("Journal, caffeine and health records")
        case .sensitiveLogs: return Text("Sensitive journal entries")
        case .memory: return Text("Facts you asked it to remember")
        case .patterns: return Text("Your personal patterns")
        case .food: return Text("Your food log")
        }
    }

    var dataAccessModeBinding: Binding<CoachDataAccessMode> {
        Binding(
            get: { shownAccessMode },
            set: { mode in
                if let purposes = mode.purposes {
                    coach.toolConsent.enabled = purposes
                    dataAccessExpertMode = false
                } else {
                    dataAccessExpertMode = true
                }
            }
        )
    }

    var dataAccessModeDetail: String {
        switch shownAccessMode {
        case .essentials:
            return "Core health, workouts, planning and memory."
        case .personal:
            return "Adds stress, ordinary logs and personal patterns."
        case .deepInsights:
            return "Adds compact long-term trends; sensitive journal data stays off."
        case .expert:
            return "Custom access choices. Sensitive journal data needs its own extra switch."
        }
    }

    /// Global feature opt-in. It intentionally lives at the top of the settings hub, not under the
    /// appearance-only Today controls, because this governs the whole Coach rather than one entry point.
    var coachFeatureBar: some View {
        Group {
            if NoopVisualStyle.skin == .forge {
                SettingsList {
                    SettingsToggleRow(icon: SettingsIcon("sparkles"), title: "Enable AI Coach",
                                      info: Text(coachFeatureEnabled
                                                 ? "Coach entry points and optional check-ins are available. Data sharing is still a separate choice."
                                                 : "Off by default. Turn this on after you choose to use a provider; chats and local data stay saved."),
                                      isOn: $coachFeatureEnabled)
                }
            } else {
                coachFeatureCard
            }
        }
        .onChangeCompat(of: coachFeatureEnabled) { enabled in
            Task {
                if enabled { await coach.prepareSemanticMemory() }
                else { await coach.unloadSemanticMemory() }
            }
        }
        .accessibilityHint("Turning this off hides Coach from the app and stops Coach check-ins. It does not delete chats or health data.")
    }

    var coachFeatureCard: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            Toggle(isOn: $coachFeatureEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable AI Coach")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text(coachFeatureEnabled
                         ? "Coach entry points and optional check-ins are available. Data sharing is still a separate choice."
                         : "Off by default. Turn this on after you choose to use a provider; chats and local data stay saved.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .appleInspiredTint("coach")
        }
    }

    /// A `Binding` onto one `CoachPurpose`'s membership in `toolConsent.enabled` — thin projection, no
    /// new state; the persisted source of truth stays `coach.toolConsent`.
    func purposeBinding(_ purpose: CoachPurpose) -> Binding<Bool> {
        Binding(
            get: { coach.toolConsent.enabled.contains(purpose) },
            set: { on in
                if on { coach.toolConsent.enabled.insert(purpose) } else { coach.toolConsent.enabled.remove(purpose) }
            }
        )
    }

    var coreBiometricsAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "heart.text.square")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.coreBiometrics)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Core biometrics")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Charge, sleep detail, readiness and charge drivers.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.coreBiometrics))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach fetch core biometrics")
            }
        }
    }

    /// Deep time-series reads have their own opt-in: normal day-to-day coaching never needs a multi-year
    /// inventory, and a local routing match is not permission to examine it.
    var longHistoryAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "chart.xyaxis.line")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.longHistory)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Long-term trend")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("A compact local trend across months or years")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.longHistory))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Long-term trend")
            }
        }
    }

    var workoutsAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "figure.run")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.workouts)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Workouts")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Recent workouts, zone minutes and session outlook.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.workouts))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach fetch workouts")
            }
        }
    }

    var planningAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: coach.toolConsent.enabled.contains(.planning)
                     ? "calendar.badge.clock" : "calendar")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.planning)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Planning")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Suggesting sessions and checking what you actually did.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.planning))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach suggest and review sessions")
            }
        }
    }

    var stressAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.heart")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.stress)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Stress")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Today's derived stress index.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.stress))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach fetch the stress index")
            }
        }
    }

    /// The food log (owner, 2026-11-21): on with the coach by default, one switch to keep it private.
    var foodAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "fork.knife")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.food)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Food")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Reading your food log: what you ate, its notes, goals and nutrients.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.food))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach read your food log")
            }
        }
    }

    var logsAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "list.bullet.clipboard")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.logs)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Logging")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Reading and logging caffeine, journal entries and health record readings.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.logs))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach read and log your entries")
            }
        }
    }

    /// A second affirmative choice for journal labels that can reveal sexual, relationship, illness or
    /// cannabis information. This never broadens ordinary Logs; it unlocks only the dedicated reader.
    var sensitiveLogsAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "lock.heart")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.sensitiveLogs)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sensitive journal")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Sexual, relationship, illness and cannabis entries need an extra choice.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.sensitiveLogs))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Sensitive journal")
            }
        }
    }

    var memoryToolsAccessBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            HStack(spacing: 10) {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(coach.toolConsent.enabled.contains(.memory)
                                     ? StrandPalette.accent : StrandPalette.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Memory tools")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Text("Saving, correcting and forgetting facts, and searching past chats.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: purposeBinding(.memory))
                    .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                    .accessibilityLabel("Let the coach save and search memory")
            }
        }
    }

    /// Entry into the full how-the-coach-works / what's-shared page (#P6 6.2). A row, not buried text,
    /// so the transparency story is one tap from where consent is granted.
    var howItWorksRow: some View {
        Button { showCoachInfo = true } label: {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(appleHealthColors
                                        ? CoachIconColors.color(for: "coach.settings.howItWorks") : StrandPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("How Coach works")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text("What runs on \(Platform.deviceNounPhrase), what's sent, and why the model matters.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $showCoachInfo) { CoachInfoView().environmentObject(coach) }
    }

    /// The data-sharing posture in plain words (#P6 6.4 / 14.x): the coach is DELIBERATELY data-driven —
    /// that's its value — so the honest goal is transparency and picking a trustworthy provider, not
    /// starving it of data. Names the provider so the privacy question is concrete.
    var dataTransparencyNote: some View {
        Label {
            Text(coach.provider == .custom
                 ? "The coach works with your data on purpose — that's what makes it personal. With a Custom server you point it at, nothing leaves \(Platform.deviceNounPhrase) at all. NOOP only ever sends what a request needs — a summary of the relevant metrics, never raw sensor data."
                 : "The coach works with your data on purpose — that's what makes it personal. The real privacy question is your provider (\(coach.provider.displayName)): they receive what you send, so choose one you trust. NOOP only ever sends what a request needs — a summary of the relevant metrics, never raw sensor data or unrelated personal details.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Memory maintenance (cheap-model summaries)

    var memoryMaintenanceBar: some View {
        NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(!coach.autoSummarize ? StrandPalette.textTertiary
                            : (appleHealthColors ? CoachIconColors.color(for: "coach.settings.autoSummarize")
                                                  : StrandPalette.accent))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Summarise past chats")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Text(coach.autoSummarize
                             ? "On: when you move on from a chat, a cheap model distils it so the coach remembers it later. Sends that chat to your provider."
                             : "Off: past chats aren't summarised; the coach only recalls saved facts.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: $coach.autoSummarize)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("coach")
                        .accessibilityLabel("Summarise past chats automatically")
                }

                Text("Optional: turning this on sends a finished chat to your provider. Without it, saved facts and local chat history still remain on your device.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Spacer()
                    Button {
                        summarizeOutcome = coach.activeConversationID.map { coach.summarizeNow($0) }
                                        ?? .nothingToSummarize
                    } label: {
                        Label("Summarise this chat now", systemImage: "sparkles")
                            .font(StrandFont.footnote).labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.accent)
                    .accessibilityLabel("Summarise the current chat now")
                }

                if let outcome = summarizeOutcome {
                    Text(Self.summarizeOutcomeLine(outcome))
                        .settingsCaption()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel(Self.summarizeOutcomeLine(outcome))
                }
            }
        }
    }

    // MARK: - Token usage (last question)

    /// What the last question actually cost, and whether prompt caching engaged. Shown only once a
    /// question has been asked and only for providers that report token counts — an empty card would
    /// just be noise.
    ///
    /// This is deliberately visible rather than a hidden debug flag: Anthropic's cache needs the cached
    /// part of the request to clear a minimum length that varies by model, and under it the cache does
    /// nothing at all without reporting anything. This card is the only place that shows which of the two
    /// is happening.
    @ViewBuilder
    var tokenUsageBar: some View {
        if let turn = usage.lastTurn, !turn.rounds.isEmpty {
            let cached = turn.cacheReadTokens > 0
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        // Icon AND word — never colour alone.
                        Image(systemName: cached ? "bolt.fill" : "bolt.slash")
                            .foregroundStyle(cached ? StrandPalette.accent : StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                        Text("Last question")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                        StatePill(cached ? "Cached" : "Uncached", tone: cached ? .accent : .neutral)
                    }

                    Text(CoachUsageLog.summaryLine(for: turn))
                        .font(StrandFont.footnote.monospacedDigit())
                        .foregroundStyle(StrandPalette.textSecondary)

                    // Only where the price is the provider's own published number, which today means
                    // OpenRouter (see `CoachUsageLog.ModelPrices`). Absent prices render nothing at all
                    // rather than a figure that quietly under-counts.
                    if let cost = CoachUsageLog.costLine(for: turn, prices: coach.activeModelPrices) {
                        Text("About \(cost) at this model's published rate")
                            .font(StrandFont.footnote.monospacedDigit())
                            .foregroundStyle(StrandPalette.textSecondary)
                    }

                    Text(CoachUsageLog.cacheVerdict(for: turn))
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                // `+` string concatenation types the whole thing as plain `String`, which
                // `.accessibilityLabel(String)` never runs through the catalog — String(localized:)
                // interpolation is what actually localizes the static wrapper text around the two
                // dynamic, already-computed pieces.
                .accessibilityLabel(String(localized: "Last question token usage. \(CoachUsageLog.summaryLine(for: turn)). \(CoachUsageLog.cacheVerdict(for: turn))"))
            }
        }
    }

    /// Cumulative token counters — today (rolls at 04:00, persisted) and this app session (resets on
    /// relaunch). Same on-device counting as `tokenUsageBar`, just totalled instead of last-question-only,
    /// so the one choice OpenRouter users actually make (which model) has a running answer instead of only
    /// a single-question snapshot. Hidden until at least one question has been counted, same as above.
    @ViewBuilder
    var cumulativeUsageBar: some View {
        if usage.dayQuestionCount > 0 {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "chart.bar.fill")
                            .foregroundStyle(appleHealthColors
                                            ? CoachIconColors.color(for: "coach.settings.usage") : StrandPalette.accent)
                            .accessibilityHidden(true)
                        Text("Usage so far")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        Spacer(minLength: 8)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Today")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        Text(CoachUsageLog.cumulativeSummaryLine(for: usage.dayTotal, questionCount: usage.dayQuestionCount))
                            .font(StrandFont.footnote.monospacedDigit())
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This session")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        Text(CoachUsageLog.cumulativeSummaryLine(for: usage.sessionTotal, questionCount: usage.sessionQuestionCount))
                            .font(StrandFont.footnote.monospacedDigit())
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    Text("Counted on-device from what your provider reports back — not every request format reports usage, so this may undercount rather than overcount.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// OpenRouter's OWN account balance for this key — the one provider among the five whose usage/cost
    /// API works with a normal chat key (the others need an admin-scoped key this app never asks for; see
    /// `OpenRouterClient.fetchKeyInfo`). A manual pull, not an auto-refresh, so opening this screen never
    /// spends an extra request on its own.
    @ViewBuilder
    var openRouterBalanceBar: some View {
        if coach.provider == .openRouter && coach.hasKey {
            NoopCard(padding: 14, cornerRadius: NoopMetrics.groupedRadius) {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        Task { await coach.checkOpenRouterBalance() }
                    } label: {
                        Label("Check OpenRouter balance", systemImage: "creditcard")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(coach.openRouterBalance == .checking)
                    .accessibilityHint("Asks OpenRouter directly for this key's own spend and limit.")

                    switch coach.openRouterBalance {
                    case .untested:
                        EmptyView()
                    case .checking:
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking…").font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    case .ok(let info):
                        VStack(alignment: .leading, spacing: 2) {
                            if let limit = info.limitUSD {
                                let usage = info.usageUSD.formatted(.currency(code: "USD"))
                                let ceiling = limit.formatted(.currency(code: "USD"))
                                Text(String(localized: "\(usage) of \(ceiling) used"))
                                    .font(StrandFont.footnote.monospacedDigit())
                                    .foregroundStyle(StrandPalette.textSecondary)
                            } else {
                                let usage = info.usageUSD.formatted(.currency(code: "USD"))
                                Text(String(localized: "\(usage) used — no limit set on this key"))
                                    .font(StrandFont.footnote.monospacedDigit())
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                            Text("Lifetime for this key, straight from OpenRouter — not a weekly or monthly figure.")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.statusCritical)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - Connected summary + disconnect

    /// The provider and its model; without a model there is no separator left hanging.
    private var providerLine: String {
        coach.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? coach.provider.displayName : "\(coach.provider.displayName) · \(coach.model)"
    }

    var connectedHeader: some View {
        HStack(spacing: 8) {
            if NoopVisualStyle.skin == .forge {
                // A status, not a badge (calm-chrome round, 2026-12-14): a green dot and the provider in the
                // secondary text colour, where a tinted capsule competed with the toggle above it.
                Circle().fill(coach.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              ? StrandPalette.statusWarning : StrandPalette.statusPositive)
                    .frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: providerLine)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                StatePill("\(providerLine)", tone: .accent, showsDot: true)
            }
            Spacer()
        }
        .padding(.horizontal, NoopVisualStyle.skin == .forge ? 4 : 0)
    }

    /// Answers whether the connection actually worked before the user's first real question.
    ///
    /// A wrong key, a typo'd Custom URL or a model this account can't serve was previously only
    /// discovered by asking the coach something and getting an error back — after leaving settings. The
    /// test sends one minimal real request through the ordinary chat path, so it exercises exactly what
    /// a question would.
    @ViewBuilder
    var connectionTestRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await coach.testConnection() }
            } label: {
                Label("Test connection", systemImage: "bolt.horizontal.circle")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.accent)
            }
            .buttonStyle(.plain)
            .disabled(coach.connectionTest == .testing)
            .accessibilityHint("Sends one small request to check the key and model actually work.")

            switch coach.connectionTest {
            case .untested:
                EmptyView()
            case .testing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            case .ok(let model):
                Label("Works — \(model) replied.", systemImage: "checkmark.circle.fill")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusPositive.legibleText)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// What the last "Refresh models" came to, under each of the two buttons: both read the same list.
    @ViewBuilder var modelRefreshRow: some View {
        switch modelRefresh {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the model list…").font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        case .done(let count):
            Label("\(count) models found.", systemImage: "checkmark.circle.fill")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.statusPositive.legibleText)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.statusCritical)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func refreshModels() async {
        let provider = coach.provider
        modelRefresh = .working
        let result = await coach.refreshModels()
        // Another provider was picked meanwhile: this answer is not about it.
        guard provider == coach.provider else { return }
        switch result {
        case .success(let count): modelRefresh = .done(count)
        case .failure(let error): modelRefresh = .failed(error.errorDescription ?? "")
        }
    }

    var disconnectRow: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack {
                Spacer()
                Button(role: .destructive) {
                    coach.disconnect()
                    keyDraft = ""
                } label: {
                    Label("Disconnect", systemImage: "xmark.circle")
                        .font(StrandFont.subhead)
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.statusCritical)
                .accessibilityLabel("Disconnect provider")
                .accessibilityHint("Stops using this provider. Your saved key is kept.")
            }
            // Deliberately a SEPARATE, smaller action from Disconnect (#P4 4.3): disconnecting stops
            // using the provider but keeps the key so reconnecting is one tap; forgetting the key is the
            // only thing that actually deletes it from the Keychain, and needs its own confirmation.
            if coach.provider != .custom && coach.provider != .chatGPT && coach.hasKey {
                Button(role: .destructive) {
                    showForgetKeyConfirm = true
                } label: {
                    Text("Forget saved key")
                        .font(StrandFont.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHint("Deletes your \(coach.provider.displayName) key from the Keychain. You'll need to paste it again to reconnect.")
                .confirmationDialog(
                    "Forget your saved \(coach.provider.displayName) key?",
                    isPresented: $showForgetKeyConfirm,
                    titleVisibility: .visible
                ) {
                    Button("Forget key", role: .destructive) {
                        coach.clearKey()
                        keyDraft = ""
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You'll need to paste it again to reconnect. This is different from Disconnect, which keeps the key.")
                }
            }
            // Only where another provider actually has a key. Each provider owns its Keychain slot, so
            // forgetting the one above leaves the others in place; this is the way to get rid of all
            // of them, and it says so rather than hiding behind the button above.
            if coach.hasKeyForAnotherProvider {
                Button(role: .destructive) {
                    showForgetAllKeysConfirm = true
                } label: {
                    Text("Forget every provider's key")
                        .font(StrandFont.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHint("Deletes every stored provider key from the Keychain.")
                .confirmationDialog(
                    "Forget every provider's key?",
                    isPresented: $showForgetAllKeysConfirm,
                    titleVisibility: .visible
                ) {
                    Button("Forget all keys", role: .destructive) {
                        coach.clearAllKeys()
                        keyDraft = ""
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Every key you have saved is deleted. You'll need to paste one again to reconnect.")
                }
            }
        }
    }
}
