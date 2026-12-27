package com.noop.ui


import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.noop.core.CoreBackupChecks
import com.noop.data.DataBackup
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.Calendar
import java.util.concurrent.TimeUnit

/**
 * Backup & Sync (Phase 1 - folder destination). Writes the full `.noopbak` snapshot (the existing
 * [DataBackup] whole-DB format) into a user-chosen folder (a SAF tree), on demand and on an opt-in
 * daily schedule. Point that folder at a desktop Google Drive / Dropbox sync client (or a phone sync
 * app) and you get off-device backup with NO in-app cloud account, no OAuth, no secrets - NOOP only
 * ever writes a local file; the user's own sync client does any upload.
 *
 * DESIGN
 * - Snapshots are timestamped and immutable. "Restore" REPLACES the live DB (whole-DB snapshot,
 *   newest-wins), exactly as [DataBackup.importFrom] already does - we add nothing to the restore
 *   safety path (magic-byte + Room/GRDB-origin validation, sidecar snapshot, rollback-on-failure).
 * - The pure filename/selection helpers are unit-tested byte-for-byte against the Apple twin so a
 *   `.noopbak` produced on either platform is named + selected identically.
 * - The daily schedule is opt-in (default OFF) and runs off the main thread (a whole-DB zip can be
 *   100MB+). The periodic write goes through WorkManager (survives reboot/app-kill, never the
 *   launch-critical path); the on-launch CATCH-UP is a deferred IO coroutine (see [catchUpIfDue]).
 */
object BackupSync {

    /** The two backup destinations Phase 1 is built to support (Drive lands in a later phase). */
    enum class Destination { FOLDER /* , GOOGLE_DRIVE */ }

    private const val PREFIX = "noop-backup-"
    private const val MERGE_PREFIX = "noop-before-merge-"
    private const val SUFFIX = ".noopbak"

    /** Generic binary MIME for the SAF createDocument call (the bytes are a ZIP container). */
    const val MIME = "application/octet-stream"

    /** Default snapshots kept by prune: 7, i.e. a week of daily rollback points. (The Apple twin still
     *  defaults to 10; this fork lowered it — parity dropdown on iOS is a follow-up.) */
    const val DEFAULT_KEEP = 7

    /** A day in ms - the catch-up cadence (mirrors the Apple `dayMs`). */
    private const val DAY_MS = 24L * 60L * 60L * 1000L

    /** DEFAULT time-of-day the daily snapshot fires: 01:00 (minutes since midnight). A quiet hour; the
     *  user can change it (BackupSyncPrefs.backupMinute). WorkManager isn't exact and may slide it into
     *  a maintenance window, which is fine for a backup. */
    const val BACKUP_MINUTE_OF_DAY = 60

    /** Ms from [nowMs] to the next occurrence of [minuteOfDay] (minutes since midnight) wall-clock —
     *  today if still ahead, else tomorrow. Pure + injectable so the arithmetic is unit-testable without
     *  a real clock. Mirrors DebugExportScheduler. */
    fun delayToNextBackupMs(nowMs: Long = System.currentTimeMillis(), minuteOfDay: Int = BACKUP_MINUTE_OF_DAY): Long {
        val next = Calendar.getInstance().apply {
            timeInMillis = nowMs
            set(Calendar.HOUR_OF_DAY, minuteOfDay / 60)
            set(Calendar.MINUTE, minuteOfDay % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (timeInMillis <= nowMs) add(Calendar.DAY_OF_YEAR, 1)
        }
        return next.timeInMillis - nowMs
    }

    // ── Pure helpers (unit-tested; mirror the Apple BackupSync) ─────────────────

    private fun fmt() = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
        isLenient = false
    }

    /** Canonical snapshot filename for an instant: `noop-backup-YYYYMMDD-HHMMSS.noopbak` (UTC). */
    fun snapshotName(epochMs: Long): String = PREFIX + fmt().format(Date(epochMs)) + SUFFIX

