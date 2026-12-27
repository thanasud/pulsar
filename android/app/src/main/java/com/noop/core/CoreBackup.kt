package com.noop.core

import android.content.Context
import com.noop.BuildConfig
import com.noop.data.BackupSettingsBridge
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import org.json.JSONObject

/**
 * Fork (DX23876), Android plan E-3e: `.noopbak` export and import of the core's store, through the same Swift
 * `BackupArchive` the Apple apps use. The archive is staged in the cache and copied to or from the file the wearer
 * picked. Blocking; call off the main thread.
 */
object CoreBackup {
    sealed interface Result {
        data object Done : Result
        /** The restored store is read only after the app restarts. */
        data object Imported : Result
        data class TooLarge(val entry: String) : Result
        data class Failed(val why: String) : Result
    }

    /** The core's result line as a [Result]; anything unreadable is a failure carrying the line. */
    internal fun parse(line: String?): Result = when {
        line == null -> Result.Failed("noCore")
        line == "done" -> Result.Done
        line == "imported" -> Result.Imported
        line.startsWith("tooLarge:") -> Result.TooLarge(line.removePrefix("tooLarge:"))
        line.startsWith("failed:") -> Result.Failed(line.removePrefix("failed:"))
        else -> Result.Failed(line)
    }

    private fun scratch(context: Context) = File(context.cacheDir, "core-backup").apply { mkdirs() }

    /**
     * The size of the database inside the archive the last [export] wrote, or null: the figure a restore counts
     * against its ceiling (`BackupArchive.databaseBytes`). The copy in a backup is compacted, so this can be well
     * under the store file, and the export's "restoring will ask you to confirm" note reads it from here.
     */
    @Volatile
    var lastExportDatabaseBytes: Long? = null
        private set

    /**
     * One export or import at a time (#91). Both stage in the same cache folder, and the core clears what an
     * export that Android killed left there before it starts; a second run at the same moment would lose its own
     * files to that cleanup. The automatic backup and a manual one can otherwise meet.
     */
    private val lock = Any()

    fun export(context: Context, out: OutputStream): Result =
        export(context) { staged -> staged.inputStream().use { it.copyTo(out) } }

    /**
     * Exports the store and hands the verified archive to [deliver], which runs only once the core wrote and
     * checked it. A destination created inside [deliver] therefore never exists as an empty file when the run is
     * killed before the archive is done (#91). The staged archive is deleted afterwards, also when [deliver] throws.
     */
    fun export(context: Context, deliver: (File) -> Unit): Result = synchronized(lock) export@{
        lastExportDatabaseBytes = null
        if (!SwiftCore.available) return@export Result.Failed("noCore")
        CoreRead.open(context)
        if (!CoreUserInputs.ensure(context)) return@export Result.Failed("inputMigration")
        val dir = scratch(context)
        val staged = File(dir, "export.noopbak")
        val settings = runCatching { BackupSettingsBridge.snapshotJson(context) }.getOrNull()
        try {
            val result = parse(SwiftCore.exportBackup(staged.path, dir.path, BuildConfig.VERSION_NAME,
                                                      BuildConfig.VERSION_CODE.toString(), settings))
            if (result == Result.Done) {
                lastExportDatabaseBytes = databaseBytes(staged)
                deliver(staged)
            }
            result
        } finally {
            staged.delete()
        }
    }

    private fun databaseBytes(archive: File): Long? {
        val json = SwiftCore.call("backup.databaseBytes", JSONObject().put("path", archive.path).toString())
            ?: return null
        return runCatching { JSONObject(json).getLong("bytes") }.getOrNull()
    }

    /**
     * Restores the backup in [input] over the store. With [withSafetyCopy] (the default) a copy of everything NOOP
     * holds now is written first ([writeSafetyCopy], package E); when it cannot be written nothing is restored and
     * the result is `Failed("safetyCopy:<why>")`, so the page can offer the restore without one.
     */
    fun import(context: Context, input: InputStream, allowOversize: Boolean = false,
               withSafetyCopy: Boolean = true): Result = synchronized(lock) body@{
        if (!SwiftCore.available) return@body Result.Failed("noCore")
        CoreRead.open(context)
        if (withSafetyCopy) {
            writeSafetyCopy(context)?.let { return@body Result.Failed("$SAFETY_COPY_PREFIX$it") }
        } else {
            // No copy for this restore (or the undo's own, whose landed copy stays): one an earlier attempt left
            // must not become its undo.
            dropUnusedCopy()
        }
        val dir = scratch(context)
        val staged = File(dir, "import.noopbak")
        val result = try {
            staged.outputStream().use { input.copyTo(it) }
            restoredSettings(dir).delete()
            parse(SwiftCore.importBackup(staged.path, dir.path, allowOversize))
        } catch (e: Exception) {
            // A full phone shows up while the picked file is copied here. Thrown on, it closed the app.
            Result.Failed(BackupFailures.code(e))
        }
        if (result !is Result.TooLarge) staged.delete()
        if (result == Result.Imported) afterRestore(context, dir)
        // The data is as it was: a copy written for this restore undoes nothing. A file too large keeps its copy
        // for [importStagedAnyway].
        if (result is Result.Failed) dropUnusedCopy()
        return@body result
    }

