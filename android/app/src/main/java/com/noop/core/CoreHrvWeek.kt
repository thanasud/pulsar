package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Where the week's HRV sits against the wearer's usual, as the shared core reads it (`hrv.week`, the Swift `HRVWeek` and
 * its words). The HRV page and the Test Centre both show this one reading. Blocking; call off the main thread.
 */
object CoreHrvWeek {
    data class Reading(
        /** "Your week: in your usual range", or how many nights are missing, in the app's language. */
        val line: String,
        val detail: String?,
        val weekMs: Double?, val lowMs: Double?, val highMs: Double?,
        /** The week's average on each of the last four weeks' days that had enough nights, oldest first. */
        val trail: List<Pair<String, Double>>,
        val overreachingWatch: Boolean,
    )

    /** [nights] as (day, RMSSD in ms); [today] is the wearer's day. Null when the core is not in this build. */
    fun read(nights: List<Pair<String, Double>>, today: String): Reading? {
        val args = JSONObject().put("today", today)
            .put("nights", JSONArray().apply { nights.forEach { (day, ms) -> put(JSONArray().put(day).put(ms)) } })
        val o = CoreMath.call("hrv.week", args) ?: return null
        val line = o.optString("line").ifEmpty { return null }
        fun number(key: String) = if (o.has(key) && !o.isNull(key)) o.getDouble(key) else null
        val days = o.optJSONArray("trailDays") ?: JSONArray()
        val values = o.optJSONArray("trailMs") ?: JSONArray()
        return Reading(line, if (o.isNull("detail")) null else o.optString("detail"), number("weekMs"), number("lowMs"), number("highMs"),
                       (0 until minOf(days.length(), values.length())).map { days.getString(it) to values.getDouble(it) },
                       o.optBoolean("overreachingWatch"))
    }
}