    /** The safety copy written before WHOOP entries are merged (one WHOOP entry; the Apple apps name
     *  theirs the same way). Deliberately NOT a canonical snapshot name: [snapshotsToPrune] then never
     *  takes it away, while [isBackupFile] still offers it for a restore. */
    fun mergeBackupName(epochMs: Long): String = MERGE_PREFIX + fmt().format(Date(epochMs)) + SUFFIX

    /** The UTC instant (ms) encoded in a snapshot filename, or null if [name] is not one of ours. */
    fun snapshotTimeMs(name: String): Long? {
        if (!name.startsWith(PREFIX) || !name.endsWith(SUFFIX)) return null
        val stamp = name.substring(PREFIX.length, name.length - SUFFIX.length)
        return runCatching { fmt().parse(stamp)?.time }.getOrNull()
    }

    fun isSnapshot(name: String): Boolean = snapshotTimeMs(name) != null

    /**
     * Any `.noopbak` file, whatever it's named. The RESTORE list uses this (not [isSnapshot]) so a
     * hand-named backup like `noop-backup-2026-06-30.noopbak` still shows (#852). Case-insensitive on
     * the extension. Prune/latest stay strict on [isSnapshot], so a non-canonical name is listed for
     * restore but never auto-deleted.
     */
    fun isBackupFile(name: String): Boolean = name.lowercase().endsWith(SUFFIX)

    /** Newest snapshot by encoded time among [names] (non-snapshots ignored), or null if none. */
    fun latestSnapshot(names: List<String>): String? =
        timed(names).maxByOrNull { it.second }?.first

    /** The snapshots among [names], each with its encoded time, read once. */
    private fun timed(names: List<String>): List<Pair<String, Long>> =
        names.mapNotNull { name -> snapshotTimeMs(name)?.let { name to it } }

    /**
     * Snapshots to DELETE to keep only the [keep] newest (oldest-first). Empty when within budget.
     * Strict on purpose: only canonical snapshots are prune candidates, so a hand-named `.noopbak`
     * in the folder is never auto-deleted.
     */
    fun snapshotsToPrune(names: List<String>, keep: Int): List<String> {
        val snaps = timed(names).sortedByDescending { it.second }.map { it.first }
        return if (snaps.size <= keep) emptyList() else snaps.drop(keep)
    }

    /**
     * The folder's snapshots to delete, given each one's size, -1 when unknown (#91). An empty file is no backup: a run Android ended
     * before the archive was copied left one behind, and counting it pushed a real backup out of the rotation. So
     * empty snapshots never count toward [keep], and one older than [EMPTY_GRACE_MS] is deleted (a younger one may be
     * a copy still being written). Names that are not snapshots are never touched.
     */
    fun snapshotsToPrune(docs: List<Pair<String, Long>>, keep: Int, nowMs: Long): List<String> {
        val empty = timed(docs.filter { it.second == 0L }.map { it.first })
            .filter { nowMs - it.second >= EMPTY_GRACE_MS }
            .map { it.first }
        val real = docs.filter { it.second != 0L }.map { it.first }
        return snapshotsToPrune(real, keep) + empty
    }

    /** How long an empty snapshot is left alone, since the newest one may still be in its copy. */
    const val EMPTY_GRACE_MS = 60L * 60L * 1000L

    /** One restorable `.noopbak` for the folder picker: its filename and the ms used to order/label it. */
    data class Restorable(val name: String, val timeMs: Long)

    /**
     * One `.noopbak` document as the SAF cursor sees it: display name, its Uri, and the raw last-modified
     * ms the provider reported (0 when the column is null). Two docs can share [name] (Drive duplicates,
     * a sync client dropping the same date-only file twice); the [uri] is what keeps them distinct.
     */
    data class BackupDoc(val name: String, val uri: Uri, val modifiedMs: Long, val size: Long = 0L,
                         val onDevice: Boolean = true, val sizeKnown: Boolean = true)

