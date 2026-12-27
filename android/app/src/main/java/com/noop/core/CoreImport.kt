package com.noop.core

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import com.noop.data.ImportSummary
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

/**
 * What a failed import says when Kotlin saw the failure itself: the words are the core's (`import.problemText`, the
 * iPhone's `ImportProblemText`), Kotlin only names which cause it met. A failure inside the core brings its words along.
 */
object ImportFailures {
    /** The core's `ImportProblemText.Source`. */
    enum class Source(val wire: String) {
        WHOOP("whoop"), APPLE_HEALTH("appleHealth"), XIAOMI("xiaomi"), WEARABLE("wearable"),
        NUTRITION("nutrition"), ACTIVITY("activity"), MARKERS("markers"),
    }

    /** The core's `ImportProblem`, as far as Kotlin can tell it. */
    enum class Problem(val wire: String) {
        FILE_MISSING("fileMissing"), TOO_LARGE("tooLarge"), NO_SPACE("noSpace"), NOTHING_USABLE("nothingUsable"),
        STORE_UNAVAILABLE("storeUnavailable"), UNKNOWN("unknown"),
    }

    /**
     * The cause behind [error]; only what the system named, everything else is [Problem.UNKNOWN]. A full phone is
     * looked for first: a file that could not be created for want of space arrives as "file not found" around it.
     */
    fun problem(error: Throwable): Problem {
        val chain = generateSequence(error) { it.cause }.take(5).toList()
        return when {
            chain.any { it is android.system.ErrnoException && it.errno == android.system.OsConstants.ENOSPC ||
                it is android.database.sqlite.SQLiteFullException } -> Problem.NO_SPACE
            chain.any { it is com.noop.ingest.InputTooLargeException } -> Problem.TOO_LARGE
            chain.any { it is java.io.FileNotFoundException || it is SecurityException } -> Problem.FILE_MISSING
            else -> Problem.UNKNOWN
        }
    }

    fun text(problem: Problem, source: Source): String {
        val args = JSONObject().put("problem", problem.wire).put("source", source.wire)
        val answer = if (SwiftCore.available) runCatching {
            SwiftCore.call("import.problemText", args.toString())?.let { JSONObject(it).optString("message") }
        }.getOrNull() else null
        return answer?.takeIf { it.isNotEmpty() }
            ?: StudioText.t("The import didn't work. Try again. If it keeps failing, report the problem in Settings.")
    }

    fun of(label: String, source: Source, problem: Problem, detail: String = problem.wire): ImportSummary =
        ImportSummary.failure(label, text(problem, source), logDetail = detail)

    /** The log gets the kind of error, not its message: that one often names the file. */
    fun of(label: String, source: Source, error: Throwable): ImportSummary =
        of(label, source, problem(error), error.javaClass.simpleName)
}

/**
 * Fork (DX23876), Android without Room (`docs/fork/android/CORE-ONLY-PLAN.md`, decision 8): a picked export is parsed
 * by the shared core with the importers the Apple apps use (`import.file`, the Swift `CoreImport`), so a WHOOP CSV,
 * an Apple Health export, a Mi Fitness export or another wearable's export reads the same on both platforms. The
 * document is copied into the cache under its own name first, since the importers tell a zip, an XML file and a
 * database apart by the file name.
 */
object CoreImport {
    enum class Kind(internal val source: ImportFailures.Source) {
        WHOOP(ImportFailures.Source.WHOOP), APPLE_HEALTH(ImportFailures.Source.APPLE_HEALTH),
        XIAOMI(ImportFailures.Source.XIAOMI), WEARABLE(ImportFailures.Source.WEARABLE);

        val wire: String get() = source.wire
    }

