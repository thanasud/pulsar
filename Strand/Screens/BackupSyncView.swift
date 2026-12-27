import SwiftUI
import StrandDesign
import StrandCore

/// Backup: the one page for every backup (decision 2026-12-08). Pick a folder, turn on the daily backup (an
/// on-launch catch-up), back up now, see each backup in the folder with what NOOP knows about it (checked,
/// thoroughly checked, not yet checked, damaged), check one thoroughly or restore it, and, at the bottom,
/// export or import a file outside the folder. Daily and Back up now write the same full `.noopbak` file.
/// Point the folder at Google Drive / iCloud / Dropbox for off-device sync with no in-app cloud account.
/// The Apple mirror of the Android `ForgeSettingsBackupSync`.
struct BackupSyncView: View {
    @EnvironmentObject var model: AppModel

    @State private var auto = FolderBackup.autoEnabled
    @State private var folderLabel = FolderBackup.folderLabel()
    @State private var lastMs = FolderBackup.lastBackupMs
    @State private var keep = FolderBackup.keepCount
    /// What runs right now, so its word stands on its own button; everything else waits.
    private enum BusyAction: Equatable {
        case backingUp, exporting, importing, exportingCSV
        /// The name of the backup.
        case restoring(String), checking(String)
        /// A folder picker or a copy, which show themselves.
        case folder
    }
    @State private var busyAction: BusyAction?
    @State private var busySince = Date()
    private var busy: Bool { busyAction != nil }
    @State private var placement = FolderBackup.placement()

    // Result alert (backup outcome / restore outcome).
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    // Restore-from-folder flow (must-fix #1 + #2): a sheet lists the folder's snapshots; choosing one
    // arms a destructive confirmation; only confirming runs the overwrite.
    @State private var showRestoreSheet = false
    @State private var snapshots: [FolderBackup.Snapshot] = []
    @State private var pendingRestore: FolderBackup.Snapshot?
    @State private var confirmRestore = false

    // The list of backups on the page and the actions on one of them.
    @State private var listed: [FolderBackup.Snapshot] = []
    @State private var failing = FolderBackup.isFailing
    @State private var chosen: FolderBackup.Snapshot?
    // Import of a file from outside the folder that is over the size NOOP restores without asking (#1807).
    @State private var showOversizeImport = false
    @State private var oversizeImportMessage = ""
    /// "Undo restore" from the safety copy written before the last restore (package E), or nil.
    @State private var undoOffer: RestoreSafetyNet.Record?
    @State private var confirmUndo = false
    @State private var confirmKeep = false
    /// A restore that stopped because the safety copy could not be written, to offer it without one.
    @State private var safetyStop: SafetyStop?
    @State private var safetyStopMessage = ""
    @State private var lastImportOversize = false
    /// After a restore: the database changed under the running app, which has to start again.
    @State private var showRestart = false
    @State private var restartTitle = ""

    private enum SafetyStop: Equatable {
        case folder(FolderBackup.Snapshot)
        case file(allowOversize: Bool)
    }