    /**
     * ALL `.noopbak` files (any name) ordered newest-first for the restore picker (#852). Canonical
     * names use their embedded UTC stamp; the rest fall back to the file date [fileDateMs] gives for
     * that name (0 when unknown). Non-`.noopbak` files are dropped. Pure, so it's unit-tested; the I/O
     * layer supplies [fileDateMs] from the SAF cursor's last-modified column.
     */
    fun restorablesNewestFirst(names: List<String>, fileDateMs: (String) -> Long): List<Restorable> =
        names.filter(::isBackupFile)
            .map { Restorable(it, snapshotTimeMs(it) ?: fileDateMs(it)) }
            // Newest-first, with a name tie-break so equal-time entries (two files sharing a date-only
            // name, or a provider that reports the same modified date) order deterministically and
            // identically to Swift's `timeMs desc then name asc`.
            .sortedWith(compareByDescending<Restorable> { it.timeMs }.thenBy { it.name })

    /**
     * Newest-first ordering of raw docs, PRESERVING DUPLICATES (#852). Unlike [restorablesNewestFirst]
     * (which keys off a bare name list), this keeps every distinct document even when two share a display
     * name - Drive duplicates, or a sync client / second device dropping `noop-backup-2026-06-30.noopbak`
     * twice - so no real backup silently vanishes. Date-only names are the most collision-prone, and they
     * are exactly the files #852 rescues. Non-`.noopbak` docs are dropped. Canonical names order by their
     * embedded stamp; the rest by the provider's last-modified ms.
     *
     * Generic over the doc type via [name]/[modifiedMs] accessors so the pure ordering is unit-testable
     * WITHOUT constructing an Android [Uri] (this project has no Robolectric). The I/O layer feeds it
     * [BackupDoc]s straight from the cursor.
     */
    fun <T> restorableDocsNewestFirst(
        docs: List<T>,
        name: (T) -> String,
        modifiedMs: (T) -> Long,
    ): List<T> =
        docs.filter { isBackupFile(name(it)) }
            // Same key as [restorablesNewestFirst]: the embedded stamp when present, else the file date.
            // Same newest-first + name tie-break so a doc list and a name list order identically.
            .sortedWith(
                compareByDescending<T> { snapshotTimeMs(name(it)) ?: modifiedMs(it) }
                    .thenBy { name(it) },
            )

    /** True when [nowMs] is at least a day past [lastBackupMs] (pure, so the catch-up gate is testable). */
    fun isCatchUpDue(lastBackupMs: Long, nowMs: Long): Boolean = nowMs - lastBackupMs >= DAY_MS

    /** Staleness threshold (3 days). Auto-backup runs a DAILY catch-up, so a *successful* backup older than
     *  this means the catch-up isn't landing — a lost folder grant, or the app hasn't been opened in a
     *  while. Twin of Apple `BackupSync.staleThresholdMs`. */
    const val STALE_MS = 3L * DAY_MS

    /** True when auto-backup should be flagged STALE: the last SUCCESSFUL backup is older than [thresholdMs]
     *  ([lastBackupMs] == 0, i.e. never backed up while auto is on, also counts). Pure so it's testable with
     *  literal ms; the caller gates on auto being ON + a chosen folder. Twin of Apple `BackupSync.isBackupStale`. */
    fun isBackupStale(lastBackupMs: Long, nowMs: Long, thresholdMs: Long = STALE_MS): Boolean =
        nowMs - lastBackupMs >= thresholdMs

    // ── Folder destination I/O (SAF tree via DocumentsContract - no extra dep) ──

    /** Create + write one snapshot into the chosen [treeUri]; returns the new file Uri, or null on failure. */
    fun writeSnapshot(context: Context, treeUri: Uri, nowMs: Long = System.currentTimeMillis()): Uri? =
        writeNamed(context, treeUri, snapshotName(nowMs))

