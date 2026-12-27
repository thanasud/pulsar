package com.noop.ui.forge

import com.noop.ui.TimeChip
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.text.format.DateUtils
import android.text.format.Formatter
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Dangerous
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.TableChart
import androidx.compose.material.icons.rounded.Verified
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.core.BackupFailures
import com.noop.core.CoreBackupChecks
import com.noop.data.DataBackup
import com.noop.ingest.WhoopCsvExporter
import com.noop.ui.AppViewModel
import com.noop.ui.BackupSync
import com.noop.ui.BackupSyncPrefs
import com.noop.ui.uiString
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Settings subpage: Backup, the one page for every backup (iOS `BackupSyncView`, Forge body; decision 2026-12-08). The
// folder, the daily backup and Back up now, the list of backups with their checks (`CoreBackupChecks`), and export and
// import of a file outside the folder. Android keeps "Backup time" (A-17) and its SAF folder tip; the iOS "NOOP's own
// folder (Files)" and "Move to iCloud Drive" rows are PLATFORM and have no row here.

/** Retention choices of the "Keep last snapshots" menu, as the classic screen offers them. */
private val KEEP_OPTIONS = listOf(1, 3, 5, 7, 10, 14)

@Composable
internal fun BackupSyncSettingsPage(viewModel: AppViewModel, onBack: () -> Unit) {
    // The page's words come from the core (`backup.texts`), the same catalogue strings the iPhone page uses.
    var words by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    LaunchedEffect(Unit) { words = withContext(Dispatchers.IO) { CoreBackupChecks.texts() } }
    // "Export everything" opens over this page, as a pushed page does on the iPhone.
    var exportOpen by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    if (exportOpen) { ExportEverythingPage(onBack = { exportOpen = false }); return }
    SettingsColumn {
        PageTitle(words["title"] ?: stringResource(R.string.fsw4_backup_group), onBack)
        words["subtitle"]?.let {
            Text(it, style = Forge.type.subhead, color = Forge.sceneInk.secondary,
                 modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        }
        BackupSyncSettings(viewModel, words, onExportEverything = { exportOpen = true })
    }
}

/** One backup in the folder with what the core knows about it. */
private data class ListedBackup(val doc: BackupSync.SnapshotDoc, val state: String)

@Composable
private fun BackupSyncSettings(viewModel: AppViewModel, words: Map<String, String>, onExportEverything: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val colors = Forge.colors
    val backup = rememberBackupActions()

    var treeUri by remember { mutableStateOf(BackupSyncPrefs.treeUri(context)) }
    var auto by remember { mutableStateOf(BackupSyncPrefs.autoEnabled(context)) }
    var lastMs by remember { mutableStateOf(BackupSyncPrefs.lastBackupMs(context)) }
    var busy by remember { mutableStateOf(false) }
    var backupFailure by remember { mutableStateOf<String?>(null) }
    var keep by remember { mutableStateOf(BackupSyncPrefs.keepCount(context)) }
    var keepMenu by remember { mutableStateOf(false) }
    var backupMinute by remember { mutableStateOf(BackupSyncPrefs.backupMinute(context)) }
    var listed by remember { mutableStateOf<List<ListedBackup>>(emptyList()) }
    // Whether the chosen folder was listed: before that an empty list is not "no backups".
    var listRead by remember { mutableStateOf(false) }
    var usable by remember { mutableStateOf<BackupSync.SnapshotDoc?>(null) }
    var failing by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<ListedBackup?>(null) }
    var checking by remember { mutableStateOf<String?>(null) }
    var pendingRestore by remember { mutableStateOf<Pair<String, ListedBackup?>?>(null) }
    var pendingRestoreUri by remember { mutableStateOf<Uri?>(null) }
    var result by remember { mutableStateOf<Pair<String, String>?>(null) }
    // "Undo restore" from the copy written before the last restore (package E), and the restore that stopped
    // because that copy could not be written.
    var undoOffer by remember { mutableStateOf<Pair<File, Long>?>(null) }
    var confirmUndo by remember { mutableStateOf(false) }
    var confirmKeep by remember { mutableStateOf(false) }
    var safetyStop by remember { mutableStateOf<Triple<Uri, ListedBackup?, String>?>(null) }
    LaunchedEffect(Unit) { undoOffer = withContext(Dispatchers.IO) { com.noop.core.CoreBackup.undoOffer() } }

    fun whenLabel(doc: BackupSync.SnapshotDoc): String =
        if (doc.timeMs > 0L) DateUtils.formatDateTime(context, doc.timeMs,
                                                      DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME)
        else doc.name

    suspend fun reload() {
        val tree = treeUri
        val docs = if (tree == null) emptyList() else withContext(Dispatchers.IO) {
            runCatching { BackupSync.listSnapshotDocs(context, tree) }.getOrDefault(emptyList())
        }
        val listing = withContext(Dispatchers.IO) { CoreBackupChecks.list(docs.map { it.facts }) }
        listed = docs.mapIndexed { i, doc -> ListedBackup(doc, listing?.states?.getOrNull(i) ?: "notChecked") }
        usable = docs.firstOrNull { it.name == listing?.usable }
        failing = listing?.failing ?: false
        listRead = true
    }
    LaunchedEffect(treeUri) { listRead = false; reload() }

    /** "Your newest checked backup is from …", or null when there is none other than [except]. */
    suspend fun suggestion(except: String?): String? {
        val other = usable?.takeIf { it.name != except } ?: return null
        return withContext(Dispatchers.IO) { CoreBackupChecks.texts(whenText = whenLabel(other)) }["suggestion"]
    }

    /** The database changed: the process starts again to open it (#57). NonCancellable: leaving the page must not stop it. */
    suspend fun restartAfterRestore() {
        Toast.makeText(context, uiString(R.string.fsw2_bk_restored), Toast.LENGTH_LONG).show()
        withContext(NonCancellable) {
            delay(800)
            val ctx = context.applicationContext
            ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                ?.let { ctx.startActivity(it) }
            Runtime.getRuntime().exit(0)
        }
    }

    fun runUndo() {
        busy = true
        scope.launch {
            try {
                when (val r = withContext(Dispatchers.IO) { com.noop.core.CoreBackup.undoRestore(context) }) {
                    com.noop.core.CoreBackup.Result.Imported -> restartAfterRestore()
                    is com.noop.core.CoreBackup.Result.Failed -> backupFailure = BackupFailures.say(context, r.why, restoring = true)
                    else -> backupFailure = BackupFailures.say(context, "write", restoring = true)
                }
                undoOffer = withContext(Dispatchers.IO) { com.noop.core.CoreBackup.undoOffer() }
            } finally {
                busy = false
            }
        }
    }

    fun runRestore(uri: Uri, from: ListedBackup?, withSafetyCopy: Boolean = true) {
        busy = true
        scope.launch {
            // Cleared in a `finally` so it clears on any exit; the NeedsRestart branch exits the process first, which is
            // wanted: the page stays disabled through the restart instead of taking taps against a swapped database.
            try {
                when (val r = withContext(Dispatchers.IO) { DataBackup.importFrom(context, uri, withSafetyCopy = withSafetyCopy) }) {
                    is DataBackup.ImportResult.NeedsRestart -> {
                        // #57: the restore closed and swapped the database file, so the process is relaunched to
                        // re-open it. NonCancellable: leaving the page must not cancel the restart.
                        Toast.makeText(context, uiString(R.string.fsw2_bk_restored), Toast.LENGTH_LONG).show()
                        withContext(NonCancellable) {
                            delay(800)
                            val ctx = context.applicationContext
                            ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
                                ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                                ?.let { ctx.startActivity(it) }
                            Runtime.getRuntime().exit(0)
                        }
                    }
                    is DataBackup.ImportResult.Failed -> if (r.safetyStop) {
                        safetyStop = Triple(uri, from, r.message)
                    } else {
                        // A refused file from the list is read once more against its fingerprint, so the list marks
                        // it and the message can point at the newest backup known to be whole.
                        var message = r.message
                        if (from != null) {
                            val state = withContext(Dispatchers.IO) { CoreBackupChecks.verify(context, uri, from.doc.facts) }
                            reload()
                            if (state == "damaged") suggestion(from.doc.name)?.let { message += "\n\n" + it }
                        }
                        backupFailure = message
                    }
                    is DataBackup.ImportResult.TooLarge -> backupFailure = r.message
                }
            } finally {
                busy = false
            }
        }
    }

    fun runThorough(item: ListedBackup) {
        busy = true
        checking = item.doc.name
        scope.launch {
            try {
                val found = withContext(Dispatchers.IO) { CoreBackupChecks.thorough(context, item.doc.uri, item.doc.facts) }
                reload()
                result = when (found.result) {
                    "passed" -> (words["passedTitle"] ?: "") to (words["passedText"] ?: "")
                    "damaged" -> (words["damagedTitle"] ?: "") to
                        ((words["damagedText"] ?: "") + (suggestion(item.doc.name)?.let { "\n\n" + it } ?: ""))
                    "needsSpace" -> {
                        val free = File(context.cacheDir, "backup-check").apply { mkdirs() }.usableSpace
                        val texts = withContext(Dispatchers.IO) {
                            CoreBackupChecks.texts(neededText = Formatter.formatShortFileSize(context, found.neededBytes ?: 0L),
                                                   freeText = Formatter.formatShortFileSize(context, free))
                        }
                        (words["spaceTitle"] ?: "") to (texts["spaceText"] ?: "")
                    }
                    else -> (words["couldNotTitle"] ?: "") to (words["couldNotText"] ?: "")
                }
            } finally {
                busy = false
                checking = null
            }
        }
    }

    val pickFolder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
        BackupSyncPrefs.setTreeUri(context, uri)
        treeUri = uri
        runCatching { BackupSync.reschedule(context) }
    }
    // The WHOOP-format CSV export, moved here with Export and Import from Settings, Data & Backup.
    val csvExport = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val written = withContext(Dispatchers.IO) {
                runCatching { WhoopCsvExporter.exportZip(context, uri, viewModel.repo, viewModel.activeStrapId) }
            }
            written.fold(
                onSuccess = {
                    Toast.makeText(context, com.noop.core.StudioText.t("CSV exported"), Toast.LENGTH_LONG).show()
                },
                onFailure = { e ->
                    Toast.makeText(context, BackupFailures.say(context, BackupFailures.code(e), restoring = false),
                                   Toast.LENGTH_LONG).show()
                },
            )
        }
    }
    val hasFolder = treeUri != null

    // The state first: when the last backup ran, and what is wrong when something is.
    SettingsCard(title = null, blurb = null) {
        Text(if (lastMs > 0L) stringResource(R.string.fsw2_bk_last, DateUtils.getRelativeTimeSpanString(lastMs).toString())
             else stringResource(R.string.cx_backup_none_yet),
             style = Forge.type.headline, color = colors.text)
        if (failing) words["failing"]?.let { StatusLine(it, critical = true) }
        if (listed.any { it.state == "damaged" }) words["damagedInList"]?.let { StatusLine(it, critical = true) }
        // Auto is on but the last successful backup is stale: the daily catch-up is not landing (a lost folder grant, or
        // the app unopened for a while). Surfaced here rather than discovered at restore.
        if (auto && hasFolder && lastMs > 0L && BackupSync.isBackupStale(lastMs, System.currentTimeMillis())) {
            StatusLine(stringResource(R.string.l10n_backup_sync_screen_auto_backup_hasn_t_run_in_e3cd484e), critical = false)
        }
    }

    // Where it goes.
    SettingsCard(title = stringResource(R.string.l10n_backup_sync_screen_backup_folder_2a33df93), blurb = null) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            Text(treeUri?.let { stringResource(R.string.fsw2_bk_saving_to, folderLabel(context, it)) }
                     ?: stringResource(R.string.fsw2_bk_no_folder),
                 style = Forge.type.footnote, color = colors.textSecondary)
            Text(stringResource(R.string.l10n_backup_sync_screen_tip_a_desktop_drive_dropbox_app_2eaff1e3),
                 style = Forge.type.caption, color = colors.accent)
            // #644: the snapshots are a plain, unencrypted ZIP; a cloud sync app uploads that readable file. Said before
            // anyone turns auto-backup on.
            Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Icon(Icons.Rounded.WarningAmber, contentDescription = null, tint = warning(), modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.l10n_backup_sync_screen_these_backups_are_unencrypted_too_if_53e70fe8),
                     style = Forge.type.caption, color = warning(), modifier = Modifier.weight(1f))
            }
        }
        RowDivider()
        Gated(!busy) {
            LinkRow(stringResource(if (hasFolder) R.string.cx_change_folder else R.string.cx_choose_folder), null) {
                pickFolder.launch(null)
            }
        }
    }

    // Backing up: by itself each day, or now. Both write the same full file.
    SettingsCard(title = words["backingUp"], blurb = null, active = auto && hasFolder,
                 footer = words["backingUpNote"]?.let { note -> { MarkedNote(note, warning = false) } }) {
        ToggleRow(stringResource(R.string.l10n_backup_sync_screen_daily_auto_backup_e5627357),
                  stringResource(R.string.l10n_backup_sync_screen_writes_a_fresh_dated_backup_to_bd964fc5, keep),
                  auto, enabled = hasFolder && !busy) {
            auto = it
            BackupSyncPrefs.setAutoEnabled(context, it)
            runCatching { BackupSync.reschedule(context) }
        }
        RowDivider()
        Column {
            Gated(hasFolder && !busy) {
                SettingRow(stringResource(R.string.l10n_backup_sync_screen_keep_last_snapshots_cd5c9ea9)) {
                    Box {
                        Text(keep.toString(), style = Forge.type.bodyNumber, color = colors.accent,
                             modifier = Modifier.background(colors.inset, RoundedCornerShape(8.dp))
                                 .clickable(role = Role.Button) { keepMenu = true }
                                 .padding(horizontal = 12.dp, vertical = 8.dp))
                        DropdownMenu(expanded = keepMenu, onDismissRequest = { keepMenu = false }) {
                            KEEP_OPTIONS.forEach { n ->
                                DropdownMenuItem(
                                    text = { Text(n.toString(), style = Forge.type.body, color = if (n == keep) colors.accent else colors.text) },
                                    onClick = {
                                        keep = n
                                        BackupSyncPrefs.setKeepCount(context, n)
                                        keepMenu = false
                                    },
                                )
                            }
                        }
                    }
                }
            }
            Text(stringResource(R.string.l10n_backup_sync_screen_older_backups_beyond_this_many_are_00b7daa6),
                 style = Forge.type.footnote, color = colors.textSecondary)
        }
        RowDivider()
        Column {
            SettingRow(stringResource(R.string.l10n_backup_sync_screen_backup_time_81557aaa)) {
                // Picking a time re-anchors the schedule at once (BackupSync.applyTimeChange); WorkManager is best-effort.
                TimeChip(backupMinute, stringResource(R.string.fsw2_bk_time_a11y)) { m ->
                    backupMinute = m
                    BackupSyncPrefs.setBackupMinute(context, m)
                    runCatching { BackupSync.applyTimeChange(context) }
                }
            }
            Text(stringResource(R.string.l10n_backup_sync_screen_roughly_when_the_daily_backup_runs_71de04e1),
                 style = Forge.type.footnote, color = colors.textSecondary)
        }
        RowDivider()
        Gated(hasFolder && !busy) {
            LinkRow(stringResource(if (busy) R.string.cx_working else R.string.cx_back_up_now), null, busy = busy) {
                busy = true
                scope.launch {
                    // Cleared in a `finally`: the page stays disabled until the work has genuinely finished.
                    try {
                        val ok = withContext(Dispatchers.IO) { BackupSync.backupNow(context) }
                        lastMs = BackupSyncPrefs.lastBackupMs(context)
                        reload()
                        val done = words["savedChecked"] ?: uiString(R.string.fsw2_bk_done)
                        Toast.makeText(context, if (ok) done else uiString(R.string.fsw2_bk_failed), Toast.LENGTH_LONG).show()
                    } finally {
                        busy = false
                    }
                }
            }
        }
    }

    // Every backup in the folder, newest first, each with its state; a tap offers the thorough check and the restore.
    if (hasFolder) {
        SettingsCard(title = words["listTitle"], blurb = null,
                     footer = words["listFooter"]?.let { note -> { MarkedNote(note, warning = false) } }) {
            if (listed.isEmpty() && !listRead) {
                ForgeLinesLoading(modifier = Modifier.padding(vertical = ForgeMetrics.space2))
            } else if (listed.isEmpty()) {
                Text(words["listEmpty"] ?: "", style = Forge.type.footnote, color = colors.textSecondary,
                     modifier = Modifier.heightIn(min = ForgeMetrics.minHitTarget).padding(vertical = ForgeMetrics.space2))
            }
            listed.forEachIndexed { i, item ->
                if (i > 0) RowDivider()
                Gated(!busy) {
                    BackupRow(item, whenLabel(item.doc), words, checking == item.doc.name) { chosen = item }
                }
            }
        }
    }

    // "Undo restore": what NOOP held before the last restore, saved just before it (package E, as on the iPhone).
    undoOffer?.let { (_, madeAtMs) ->
        SettingsCard(title = stringResource(R.string.e_undo_title), blurb = null, footer = {
            MarkedNote(stringResource(R.string.e_undo_note,
                                      DateUtils.formatDateTime(context, madeAtMs,
                                                               DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME)),
                       warning = false)
        }) {
            Gated(!busy) {
                Column {
                    ActionRow(null, stringResource(R.string.e_undo_title)) { confirmUndo = true }
                    RowDivider()
                    ActionRow(null, stringResource(R.string.e_undo_keep)) { confirmKeep = true }
                }
            }
        }
    }

    // Files outside the folder: export, import and the CSV, as Settings listed them before they moved here.
    SettingsCard(title = words["otherFiles"], blurb = null, footer = {
        MarkedNote(words["otherFilesNote"]
                       ?: stringResource(R.string.l10n_settings_screen_importing_overwrites_everything_currently_on_this_297b76ae),
                   warning = false)
        MarkedNote(stringResource(R.string.l10n_settings_screen_this_is_a_plain_unencrypted_archive_b0dfe63d), warning = true)
    }) {
        Gated(!busy) {
            Column {
                ActionRow(Icons.Rounded.IosShare, stringResource(R.string.fsw4_export), onClick = backup.export)
                RowDivider()
                ActionRow(Icons.Rounded.Download, stringResource(R.string.fsw4_import), onClick = backup.import)
                RowDivider()
                // Everything as readable files, for keeping and reading rather than for moving (package E).
                LinkRow(stringResource(R.string.e_export_title), stringResource(R.string.e_export_row_detail),
                        onClick = onExportEverything)
                RowDivider()
                ActionRow(Icons.Rounded.TableChart, stringResource(R.string.fsw4_csv)) {
                    csvExport.launch("noop-export-${java.time.LocalDate.now()}.zip")
                }
            }
        }
    }

    // What to do with one backup in the list.
    chosen?.let { item ->
        AlertDialog(
            onDismissRequest = { chosen = null },
            containerColor = Forge.colors.surface,
            title = { Text(whenLabel(item.doc), style = Forge.type.title2, color = colors.text) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(words["actionsNote"] ?: "", style = Forge.type.footnote, color = colors.textSecondary)
                    Text(words["checkThoroughly"] ?: "", style = Forge.type.body, color = colors.accent,
                         modifier = Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                             .clickable(role = Role.Button) { chosen = null; runThorough(item) }
                             .padding(vertical = 10.dp))
                    Text(words["restoreThis"] ?: "", style = Forge.type.body,
                         color = ForgeTokens.StrandPalette.statusCritical.resolve(),
                         modifier = Modifier.fillMaxWidth().heightIn(min = ForgeMetrics.minHitTarget)
                             .clickable(role = Role.Button) {
                                 chosen = null
                                 pendingRestore = uiString(R.string.fsw2_bk_from_date, whenLabel(item.doc)) to item
                                 pendingRestoreUri = item.doc.uri
                             }
                             .padding(vertical = 10.dp))
                }
            },
            confirmButton = {
                TextButton(onClick = { chosen = null }) {
                    Text(stringResource(R.string.l10n_backup_sync_screen_cancel_77dfd213), color = colors.textSecondary)
                }
            },
        )
    }

    // An explicit confirm before any destructive restore.
    pendingRestore?.let { (label, item) ->
        val uri = pendingRestoreUri
        AlertDialog(
            onDismissRequest = { pendingRestore = null },
            containerColor = Forge.colors.surface,
            title = { Text(stringResource(R.string.l10n_backup_sync_screen_replace_all_current_data_e9244799), style = Forge.type.title2, color = colors.text) },
            text = {
                Text(stringResource(R.string.e_restore_confirm_text, label),
                     style = Forge.type.subhead, color = colors.textSecondary)
            },
            confirmButton = {
                TextButton(onClick = { pendingRestore = null; if (uri != null) runRestore(uri, item) }) {
                    Text(stringResource(R.string.l10n_backup_sync_screen_replace_a7cf7b25),
                         color = ForgeTokens.StrandPalette.statusCritical.resolve())
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingRestore = null }) {
                    Text(stringResource(R.string.l10n_backup_sync_screen_cancel_77dfd213), color = colors.textSecondary)
                }
            },
        )
    }

    safetyStop?.let { (uri, item, message) ->
        SafetyStopDialog(message, onWithoutCopy = { runRestore(uri, item, withSafetyCopy = false) },
                         onDismiss = { safetyStop = null })
    }
    if (confirmUndo) {
        AlertDialog(
            onDismissRequest = { confirmUndo = false },
            containerColor = Forge.colors.surface,
            title = { Text(stringResource(R.string.e_undo_confirm_title), style = Forge.type.title2, color = colors.text) },
            text = { Text(stringResource(R.string.e_undo_confirm_text), style = Forge.type.subhead, color = colors.textSecondary) },
            confirmButton = {
                TextButton(onClick = { confirmUndo = false; runUndo() }) {
                    Text(stringResource(R.string.e_undo_title), color = ForgeTokens.StrandPalette.statusCritical.resolve())
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmUndo = false }) {
                    Text(stringResource(R.string.l10n_backup_sync_screen_cancel_77dfd213), color = colors.textSecondary)
                }
            },
        )
    }
    if (confirmKeep) {
        AlertDialog(
            onDismissRequest = { confirmKeep = false },
            containerColor = Forge.colors.surface,
            title = { Text(stringResource(R.string.e_undo_keep_title), style = Forge.type.title2, color = colors.text) },
            text = { Text(stringResource(R.string.e_undo_keep_text), style = Forge.type.subhead, color = colors.textSecondary) },
            confirmButton = {
                TextButton(onClick = {
                    confirmKeep = false
                    scope.launch {
                        withContext(Dispatchers.IO) { com.noop.core.CoreBackup.keepRestored() }
                        undoOffer = null
                    }
                }) { Text(stringResource(R.string.e_undo_remove_copy), color = ForgeTokens.StrandPalette.statusCritical.resolve()) }
            },
            dismissButton = {
                TextButton(onClick = { confirmKeep = false }) {
                    Text(stringResource(R.string.l10n_backup_sync_screen_cancel_77dfd213), color = colors.textSecondary)
                }
            },
        )
    }

    // What a thorough check found.
    result?.let { (title, text) ->
        AlertDialog(
            onDismissRequest = { result = null },
            containerColor = Forge.colors.surface,
            title = { Text(title, style = Forge.type.title2, color = colors.text) },
            text = { Text(text, style = Forge.type.subhead, color = colors.textSecondary) },
            confirmButton = {
                TextButton(onClick = { result = null }) {
                    Text(stringResource(R.string.l10n_components_close_bbfa773e), color = colors.accent)
                }
            },
        )
    }

    // #1014 family: a failure carries its next step in its last clause, which a toast drops, so it is held in a dialog.
    backupFailure?.let { failure ->
        AlertDialog(
            onDismissRequest = { backupFailure = null },
            containerColor = Forge.colors.surface,
            text = { Text(failure, style = Forge.type.subhead, color = colors.textSecondary) },
            confirmButton = {
                TextButton(onClick = { backupFailure = null }) {
                    Text(stringResource(R.string.l10n_components_close_bbfa773e), color = colors.accent)
                }
            },
            dismissButton = {
                TextButton(onClick = {
                    val clip = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    clip?.setPrimaryClip(ClipData.newPlainText("NOOP backup error", failure))
                    backupFailure = null
                }) { Text(stringResource(R.string.l10n_components_copy_af74f7c5), color = colors.textSecondary) }
            },
        )
    }
}

