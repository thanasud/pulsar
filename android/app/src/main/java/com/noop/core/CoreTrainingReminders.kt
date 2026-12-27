package com.noop.core

import android.content.Context
import com.noop.ui.NoopPrefs
import org.json.JSONArray
import org.json.JSONObject

/** The host carries the choice and platform scheduling; eligibility and timing come from Swift. */
object CoreTrainingReminders {
    const val PREFERENCE = "training.sessionRatingPrompt"
    data class Candidate(val id: String, val sessionId: String, val sport: String,
                         val startTs: Long, val endTs: Long, val fireTs: Long)

    fun prompt(context: Context): String = NoopPrefs.of(context).getString(PREFERENCE, "whenUseful") ?: "whenUseful"

    fun read(context: Context, maxHR: Double, dismissed: List<String>, forDelivery: Boolean = false): List<Candidate>? = runCatching {
        CoreRead.open(context)
        val args = JSONObject().put("prompt", prompt(context)).put("maxHR", maxHR)
            .put("dismissedWorkouts", JSONArray(dismissed)).put("forDelivery", forDelivery)
        parse(SwiftCore.call("training.sessionReminders", args.toString()) ?: error("coreUnavailable"))
    }.getOrNull()

    /**
     * The session a "Rate workout" shortcut rates (`training.latestToRate`, iOS `RateWorkoutIntent`): the id of the one
     * that ended last within a day and a half, or null when none did, so a shortcut never rates an old session.
     */
    fun latestToRate(context: Context, dismissed: List<String>): String? {
        CoreRead.open(context)
        val json = SwiftCore.call("training.latestToRate", JSONObject().put("dismissedWorkouts", JSONArray(dismissed)).toString())
            ?: return null
        if (json == "null") return null
        return runCatching { JSONObject(json).optString("sessionId").takeIf { it.isNotEmpty() } }.getOrNull()
    }

    internal fun parse(json: String): List<Candidate> {
        val rows = JSONArray(json)
        return (0 until rows.length()).map { index ->
            val row = rows.getJSONObject(index)
            Candidate(row.getString("id"), row.getString("sessionId"), row.getString("sport"),
                row.getLong("startTs"), row.getLong("endTs"), row.getLong("fireTs"))
        }
    }
}
