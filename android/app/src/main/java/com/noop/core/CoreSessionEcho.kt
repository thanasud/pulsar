package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * The night after a workout, from the shared core (`activity.echo`, `activity.echoMorning`): figures, words and the
 * nights behind the wearer's own pattern, as on the iPhone (`SessionEchoCard`). Blocking; call off the main thread.
 */
object CoreSessionEcho {
    data class Figure(val name: String, val value: String, val place: String, val usual: String)
    /** One dot per night, as beats above or below its usual; [own] is this workout's night. */
    data class Row(val name: String, val offsets: List<Double>, val own: Double?)
    data class Card(
        val title: String, val waiting: String?, val figures: List<Figure>, val caution: String?,
        val pattern: String?, val rows: List<Row>, val axis: String, val thisNight: String,
    )
    /** The Training tab's row the morning after. */
    data class Morning(val startTs: Long, val title: String, val line: String)

    fun card(startTs: Long): Card? = answer("activity.echo", JSONObject().put("startTs", startTs), "card")?.let { o ->
        Card(
            o.getString("title"), o.text("waiting"),
            o.getJSONArray("figures").objects { Figure(it.getString("name"), it.getString("value"), it.getString("place"), it.getString("usual")) },
            o.text("caution"), o.text("pattern"),
            o.getJSONArray("rows").objects { r ->
                val a = r.getJSONArray("offsets")
                Row(r.getString("name"), (0 until a.length()).map(a::getDouble), if (r.isNull("own")) null else r.getDouble("own"))
            },
            o.getString("axis"), o.getString("thisNight"),
        )
    }

    fun morning(dismissedWorkouts: List<String>): Morning? =
        answer("activity.echoMorning", JSONObject().put("dismissedWorkouts", JSONArray(dismissedWorkouts)), "row")
            ?.let { Morning(it.getLong("startTs"), it.getString("title"), it.getString("line")) }

    private fun answer(op: String, args: JSONObject, key: String): JSONObject? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { JSONObject(json).optJSONObject(key) }.getOrNull()
    }

    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)
    private fun <T> JSONArray.objects(map: (JSONObject) -> T): List<T> = (0 until length()).map { map(getJSONObject(it)) }
}