/** One backup row: the state's symbol in its colour, the date, and the state and size under it. */
@Composable
private fun BackupRow(item: ListedBackup, whenLabel: String, words: Map<String, String>, checking: Boolean,
                      onClick: () -> Unit) {
    val colors = Forge.colors
    val critical = ForgeTokens.StrandPalette.statusCritical.resolve()
    val positive = ForgeTokens.StrandPalette.statusPositive.resolve()
    val (icon, tint) = when (item.state) {
        "checked" -> Icons.Rounded.CheckCircle to positive
        "thoroughlyChecked" -> Icons.Rounded.Verified to positive
        "damaged" -> Icons.Rounded.Dangerous to critical
        else -> Icons.Rounded.RadioButtonUnchecked to colors.textTertiary
    }
    val context = LocalContext.current
    val detail = listOfNotNull(words[item.state],
                               item.doc.size.takeIf { it > 0L }?.let { Formatter.formatShortFileSize(context, it) })
        .joinToString(" · ")
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button, onClick = onClick)
            .padding(vertical = ForgeMetrics.space2),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(whenLabel, style = Forge.type.body, color = colors.text)
            Text(detail, style = Forge.type.footnote, color = if (item.state == "damaged") critical else colors.textSecondary)
        }
        if (checking) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
        else Icon(Icons.Rounded.MoreHoriz, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(20.dp))
    }
}

