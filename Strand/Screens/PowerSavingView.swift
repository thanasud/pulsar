import SwiftUI
import StrandDesign

// MARK: - Battery & Recording (#477, 2026-10 Settings reorganisation)
//
// Power saving was lifted out of Settings into its own screen (#477). The 2026-10 reorganisation made
// it the Settings page "Battery & Recording" and put Continuous HRV beside it: the two pull in opposite
// directions (Continuous HRV is the biggest steady drain on the strap, "Pause HRV capture" is the
// biggest saving), so they belong on one page. The controls, their prefs and their wiring are
// UNCHANGED — `AppModel.applyPowerSaving()` still reads every value from `PuffinExperiment`.
//
// The master gates the sub-options: the threshold slider, "Pause HRV capture" and "Low refresh" only
// appear (and only apply) while Power saving is on — `applyPowerSaving` ANDs each one with the master.
struct PowerSavingView: View {
    @EnvironmentObject var model: AppModel

    @AppStorage(PuffinExperiment.powerSavingKey) private var powerSavingEnabled = false
    @AppStorage(PuffinExperiment.powerSavingBatteryPctKey) private var powerSavingPct = 20
    /// Stored INVERTED so the default (absent = false) reads as "HRV pause on". The toggle shows `!this`.
    @AppStorage(PuffinExperiment.pauseHrvDisabledKey) private var pauseHrvDisabled = false
    @AppStorage(PuffinExperiment.lowRefreshKey) private var lowRefreshEnabled = false

    /// Set when the Strap page draws these controls in its own column.
    var embedded = false

    @ViewBuilder
    var body: some View {
        if embedded {
            SettingsList {
                ContinuousHrvSettingsCard(rowsOnly: true)
                powerSavingRows
            }
        } else {
            fullPage
        }
    }

