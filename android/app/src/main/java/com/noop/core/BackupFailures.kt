package com.noop.core

import android.content.Context
import com.noop.ui.NoopPrefs
import org.json.JSONObject

/**
 * What a failed backup, restore or export says: the core's words (`backup.problemText`, the iPhone's
 * `BackupProblemText`) for the short code [CoreBackup] answers with. The code itself goes to the diagnostics of the
 * next report ([lastProblem]), not to the screen.
 */
object BackupFailures {
    private const val KEY_CODE = "backup.lastProblem"
    private const val KEY_AT = "backup.lastProblemAt"

    /** The words for [code], and the code kept for the next report. */
    fun say(context: Context, code: String, restoring: Boolean): String {
        NoopPrefs.of(context).edit()
            .putString(KEY_CODE, code).putLong(KEY_AT, System.currentTimeMillis()).apply()
        return text(code, restoring)
    }

    fun text(code: String, restoring: Boolean): String {
        val args = JSONObject().put("code", code).put("restoring", restoring)
        val answer = if (SwiftCore.available) runCatching {
            SwiftCore.call("backup.problemText", args.toString())?.let { JSONObject(it).optString("message") }
        }.getOrNull() else null
        return answer?.takeIf { it.isNotEmpty() } ?: StudioText.t(
            if (restoring) "The backup could not be restored. Close NOOP, open it again and try once more."
            else "The file could not be saved. Check the free space and the place you chose, then try again.")
    }

    /** The code of an exception Kotlin met itself: a full phone by name, anything else by its kind, never its message. */
    fun code(error: Throwable): String =
        if (ImportFailures.problem(error) == ImportFailures.Problem.NO_SPACE) "noSpace" else "write:${error.javaClass.simpleName}"

    /** The last failure's code and when it was, for the diagnostics; null when there was none. */
    fun lastProblem(context: Context): Pair<String, Long>? {
        val p = NoopPrefs.of(context)
        val code = p.getString(KEY_CODE, null) ?: return null
        return code to p.getLong(KEY_AT, 0L)
    }
}
