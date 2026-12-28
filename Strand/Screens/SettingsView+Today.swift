// Guided training and the Today and Trends cards of Settings, split out of SettingsView.swift.
// Members are internal so the rest of SettingsPageContent reaches them.

import SwiftUI
import StrandCore
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import PhotosUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandTraining
import WhoopProtocol

extension SettingsPageContent {
    // MARK: - Training › Guided training

    /// Live Sessions (beta) — the silent-guardian in-workout coach. Default ON; off removes the Start
    /// control on Today, in Coach and in More (same key all three read, `LiveSessionPrefs.betaKey`).
    /// It sat at the bottom of Advanced as an experiment although it is on for everyone; the 2026-10
    /// reorganisation put it with Training, beside the workout suggestions.
    var guidedTrainingCard: some View {
        SettingsSection(
            icon: "shield.lefthalf.filled",
            title: "Guided training",
            blurb: "Optional help around a workout."
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                Toggle(isOn: $liveSessionsBeta) {
                    Text("Guided training")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                Group {
                    if NoopVisualStyle.skin == .forge {
                        Text("During the session the strap only buzzes when you leave your heart-rate range. Beta.")
                    } else {
                        Text("Shows a start button on Today, in Coach and in More. During the session the strap only buzzes when you leave your heart-rate range. Beta.")
                    }
                }
                .settingsCaption()

                rowDivider

                Toggle(isOn: $autoDetectWorkoutsEnabled) {
                    Text("Detect activities")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                .onChangeCompat(of: autoDetectWorkoutsEnabled) { on in
                    guard on else { return }
                    ActivitySuggestionNotifier.requestAuthorization()
                    Task { await model.repo.refreshActivitySuggestions(hrMax: profile.maxHeartRate.wholeBpm) }
                }
                Text("After a sync, NOOP looks for walks and for stretches of raised heart rate and asks what they were. Nothing is saved until you answer. Times that already have a workout are skipped. Beta.")
                    .settingsCaption()

                rowDivider

                if autoDetectWorkoutsEnabled {
                    let noSteps = selectedWhoopModelRaw == WhoopModel.whoop4.rawValue
                    Toggle(isOn: noSteps ? .constant(false) : $activityWalks) {
                        Text("Detect walks")
                            .font(SettingsRowFont.value)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .appleInspiredTint("settings.controls")
                    .disabled(noSteps)
                    if noSteps {
                        Text("This strap does not count steps.")
                            .font(StrandFont.caption)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    Picker(selection: $activityLevelRaw) {
                        Text("Detect more").tag(ActivityCandidates.Level.more.rawValue)
                        Text("Balanced").tag(ActivityCandidates.Level.balanced.rawValue)
                        Text("Only clear ones").tag(ActivityCandidates.Level.onlyClear.rawValue)
                    } label: {
                        Text("How often to ask")
                            .font(SettingsRowFont.value)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    Toggle(isOn: $activityNotifications) {
                        Text("Notify me")
                            .font(SettingsRowFont.value)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .appleInspiredTint("settings.controls")
                    Text("At most two a day, never at night.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    // MARK: - Today & Trends

    /// Optional cards on Today. Hydration gates the water-log card and its detail screen (plus Apple
    /// Health water imports on iOS); the journal switch gates the whole journal card (#627), not only a
    /// reminder, which the old "Journal reminder" name suggested.
    var todayCardsCard: some View {
        SettingsSection(
            icon: "square.grid.2x2",
            title: NoopVisualStyle.skin == .forge ? LocalizedStringKey("Today extras") : LocalizedStringKey("Cards on Today"),
            blurb: NoopVisualStyle.skin == .forge
                ? LocalizedStringKey("Water tracking and the journal. Not cards on Today.")
                : LocalizedStringKey("Optional cards. Everything stays on \(Platform.deviceNounPhrase).")
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                Toggle(isOn: $hydrationEnabled) {
                    Group {
                        if NoopVisualStyle.skin == .forge {
                            Text("Water tracking")
                        } else {
                            Text("Water")
                        }
                    }
                    .font(SettingsRowFont.value)
                    .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .appleInspiredTint("settings.controls")
                .accessibilityHint(Text(NoopVisualStyle.skin == .forge
                    ? LocalizedStringKey("Adds a water counter to the plus menu")
                    : LocalizedStringKey("Adds a water-log card to your dashboard")))
                #if os(iOS)
                Group {
                    if NoopVisualStyle.skin == .forge {
                        Text("A water counter in the plus menu, with a daily goal that grows with your effort. Also reads water from Apple Health when allowed; drinks logged in Rhova are not written back.")
                    } else {
                        Text("A water log with a daily goal that grows with your effort. Also reads water from Apple Health when allowed; drinks logged in Rhova are not written back.")
                    }
                }
                .settingsCaption()
                #else
                Text("A water log with a daily goal that grows with your effort.")
                    .settingsCaption()
                #endif

                rowDivider

                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    Text("Journal")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                    JournalReminderRow()
                }
            }
        }
    }

    /// Which dashboard Today shows, and its layout. Moved out of Appearance's "Experimental" corner.
    var todayLayoutCard: some View {
        SettingsSection(
            icon: "rectangle.3.group",
            title: "Dashboard",
            blurb: "Every style reads the same data. Switch back any time."
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                // macOS only since 2026-11-20. These four are the Today screens the iPhone left behind
                // when the redesign became the only one; the Mac has no redesign, so there they are still
                // the choice, and the picker stays where it has always been.
                #if os(macOS)
                FormRow(icon: SettingsIcon("square.grid.2x2.fill"), label: "Dashboard style") {
                    Picker("Dashboard style", selection: $todayDashboardStyleRaw) {
                        ForEach(TodayDashboardStyle.allCases) { style in
                            Text(style.label).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .appleInspiredTint("settings.controls")
                    .accessibilityLabel("Dashboard style")
                }
                #endif

                if TodayDashboardStyle.resolve(todayDashboardStyleRaw) == .trends {
                    trendsSlotPickers
                }

                // Show the selected layout's independent preferences only: turning on an extra for Trends
                // must never silently add it to Overview (or vice versa).
                if let dashboard = dashboardExtraSectionsStyle {
                    rowDivider
                    SettingsNavRow(icon: (symbol: "slider.horizontal.3", id: "dashboardEditor"),
                                   title: "Arrange dashboard",
                                   route: .dashboard(dashboard))
                }
            }
        }
    }
}