    var body: some View {
        ScreenScaffold(
            title: NoopVisualStyle.skin == .forge ? "Backup" : "Backup & Sync",
            subtitle: NoopVisualStyle.skin == .forge
                ? "Every backup is one full file with everything NOOP holds. NOOP reads each one back after writing it."
                : "Save a full backup to a folder you choose - point it at Google Drive, iCloud or Dropbox for off-device sync."
        ) {
            if NoopVisualStyle.skin == .forge {
                forgeBody
            } else {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                folderCard
                autoCard
                restoreCard
            }
            }
        }
        // Result of a backup or a restore.
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(alertMessage) }
        .task {
            reloadList()
            undoOffer = RestoreSafetyCopy.offer()
        }
        .onChangeCompat(of: folderLabel) { _ in reloadList() }
        // What to do with one backup in the list.
        .confirmationDialog(chosen.map { primaryLabel($0) } ?? "", isPresented: Binding(
            get: { chosen != nil }, set: { if !$0 { chosen = nil } }
        ), titleVisibility: .visible, presenting: chosen) { snap in
            Button("Check thoroughly") { runThoroughCheck(snap) }
            Button("Restore this backup", role: .destructive) {
                pendingRestore = snap
                confirmRestore = true
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Check thoroughly restores the backup into a throwaway copy and opens it. Your data is not touched.")
        }
        // Title and buttons reuse catalogue strings that already carry every locale (#1807, as in Settings).
        .alert("Backup problem", isPresented: $showOversizeImport) {
            Button("Restore") { runImport(allowOversize: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(oversizeImportMessage) }
        // Pick which snapshot to restore - the folder's own snapshots, newest first (must-fix #1).
        .sheet(isPresented: $showRestoreSheet) {
            RestorePickerSheet(snapshots: snapshots) { chosen in
                showRestoreSheet = false
                pendingRestore = chosen
                if chosen != nil { confirmRestore = true }
            }
        }
        // Explicit in-app destructive confirmation BEFORE any overwrite (must-fix #2). NOOP saves a copy of what it
        // holds first, so the restore can be undone from this page (package E).
        .alert("Restore this backup?", isPresented: $confirmRestore, presenting: pendingRestore) { snap in
            Button("Replace all data", role: .destructive) { runRestore(snap) }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: { snap in
            // A hand-named file with no resolved date (timeMs 0) confirms by NAME, not "1 Jan 1970".
            Text(snap.timeMs > 0
                ? "Replace all current data with the backup from \(absoluteTime(snap.timeMs))? NOOP saves a copy of your current data first, so you can undo it here."
                : "Replace all current data with the backup \(snap.name)? NOOP saves a copy of your current data first, so you can undo it here.")
        }
        // The copy could not be written: the restore did not run. It can still run without one, said plainly.
        .alert("No copy of your current data", isPresented: Binding(
            get: { safetyStop != nil }, set: { if !$0 { safetyStop = nil } }
        ), presenting: safetyStop) { stop in
            Button("Restore without a copy", role: .destructive) {
                safetyStop = nil
                switch stop {
                case .folder(let snap): runRestore(snap, withSafetyCopy: false)
                case .file(let allowOversize): runImport(allowOversize: allowOversize, withSafetyCopy: false)
                }
            }
            Button("Cancel", role: .cancel) { safetyStop = nil }
        } message: { _ in
            Text("\(safetyStopMessage)\n\nWithout a copy the restore cannot be undone.")
        }
        // The database changed under the running app; a fresh start opens it (`AppRestart`).
        .alert(restartTitle, isPresented: $showRestart) {
            Button { AppRestart.now() } label: { AppRestart.buttonTitle }
            Button("Later", role: .cancel) {}
        } message: {
            AppRestart.explanation
        }
        .alert("Undo the restore?", isPresented: $confirmUndo) {
            Button("Undo restore", role: .destructive) { runUndo() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This puts back what NOOP held before the restore and replaces what the restore brought.")
        }
        .alert("Keep the restored data?", isPresented: $confirmKeep) {
            Button("Remove the copy", role: .destructive) {
                RestoreSafetyCopy.discard()
                undoOffer = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The copy from before the restore is removed, and the restore can no longer be undone.")
        }
    }

    // MARK: - New design

    /// The state first (when the last backup ran, whether backups run by themselves), then where they go,
    /// the two ways a backup is made, and restore apart, last. The new design's cards draw the line
    /// between their rows themselves, so nothing here adds a `Divider`: one would become a row of its own.
    private var forgeBody: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
            forgeStateCard
            // A sideloaded build near the end of its signing: back up before installing it again (package E).
            ReinstallReminderLine()
            if let offer = undoOffer {
                undoGroup(offer)
            }
            SettingsSubGroup(title: "Backup folder") {
                Text(folderLabel ?? String(localized: "No folder chosen yet."))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                NoopButton(folderLabel == nil ? "Choose folder" : "Change folder", kind: .secondary, fullWidth: true) {
                    chooseFolder()
                }
                .disabled(busy)
                #if os(iOS)
                if placement == .deviceOnly {
                    BackupDeviceOnlyNotice(busy: busy, onMove: moveToICloud, onSaveCopy: saveCopy)
                }
                if !FolderBackup.useInternalFolder {
                    Button("Use NOOP's own folder (browse in Files)") { useNoopFolder() }
                        .font(SettingsRowFont.value.weight(.semibold))
                        .foregroundStyle(StrandPalette.accent)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
                #endif
                Label {
                    Text("These backups are unencrypted too. If this folder syncs to Drive, Dropbox or iCloud, the readable file goes there as well — only point it at a service you trust.")
                        .settingsCaption()
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                }
            }
            SettingsSubGroup(
                title: "Backing up",
                note: Text("The daily backup and Back up now write the same full file: strap history, sleeps, workouts, journal and settings.")
            ) {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    SettingsSubToggle(title: "Daily auto-backup", isOn: $auto)
                        .disabled(folderLabel == nil)
                        .onChangeCompat(of: auto) { on in FolderBackup.autoEnabled = on }
                    Text("About once a day, when you open NOOP. Older backups beyond the number below are removed, oldest first.")
                        .settingsCaption()
                }
                HStack {
                    Text("Keep last snapshots").foregroundStyle(StrandPalette.textPrimary)
                    Spacer()
                    Picker("Keep last snapshots", selection: $keep) {
                        ForEach(FolderBackup.keepOptions, id: \.self) { n in Text(verbatim: "\(n)").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu)
                    .onChangeCompat(of: keep) { n in FolderBackup.keepCount = n }
                }
                .frame(minHeight: 44)
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    Text("A backup right away, for example before you change phones or try something new.")
                        .settingsCaption()
                    NoopButton(busyAction == .backingUp ? "Backing up…" : "Back up now", systemImage: "icloud.and.arrow.up", kind: .primary, fullWidth: true) {
                        backupNow()
                    }
                    .disabled(folderLabel == nil || busy)
                    if busyAction == .backingUp { runningNote }
                }
                .padding(.vertical, NoopMetrics.space1)
            }
            if folderLabel != nil {
                backupListGroup
            }
            SettingsSubGroup(
                title: "Other files",
                note: Text("Import replaces everything on \(Platform.deviceNounPhrase). The file is not encrypted.")
            ) {
<<<<<<< HEAD
                backupActionRow("Export…", .exporting, "Exporting…", systemImage: "square.and.arrow.up") { runExport() }
                backupActionRow("Import…", .importing, "Importing…", systemImage: "square.and.arrow.down") { runImport() }
                backupActionRow("Export CSV…", .exportingCSV, "Exporting…", systemImage: "tablecells") { runCsvExport() }
=======
                // Every action here is the water topic, so each but the first names a free hue: no colour twice.
                backupActionRow("Export…", systemImage: "square.and.arrow.up") { runExport() }
                backupActionRow("Import…", systemImage: "square.and.arrow.down", hue: .blue) { runImport() }
                // Everything as readable files, for keeping and reading rather than for moving (package E).
                NavigationLink(destination: ExportEverythingView()) {
                    SettingsLinkLabel(icon: SettingsIcon("doc.zipper", hue: .indigo), title: Text("Export everything"),
                                      info: Text("Every kind of record as a file you can open, in one ZIP."))
                }
                .buttonStyle(.plain)
                backupActionRow("Export CSV…", systemImage: "tablecells", hue: .green) { runCsvExport() }
>>>>>>> v13.2.0-dx
            }
            .disabled(busy)
        }
    }

    /// "Undo restore": what NOOP held before the last restore, saved just before it (package E).
    private func undoGroup(_ offer: RestoreSafetyNet.Record) -> some View {
        SettingsSubGroup(
            title: "Undo restore",
            note: Text("NOOP saved a copy of your data just before the restore on \(absoluteTime(Int(offer.madeAt.timeIntervalSince1970 * 1000))). It stays here for 30 days.")
        ) {
            backupActionRow("Undo restore", systemImage: "arrow.uturn.backward", hue: .orange) { confirmUndo = true }
            backupActionRow("Keep the restored data", systemImage: "checkmark", hue: .mint) { confirmKeep = true }
        }
        .disabled(busy)
    }

    /// Every backup in the folder, newest first, each with its state. A tap offers the thorough check and
    /// the restore; the footer says what the states mean.
    private var backupListGroup: some View {
        SettingsSubGroup(
            title: "Your backups",
            footer: Text("Checked: read back in full after it was written, and again once a week while it is on \(Platform.deviceNounPhrase). Thoroughly checked: restored once into a throwaway copy that opened without a fault. Not yet checked: made before NOOP checked backups, or not read back yet. Damaged: its contents are no longer what was saved, so it cannot be restored.")
        ) {
            if listed.isEmpty {
                Text("No backups in this folder yet.")
                    .settingsCaption()
                    .frame(minHeight: 44, alignment: .leading)
            } else {
                ForEach(listed) { snap in
                    Button { chosen = snap } label: { backupRow(snap) }
                        .buttonStyle(.plain)
                        .disabled(busy)
                }
            }
        }
    }

    private func backupRow(_ snap: FolderBackup.Snapshot) -> some View {
        let look = stateLook(snap.state)
        let checking = busyAction == .checking(snap.name), restoring = busyAction == .restoring(snap.name)
        return HStack(alignment: .center, spacing: SettingsListMetrics.gap) {
            Image(systemName: look.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(look.color)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(primaryLabel(snap))
                    .font(SettingsRowFont.title)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .monospacedDigit()
                Text(checking ? String(localized: "Checking…") : restoring ? String(localized: "Restoring…")
                     : rowDetail(snap, look: look))
                    .settingsCaption()
                    .foregroundStyle(snap.state == .damaged ? StrandPalette.statusCritical : StrandPalette.textSecondary)
                if checking || restoring { runningNote }
            }
            Spacer(minLength: 0)
            if checking || restoring {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func rowDetail(_ snap: FolderBackup.Snapshot, look: (symbol: String, color: Color, word: String)) -> String {
        var parts = [look.word]
        if snap.size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: snap.size, countStyle: .file)) }
        if !snap.onDevice { parts.append(String(localized: "in iCloud")) }
        return parts.joined(separator: " · ")
    }

    private func stateLook(_ state: BackupChecks.State) -> (symbol: String, color: Color, word: String) {
        switch state {
        case .checked:
            return ("checkmark.circle.fill", StrandPalette.statusPositive, String(localized: "Checked"))
        case .thoroughlyChecked:
            return ("checkmark.seal.fill", StrandPalette.statusPositive, String(localized: "Thoroughly checked"))
        case .notChecked:
            return ("circle.dashed", StrandPalette.textTertiary, String(localized: "Not yet checked"))
        case .damaged:
            return ("xmark.octagon.fill", StrandPalette.statusCritical, String(localized: "Damaged"))
        }
    }

    /// One action row at the bottom, as Settings listed them before they moved here.
<<<<<<< HEAD
    private func backupActionRow(_ title: LocalizedStringKey, _ kind: BusyAction, _ word: LocalizedStringKey,
                                 systemImage: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Button(action: action) {
                SettingsLinkLabel(icon: SettingsIcon(systemImage), title: Text(busyAction == kind ? word : title))
            }
            .buttonStyle(.plain)
            if busyAction == kind { runningNote }
=======
    private func backupActionRow(_ title: LocalizedStringKey, systemImage: String, hue: AppleInspiredColorRole? = nil,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsLinkLabel(icon: SettingsIcon(systemImage, hue: hue), title: Text(title))
>>>>>>> v13.2.0-dx
        }
    }

    private var runningNote: some View { RunningNote("Keep Pulsar open.", since: busySince) }

    private func begin(_ action: BusyAction) {
        busySince = Date()
        busyAction = action
    }

    /// The page's one readout of the backup state: when the last one ran (date and time, or none yet),
    /// whether backups run by themselves, and a warning when they should have but have not.
    private var forgeStateCard: some View {
        let stale = auto && folderLabel != nil && lastMs > 0
            && BackupSync.isBackupStale(lastBackupMs: lastMs, nowMs: Int(Date().timeIntervalSince1970 * 1000.0))
        return SettingsList {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .center, spacing: SettingsListMetrics.gap) {
                    // A status, not a topic: the shield says how the backups stand in the status colours.
                    SettingsTile(icon: SettingsIcon(failing ? "exclamationmark.shield.fill" : (lastMs > 0 ? "checkmark.shield.fill" : "externaldrive.fill"),
                                                    tint: failing ? Optional(StrandPalette.statusCritical)
                                                        : (lastMs > 0 ? Optional(StrandPalette.statusPositive) : nil)),
                                 size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last backup")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                        Text(lastMs > 0 ? absoluteTime(lastMs) : String(localized: "None yet"))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                Label {
                    Text(autoStateLine).settingsCaption()
                } icon: {
                    Image(systemName: auto && folderLabel != nil ? "clock.arrow.circlepath" : "pause.circle")
                        .foregroundStyle(auto && folderLabel != nil ? StrandPalette.statusPositive : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
                if failing {
                    Label {
                        Text(verbatim: FolderBackup.lastFailureMessage
                            ?? String(localized: "The last backups failed. Check that the backup folder is still there, then tap Back up now."))
                            .settingsCaption()
                            .foregroundStyle(StrandPalette.statusCritical)
                    } icon: {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(StrandPalette.statusCritical)
                            .accessibilityHidden(true)
                    }
                }
                if listed.contains(where: { $0.state == .damaged }) {
                    Label {
                        Text("A backup in your list is damaged. The others are not affected by it.")
                            .settingsCaption()
                            .foregroundStyle(StrandPalette.statusCritical)
                    } icon: {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(StrandPalette.statusCritical)
                            .accessibilityHidden(true)
                    }
                }
                if stale {
                    Label {
                        Text("Auto-backup hasn't run in a few days. Check the backup folder is still available — a moved or disconnected cloud folder stops backups silently.")
                            .settingsCaption()
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(.vertical, NoopMetrics.space2)
        }
    }

    private var autoStateLine: String {
        // The switch below can be on before a folder exists; the line then says what it is waiting for,
        // so the head and the switch never read as two different answers.
        if folderLabel == nil {
            return auto ? String(localized: "Daily backups start once you choose a folder.")
                        : String(localized: "Automatic backups are off until you choose a folder.")
        }
        return auto ? String(localized: "Automatic backups are on, about once a day.")
                    : String(localized: "Automatic backups are off.")
    }

    // MARK: - Cards

    private var folderCard: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .appleInspiredMenuIcon("backupSync")
                        .accessibilityHidden(true)
                    Text("Backup folder")
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                }
                Text(folderLabel.map { String(localized: "Saving to: \($0)") }
                     ?? String(localized: "No folder chosen yet. Pick one your cloud app already syncs, or any local folder."))
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                if placement == .deviceOnly {
                    BackupDeviceOnlyNotice(busy: busy, onMove: moveToICloud, onSaveCopy: saveCopy)
                }
                #endif
                Text("Tip: choose a folder in iCloud Drive and your backups sync to all your Apple devices automatically, no account setup needed.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                // #644: these .noopbak snapshots are a plain, unencrypted ZIP — pointing this folder at
                // a cloud sync app (per the tip above) also uploads that readable file there. Say so
                // plainly next to the folder picker, before anyone turns auto-backup on.
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .font(.system(size: 12))
                        .accessibilityHidden(true)
                    Text("These backups are unencrypted too. If this folder syncs to Drive, Dropbox or iCloud, the readable file goes there as well — only point it at a service you trust.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopButton(folderLabel == nil ? "Choose folder" : "Change folder",
                           systemImage: "folder", kind: .secondary) { chooseFolder() }
                    .disabled(busy)
                #if os(iOS)
                // #52: some iOS 26 users can't select a folder in the system picker (its "Open" button
                // never fires). This backs up inside NOOP's own Files-visible folder instead — no picker.
                if !FolderBackup.useInternalFolder {
                    NoopButton("Use NOOP's own folder (browse in Files)",
                               systemImage: "iphone", kind: .tertiary) { useNoopFolder() }
                        .disabled(busy)
                }
                #endif
            }
        }
    }

    private var autoCard: some View {
        StrandCard(padding: 20, tint: auto && folderLabel != nil ? StrandPalette.accent : nil) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .appleInspiredMenuIcon("backupSync")
                                .accessibilityHidden(true)
                            Text("Daily auto-backup")
                                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                        }
                        Text("Backs up to your folder about once a day and keeps the latest \(keep). On this platform it runs when you next open NOOP.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle("Daily auto-backup", isOn: $auto)
                        .labelsHidden().toggleStyle(.switch).appleInspiredTint("backupSync")
                        .disabled(folderLabel == nil)
                        .onChangeCompat(of: auto) { on in FolderBackup.autoEnabled = on }
                }
                // Retention: how many dated snapshots to keep. Wired to FolderBackup.keepCount; the next
                // backup prunes the oldest beyond this count (BackupSync.snapshotsToPrune, unchanged).
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep last snapshots")
                            .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                        Text("Older backups beyond this many are pruned, oldest first (≈ that many days). If data ever corrupts, restore the newest.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Picker("Keep last snapshots", selection: $keep) {
                        ForEach(FolderBackup.keepOptions, id: \.self) { n in Text("\(n)").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu).appleInspiredTint("backupSync")
                    .onChangeCompat(of: keep) { n in FolderBackup.keepCount = n }
                }
                Text(lastMs > 0 ? "Last backup: \(relativeTime(lastMs))" : "No backup yet.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                // Auto is ON but the last SUCCESSFUL backup is stale — the on-launch catch-up isn't landing
                // (a moved/disconnected cloud folder stops backups silently, or NOOP hasn't been opened).
                // Surface it so a silently-failing auto-backup is visible, not discovered only at restore.
                // `lastMs > 0` excludes the never-backed-up state (the "No backup yet." line above owns that,
                // and it would otherwise false-fire the moment auto is switched on, before the first backup).
                if auto, folderLabel != nil, lastMs > 0,
                   BackupSync.isBackupStale(lastBackupMs: lastMs,
                                            nowMs: Int(Date().timeIntervalSince1970 * 1000.0)) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StrandPalette.statusWarningForeground)
                            .font(.system(size: 12))
                            .accessibilityHidden(true)
                        Text("Auto-backup hasn't run in a few days. Check the backup folder is still available — a moved or disconnected cloud folder stops backups silently.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.statusWarningForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                NoopButton(busyAction == .backingUp ? "Backing up…" : "Back up now",
                           systemImage: "icloud.and.arrow.up", kind: .primary, fullWidth: true) { backupNow() }
                    .disabled(folderLabel == nil || busy)
                if busyAction == .backingUp { runningNote }
            }
        }
    }

    private var restoring: Bool {
        if case .restoring = busyAction { return true }
        return false
    }

    private var restoreCard: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .appleInspiredMenuIcon("backupSync")
                        .accessibilityHidden(true)
                    Text("Restore")
                        .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                }
                Text("Replace this device's data with one of the backups in your folder. This overwrites current data, so back up first if you're unsure.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                NoopButton(restoring ? "Restoring…" : "Restore from a backup…", systemImage: "arrow.uturn.backward", kind: .secondary) {
                    openRestorePicker()
                }
                .disabled(folderLabel == nil || busy)
                if restoring { runningNote }
            }
        }
    }

    // MARK: - Actions

    private func chooseFolder() {
        #if os(macOS)
        if FolderBackup.pickFolder() != nil { folderLabel = FolderBackup.folderLabel(); placement = FolderBackup.placement() }
        #else
        // #1000a assumed the iOS picker was refusing to ENABLE its Select button, leaving the user with
        // only Cancel. #2356 disproved that for at least one case: a reporter's log shows the delegate
        // firing after they picked an iCloud folder and pressed Open, so the button worked and iOS
        // declined the grant instead. Both still arrive here as nil, and UIKit gives us nothing to tell
        // them apart, which is exactly why the alert below describes the outcome rather than a cause.
        // Keep it that way: the previous guess is what sent the last investigation at the wrong failure.
        // Mildly chatty on a genuine Cancel; honest and actionable whenever no folder comes back.
        // `busy` guards against a double-tap stacking a second picker presentation on top of the first.
        // Cleared in a `defer` so it is cleared on ANY exit, mirroring the #961 fix in SettingsView.
        // It matters more here than there: EVERY control on this screen is `.disabled(busy)`, so a
        // pick that never returns did not merely wedge one button — it wedged "Choose folder", "Back
        // up now", Restore AND the "Use NOOP's own folder" fallback, i.e. the whole screen, with no
        // message. That reads exactly like "I can't select a backup folder", and it also disabled the
        // escape hatch we point people at. DocumentPicker now guarantees the continuation resumes,
        // but the flag must not depend on that promise holding.
        begin(.folder)
        Task {
            defer { busyAction = nil }
            let picked = await FolderBackup.pickFolder()
            if picked != nil {
                folderLabel = FolderBackup.folderLabel()
                placement = FolderBackup.placement()
            } else if !FolderBackup.useInternalFolder {
                // Only nag when there's no working destination. If the internal fallback is already
                // active, a cancelled picker changed nothing — and the button the message points at is
                // hidden, so alerting here would send the user chasing a control that isn't shown.
                alertTitle = String(localized: "No folder selected")
                alertMessage = String(localized: "NOOP didn't get a folder back from the picker. If the Open button won't do anything, tap \"Use NOOP's own folder\" below to back up inside NOOP instead — you can read those backups from the Files app.")
                showAlert = true
            }
        }
        #endif
    }

    #if os(iOS)
    // #52: picker-free fallback. Back up inside NOOP's own Files-visible folder (On My iPhone → NOOP →
    // Backups). No folder picker, no security-scoped bookmark — works even where the picker won't select.
    private func useNoopFolder() {
        FolderBackup.useNoopFolder()
        folderLabel = FolderBackup.folderLabel()
        placement = FolderBackup.placement()
        alertTitle = String(localized: "Using NOOP's folder")
        alertMessage = String(localized: "Backups will be saved inside NOOP. Open the Files app → On My iPhone → NOOP → Backups to see them, or drag that folder into iCloud Drive to read it on your Mac. To use a different folder later, tap Change folder.")
        showAlert = true
    }

    /// Moves the backup folder out of NOOP's container and copies the backups already made. The alert
    /// names the outcome, never a cause: a nil from the picker is a Cancel and a refused grant alike.
    private func moveToICloud() {
        begin(.folder)
        Task {
            defer { busyAction = nil }
            let outcome = await FolderBackup.moveToPickedFolder()
            folderLabel = FolderBackup.folderLabel()
            placement = FolderBackup.placement()
            switch outcome {
            case .cancelled:
                alertTitle = String(localized: "No folder selected")
                alertMessage = String(localized: "If the Open button does nothing, tap Save a copy instead to put your newest backup in iCloud Drive.")
            case .stillDeviceOnly:
                alertTitle = String(localized: "That folder is inside NOOP too")
                alertMessage = String(localized: "It would be deleted along with NOOP. Pick a folder in iCloud Drive, or tap Save a copy instead.")
            case .moved(let copied, let failed):
                let label = folderLabel ?? String(localized: "iCloud Drive")
                alertTitle = String(localized: "Backups moved")
                if failed > 0 {
                    alertMessage = String(localized: "NOOP now backs up to \(label). Some earlier backups could not be copied; they are still in NOOP's own folder.")
                } else if copied > 0 {
                    alertMessage = String(localized: "NOOP now backs up to \(label). Your earlier backups were copied there.")
                } else {
                    alertMessage = String(localized: "NOOP now backs up to \(label).")
                }
            }
            showAlert = true
        }
    }

    /// The export sheet fallback for an iPhone whose folder picker will not open a folder (#52).
    private func saveCopy() {
        begin(.folder)
        Task {
            defer { busyAction = nil }
            switch await FolderBackup.saveNewestCopy() {
            case .some(true):
                alertTitle = String(localized: "Copy saved")
                alertMessage = String(localized: "This copy does not update by itself. NOOP keeps backing up to its own folder, so save a new copy now and then.")
            case .some(false):
                alertTitle = String(localized: "No backup to copy yet")
                alertMessage = String(localized: "Tap Back up now first, then save a copy.")
            case .none:
                return
            }
            showAlert = true
        }
    }
    #endif

    private func backupNow() {
        begin(.backingUp)
        Task {
            ScreenIdle.hold(.backup, true)
            defer { busyAction = nil; ScreenIdle.hold(.backup, false) }   // any exit, incl. cancellation — see chooseFolder
            let result = await FolderBackup.backupNow(checkpoint: { await model.repo.checkpointForBackup() })
            await MainActor.run {
                lastMs = FolderBackup.lastBackupMs
                reloadList()
                alertTitle = result == .saved ? String(localized: "Backed up") : String(localized: "Backup problem")
                alertMessage = result.message
                    ?? String(localized: "Saved a backup to your folder and read it back in full: it is whole.")
                showAlert = true
            }
        }
    }

    private func openRestorePicker() {
        snapshots = FolderBackup.listSnapshots()
        if snapshots.isEmpty {
            alertTitle = String(localized: "No backups found")
            alertMessage = String(localized: "There are no NOOP backups in your folder yet. Use Back up now first.")
            showAlert = true
        } else {
            showRestoreSheet = true
        }
    }

    private func runRestore(_ snap: FolderBackup.Snapshot, withSafetyCopy: Bool = true) {
        pendingRestore = nil
        begin(.restoring(snap.name))
        Task {
<<<<<<< HEAD
            defer { busyAction = nil }   // any exit, incl. cancellation — see chooseFolder
=======
            defer { busy = false }   // any exit, incl. cancellation — see chooseFolder
            // The copy of what NOOP holds now, before anything is replaced (package E). Without it nothing runs
            // unless the wearer says so.
            if withSafetyCopy,
               case .failed(let why) = await RestoreSafetyCopy.write(checkpoint: { await model.repo.checkpointForBackup() }) {
                safetyStopMessage = RestoreSafetyCopy.stoppedText(why)
                safetyStop = .folder(snap)
                return
            }
            // No copy for this restore: one an earlier attempt left must not become its undo.
            if !withSafetyCopy { RestoreSafetyCopy.dropUnused() }
>>>>>>> v13.2.0-dx
            // The restore is synchronous file I/O; run it off the main actor so the UI stays responsive
            // for a large store, then report on the main actor.
            let result = await Task.detached(priority: .userInitiated) {
                FolderBackup.restore(snapshotNamed: snap.name)
            }.value
            await MainActor.run {
                switch result {
                case .imported:
                    reloadList()
                    undoOffer = RestoreSafetyCopy.offer()
                    restartTitle = String(localized: "Restored")
                    showRestart = true
                    return
                case .failure(let m):
                    alertTitle = String(localized: "Restore problem"); alertMessage = m
                case .restoreTooLarge(let name, let limit):
                    // #1807: recoverable, but not from here — this view restores a snapshot directly and
                    // has no confirm step to hang the override on. Point at the path that does, rather
                    // than leaving the user with a refusal and nowhere to go.
                    let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
                    alertTitle = String(localized: "Backup problem")
                    alertMessage = String(localized: "\(name) is larger than the \(cap) NOOP restores without asking. You can still restore it with Import… at the bottom of this page, which will ask you to confirm.")
                case .cancelled, .exported, .exportedOversize:
                    alertTitle = String(localized: "Restore problem"); alertMessage = String(localized: "Couldn't restore that backup.")
                }
                // Nothing was restored: a copy written for this attempt undoes nothing.
                RestoreSafetyCopy.dropUnused()
                reloadList()
                showAlert = true
            }
        }
    }

    /// Reads the folder again: the list, its states and whether backups keep failing.
    private func reloadList() {
        listed = folderLabel == nil ? [] : FolderBackup.listSnapshots()
        failing = FolderBackup.isFailing
    }

    private func runThoroughCheck(_ snap: FolderBackup.Snapshot) {
        begin(.checking(snap.name))
        Task {
            defer { busyAction = nil }
            let outcome = await Task.detached(priority: .userInitiated) {
                await FolderBackup.thoroughCheck(snap)
            }.value
            reloadList()
            switch outcome {
            case .passed:
                alertTitle = String(localized: "Backup checked thoroughly")
                alertMessage = String(localized: "This backup restored into a throwaway copy without a fault. Your data was not touched.")
            case .damaged:
                alertTitle = String(localized: "This backup is damaged")
                var message = String(localized: "It cannot be restored. Your current data was not touched.")
                if let usable = FolderBackup.newestUsableSnapshot(), usable.name != snap.name {
                    message += "\n\n" + FolderBackup.suggestion(for: usable)
                }
                alertMessage = message
            case .needsSpace(let needed, let free):
                let neededText = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
                let freeText = ByteCountFormatter.string(fromByteCount: max(free, 0), countStyle: .file)
                alertTitle = String(localized: "Not enough free space")
                alertMessage = String(localized: "Checking this backup thoroughly needs \(neededText) free for a moment. \(freeText) is free now. Nothing was checked.")
            case .couldNotCheck:
                alertTitle = String(localized: "Couldn't check this backup")
                alertMessage = String(localized: "NOOP couldn't read the file. If it is in iCloud, open the folder in Files once so it downloads, then try again.")
            }
            showAlert = true
        }
    }

    // MARK: - Export and import outside the folder (moved here from Settings, same strings)

    private func runExport() {
        begin(.exporting)
        Task {
            ScreenIdle.hold(.backup, true)
            defer { ScreenIdle.hold(.backup, false) }
            let result = await DataBackup.runExport(checkpoint: { await model.repo.checkpointForBackup() })
            handleFileResult(result)
        }
    }