    /** Create + write ONE `.noopbak` called [name] into [treeUri]; the new file Uri, or null on failure. */
    fun writeNamed(context: Context, treeUri: Uri, name: String): Uri? {
        val resolver = context.contentResolver
        val parentDoc = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        // #91: the document is created only once the core wrote and verified the archive, so a run Android ends
        // in the middle leaves no empty `.noopbak` here for the rotation to count as a backup. exportToNew
        // throws on every failure and deletes a document it made whose copy failed.
        //
        // Deleting on an UNVERIFIABLE verdict is DELIBERATE, and is the opposite of what the manual export does
        // with the same verdict. The two contexts want opposite answers: a file the user chose the location for
        // is theirs to keep and inspect, and they are told so, while a file in THIS folder silently becomes
        // `latest` in a rotation whose older snapshots are still intact, with nobody watching to notice it was
        // never confirmed. A snapshot that was never read back is not one to hand the restore path by default;
        // the next run writes another.
        return runCatching {
            DataBackup.exportToNew(context) {
                runCatching { DocumentsContract.createDocument(resolver, parentDoc, MIME, name) }.getOrNull()
            }
        }.getOrNull()
    }

    /**
     * Run one backup into the persisted folder, prune to [BackupSyncPrefs.keepCount], stamp last-backup. Every run is
     * counted in the core (`BackupChecks.noteRun`); an [automatic] run that keeps failing posts to the bell, while a
     * person who pressed Back up now is told on the spot. The file in the folder is read back against its fingerprint
     * and recorded as checked.
     */
    fun backupNow(context: Context, automatic: Boolean = false): Boolean {
        // One run at a time: the worker and Back up now can overlap, and a second run would delete the first one's
        // partial file as a leftover.
        if (!running.compareAndSet(false, true)) return false
        try {
            return backupNowLocked(context, automatic)
        } finally {
            running.set(false)
        }
    }

    /** True while [backupNow] writes into the folder. */
    private val running = java.util.concurrent.atomic.AtomicBoolean(false)

    private fun backupNowLocked(context: Context, automatic: Boolean): Boolean {
        val treeUri = BackupSyncPrefs.treeUri(context) ?: run {
            noteRun(context, "folderUnavailable", automatic)
            return false
        }
        // A run the system stopped mid-write left its file under the partial name (core `backup.partials`); it never
        // became a backup. The suffix comes from the same answer, so this phone writes and cleans up by the iPhone's rule.
        val partialSuffix = removeLeftoverPartials(context, treeUri)
        // The core checks the archive it wrote in the cache; the copy into the folder is a second write that can tear
        // on its own (a full card, a sync client, the app stopped halfway), so it is written under the partial name,
        // read back, and only then given its real name. A damaged copy is deleted and written once more, as the core
        // does with its own file (`BackupArchive.writeWithOneRetry`).
        var landed = false
        for (attempt in 1..2) {
            val name = snapshotName(System.currentTimeMillis())
            val written = writeNamed(context, treeUri, name + partialSuffix.orEmpty()) ?: break
            val size = docSize(context, written) ?: 0L
            val state = CoreBackupChecks.verify(context, written, CoreBackupChecks.FileFacts(name, size, true))
            // Not readable back (null) is no verdict: the file stays, as the core leaves an unverified one.
            if (state == null || state == "checked" || state == "thoroughlyChecked") {
                landed = partialSuffix == null || promote(context, written, name)
                break
            }
            runCatching { DocumentsContract.deleteDocument(context.contentResolver, written) }
        }
        if (!landed) {
            noteRun(context, "writeFailed", automatic)
            return false
        }
        BackupSyncPrefs.setLastBackupMs(context, System.currentTimeMillis())
        prune(context, treeUri)
        runCatching { CoreBackupChecks.list(listSnapshotDocs(context, treeUri).map { it.facts }, prune = true) }
        noteRun(context, "succeeded", automatic)
        return true
    }