/** A warning or fault on the state card, with its mark. */
@Composable
private fun StatusLine(text: String, critical: Boolean) {
    val tint = if (critical) ForgeTokens.StrandPalette.statusCritical.resolve() else warning()
    Row(horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space2), modifier = Modifier.padding(top = ForgeMetrics.space2)) {
        Icon(if (critical) Icons.Rounded.Dangerous else Icons.Rounded.WarningAmber, contentDescription = null, tint = tint,
             modifier = Modifier.size(16.dp))
        Text(text, style = Forge.type.caption, color = tint, modifier = Modifier.weight(1f))
    }
}

/** A control that is dimmed and ignores taps while [enabled] is false, as a disabled SwiftUI row is. */
@Composable
private fun Gated(enabled: Boolean, content: @Composable () -> Unit) {
    Box(Modifier.alpha(if (enabled) 1f else 0.45f)) {
        content()
        // Swallows taps over the dimmed control; the rows themselves have no `enabled` of their own.
        if (!enabled) Box(Modifier.matchParentSize().clickable(enabled = true, onClick = {}))
    }
}

@Composable
private fun warning() = ForgeTokens.StrandPalette.statusWarningForeground.resolve()

/** A short, human label for a SAF tree Uri: the part after the volume colon. */
private fun folderLabel(context: Context, treeUri: Uri): String {
    val seg = treeUri.lastPathSegment ?: return uiString(R.string.fsw2_bk_selected_folder)
    return seg.substringAfterLast(':').ifBlank { seg }
}
