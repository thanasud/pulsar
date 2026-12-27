// Steps and heart-rate sharing of the Strap settings, split out of SettingsView.swift.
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
    // MARK: - Strap › Steps

    /// Step counting, moved off Profile in the 2026-10 Settings reorganisation: these correct what the
    /// strap measures, they are not facts about the wearer. No Edit lock here — the Profile card's lock
    /// guards body values a stray tap could silently change, which a two-way stepper is not.
    @ViewBuilder
    var stepsCard: some View {
        if NoopVisualStyle.skin == .forge {
            stepsGroups
        } else {
            stepsClassicCard
        }
    }

    /// In the new design the steps live with the data sources, so the Strap page only points there. The
    /// Devices and data sources page embeds the controls themselves (`embedded`).
    @ViewBuilder
    var stepsSection: some View {
        #if os(iOS)
        if NoopVisualStyle.skin == .forge && embedded == nil {
            SettingsSubGroup(title: "Steps") {
                SettingsSubLink(title: "Steps live with your data sources") { ForgeDevicesSourcesView() }
            }
        } else {
            stepsCard
        }
        #else
        stepsCard
        #endif
    }

    /// The step-correction stepper (shared by both looks).
    var stepCorrectionRow: some View {
        // Step calibration (#139/#132): daily steps = @57 counter ticks ÷ this divisor.
        // 1.0 = raw pass-through until the true 5/MG tick rate is known. The divisor goes
        // up to 30 because a 5/MG motion counter can overcount by ~24×; the stepper uses a
        // variable increment (fine near 1.0, coarse up top) so high values stay reachable.
        FormRow(icon: SettingsIcon("figure.walk"), label: "Step correction") {
            HStack(spacing: 10) {
                Text(profile.stepTicksPerStep,
                     format: .number.precision(.fractionLength(1)))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .frame(minWidth: 44, alignment: .trailing)
                Stepper("Step correction") {
                    profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: true)
                } onDecrement: {
                    profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: false)
                }
                    .labelsHidden()
                    .accessibilityLabel(
                        "Step correction, \(profile.stepTicksPerStep.formatted(.number.precision(.fractionLength(1))))"
                    )
            }
        }
    }

    /// The step-estimate row that opens the calibration screen (shared by both looks).
    var stepEstimateButton: some View {
        // Tap-through to the WHOOP 4.0 steps-ESTIMATE calibration (a SEPARATE thing from the
        // 5/MG @57 counter divisor above): a 4.0 sends no step count, so NOOP estimates steps
        // from motion and calibrates that to the phone.
        Button {
            presentedSheet = .stepCalibration
        } label: {
            // Steps are training, which the step correction holds on the Data sources page; green is free there.
            FormRow(icon: SettingsIcon("slider.horizontal.3", hue: .green), label: "Step estimate") {
                HStack(spacing: 8) {
                    Text(stepsCalibrationSummary)
                        .font(StrandFont.footnote)
                        .foregroundStyle(profile.stepsManualCoefficient > 0
                                         ? StrandPalette.accent : StrandPalette.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("Step estimate calibration. \(stepsCalibrationSummary). Opens the calibration screen.")
    }

    /// The new design's Steps: one group per setting, its control on the card and what it does as the footer
    /// under it. The page's note leads the first footer.
    var stepsGroups: some View {
        SettingsListGroup(title: "Steps",
                          info: Text("Only needed when your step count looks wrong.")
                          + Text.paragraphBreak
                          + Text("Leave this at 1.0 if your step count looks right. If NOOP shows 10,000 steps after a counted 1,000-step walk, set it to 10.0.")) {
            stepCorrectionRow
        }
    }

    /// The classic look's Steps card (the new design draws `stepsGroups`).
    var stepsClassicCard: some View {
        SettingsSection(
            icon: "figure.walk",
            title: "Steps",
            blurb: "Only needed when your step count looks wrong."
        ) {
            SettingsRowStack {
                stepCorrectionRow
                Text("Leave this at 1.0 if your step count looks right. If NOOP shows 10,000 steps after a counted 1,000-step walk, set it to 10.0.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                rowDivider
                stepEstimateButton
                Text("WHOOP 4.0 only. It sends no step count, so NOOP estimates steps from motion and calibrates them to your phone.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Strap › Heart rate sharing

    @ViewBuilder
    var heartRateSharingCard: some View {
        if NoopVisualStyle.skin == .forge {
            // One row says it once: a group title above a row of the same name read the fact twice.
            SettingsList {
                // Devices hold blue and Continuous HRV the heart's red on the Strap page; cyan is free.
                SettingsNavRow(icon: (symbol: "dot.radiowaves.up.forward", id: "heartRateSharing"), hue: .cyan,
                               title: "Heart rate sharing",
                               subtitle: "Let a treadmill, bike computer, Zwift or a sports watch read your heart rate.",
                               route: .heartRateSharing)
            }
        } else {
            heartRateSharingClassicCard
        }
    }

    var heartRateSharingClassicCard: some View {
        SettingsSection(
            icon: "dot.radiowaves.up.forward",
            title: "Heart rate sharing",
            blurb: "Let a treadmill, bike computer, Zwift or a sports watch read your heart rate."
        ) {
            SettingsNavRow(title: "Heart rate sharing", route: .heartRateSharing)
        }
    }
}