    /**
     * Deletes the unfinished backups in [treeUri] and answers the partial suffix to write under, or null when the core
     * is not loaded (the backup is then written under its real name, as before).
     */
    private fun removeLeftoverPartials(context: Context, treeUri: Uri): String? {
        val children = runCatching { listChildren(context, treeUri) }.getOrDefault(emptyList())
        val (suffix, leftovers) = CoreBackupChecks.partials(children.map { it.first }) ?: return null
        val gone = leftovers.toSet()
        for ((name, uri) in children) {
            if (name in gone) runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
        }
        return suffix
    }

    /** Gives the checked file its real [name]; a file that cannot be renamed is deleted and the run counts as failed. */
    private fun promote(context: Context, written: Uri, name: String): Boolean {
        val renamed = runCatching { DocumentsContract.renameDocument(context.contentResolver, written, name) }.getOrNull()
        if (renamed == null) runCatching { DocumentsContract.deleteDocument(context.contentResolver, written) }
        return renamed != null
    }

    /** Every document directly in [treeUri] as (display name, Uri). */
    private fun listChildren(context: Context, treeUri: Uri): List<Pair<String, Uri>> {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        val out = ArrayList<Pair<String, Uri>>()
        context.contentResolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val name = c.getString(1) ?: continue
                out.add(name to DocumentsContract.buildDocumentUriUsingTree(treeUri, c.getString(0)))
            }
        }
        return out
    }

    private fun noteRun(context: Context, outcome: String, automatic: Boolean) {
        if (!CoreBackupChecks.noteRun(outcome) || !automatic) return
        val words = CoreBackupChecks.texts()
        val title = words["bellTitle"] ?: return
        UpdateStore.from(context).post(UpdateItem(kind = UpdateKind.STRAP_ALERT, title = title,
                                                  message = words["bellText"].orEmpty(), deepLink = "backupsync"))
    }

    /** The size SAF reports for one document, or null. */
    private fun docSize(context: Context, uri: Uri): Long? = runCatching {
        context.contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
        }
    }.getOrNull()

    /**
     * The weekly check: reads one backup that is on this phone back against its fingerprint, at most one per call (one
     * per app start). Only a folder on the phone's own storage counts as on the phone: a cloud provider's document may
     * be downloaded just to be read, which the weekly check never does.
     */
    fun recheckOneIfDue(context: Context) {
        val treeUri = BackupSyncPrefs.treeUri(context) ?: return
        val docs = runCatching { listSnapshotDocs(context, treeUri) }.getOrDefault(emptyList())
        val listing = CoreBackupChecks.list(docs.map { it.facts }) ?: return
        val due = docs.firstOrNull { it.name == listing.due } ?: return
        CoreBackupChecks.verify(context, due.uri, due.facts)
    }

    /** Best-effort retention: delete snapshots beyond keepCount. Listing failures are ignored. */
    private fun prune(context: Context, treeUri: Uri) {
        val keep = BackupSyncPrefs.keepCount(context)
        val children = runCatching { listSnapshotDocs(context, treeUri) }.getOrDefault(emptyList())
        // Only a size the phone's own storage reports is taken at its word. A provider that reports none, or a cloud
        // provider (which may report 0 until an upload finishes), is not saying the file is empty: -1 keeps it among
        // the real backups.
        val sized = children.map { it.name to (if (it.sizeKnown && it.onDevice) it.size else -1L) }
        val toDelete = snapshotsToPrune(sized, keep, System.currentTimeMillis()).toSet()
        for (doc in children) {
            if (doc.name in toDelete) {
                runCatching { DocumentsContract.deleteDocument(context.contentResolver, doc.uri) }
            }
        }
    }

    /** One row of the backup list: display name, its Uri, the resolved ms used to order + label it, its size and whether
     *  its bytes are on this phone. */
    data class SnapshotDoc(val name: String, val uri: Uri, val timeMs: Long, val size: Long = 0L,
                           val onDevice: Boolean = true, val sizeKnown: Boolean = true) {
        val facts: CoreBackupChecks.FileFacts get() = CoreBackupChecks.FileFacts(name, size, onDevice)
    }

    /**
     * Every `.noopbak` in the tree, newest-first, as (name, Uri, resolved-ms) rows. Drives
     * restore-from-folder. Lists ANY `.noopbak`, not just canonically-named ones (#852): a hand-named
     * backup like `noop-backup-2026-06-30.noopbak` still shows. DUPLICATES ARE PRESERVED - two docs
     * sharing a display name (Drive duplicates, a sync client dropping the same file twice) both survive,
     * distinguished by their Uri, so no real backup silently vanishes. Canonical names order + label by
     * their embedded stamp; the rest by the SAF last-modified date, so the picker shows a friendly date
     * even for a hand-named file (parity with Swift). Content is validated on restore, so a bad file here
     * is caught then.
     */
    fun listSnapshotDocs(context: Context, treeUri: Uri): List<SnapshotDoc> {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        val docs = ArrayList<BackupDoc>()
        context.contentResolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_FLAGS,
            ),
            null, null, null,
        )?.use { c ->
            // Only the phone's own storage is known to hold the bytes; a cloud provider may fetch them on open.
            val local = treeUri.authority == "com.android.externalstorage.documents"
            while (c.moveToNext()) {
                val id = c.getString(0)
                val name = c.getString(1) ?: continue
                if (isBackupFile(name)) {
                    // COLUMN_LAST_MODIFIED can be null for some providers; fall back to 0.
                    val modifiedMs = if (c.isNull(2)) 0L else c.getLong(2)
                    val size = if (c.isNull(3)) 0L else c.getLong(3)
                    val virtual = !c.isNull(4) && (c.getInt(4) and DocumentsContract.Document.FLAG_VIRTUAL_DOCUMENT) != 0
                    docs.add(BackupDoc(name, DocumentsContract.buildDocumentUriUsingTree(treeUri, id), modifiedMs,
                                       size, local && !virtual, sizeKnown = !c.isNull(3)))
                }
            }
        }
        // Order + preserve duplicates in the pure helper, then resolve each row's display ms the same way
        // (embedded stamp when present, else the file date) so the screen can label from timeMs directly.
        return restorableDocsNewestFirst(docs, { it.name }, { it.modifiedMs }).map {
            SnapshotDoc(it.name, it.uri, snapshotTimeMs(it.name) ?: it.modifiedMs, it.size, it.onDevice, it.sizeKnown)
        }
    }

    // ── Scheduling (WorkManager - survives reboot/app-kill, mirrors DebugExportScheduler) ──

    private const val WORK = "noop_backup_sync_daily"

    /**
     * (Re)schedule (or cancel) the daily auto-backup from the persisted state. No-op + cancels when the
     * feature is off or no folder is chosen, so toggling off stops the writes. KEEP so re-enabling or a
     * reboot doesn't stack duplicate daily jobs. Wrap call sites so a WorkManager hiccup never throws.
     */
    fun reschedule(context: Context) {
        val wm = WorkManager.getInstance(context.applicationContext)
        if (!BackupSyncPrefs.autoEnabled(context) || BackupSyncPrefs.treeUri(context) == null) {
            wm.cancelUniqueWork(WORK)
            return
        }
        // Anchor the first run to the next chosen time-of-day, then repeat daily. KEEP so an already-
        // scheduled job keeps its anchor rather than resetting on every app-start (matches
        // DebugExportScheduler); toggling auto off/on OR changing the time via [applyTimeChange]
        // re-anchors. On-launch [catchUpIfDue] still covers any missed day regardless of timing.
        val req = PeriodicWorkRequestBuilder<BackupSyncWorker>(1, TimeUnit.DAYS)
            .setInitialDelay(delayToNextBackupMs(minuteOfDay = BackupSyncPrefs.backupMinute(context)), TimeUnit.MILLISECONDS)
            .build()
        wm.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.KEEP, req)
    }

    /** Re-anchor the daily backup to the (just-changed) [BackupSyncPrefs.backupMinute] immediately —
     *  cancel then reschedule, since KEEP would otherwise leave the old time in place. */
    fun applyTimeChange(context: Context) {
        WorkManager.getInstance(context.applicationContext).cancelUniqueWork(WORK)
        reschedule(context)
    }

    /**
     * On-launch CATCH-UP backup. Must-fix #4: deferred off the launch-critical path and run fully off
     * the main thread by the CALLER (MainActivity launches this on Dispatchers.IO after the critical
     * startup work). Gated on the toggle being ON, a folder being set, and it being at least a day since
     * the last backup. Cheap to call when off (two SharedPreferences reads, no I/O). Returns true if it
     * actually wrote a backup.
     */
    fun catchUpIfDue(context: Context, nowMs: Long = System.currentTimeMillis()): Boolean {
        val wrote = BackupSyncPrefs.autoEnabled(context) && BackupSyncPrefs.treeUri(context) != null &&
            isCatchUpDue(BackupSyncPrefs.lastBackupMs(context), nowMs) && backupNow(context, automatic = true)
        runCatching { recheckOneIfDue(context) }
        return wrote
    }
}