    /**
     * The core's import of [uri], or null when this build has no core or [uri] is a folder (the caller then keeps
     * its own path). A failure is an [ImportSummary.failure] with the core's words.
     */
    suspend fun importFile(context: Context, uri: Uri, kind: Kind, deviceId: String, label: String): ImportSummary? =
        withContext(Dispatchers.IO) {
            if (!SwiftCore.available || DocumentsContract.isTreeUri(uri)) return@withContext null
            if (!CoreShadow.openStore(context)) return@withContext null
            val dir = File(context.cacheDir, "core-import").apply { deleteRecursively(); mkdirs() }
            val staged = File(dir, safeName(displayName(context, uri) ?: "import"))
            try {
                val input = context.contentResolver.openInputStream(uri)
                    ?: return@withContext ImportFailures.of(label, kind.source, ImportFailures.Problem.FILE_MISSING)
                input.use { src -> staged.outputStream().use { src.copyTo(it) } }
                val args = JSONObject().put("kind", kind.wire).put("path", staged.path).put("deviceId", deviceId)
                val answer = SwiftCore.call("import.file", args.toString())?.let(::JSONObject)
                    ?: return@withContext ImportFailures.of(label, kind.source, ImportFailures.Problem.UNKNOWN, "no answer")
                if (answer.has("error")) {
                    return@withContext failure(answer, label, kind)
                }
                CoreShadow.noteDataChanged()
                summary(answer, label)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // Copying the picked document is where a full phone and a file that has gone away show up.
                ImportFailures.of(label, kind.source, e)
            } finally {
                dir.deleteRecursively()
            }
        }

    /** What became of each picked workout file: imported, or the name of one that failed. */
    data class ActivityBatch(val imported: Int, val failedNames: List<String>)

    /**
     * Several workout files (GPX, TCX or FIT) through the core's `ActivityFileImport`, one after the other, as the
     * iPhone's Training tab imports them. Null when this build has no core. A file that fails leaves the others
     * untouched; its name comes back in [ActivityBatch.failedNames].
     */
    suspend fun importActivityFiles(context: Context, uris: List<Uri>): ActivityBatch? = withContext(Dispatchers.IO) {
        if (!SwiftCore.available || !CoreShadow.openStore(context)) return@withContext null
        var imported = 0
        val failed = mutableListOf<String>()
        for (uri in uris) {
            val name = displayName(context, uri) ?: "workout"
            val dir = File(context.cacheDir, "core-import").apply { deleteRecursively(); mkdirs() }
            val staged = File(dir, safeName(name))
            try {
                val input = context.contentResolver.openInputStream(uri)
                if (input == null) { failed += name; continue }
                input.use { src -> staged.outputStream().use { src.copyTo(it) } }
                val args = JSONObject().put("kind", "activity").put("path", staged.path).put("deviceId", "")
                val answer = SwiftCore.call("import.file", args.toString())?.let(::JSONObject)
                if (answer?.optString("outcome") == "imported") imported++ else failed += name
            } catch (e: Exception) {
                failed += name
            } finally {
                dir.deleteRecursively()
            }
        }
        if (imported > 0) CoreShadow.noteDataChanged()
        ActivityBatch(imported, failed)
    }

    /** The core's failure. An answer without words is the bridge's own (`noStore`), which means the store is closed. */
    internal fun failure(answer: JSONObject, label: String, kind: Kind): ImportSummary {
        val code = answer.optString("error")
        val words = answer.optString("message")
        if (words.isNotEmpty()) return ImportSummary.failure(label, words, "$code (${answer.optString("detail")})")
        val problem = if (code == "noStore") ImportFailures.Problem.STORE_UNAVAILABLE else ImportFailures.Problem.UNKNOWN
        return ImportFailures.of(label, kind.source, problem, code)
    }

    internal fun summary(answer: JSONObject, label: String): ImportSummary {
        val countsJson = answer.optJSONObject("counts")
        val counts = countsJson?.keys()?.asSequence()?.associateWith { countsJson.optInt(it) }.orEmpty()
        val first = answer.optString("earliest").takeIf { it.isNotEmpty() && it != "null" }
        val last = answer.optString("latest").takeIf { it.isNotEmpty() && it != "null" }
        return ImportSummary(source = label, counts = counts, firstDay = first, lastDay = last,
                             message = "$label: ${answer.optString("message")}")
    }

    private fun displayName(context: Context, uri: Uri): String? = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/')

    internal fun safeName(name: String): String =
        name.replace(Regex("[^A-Za-z0-9._ -]"), "_").trim().ifEmpty { "import" }.take(120)
}
