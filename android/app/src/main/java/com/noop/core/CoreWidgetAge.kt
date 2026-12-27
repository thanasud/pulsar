package com.noop.core

import android.content.Context
import com.noop.R
import org.json.JSONObject
import java.time.LocalDate
import java.time.format.TextStyle
import java.util.Locale

/**
 * How old a widget's scores are (`widgets.scoreAge`), by the rule the iPhone widgets and the watch use
 * (`ScoreFreshness` in the shared core): whether the stored rings are too old to show at all, and the age of the
 * Charge and of the rings together, null while they are today's. The core decides; this only words the answer.
 */
object CoreWidgetAge {
    data class Age(val kind: String, val n: Int, val day: String?)
    data class Reply(val stale: Boolean, val charge: Age?, val rest: Age?, val scores: Age?)

    fun read(scoreDay: String?, chargeDay: String?, restDay: String?, asOfSec: Long,
             nowSec: Long = System.currentTimeMillis() / 1000): Reply? {
        if (!SwiftCore.available) return null
        val args = JSONObject().put("asOf", asOfSec).put("now", nowSec)
        scoreDay?.let { args.put("scoreDay", it) }
        chargeDay?.let { args.put("chargeDay", it) }
        restDay?.let { args.put("restDay", it) }
        val o = SwiftCore.call("widgets.scoreAge", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() }
            ?: return null
        if (o.has("error")) return null
        fun age(key: String): Age? = o.optJSONObject(key)?.let {
            Age(it.optString("kind"), it.optInt("n", 0), it.optString("day").takeIf { d -> d.isNotEmpty() })
        }
        return Reply(o.optBoolean("stale"), age("charge"), age("rest"), age("scores"))
    }

    /** The age in the iPhone widgets' words: "Yesterday", a weekday, "5 days ago", or the build age "2h ago". */
    fun words(context: Context, age: Age): String = when (age.kind) {
        "today" -> context.getString(R.string.w2_age_today)
        "yesterday" -> context.getString(R.string.w2_age_yesterday)
        "weekday" -> age.day?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
            ?.dayOfWeek?.getDisplayName(TextStyle.SHORT, Locale.getDefault()) ?: age.day.orEmpty()
        "daysAgo" -> context.resources.getQuantityString(R.plurals.w2_age_days_ago, age.n, age.n)
        "justNow" -> context.getString(R.string.w2_age_just_now)
        "minutes" -> context.getString(R.string.w2_age_minutes, age.n)
        "hours" -> context.getString(R.string.w2_age_hours, age.n)
        else -> context.getString(R.string.w2_age_days, age.n)
    }
}