    // MARK: - The safety copy before a restore and "Undo restore" (package E, `RestoreSafetyNet` in the core)

    /** The start of a [Result.Failed] reason when the safety copy could not be written. */
    const val SAFETY_COPY_PREFIX = "safetyCopy:"

    /** The copy of everything from just before the last restore, beside the database. */
    fun safetyFile(context: Context) = File(context.filesDir, "before-restore.noopbak")

    /**
     * Writes the copy of everything NOOP holds now through [export] and records it in the core. Null when it is
     * written or there is no data yet to keep; otherwise why it failed.
     */
    fun writeSafetyCopy(context: Context): String? {
        // A new install: the empty store CoreRead.open created holds nothing to undo back to (the core's rule, as
        // on the iPhone), so the restore runs without a copy and offers no undo.
        if (nothingToKeep()) {
            dropUnusedCopy()
            return null
        }
        val target = safetyFile(context)
        val part = File(target.path + ".part")
        val result = runCatching {
            export(context) { staged ->
                staged.copyTo(part, overwrite = true)
                if (!part.renameTo(target)) {
                    target.delete()
                    if (!part.renameTo(target)) throw java.io.IOException("rename")
                }
            }
        }.getOrElse { Result.Failed(BackupFailures.code(it)) }
        part.delete()
        return when (result) {
            Result.Done -> {
                SwiftCore.call("backup.safetyNet.recordCopy", JSONObject().put("path", target.path).toString())
                null
            }
            // A new install has nothing to protect.
            is Result.Failed -> if (result.why == "noCore" || result.why == "noSession") null else result.why
            else -> result.toString()
        }
    }

    /** Whether the store holds nothing of the wearer's yet (`RestoreSafetyNet.nothingToKeep`); false when unsure. */
    private fun nothingToKeep(): Boolean {
        val answer = SwiftCore.call("backup.safetyNet.nothingToKeep", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
        return answer?.optBoolean("nothingToKeep", false) ?: false
    }

    /**
     * A restore failed, or one runs without a copy of its own: a copy still waiting for its restore goes with its
     * record, so no later restore offers an undo back to it. The copy of a restore that landed stays.
     */
    private fun dropUnusedCopy() {
        val answer = SwiftCore.call("backup.safetyNet.dropUnused", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
        answer?.optString("remove")?.takeIf { it.isNotEmpty() }?.let { File(it).delete() }
    }

    /** A restore landed: the core marks the copy for the undo, or names an older one that no longer undoes it. */
    private fun restoreLanded() {
        val answer = SwiftCore.call("backup.safetyNet.landed", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
        answer?.optString("remove")?.takeIf { it.isNotEmpty() }?.let { File(it).delete() }
    }

    /** The copy "Undo restore" puts back, with when it was made (Unix ms), or null when there is nothing to undo. */
    fun undoOffer(): Pair<File, Long>? {
        if (!SwiftCore.available) return null
        val o = SwiftCore.call("backup.safetyNet.offer", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val path = o.optString("path").takeIf { it.isNotEmpty() } ?: return null
        return File(path) to (o.optDouble("madeAt", 0.0) * 1000).toLong()
    }

    /** Puts back the copy from before the last restore. No new copy is written; the restart follows on success. */
    fun undoRestore(context: Context): Result {
        val (file, _) = undoOffer() ?: return Result.Failed("noSafetyCopy")
        return file.inputStream().use { import(context, it, allowOversize = true, withSafetyCopy = false) }
    }

    /** The wearer keeps the restored data: the copy and its record go. */
    fun keepRestored() {
        if (!SwiftCore.available) return
        val answer = SwiftCore.call("backup.safetyNet.clear", "{}")?.let { runCatching { JSONObject(it) }.getOrNull() }
        answer?.optString("remove")?.takeIf { it.isNotEmpty() }?.let { File(it).delete() }
    }

    /** Imports the file staged by the last [import] that answered [Result.TooLarge], this time allowing it. */
    fun importStagedAnyway(context: Context): Result = synchronized(lock) body@{
        val dir = scratch(context)
        val staged = File(dir, "import.noopbak")
        if (!staged.isFile) return@body Result.Failed("noStagedFile")
        restoredSettings(dir).delete()
        return@body parse(SwiftCore.importBackup(staged.path, dir.path, true)).also {
            staged.delete()
            if (it == Result.Imported) afterRestore(context, dir) else dropUnusedCopy()
        }
    }

    /** Where the core leaves the restored backup's `settings.json` (`CoreBackup.restoredSettingsURL`). */
    private fun restoredSettings(dir: File) = File(dir, "restored-settings.json")

    /** The app's own settings from the backup, applied once the store swapped; the restart follows. */
    private fun afterRestore(context: Context, dir: File) {
        restoreLanded()
        CoreInputLanes.forgetRepairAfterRestore(context)
        val settings = restoredSettings(dir)
        if (settings.isFile) {
            runCatching { BackupSettingsBridge.apply(context, settings.readText()) }
            settings.delete()
        }
    }
}
