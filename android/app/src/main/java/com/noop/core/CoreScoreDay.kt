package com.noop.core

import android.content.Context
import com.noop.analytics.Baselines
import com.noop.analytics.ScoreConfidence
import com.noop.ui.NoopPrefs
import org.json.JSONArray
import org.json.JSONObject

/**
 * A score page opened on one day, from the shared core (`scoreDay.read`, the iPhone's `ScoreDayRead`): which days the
 * arrows and the calendar reach, and for a past day what the page shows, judged by what was usual then. Today keeps its
 * own page, so [Read.page] is null for it. Blocking; call off the main thread.
 */
object CoreScoreDay {
    enum class Kind(val key: String) { Charge("charge"), Effort("effort"), Rest("rest") }

    data class Words(val chartTitle: String, val comparedThen: String, val noDrivers: String, val whatAddedToIt: String,
                     val noWorkout: String)
    /** [label] is the core's English name of the driver, which the screen maps to its own. */
    data class Driver(val label: String, val deltaPoints: Int, val value: Double, val range: CoreChargeRange.Range?)
    data class Factor(val label: String, val value: Double, val usual: Double?, val direction: Int)
    data class Night(val asleepMin: Double, val onsetTs: Long, val wakeTs: Long)
    data class Point(val day: String, val value: Double, val target: ClosedFloatingPointRange<Double>?)
    data class Page(val score: Double?, val missing: String?, val confidence: ScoreConfidence?, val drivers: List<Driver>,
                    val target: ClosedFloatingPointRange<Double>?, private val sentence: String?, val night: Night?,
                    val factors: List<Factor>, val chart: List<Point>) {
        /** Effort against its target, with the three figures as the screen writes them. */
        fun sentence(value: String, low: String, high: String): String? =
            sentence?.replace(VALUE_SLOT, value)?.replace(LOW_SLOT, low)?.replace(HIGH_SLOT, high)
    }
    data class Read(val day: String, val today: String, val firstDay: String?, val previousDay: String?,
                    val nextDay: String?, val words: Words, val page: Page?)

    /** [day] null for today. */
    fun read(context: Context, kind: Kind, day: String?): Read? {
        if (!SwiftCore.available) return null
        val prefs = NoopPrefs.of(context)
        val args = JSONObject().put("kind", kind.key)
            .put("hrvEpoch", prefs.getLong(Baselines.hrvBaselineEpochKey, 0L).toDouble())
            .put("recoveryEpoch", prefs.getLong(Baselines.recoveryBaselineEpochKey, 0L).toDouble())
        if (day != null) args.put("day", day)
        return SwiftCore.call("scoreDay.read", args.toString())?.let(::parse)
    }

    internal fun parse(json: String): Read? = runCatching {
        val o = JSONObject(json)
        val w = o.getJSONObject("words")
        Read(o.getString("day"), o.getString("today"), o.str("firstDay"), o.str("previousDay"), o.str("nextDay"),
             Words(w.getString("chartTitle"), w.getString("comparedThen"), w.getString("noDrivers"),
                   w.getString("whatAddedToIt"), w.getString("noWorkout")),
             o.optJSONObject("page")?.let(::page))
    }.getOrNull()

    private fun page(o: JSONObject) = Page(
        score = o.num("score"), missing = o.str("missing"),
        confidence = o.str("confidence")?.let { c -> ScoreConfidence.entries.firstOrNull { it.name.equals(c, ignoreCase = true) } },
        drivers = o.getJSONArray("drivers").objects().map { d ->
            Driver(d.getString("label"), d.getInt("deltaPoints"), d.getDouble("value"), d.optJSONObject("range")?.let { r ->
                CoreChargeRange.Range(r.getDouble("low"), r.getDouble("high"), r.getDouble("position"),
                                      r.getDouble("bandLow"), r.getDouble("bandHigh"))
            })
        },
        target = o.range("targetLow", "targetHigh"), sentence = o.str("sentence"),
        night = o.optJSONObject("night")?.let { Night(it.getDouble("asleepMin"), it.getLong("onsetTs"), it.getLong("wakeTs")) },
        factors = o.getJSONArray("factors").objects().map {
            Factor(it.getString("label"), it.getDouble("value"), it.num("usual"), it.getInt("direction"))
        },
        chart = o.getJSONArray("chart").objects().map { Point(it.getString("day"), it.getDouble("value"), it.range("low", "high")) },
    )

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.num(key: String): Double? = if (isNull(key)) null else getDouble(key)
    private fun JSONObject.range(low: String, high: String): ClosedFloatingPointRange<Double>? {
        return (num(low) ?: return null)..(num(high) ?: return null)
    }
    private fun JSONArray.objects(): List<JSONObject> = (0 until length()).map { getJSONObject(it) }

    /** Where the core leaves room for a figure in [Page.sentence] (`CoreScoreDay.valueSlot` and its two neighbours). */
    private const val VALUE_SLOT = "\u0001"
    private const val LOW_SLOT = "\u0002"
    private const val HIGH_SLOT = "\u0003"
}
