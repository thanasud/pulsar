package com.noop.core

import com.noop.data.DailyMetric
import org.json.JSONArray
import org.json.JSONObject

/**
 * Last night against the wearer's usual and the week behind it, from the shared core (`sleep.glance`, `SleepGlance`):
 * the figures and the words of Today's Last night and Sleep duration cards, the same on both phones.
 */
data class CoreSleepGlance(
    /** "52 min longer than usual", "about usual", or null while there is no usual. */
    val line: String?,
    /** "usually 7 h 40 min". */
    val usualText: String?,
    val usualMinutes: Int?,
    val averageMinutes: Int?,
    /** The top of the week chart's hour axis. */
    val axisHours: Int,
    /** The seven days ending today, oldest first, a day without a night with null minutes. */
    val week: List<Night>,
) {
    data class Night(val day: String, val minutes: Int?, val text: String?)

    companion object {
        /**
         * Blocking; call off the main thread. Null without a core. [days] are the day rows the Sleep page reads its usual
         * from, [asleepMin] is last night as the card prints it and [wakeDay] the day it ended on.
         */
        fun read(asleepMin: Int?, wakeDay: String?, days: List<DailyMetric>, today: String): CoreSleepGlance? {
            if (!SwiftCore.available) return null
            val rows = JSONArray()
            for (d in days) rows.put(JSONObject().put("day", d.day).apply { d.totalSleepMin?.let { put("asleepMin", it) } })
            val args = JSONObject().put("days", rows).put("today", today)
            asleepMin?.let { args.put("asleepMin", it) }
            wakeDay?.let { args.put("wakeDay", it) }
            return SwiftCore.call("sleep.glance", args.toString())?.let(::parse)
        }

        internal fun parse(json: String): CoreSleepGlance? = runCatching {
            val o = JSONObject(json)
            fun text(k: String) = if (o.has(k) && !o.isNull(k)) o.getString(k) else null
            fun int(from: JSONObject, k: String) = if (from.has(k) && !from.isNull(k)) from.getInt(k) else null
            val week = o.getJSONArray("week")
            CoreSleepGlance(text("line"), text("usualText"), int(o, "usualMinutes"), int(o, "averageMinutes"),
                            o.getInt("axisHours"),
                            (0 until week.length()).map { i ->
                                week.getJSONObject(i).let {
                                    Night(it.getString("day"), int(it, "minutes"),
                                          if (it.has("text") && !it.isNull("text")) it.getString("text") else null)
                                }
                            })
        }.getOrNull()
    }
}