    private var fullPage: some View {
        ScreenScaffold(title: "Battery & Recording",
                       subtitle: classicOnlySubtitle("Power saving and continuous HRV"),
                       topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                if NoopVisualStyle.skin == .forge { SettingsPageBanner(page: .batteryRecording) }
                ContinuousHrvSettingsCard()
                if NoopVisualStyle.skin == .forge { powerSavingGroup } else { powerSavingClassicCard }
            }
        }
    }

    /// The new design's Power saving: the master switch and, while it is on, its sub-options.
    private var powerSavingGroup: some View {
        SettingsList { powerSavingRows }
    }

    @ViewBuilder
    private var powerSavingRows: some View {
        // Each switch says under itself what it saves and what it gives up (the cadences are
        // BLEManager.backfillIntervalSeconds, lowBatteryBackfillIntervalSeconds and
        // lowRefreshBackfillIntervalSeconds); the info symbol keeps the longer explanation.
        SettingsEffectToggleRow(icon: SettingsIcon("leaf.fill"), title: "Power saving mode",
                                info: Text("The strap keeps banking data on its own, so nothing is lost — NOOP just talks to it less often to help it last until you can charge it. Slows background strap-sync (every 45 min instead of 15) while your strap's battery is low."),
                                isOn: $powerSavingEnabled,
                                effectOn: Text(String(format: String(localized: "At %lld%% strap battery or less, NOOP syncs every 45 minutes instead of 15. The strap keeps every reading."),
                                                      locale: AppLanguage.activeLocale, Int64(powerSavingPct))),
                                effectOff: Text("NOOP syncs every 15 minutes, whatever the strap's charge."))
            .onChangeCompat(of: powerSavingEnabled) { _ in model.applyPowerSaving() }
        if powerSavingEnabled {
            powerSavingThreshold
            // The heart's red is Continuous HRV's on the same page; pink is its neighbour.
            SettingsEffectToggleRow(icon: SettingsIcon("pause.fill", hue: .pink), title: "Pause HRV capture",
                                    info: Text("While your strap's battery is low, stop the always-on background HRV stream — the biggest continuous drain on the strap. A Live screen still shows heart rate, and it re-arms automatically once the strap is charged."),
                                    isOn: Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 }),
                                    effectOn: Text("At that level the always-on HRV stream stops, the biggest saving. It starts again once the strap is charged."),
                                    effectOff: Text("The HRV stream keeps running when the battery is low, so the strap runs down sooner."))
                .onChangeCompat(of: pauseHrvDisabled) { _ in model.applyPowerSaving() }
            // Power saving is the food topic, which the master switch holds; mint is free on the page.
            SettingsEffectToggleRow(icon: SettingsIcon("tortoise.fill", hue: .mint), title: "Low refresh",
                                    info: Text("Sync in the background every hour instead of every 15 minutes, whatever the strap's charge — fewer reconnections is the biggest saving on a WHOOP 4.0. Nothing is lost: the strap banks everything and hands it over in larger batches. Pull to sync still runs straight away, and live heart rate is untouched."),
                                    isOn: $lowRefreshEnabled,
                                    effectOn: Text("NOOP syncs once an hour at any charge. Fewer reconnections save battery, and nothing is lost."),
                                    effectOff: Text("While the strap has enough charge, NOOP syncs every 15 minutes."))
                .onChangeCompat(of: lowRefreshEnabled) { _ in model.applyPowerSaving() }
        }
    }

    private var powerSavingToggle: some View {
        Toggle(isOn: $powerSavingEnabled) {
            Text("Power saving mode")
                .font(SettingsRowFont.value)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .toggleStyle(.switch)
        .tint(StrandPalette.accent)
        .onChangeCompat(of: powerSavingEnabled) { _ in model.applyPowerSaving() }
    }

    private var powerSavingThreshold: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Kick in at (strap battery)")
                    .font(SettingsRowFont.value)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer()
                Text(verbatim: UnitFormatter.percentText("\(powerSavingPct)"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.accent)
            }
            // 10…35 in 5s. 35 buys one more step of strap life than the old 30 ceiling:
            // the levers engage ~5% earlier in the discharge, at the cost of a slightly
            // longer stretch of quieter syncing.
            Slider(
                value: Binding(get: { Double(powerSavingPct) }, set: { powerSavingPct = Int($0) }),
                in: 10...35, step: 5,
                onEditingChanged: { editing in if !editing { model.applyPowerSaving() } }
            )
            .tint(StrandPalette.accent)
        }
    }

    /// HRV pause: a sub-option, ON by default when the master is on (stored inverted).
    private var pauseHrvToggle: some View {
        Toggle(isOn: Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 })) {
            Text("Pause HRV capture")
                .font(SettingsRowFont.value)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .toggleStyle(.switch)
        .tint(StrandPalette.accent)
        .onChangeCompat(of: pauseHrvDisabled) { _ in model.applyPowerSaving() }
    }

    /// Low refresh: a sub-option that applies at ANY charge, not just below the threshold.
    private var lowRefreshToggle: some View {
        Toggle(isOn: $lowRefreshEnabled) {
            Text("Low refresh")
                .font(SettingsRowFont.value)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .toggleStyle(.switch)
        .tint(StrandPalette.accent)
        .onChangeCompat(of: lowRefreshEnabled) { _ in model.applyPowerSaving() }
    }

    /// The classic look's Power saving card (the new design draws `powerSavingGroup`).
    private var powerSavingClassicCard: some View {
        SettingsSection(
            icon: "battery.25",
            title: "Power saving",
            blurb: "The strap keeps banking data on its own, so nothing is lost — NOOP just talks to it less often to help it last until you can charge it."
        ) {
            VStack(alignment: .leading, spacing: 16) {
                powerSavingToggle
                Text("Slows background strap-sync (every 45 min instead of 15) while your strap's battery is low. No data loss — the strap banks everything, so sync just batches into larger, less frequent pulls.")
                    .settingsCaption()

                if powerSavingEnabled {
                    rowDivider
                    powerSavingThreshold

                    rowDivider
                    // HRV pause: a sub-option, ON by default when the master is on (stored inverted).
                    pauseHrvToggle
                    Text("While your strap's battery is low, stop the always-on background HRV stream — the biggest continuous drain on the strap. A Live screen still shows heart rate, and it re-arms automatically once the strap is charged.")
                        .settingsCaption()

                    rowDivider
                    // Low refresh: a sub-option that applies at ANY charge, not just below the threshold.
                    lowRefreshToggle
                    Text("Sync in the background every hour instead of every 15 minutes, whatever the strap's charge — fewer reconnections is the biggest saving on a WHOOP 4.0. Nothing is lost: the strap banks everything and hands it over in larger batches. Pull to sync still runs straight away, and live heart rate is untouched.")
                        .settingsCaption()
                }
            }
        }
    }

    @ViewBuilder
    private var rowDivider: some View {
        if NoopVisualStyle.skin != .forge {
            Rectangle()
                .fill(StrandPalette.hairline)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }
}
