package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), wave 2: the long view from the shared core (`longview.*`, Swift `CoreLongView` over
 * `YearReviewRead` and `HeartRateRecoveryHistoryRead` in StrandCore). The year letter's figures and its rule (300 days
 * of a calendar year, the first two weeks of January, the conversation ledger) and heart-rate recovery over time are
 * the core's; Kotlin posts the letter and draws the card. Blocking; call off the main thread with the store open.
 * Analysis migration required: no.
 */
object CoreLongView {
    /** A year letter to post: its message [kind] ("year-letter"), [id] and the figures its words come from. */
    data class YearLetter(val kind: String, val id: String, val numbers: Map<String, Double>)

    /**
     * The year letter offered by itself ([annual], once in early January for a year with enough days and only when
     * the ledger lets it speak) or the one a wearer asked for. Null when there is none.
     */
    fun yearLetter(annual: Boolean, dismissedWorkouts: List<String>): YearLetter? {
        if (!SwiftCore.available) return null
        val args = JSONObject().put("mode", if (annual) "annual" else "onDemand")
            .put("dismissedWorkouts", JSONArray(dismissedWorkouts))
        val json = SwiftCore.call("longview.yearLetter", args.toString()) ?: return null
        return runCatching {
            val o = JSONObject(json)
            if (o.has("error") || o.isNull("kind")) return null
            val n = o.getJSONObject("numbers")
            YearLetter(o.getString("kind"), o.getString("id"), n.keys().asSequence().associateWith { n.getDouble(it) })
        }.getOrNull()
    }

    /** One measured session: its day and how far the pulse fell in the first minute, null without a reading then. */
    data class RecoverySession(val day: String, val sport: String, val dropOneMinute: Int?)

    /** The typical first-minute drop over the recent sessions and the ones before, each with its count. */
    data class Recovery(val sessions: List<RecoverySession>, val recentDrop: Int?, val recentCount: Int,
                        val earlierDrop: Int?, val earlierCount: Int)

    /** Heart-rate recovery after the last year's sessions for [maxHR] (`HeartRateRecoveryHistoryRead`). */
    fun heartRecovery(maxHR: Int, dismissedWorkouts: List<String>): Recovery? {
        if (!SwiftCore.available || maxHR <= 0) return null
        val args = JSONObject().put("maxHR", maxHR).put("dismissedWorkouts", JSONArray(dismissedWorkouts))
        val json = SwiftCore.call("longview.hrrHistory", args.toString()) ?: return null
        return runCatching {
            val o = JSONObject(json)
            if (o.has("error")) return null
            fun JSONObject.intOrNull(k: String) = if (has(k) && !isNull(k)) getInt(k) else null
            val list = o.getJSONArray("sessions")
            Recovery(
                (0 until list.length()).map { i ->
                    list.getJSONObject(i).let { RecoverySession(it.getString("day"), it.getString("sport"), it.intOrNull("dropOneMinute")) }
                },
                o.intOrNull("recentDrop"), o.getInt("recentCount"), o.intOrNull("earlierDrop"), o.getInt("earlierCount"),
            )
        }.getOrNull()
    }
}
