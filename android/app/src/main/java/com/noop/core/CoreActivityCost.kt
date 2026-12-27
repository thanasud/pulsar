package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * What each sport usually does to the next morning's Charge, from the shared core (`activity.costs`, `activity.usual`):
 * the journal's list, the note after logging a workout and the line on a workout's page. The core reads the whole
 * history and words it, as on the iPhone. Blocking; call off the main thread.
 */
object CoreActivityCost {
    data class Cost(
        /** The stable English name the icon and a match go by. */
        val sport: String,
        /** The same in the wearer's language. */
        val name: String,
        /** Charge points the morning after sits below the untouched days; negative when it sits above. */
        val delta: Double,
        val nextMorning: Double,
        val baseline: Double,
        val daysToBaseline: Int?,
        val sessions: Int,
        val solid: Boolean,
        val moves: Boolean,
        val sentence: String,
    )

    fun costs(dismissedWorkouts: List<String>): List<Cost> {
        if (!SwiftCore.available) return emptyList()
        val json = SwiftCore.call("activity.costs", args(dismissedWorkouts).toString()) ?: return emptyList()
        return runCatching {
            val a = JSONArray(json)
            (0 until a.length()).map { a.getJSONObject(it) }.map { o ->
                Cost(
                    o.getString("sport"), o.getString("name"), o.getDouble("delta"), o.getDouble("nextMorning"), o.getDouble("baseline"),
                    if (o.isNull("daysToBaseline")) null else o.getInt("daysToBaseline"), o.getInt("sessions"),
                    o.getBoolean("solid"), o.getBoolean("moves"), o.getString("sentence"),
                )
            }
        }.getOrDefault(emptyList())
    }

    /** The line for a workout of [sport], null until the core has a reliable figure for it. */
    fun usual(sport: String, dismissedWorkouts: List<String>): String? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call("activity.usual", args(dismissedWorkouts).put("sport", sport).toString()) ?: return null
        return runCatching { JSONObject(json).let { if (it.isNull("line")) null else it.getString("line") } }.getOrNull()
    }

    private fun args(dismissed: List<String>) = JSONObject().put("dismissedWorkouts", JSONArray(dismissed))
}