/**
 * The worker that performs one scheduled backup. Re-checks the toggle (a stale enqueued job from before
 * the user turned auto off must not fire) and writes one snapshot into the chosen folder. A transient
 * failure (e.g. the folder's sync app has the tree busy) returns retry rather than poisoning the chain.
 */
class BackupSyncWorker(appContext: Context, params: WorkerParameters) :
    CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        if (!BackupSyncPrefs.autoEnabled(applicationContext)) return Result.success()
        return if (BackupSync.backupNow(applicationContext, automatic = true)) Result.success() else Result.retry()
    }
}

/**
 * Small SharedPreferences-backed store for the folder destination + schedule state. Mirrors the Apple
 * `FolderBackup` UserDefaults keys: a persisted SAF tree uri, the auto toggle (default OFF), the last
 * backup instant, and the keep-N (default [BackupSync.DEFAULT_KEEP]). Single-user, on-device.
 */
object BackupSyncPrefs {
    private const val FILE = "backup_sync"
    private fun p(c: Context) = c.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun treeUri(c: Context): Uri? = p(c).getString("tree_uri", null)?.let(Uri::parse)
    fun setTreeUri(c: Context, uri: Uri?) = p(c).edit().apply {
        if (uri == null) remove("tree_uri") else putString("tree_uri", uri.toString())
    }.apply()

