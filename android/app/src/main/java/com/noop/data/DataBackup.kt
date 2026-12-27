package com.noop.data

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import com.noop.core.BackupFailures
import com.noop.core.CoreBackup
import java.io.File
import java.io.IOException

/**
 * Whole-store EXPORT / IMPORT for device migration, for the classic Settings card and the scheduled folder backup
 * ([com.noop.ui.BackupSync]).
 *
 * Fork (DX23876), Android without Room: the store is the shared core's, so both directions go through
 * [CoreBackup] and the Swift `BackupArchive` the Apple apps use (verified write, integrity checks, the previous
 * store kept beside a restore, rollback). A Room `.noopbak` from ryanbr's app or an older Forge build is converted
 * into a core store on the way in (`RoomStoreAdoption`). This object only keeps the classic screens' result types
 * and their sentences.
 */
object DataBackup {

    /** The restore ceiling (`BackupArchive.maxSQLiteBytes`, 5 GiB); larger needs the wearer's go-ahead. */
    internal const val MAX_BACKUP_SQLITE_BYTES = 5_368_709_120L

    /** Outcome of an [importFrom] call. On success the app must be restarted. */
    sealed interface ImportResult {
        /** The new database is in place; tell the user to relaunch NOOP. */
        data object NeedsRestart : ImportResult

        /**
         * Import failed and the original database is untouched. [safetyStop]: nothing ran because the copy of the
         * current data could not be written (package E).
         */
        data class Failed(val message: String, val safetyStop: Boolean = false) : ImportResult

        /** The restore stopped ONLY because the database exceeds the ceiling; the caller can offer to go ahead. */
        data class TooLarge(val message: String, val limitBytes: Long) : ImportResult
    }

    /** What an export produced. [overRestoreCeiling] is true when restoring it will ask the wearer to confirm. */
    data class ExportOutcome(val bytes: Long, val overRestoreCeiling: Boolean, val limitBytes: Long)

    /** Export the core's store to [uri] as a `.noopbak`. Throws on failure with the sentence to show. */
    @Throws(IOException::class)
    fun exportTo(context: Context, uri: Uri): ExportOutcome {
        val appContext = context.applicationContext
        val resolver = appContext.contentResolver
        val result = (resolver.openOutputStream(uri, "wt")
            ?: throw IOException(BackupFailures.say(appContext, "openOutput", restoring = false))).use { CoreBackup.export(appContext, it) }
        if (result != CoreBackup.Result.Done) {
            runCatching { DocumentsContract.deleteDocument(resolver, uri) }
            throw IOException(BackupFailures.say(appContext, (result as? CoreBackup.Result.Failed)?.why ?: "write", restoring = false))
        }
        val bytes = runCatching { resolver.openFileDescriptor(uri, "r")?.use { it.statSize } }.getOrNull() ?: 0L
        // The restore counts the database inside the archive, which is compacted; the store file is only the
        // fallback when the core could not say.
        val database = CoreBackup.lastExportDatabaseBytes
            ?: File(appContext.filesDir, "core/noop-core.sqlite").length()
        return ExportOutcome(bytes, database > MAX_BACKUP_SQLITE_BYTES, MAX_BACKUP_SQLITE_BYTES)
    }

    /**
     * Export the core's store into a file that [create] makes only once the archive is written and verified, and
     * return that file (#91). A backup Android ends in the background therefore leaves no empty `.noopbak` behind
     * for the folder's rotation to count. Throws on failure with the sentence to show; a file [create] made and
     * the copy into it then failed is deleted.
     */
    @Throws(IOException::class)
    fun exportToNew(context: Context, create: () -> Uri?): Uri {
        val appContext = context.applicationContext
        val resolver = appContext.contentResolver
        var created: Uri? = null
        val result = try {
            CoreBackup.export(appContext) { staged ->
                val uri = create() ?: throw IOException("Could not create the backup file.")
                created = uri
                (resolver.openOutputStream(uri, "wt") ?: throw IOException("Could not open the backup file for writing."))
                    .use { out -> staged.inputStream().use { it.copyTo(out) } }
            }
        } catch (e: Exception) {
            // Every failure, not only I/O: a revoked folder grant throws SecurityException, and an empty document
            // left here is the #91 symptom itself.
            created?.let { runCatching { DocumentsContract.deleteDocument(resolver, it) } }
            throw e as? IOException ?: IOException(e.message ?: e.toString(), e)
        }
        if (result != CoreBackup.Result.Done) {
            throw IOException(BackupFailures.say(appContext, (result as? CoreBackup.Result.Failed)?.why ?: "write", restoring = false))
        }
        return created ?: throw IOException("Could not create the backup file.")
    }

    /**
     * Restore the backup at [uri] over the core's store. On any error the current store is left as it was. On
     * success the caller MUST restart the app.
     */
    fun importFrom(context: Context, uri: Uri, allowOversize: Boolean = false,
                   withSafetyCopy: Boolean = true): ImportResult {
        val appContext = context.applicationContext
        val input = runCatching { appContext.contentResolver.openInputStream(uri) }.getOrNull()
            ?: return ImportResult.Failed(BackupFailures.say(appContext, "openInput", restoring = true))
        return when (val result = input.use { CoreBackup.import(appContext, it, allowOversize, withSafetyCopy) }) {
            CoreBackup.Result.Imported -> ImportResult.NeedsRestart
            is CoreBackup.Result.TooLarge ->
                ImportResult.TooLarge(appContext.getString(com.noop.R.string.forge_backup_too_large), MAX_BACKUP_SQLITE_BYTES)
            is CoreBackup.Result.Failed ->
                if (result.why.startsWith(CoreBackup.SAFETY_COPY_PREFIX)) {
                    ImportResult.Failed(appContext.getString(com.noop.R.string.e_safety_failed,
                                                             BackupFailures.say(appContext,
                                                                 result.why.removePrefix(CoreBackup.SAFETY_COPY_PREFIX),
                                                                 restoring = false)),
                                        safetyStop = true)
                } else {
                    ImportResult.Failed(BackupFailures.say(appContext, result.why, restoring = true))
                }
            CoreBackup.Result.Done -> ImportResult.Failed(BackupFailures.say(appContext, "write", restoring = true))
        }
    }
}