<<<<<<< HEAD
    private func runImport(allowOversize: Bool = false) {
        begin(.importing)
=======
    private func runImport(allowOversize: Bool = false, withSafetyCopy: Bool = true) {
        busy = true
        lastImportOversize = allowOversize
        Task {
            let result = await DataBackup.runImport(
                allowOversize: allowOversize,
                safetyCheckpoint: withSafetyCopy ? { await model.repo.checkpointForBackup() } : nil)
            handleFileResult(result)
        }
    }

    /// Puts back the copy from before the last restore.
    private func runUndo() {
        busy = true
>>>>>>> v13.2.0-dx
        Task {
            defer { busy = false }
            let result = await Task.detached(priority: .userInitiated) { RestoreSafetyCopy.undo() }.value
            undoOffer = RestoreSafetyCopy.offer()
            switch result {
            case .imported:
                restartTitle = String(localized: "Restore undone")
                showRestart = true
            case .failure(let message):
                alertTitle = String(localized: "Restore problem")
                alertMessage = message
                showAlert = true
            case .cancelled, .exported, .exportedOversize, .restoreTooLarge:
                alertTitle = String(localized: "Restore problem")
                alertMessage = String(localized: "Couldn't restore that backup.")
                showAlert = true
            }
        }
    }

    private func runCsvExport() {
        begin(.exportingCSV)
        Task {
            let result = await CsvExport.run(repo: model.repo)
            busyAction = nil
            switch result {
            case .cancelled:
                return
            case .exported(let url):
                alertTitle = String(localized: "CSV exported")
                alertMessage = String(localized: "Saved to \(url.lastPathComponent). The zip re-imports into NOOP (Data Sources → WHOOP Export) on any Mac, iPhone, or Android device.")
            case .failure(let message):
                alertTitle = String(localized: "Export problem")
                alertMessage = message
            }
            showAlert = true
        }
    }

    @MainActor
    private func handleFileResult(_ result: DataBackup.BackupResult) {
        busyAction = nil
        switch result {
        case .cancelled:
            return
        case .exported(let url):
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Copy this file to your other \(Platform.deviceNoun) and use Import there to restore everything.")
        case .exportedOversize(let url, let bytes, let limit):
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Your database is \(size), over the \(cap) NOOP restores without asking — the backup is complete and valid, and restoring it will ask you to confirm once.")
        case .restoreTooLarge(let name, let limit):
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            oversizeImportMessage = String(localized: "\(name) is larger than the \(cap) NOOP restores without asking. That limit guards against a malicious archive expanding to fill this \(Platform.deviceNoun) — a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again.")
            showOversizeImport = true
            return
        case .imported:
            undoOffer = RestoreSafetyCopy.offer()
            restartTitle = String(localized: "Backup imported")
            showRestart = true
            return
        case .failure(let message):
            if message == RestoreSafetyCopy.lastStop {
                safetyStopMessage = message
                safetyStop = .file(allowOversize: lastImportOversize)
                return
            }
            alertTitle = String(localized: "Backup problem")
            var text = message
            // A file from outside the folder that turns out damaged: point at the newest whole one in the folder.
            if text == String(localized: "This backup file is damaged: its contents are no longer what was saved. Nothing was restored and your current data was left untouched. Try an earlier backup file."),
               let usable = FolderBackup.newestUsableSnapshot() {
                text += "\n\n" + FolderBackup.suggestion(for: usable)
            }
            alertMessage = text
        }
        showAlert = true
    }

    private func primaryLabel(_ snap: FolderBackup.Snapshot) -> String {
        snap.timeMs > 0 ? absoluteTime(snap.timeMs) : snap.name
    }

    // MARK: - Formatting

    private func relativeTime(_ ms: Int) -> String {
        let f = RelativeDateTimeFormatter()
        return f.localizedString(for: Date(timeIntervalSince1970: Double(ms) / 1000.0), relativeTo: Date())
    }

    private func absoluteTime(_ ms: Int) -> String {
        let f = DateFormatter()
        // #1821: localized DATE style untouched; only the hour cycle is the reader's.
        f.locale = AppClock.formattingLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}

/// The snapshot chooser shown before a restore (must-fix #1: pick from the folder, newest first).
/// Reports the chosen snapshot (or nil if dismissed) back to the host, which then arms the destructive
/// confirmation.
private struct RestorePickerSheet: View {
    let snapshots: [FolderBackup.Snapshot]
    let onChoose: (FolderBackup.Snapshot?) -> Void

    var body: some View {
        NavigationStack {
            List(snapshots) { snap in
                Button { onChoose(snap) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // A hand-named file whose date lookup failed has timeMs 0; show its name as the
                            // primary line rather than "1 Jan 1970". The filename subtitle then only repeats
                            // when we DO have a real date to head the row.
                            Text(primaryLabel(snap))
                                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                            if snap.timeMs > 0 {
                                Text(snap.name)
                                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .accessibilityLabel(accessibilityLabel(snap))
            }
            .navigationTitle("Choose a backup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onChoose(nil) }
                }
            }
        }
        // A macOS `.sheet` sizes to its content's ideal height, and a `List` inside a `NavigationStack`
        // reports a near-zero intrinsic height there — so without an explicit frame the sheet collapses
        // to just the title + Cancel and clips every row, leaving the user an empty "Choose a backup"
        // with backups that ARE in the folder (the caller only opens this sheet when the list is
        // non-empty). Give it a real size, the same way `AddDeviceWizard`/`HealthView` frame their macOS
        // sheets with a fixed size. iOS/iPadOS sheets already take a sensible height, so the frame is
        // macOS-only. A longer backup list scrolls within the List; a short one leaves trailing space. (#1093)
        #if os(macOS)
        .frame(width: 460, height: 420)
        #endif
    }

    /// The row's headline: a friendly date when we resolved one, else the filename (never the epoch date).
    private func primaryLabel(_ snap: FolderBackup.Snapshot) -> String {
        snap.timeMs > 0 ? absoluteTime(snap.timeMs) : snap.name
    }

    /// VoiceOver label: reads the resolved date when we have one, else the filename (no epoch date).
    private func accessibilityLabel(_ snap: FolderBackup.Snapshot) -> String {
        snap.timeMs > 0 ? String(localized: "Restore backup from \(absoluteTime(snap.timeMs))")
                        : String(localized: "Restore backup \(snap.name)")
    }

    private func absoluteTime(_ ms: Int) -> String {
        let f = DateFormatter()
        // #1821: localized DATE style untouched; only the hour cycle is the reader's. Second copy of
        // this helper in the file - a single-shot replace fixed only the first, which the sweep caught.
        f.locale = AppClock.formattingLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}

#if os(iOS)
/// Says that the backups sit in NOOP's own folder, which iOS deletes with the app, and offers the way
/// out: a folder in iCloud Drive, or a one-off copy where the folder picker will not open (#52).
/// Shown only while `FolderBackup.placement()` is `.deviceOnly`; the host owns both actions.
struct BackupDeviceOnlyNotice: View {
    let busy: Bool
    let onMove: () -> Void
    let onSaveCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Label {
                Text("Only on \(Platform.deviceNounPhrase)")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(StrandPalette.statusWarningForeground)
            }
            Text("Deleting NOOP deletes these backups too. Move them to iCloud Drive and they survive a reinstall.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            NoopButton("Move to iCloud Drive", systemImage: "icloud.and.arrow.up", kind: .primary, fullWidth: true) {
                onMove()
            }
            .disabled(busy)
            NoopButton("Save a copy instead", systemImage: "square.and.arrow.up", kind: .tertiary) {
                onSaveCopy()
            }
            .disabled(busy)
        }
        .padding(.vertical, NoopMetrics.space1)
    }
}
#endif
