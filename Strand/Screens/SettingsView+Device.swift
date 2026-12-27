// The Strap card, the Charge baseline, the Test Centre entry, the WHOOP 5/MG experiments and the diagnostics of Settings, split out of SettingsView.swift.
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
    // MARK: - Strap

    @ViewBuilder
    var strapCard: some View {
        if NoopVisualStyle.skin == .forge {
            strapGroups
        } else {
            strapClassicCard
        }
    }

    /// The status block of the strap card (shared by both looks): the pills, what they mean, Re-scan and
    /// Disconnect, the diagnostics row and, on a connected WHOOP 4.0, the strap name.
    @ViewBuilder
    var strapConnectionRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                StatePill(LocalizedStringKey(strapStatusTitle), tone: strapTone, pulsing: live.connected)
                // The one strap battery status the battery page shows too: a level from an earlier link
                // carries the time it was read and a quiet tone, never a live look beside "Disconnected".
                StrapBatteryPill()
                Spacer(minLength: 0)
            }
            Text(strapStatusDetail)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: NoopMetrics.space3) {
                NoopButton("Re-scan", systemImage: "arrow.clockwise", kind: .primary) {
                    model.scan()
                }

                NoopButton("Disconnect", systemImage: "xmark.circle", kind: .secondary) {
                    model.disconnect()
                }
                .disabled(!live.connected && !live.bonded)
            }
        }
        .padding(.vertical, NoopVisualStyle.skin == .forge ? NoopMetrics.space2 : 0)

        rowDivider
        SettingsSubLink(title: "Strap Health", hint: Text("Last night, skin contact, clock and battery")) { StrapHealthView() }
        rowDivider
        // Analysis migration required: no. Diagnostics live in one dedicated place while every
        // existing copy/export action remains available in Test Centre.
        SettingsNavRow(
            icon: (symbol: "stethoscope", id: "testCentre"),
            // The strap's log and readouts, written down: the journal topic, so it does not take the heart's red
            // from Continuous HRV on the same Strap page.
            topic: .journal,
            title: "Connection diagnostics",
            subtitle: "Strap log, connection readouts and exports",
            route: .testCentre
        )
        if live.activeIsWhoop {
            rowDivider
            StrapRestartRow(linked: live.connected && live.bonded, isWhoop4: model.ble.isWhoop4) { model.rebootStrap() }
        }

        // Continuous HRV lives on the Battery & Recording page and the HRV window under
        // Calculations (2026-10 Settings reorganisation); same keys, same BLE + re-score wiring.

        // MARK: Strap name — rename the WHOOP 4.0's BLE advertising name (Harvard command set).
        if live.connected && selectedWhoopModelRaw == WhoopModel.whoop4.rawValue {
            rowDivider
            strapNameControl
        }
    }

    #if os(iOS)
    /// The keep-screen-on switch (shared by both looks). `SyncKeepAwake` reads the same key. Its own Sync card
    /// until the 2026-10 reorganisation.
    var syncKeepScreenOnToggle: some View {
        Toggle(isOn: $syncKeepScreenOn) {
            Text("Keep screen on while syncing")
                .font(SettingsRowFont.value)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .toggleStyle(.switch)
        .appleInspiredTint("settings.controls")
        .accessibilityHint("Stops the screen locking while your strap's history syncs")
    }
    #endif

    /// The new design's Strap page: the status card with its buttons and the diagnostics row, then one group
    /// per switch with what it does as the footer under it.
    var strapGroups: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
            SettingsList {
                strapConnectionRows
            }
            #if os(iOS)
            SettingsList {
                // A device setting, but Devices holds blue on the Strap page; the sun keeps yellow.
                SettingsToggleRow(icon: SettingsIcon("sun.max.fill", hue: .yellow), title: "Keep screen on while syncing",
                                  isOn: $syncKeepScreenOn)
            }
            #endif
        }
    }

    /// The classic look's Strap card (the new design draws `strapGroups`).
    var strapClassicCard: some View {
        SettingsSection(
            icon: "antenna.radiowaves.left.and.right",
            title: "Strap",
            blurb: "NOOP pairs directly with your WHOOP over Bluetooth: no WHOOP app, no cloud."
        ) {
            VStack(alignment: .leading, spacing: 16) {
                strapConnectionRows

                #if os(iOS)
                rowDivider
                syncKeepScreenOnToggle
                Text("Only while a sync runs and NOOP is open. Uses a little more battery.")
                    .settingsCaption()
                #endif

            }
        }
    }

    /// Rename the WHOOP 4.0's BLE advertising name. Shows the current name (read back from firmware in
    /// the connect handshake → `LiveState.advertisingName`) and writes a new one via `renameStrap`. The
    /// strap reboots to apply, so the new name lands on the next connect. WHOOP 4.0 only (Harvard).
    @ViewBuilder var strapNameControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Strap name").strandOverline()
            Text("Current: \(live.advertisingName ?? "—")")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
            HStack(spacing: NoopMetrics.space3) {
                TextField("New strap name", text: $strapNameDraft)
                    .textFieldStyle(.plain)
                    .font(SettingsRowFont.title)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, NoopMetrics.space3)
                    .padding(.vertical, 9)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    .disableAutocorrection(true)
                    .accessibilityLabel("New strap name")
                NoopButton("Rename", systemImage: "pencil", kind: .primary) {
                    model.ble.renameStrap(strapNameDraft)
                }
                .disabled(strapNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let status = live.renameStatus {
                Text(status)
                    .settingsCaption()
            }
            Text("Changes the Bluetooth name your WHOOP 4.0 advertises (what you see when pairing). The strap reboots to apply, so the new name appears the next time it connects. WHOOP 4.0 only.")
                .settingsCaption()
        }
    }

    // Shares LiveState.connectionStatus* with the sidebar footer (RootView) so the two never drift (#266).
    var strapStatusTitle: String { live.connectionStatusLabel }

    var strapTone: StrandTone {
        if live.connectionStatusIsActive { return .positive }
        if live.connectionStatusIsIdle { return .warning }
        return .critical
    }

    var strapStatusDetail: String {
        // encryptedBond, not bonded — see LiveState.connectionStatusLabel. Saying "is paired" for a
        // live-HR-only link contradicts both LiveView's pill and the buzz/alarm rows on this same screen,
        // which correctly refuse and explain that they need the full encrypted bond.
        //
        // A live-HR link falls through to the pairing hint when one is set, and otherwise to "Finishing
        // the secure pairing handshake…", which is accurate HERE because this platform still retries the
        // CLIENT_HELLO on every connect. The #1635 suppression is now ported here too, so once it latches
        // nothing is finishing any more and the old fall-through would describe a handshake that is no
        // longer being attempted. The `bonded && connected` arm below is that fix, matching the Android
        // twin (`SettingsLogic.strapStatusLine`).
        if live.encryptedBond && live.connected {
            return String(localized: "Your strap is paired and sending data. Open Live for a real-time heart rate.")
        }
        // An actionable hint outranks the generic arm: the suppression hint names the one action that
        // restores the handshake, which "not fully paired" alone does not.
        if live.connected, let hint = live.pairingHint { return hint }
        // Live HR over the UNBONDED standard profile (#69). True whenever the handshake is suppressed or
        // simply has not landed, and the honest description either way.
        if live.bonded && live.connected {
            return String(localized: "Live heart rate is streaming, but your strap is not fully paired. The encrypted pairing is what carries motion, skin temperature, SpO₂ and respiratory rate — without it, sleep is staged from heart rate alone. Buzz, alarms and history sync need it too.")
        }
        if live.connected { return String(localized: "Connected. Finishing the secure pairing handshake…") }
        if live.bonded { return String(localized: "Previously paired but not currently connected. Re-scan to reconnect.") }
        return String(localized: "No strap connected. Put your WHOOP nearby and tap Re-scan to pair.")
    }

    // MARK: - Recovery (Charge baseline)

    /// Write the recalibration anchor and trigger a recompute. Re-anchors EVERY baseline that feeds
    /// Charge — HRV plus resting HR / respiration / skin temp — by writing now (epoch SECONDS) to both
    /// `noop.hrvBaselineEpoch` and `noop.recoveryBaselineEpoch` via the single cross-platform source of
    /// truth (`Baselines.recalibrateRecoveryBaselines`). No stored day is deleted; only the day the
    /// baselines re-learn from moves. Then re-score + refresh so the change is reflected without a
    /// relaunch (same path as a sleep edit), and Today honestly shows the building/calibrating state.
    func recalibrateHrvBaseline() {
        Baselines.recalibrateRecoveryBaselines()
        Task {
            await model.intelligence.analyzeRecent()
            await model.repo.refresh()
        }
        backupAlertTitle = String(localized: "Charge baseline recalibrating")
        backupAlertMessage = String(localized: "NOOP will re-learn your baseline from tonight's data onward. Your history is kept, and it takes a few nights to settle.")
        showBackupAlert = true
    }

    // MARK: - Test Centre (the diagnostic home, #507/#509)

    /// A nav row into the Test Centre, the single home for the diagnostic, log and test controls (spec
    /// section 7). The strap log, recalibrate, scheduled export and experimental toggles also live there
    /// on the same bindings, so this is a faster door to the full set without growing this screen.
    var testCentreCard: some View {
        SettingsSection(
            icon: "testtube.2",
            title: "Test Centre",
            blurb: NoopVisualStyle.skin == .forge
                ? "Turn on a test for the thing that's wrong, wear the strap, then tap “Report a bug with my log”. Your strap log, recalibrate, scheduled export and experimental probes all live here too."
                : "Turn on a test for the thing that's wrong, wear the strap, then tap Report. Your strap log, recalibrate, scheduled export and experimental probes all live here too."
        ) {
            SettingsNavRow(title: "Open Test Centre", route: .testCentre)
        }
    }

    // MARK: - Backup & restore

    // MARK: - Experimental (WHOOP 5 / MG)

    var dashboardExtraSectionsStyle: String? {
        switch TodayDashboardStyle.resolve(todayDashboardStyleRaw) {
        case .trends: return "trends"
        case .overview: return "overview"
        default: return nil
        }
    }

    /// Which four cards the Trends dashboard's metric strip shows — see `TrendsMetricSlotsPrefs`. Only
    /// shown while the Trends style is selected.
    var trendsSlotPickers: some View {
        SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
            rowDivider
            trendsSlotRow(label: "Slot 1", selection: $trendsSlot1Raw)
            rowDivider
            trendsSlotRow(label: "Slot 2", selection: $trendsSlot2Raw)
            rowDivider
            trendsSlotRow(label: "Slot 3", selection: $trendsSlot3Raw)
            rowDivider
            trendsSlotRow(label: "Slot 4", selection: $trendsSlot4Raw)
        }
    }

    func trendsSlotRow(label: LocalizedStringKey, selection: Binding<String>) -> some View {
        FormRow(label: label) {
            Picker(label, selection: selection) {
                ForEach(DashboardCard.allCases) { card in
                    Text(card.title).tag(card.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .appleInspiredTint("settings.controls")
        }
    }

    /// Item 27: keep the Oura ring in daytime-HR mode while the screen is off during the DAY. The ring
    /// produces daytime heart rate (and the beats behind windowed rMSSD) only while a client holds that
    /// mode, so the screen-keyed suspend that protects the night suite also empties a pocketed-phone day.
    /// ON stands the hold down only for the learned night band; OFF is today's behaviour. Oura-only.
    var ouraAllDayLiveHRCard: some View {
        SettingsSection(
            icon: "waveform.path.ecg",
            title: "Experimental · Oura ring all-day heart rate",
            blurb: "Oura ring only. Keeps your ring measuring heart rate through the day, standing it down only for your night. A WHOOP strap is not affected."
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                Toggle(isOn: $ouraAllDayLiveHREnabled) {
                    Text("Oura ring: all-day heart rate & HRV")
                        .font(SettingsRowFont.value)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("Your Oura ring only measures daytime heart rate while NOOP keeps it in that mode, and NOOP stops asking whenever the screen has been off for five minutes — which protects the ring's own sleep tracking at night, but also leaves a pocketed phone's day blank on the Heart Rate and HRV charts. On, NOOP keeps asking through the day and stops only for your usual night, learned from your sleep history (an hour before your typical bedtime to an hour after your usual wake), so the night is unchanged. Costs ring battery: the ring runs its own optical sensor all day. Until enough nights are learned it behaves as if off. Off by default.")
                    .settingsCaption()
            }
        }
    }

    // MARK: - Diagnostics (every model)

    /// Raw-sensor CSV export — a read-only diagnostic over the decoded streams NOOP already stores
    /// (HR, R-R, motion, steps, PPG-HR, SpO₂, skin temp, resp, events). Split out of the 5/MG card so it
    /// stays visible on EVERY model (#22): a WHOOP 4.0 owner still needs this to share decoded data.
    var rawSensorDiagnosticsCard: some View {
        SettingsSection(
            icon: "doc.text.magnifyingglass",
            title: "Diagnostics",
            blurb: "A read-only export of the decoded sensor streams NOOP already stores. Works on any strap. Nothing is written to your device, and nothing is uploaded."
        ) {
            SettingsRowStack(spacing: NoopMetrics.rowSpacing) {
                Button { logBuilder.shareLog(live: live, repo: model.repo) } label: {
                    Label("Export the strap log", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(NoopButtonStyle(.secondary))
                .disabled(logBuilder.isBuilding)
                LogBuildStatus(builder: logBuilder)

                // MARK: Export raw sensor data (CSV) — a read-only diagnostic over the decoded streams
                // NOOP already stores (HR, R-R, motion, steps, PPG-HR, SpO₂, skin temp, resp, events).
                Button {
                    exportRawSensorCSV()
                } label: {
                    if rawCsvBusy {
                        HStack(spacing: NoopMetrics.space1 + 2) {
                            ProgressView().controlSize(.small)
                            Text("Exporting…")
                        }
                    } else {
                        Label("Export raw sensor data (CSV)", systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(NoopButtonStyle(.secondary))
                .disabled(rawCsvBusy)

                #if os(macOS)
                if let url = lastRawCsvURL {
                    NoopButton("Reveal in Finder", systemImage: "folder", kind: .secondary) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                #endif

                if NoopVisualStyle.skin != .forge {
                    Text("Dumps the last 24 hours of decoded per-sample sensor streams (heart rate, R-R, motion, steps, SpO₂, skin temperature, respiration, events) to a single CSV. All on \(Platform.deviceNounPhrase), nothing uploaded. Share it to help prototype and test sleep, activity and strength algorithms.")
                        .settingsCaption()
                }
            }
        }
    }

    /// Export the last 24h of decoded sensor streams for the connected strap to a CSV, then save (macOS
    /// NSSavePanel) or share (iOS share sheet). This is the only exporter left on this screen: the Puffin
    /// capture export that shared the shape went with the research card in #2417.
    ///
    /// The strap id comes from `repo.deviceId`, NOT `model.deviceId`. The latter is a hardcoded
    /// `let "my-whoop"`; the former is seeded with it and then re-pointed to the registry's active strap
    /// once the store opens (`adoptActiveDeviceId`). This read used the hardcoded one, so after a
    /// remove+re-add — which mints a fresh "whoop-<uuid>" that the Collector writes today's raw under —
    /// the CSV exported the legacy id's streams rather than the strap being worn, silently, in the file
    /// people attach to bug reports. That is #814 on the diagnostic path, and the Android twin of it.
    ///
    /// Read on the MainActor before the Task hop, as `LiveSessionRunner` does, rather than reaching into
    /// the actor-isolated repo from inside the task.
    func exportRawSensorCSV() {
        rawCsvBusy = true
        let strapId = model.repo.deviceId
        Task {
            let since = Date().timeIntervalSince1970 - 24 * 60 * 60
            guard let store = await model.repo.storeHandle() else {
                await MainActor.run {
                    rawCsvBusy = false
                    backupAlertTitle = String(localized: "Export failed")
                    backupAlertMessage = String(localized: "Couldn't open the local store.")
                    showBackupAlert = true
                }
                return
            }
            do {
                let url = try await store.exportRawCSV(deviceId: strapId, since: since)
                await MainActor.run {
                    rawCsvBusy = false
                    lastRawCsvURL = url
                    #if os(macOS)
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.commaSeparatedText]
                    panel.nameFieldStringValue = url.lastPathComponent
                    panel.canCreateDirectories = true
                    guard panel.runModal() == .OK, let dest = panel.url else { return }
                    let fm = FileManager.default
                    do {
                        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                        try fm.copyItem(at: url, to: dest)
                    } catch {
                        backupAlertTitle = String(localized: "Export failed")
                        backupAlertMessage = BackupProblemText.say(BackupProblemText.code(writing: error), restoring: false)
                        showBackupAlert = true
                    }
                    #else
                    FileExport.exportFile(at: url)
                    #endif
                }
            } catch {
                await MainActor.run {
                    rawCsvBusy = false
                    backupAlertTitle = String(localized: "Export failed")
                    backupAlertMessage = BackupProblemText.say(BackupProblemText.code(writing: error), restoring: false)
                    showBackupAlert = true
                }
            }
        }
    }

    @ViewBuilder
    var backupCard: some View {
        // "Your data" leads the page: what is recorded, where it is kept and every way it can leave,
        // before the actions that move it.
        yourDataEntry
        CounterpartSettingsEntry.learned
        if NoopVisualStyle.skin == .forge {
            backupGroups
        } else {
            backupClassicCard
        }
    }

    /// The way into `YourDataView`. A destination link: the page is not a
    /// `SettingsSubpage`, so no route or deep link has to learn about it.
    var yourDataEntry: some View {
        SettingsList {
            NavigationLink { YourDataView() } label: {
                HStack(spacing: 8) {
                    HStack(alignment: .center, spacing: SettingsListMetrics.gap) {
                        // What is recorded and where: written down, the journal topic.
                        SettingsTile(icon: SettingsIcon("hand.raised.fill", topic: .journal))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your data")
                                .font(.system(.body))
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("What is recorded, where it is kept and what can leave.")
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

    /// The new design's way to the one Backup page (decision 2026-12-08): the folder, the list of backups with
    /// their checks, and export and import of a file outside the folder all live there now.
    var backupGroups: some View {
        SettingsSection(
            icon: "externaldrive.fill",
            title: "Backup",
            blurb: "Every backup is one full file with everything NOOP holds. NOOP reads each one back after writing it."
        ) {
            SettingsNavRow(icon: (symbol: "externaldrive.fill.badge.icloud", id: "backupSync"),
                           title: "Backup",
                           subtitle: FolderBackup.isFailing ? "The last backups failed" : "Folder, daily backup, checks, export and import",
                           accessibilityLabel: "Open Backup",
                           route: .backupSync)
        }
    }

    var backupClassicCard: some View {
        SettingsSection(
            icon: "externaldrive.fill",
            title: "Backup & restore",
            blurb: "Move all your NOOP data to another machine. Export saves everything (history, sleeps, workouts, settings) to a single file you can copy across; import replaces \(Platform.deviceNounPhrase)'s data with a backup."
        ) {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                // Three labelled buttons must share a narrow iPhone row without wrapping mid-word
                // (the labels otherwise broke to one character per line). Equal width + shrink-to-fit
                // keeps each on a single line. On iPhone the SF Symbol icons were the main space-thief
                // (~90pt/button) and there's no room for them in a 3-up row, so we drop to icon-less
                // text there; macOS is wide enough to keep the icons. No trailing Spacer/ProgressView
                // inside this HStack — either would steal a share of the equal-width row. (#188)
                if NoopVisualStyle.skin == .forge {
                    // The new design lists the three actions as rows, as iOS Settings lists actions: each
                    // label stays whole in every language instead of shrinking into a third of a row.
                    VStack(spacing: 0) {
                        backupActionRow(String(localized: "Export…"), systemImage: "square.and.arrow.up") { runExport() }
                        rowDivider
                        backupActionRow(String(localized: "Import…"), systemImage: "square.and.arrow.down") { runImport() }
                        rowDivider
                        backupActionRow(String(localized: "Export CSV…"), systemImage: "tablecells") { runCsvExport() }
                    }
                    .disabled(backupBusy)
                } else {
                    HStack(spacing: NoopMetrics.space3) {
                        Button {
                            runExport()
                        } label: {
                            backupButtonLabel(String(localized: "Export…"), systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                        .disabled(backupBusy)

                        Button {
                            runImport()
                        } label: {
                            backupButtonLabel(String(localized: "Import…"), systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                        .disabled(backupBusy)

                        Button {
                            runCsvExport()
                        } label: {
                            backupButtonLabel(String(localized: "Export CSV…"), systemImage: "tablecells")
                        }
                        .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
                        .disabled(backupBusy)
                    }
                }

                if backupBusy {
                    HStack(spacing: NoopMetrics.space2) {
                        ProgressView().controlSize(.small)
                        Text("Working…")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(StrandPalette.textTertiary)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text("Importing overwrites everything currently on \(Platform.deviceNounPhrase). Your old data is kept in a side file just in case. NOOP needs a relaunch for an import to take effect. Export CSV writes a WHOOP-format zip of your days, sleeps, workouts and journal that re-imports into NOOP on Mac, iPhone, or Android. On-device computed rows are marked APPROXIMATE in its Source column; the full backup stays the lossless restore path.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // #644: .noopbak is a plain ZIP, not an encrypted container — anyone who gets the file
                // can open it in any archive tool. Say so plainly next to the Export button, rather than
                // let people assume the file itself is protected once it leaves the device (e.g. dropped
                // into a cloud-synced folder).
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text("This is a plain, unencrypted archive — anyone who gets the file can open it with any zip tool. Store it somewhere you trust.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Reach the scheduled / folder-based Backup & Sync screen (back up to a chosen folder on
                // demand or about once a day, restore from a snapshot in that folder).
                SettingsNavRow(icon: (symbol: "externaldrive.fill.badge.icloud", id: "backupSync"),
                               title: NoopVisualStyle.skin == .forge ? "Backup & Sync to a folder" : "Backup & Sync to a folder…",
                               subtitle: NoopVisualStyle.skin == .forge ? "Daily dated backup into a folder" : nil,
                               accessibilityLabel: "Open Backup and Sync to a folder",
                               route: .backupSync)
            }
        }
    }

    // Equal-width, single-line label for the three Backup buttons. iPhone is too narrow to fit
    // an icon + text three-up, so it goes icon-less there; macOS keeps the SF Symbol. (#188)
    @ViewBuilder
    func backupButtonLabel(_ title: String, systemImage: String) -> some View {
        // The NoopButtonStyle (fullWidth) owns the width + padding; the label just supplies the
        // content and the single-line shrink-to-fit so the 3-up iPhone row never wraps mid-word (#188).
        #if os(macOS)
        Label(title, systemImage: systemImage)
            .lineLimit(1).minimumScaleFactor(0.7)
        #else
        Text(title)
            .lineLimit(1).minimumScaleFactor(0.6)
        #endif
    }

    func runExport() {
        backupBusy = true
        Task {
            let result = await DataBackup.runExport(checkpoint: { await model.repo.checkpointForBackup() })
            handleBackup(result)
        }
    }

    func runImport(allowOversize: Bool = false) {
        backupBusy = true
        Task {
            let result = await DataBackup.runImport(allowOversize: allowOversize)
            handleBackup(result)
        }
    }

    func runCsvExport() {
        backupBusy = true
        Task {
            let result = await CsvExport.run(repo: model.repo)
            backupBusy = false
            switch result {
            case .cancelled:
                return
            case .exported(let url):
                backupAlertTitle = String(localized: "CSV exported")
                backupAlertMessage = String(localized: "Saved to \(url.lastPathComponent). The zip re-imports into NOOP (Data Sources → WHOOP Export) on any Mac, iPhone, or Android device.")
                showBackupAlert = true
            case .failure(let message):
                backupAlertTitle = String(localized: "Export problem")
                backupAlertMessage = message
                showBackupAlert = true
            }
        }
    }

    @MainActor
    func handleBackup(_ result: DataBackup.BackupResult) {
        backupBusy = false
        switch result {
        case .cancelled:
            return
        case .exported(let url):
            backupAlertTitle = String(localized: "Backup exported")
            backupAlertMessage = String(localized: "Saved to \(url.lastPathComponent). Copy this file to your other \(Platform.deviceNoun) and use Import there to restore everything.")
            showBackupAlert = true
        case .exportedOversize(let url, let bytes, let limit):
            // #1807: the file is written and worth keeping — say so first, then say what restoring it
            // will ask for. The old behaviour said nothing here and refused at restore, which is the
            // one moment the original is already gone.
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            backupAlertTitle = String(localized: "Backup exported")
            backupAlertMessage = String(localized: "Saved to \(url.lastPathComponent). Your database is \(size), over the \(cap) NOOP restores without asking — the backup is complete and valid, and restoring it will ask you to confirm once.")
            showBackupAlert = true
        case .restoreTooLarge(let name, let limit):
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            oversizeRestoreMessage = String(localized: "\(name) is larger than the \(cap) NOOP restores without asking. That limit guards against a malicious archive expanding to fill this \(Platform.deviceNoun) — a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again.")
            showOversizeRestoreConfirm = true
        case .imported:
            backupAlertTitle = String(localized: "Backup imported")
            backupAlertMessage = String(localized: "Your data has been restored. Quit and reopen NOOP for it to take effect.")
            showBackupAlert = true
        case .failure(let message):
            backupAlertTitle = String(localized: "Backup problem")
            backupAlertMessage = message
            showBackupAlert = true
        }
    }
}

/// Restarting the strap, always in sight (Android `RestartStrapRow`). Where it cannot work, the row says why instead of
/// missing: a WHOOP 4.0 has no command for it, and without a link nothing reaches the strap.
struct StrapRestartRow: View {
    let linked: Bool
    let isWhoop4: Bool
    let restart: () -> Void
    @State private var asking = false

    private var hint: Text {
        if !linked { return Text("Connect your strap first.") }
        if isWhoop4 { return Text("A WHOOP 4.0 can't be restarted from the app.") }
        return Text("Disconnects for about 30 seconds, then reconnects on its own. Your recorded data is kept.")
    }

    var body: some View {
        SettingsSubAction(title: "Restart strap", hint: hint) { asking = true }
            .disabled(!linked || isWhoop4)
            .alert("Restart this strap?", isPresented: $asking) {
                Button("Cancel", role: .cancel) { }
                Button("Restart", action: restart)
            } message: {
                Text("Restart \("WHOOP")? It disconnects for about 30 seconds while it reboots, then reconnects on its own. Your recorded data is kept.")
            }
    }
}
