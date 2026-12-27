package com.noop.core

import android.content.Context
import com.noop.data.WhoopRepository
import org.json.JSONObject

/**
 * Records from before a strap was paired (the core's `OlderStrapRecords`): the question with its words, and carrying
 * out the answer. The rule, the storage and the texts are the core's; this only asks. Every call blocks, so call it
 * off the main thread.
 */
object CoreOlderStrapData {
    /** One open question. [keep] and [delete] are the button labels, null where that answer is not offered. */
    data class Question(val id: Long, val phase: String, val title: String, val detail: String,
                        val keep: String?, val delete: String?)

    /** What the deletion asks before it happens; [word] is to be typed. */
    data class Confirm(val title: String, val detail: String, val word: String, val hint: String,
                       val delete: String, val cancel: String)

    data class State(val questions: List<Question>, val confirm: Confirm?, val unfinished: List<Long>)

    /** What an answer did, in words, and whether it went through. */
    data class Outcome(val done: Boolean, val text: String)

    /** Null when the core could not be asked: the last known state stays on screen then. */
    fun state(): State? {
        val o = answer("older.status") ?: return null
        CoreShadow.flushPassLog()
        val rows = o.optJSONArray("questions") ?: return null
        val confirm = o.optJSONObject("confirm")?.let {
            Confirm(it.getString("title"), it.getString("detail"), it.getString("word"), it.getString("hint"),
                    it.getString("delete"), it.getString("cancel"))
        }
        val unfinished = o.optJSONArray("unfinished")
        return State(
            questions = (0 until rows.length()).map { i ->
                val row = rows.getJSONObject(i)
                val words = row.getJSONObject("words")
                Question(row.getLong("id"), row.getString("phase"), words.getString("title"), words.getString("detail"),
                         words.label("keep"), words.label("delete"))
            },
            confirm = confirm,
            unfinished = (0 until (unfinished?.length() ?: 0)).map { unfinished!!.getLong(it) })
    }

    fun keep(context: Context, id: Long): Outcome? = outcome("older.keep", JSONObject().put("id", id)
        .put("subLagInterp", com.noop.ble.PuffinExperiment.from(context).ppgHrSubLagInterp))

    /**
     * Deletes what is set aside for a question, for good: first its copies in [archive], which holds what no decoder reads
     * yet, then the records themselves. The core cannot reach that file. Null leaves both as they are.
     */
    fun delete(id: Long, archive: com.noop.ble.RawHistoryArchive): Outcome? {
        val archived = archive.frameHexes()
        val held = heldAmong(archived, id) ?: return null
        val removed = runCatching { archive.remove(held.mapTo(HashSet()) { archived[it] }) }.isSuccess
        return if (removed) outcome("older.delete", JSONObject().put("id", id)) else null
    }

    /** The places of those [frames] (hex) that are set aside, for one question or for any; null when it cannot be told. */
    fun heldAmong(frames: List<String>, id: Long? = null): Set<Int>? {
        if (frames.isEmpty()) return emptySet()
        val o = answer("older.held", JSONObject().put("frames", org.json.JSONArray(frames)).putOpt("id", id)) ?: return null
        val held = o.optJSONArray("held") ?: return null
        return (0 until held.length()).mapTo(HashSet()) { held.getInt(it) }
    }

    /**
     * Scores the days a Keep filled in, if any still wait for it: the whole history with unchanged days reused, since
     * the filled days may lie further back than the daily pass looks. The core takes them off its list itself, and
     * only when that pass ran to its end and stored them.
     */
    fun scoreKeptDays(context: Context, repo: WhoopRepository, deviceId: String) {
        if (answer("older.toScore")?.optBoolean("due") != true) return
        CoreAnalysisMaintenance.rescore(context, repo, deviceId, wholeHistory = true)
    }

    private fun outcome(op: String, args: JSONObject): Outcome? =
        answer(op, args)?.let { Outcome(done = !it.has("error"), text = it.optString("text")) }

    private fun JSONObject.label(key: String): String? = if (isNull(key)) null else optString(key).ifEmpty { null }

    private fun answer(op: String, args: JSONObject = JSONObject()): JSONObject? {
        if (!SwiftCore.available) return null
        val answer = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { JSONObject(answer) }.getOrNull()?.takeUnless { it.optString("error") == "noStore" }
    }
}