    /** Master enable for the daily auto-backup. Default OFF (every NOOP automation is opt-in). */
    fun autoEnabled(c: Context): Boolean = p(c).getBoolean("auto", false)
    fun setAutoEnabled(c: Context, on: Boolean) = p(c).edit().putBoolean("auto", on).apply()

    /** Time-of-day the daily backup runs, minutes since local midnight. Default [BackupSync.BACKUP_MINUTE_OF_DAY]
     *  (01:00). Clamped to a valid minute so a corrupt value can't schedule at nonsense o'clock. */
    fun backupMinute(c: Context): Int =
        p(c).getInt("backup_minute", BackupSync.BACKUP_MINUTE_OF_DAY).coerceIn(0, 24 * 60 - 1)
    fun setBackupMinute(c: Context, m: Int) =
        p(c).edit().putInt("backup_minute", m.coerceIn(0, 24 * 60 - 1)).apply()

    fun lastBackupMs(c: Context): Long = p(c).getLong("last_ms", 0L)
    fun setLastBackupMs(c: Context, ms: Long) = p(c).edit().putLong("last_ms", ms).apply()

    fun keepCount(c: Context): Int = p(c).getInt("keep", BackupSync.DEFAULT_KEEP)
    fun setKeepCount(c: Context, n: Int) = p(c).edit().putInt("keep", n.coerceIn(1, 100)).apply()
}
