package com.noop.core

import org.json.JSONObject

/**
 * How much the strength logger and its summary show (`WorkoutDetail`: guided, normal, full): the levels with their
 * words, the one offer when it is due, and the guided page's one set. Everything is decided and worded in the core.
 *
 * Analysis migration required: no.
 */
object CoreWorkoutDetail {
    /** The stored level (`WorkoutDetail.key`), the iPhone's key; nothing stored shows everything. */
    const val KEY = "training.detail"
    /** The levels already offered (`WorkoutDetail.offeredKey`). */
    const val OFFERED = "training.detailOffered"
    /** When the first workout under the guided level began (`WorkoutDetail.guidedSinceKey`). */
    const val GUIDED_SINCE = "training.detailGuidedSince"
    const val GUIDED = "guided"
    const val FULL = "full"

    data class Level(val key: String, val title: String, val line: String)
    /** [offered] is what to store under [OFFERED] once the offer was answered, whatever the answer was. */
    data class Offer(val key: String, val title: String, val body: String, val take: String, val leave: String, val offered: String)
    data class Page(val level: String, val menu: String, val levels: List<Level>, val everything: String, val offer: Offer?,
                    /** What the logger stores under [GUIDED_SINCE] as its workout opens, 0 while the level is not guided. */
                    val guidedSince: Long)

    fun page(stored: String?, offered: String?, guidedSince: Long = 0): Page? =
        call("training.detail", JSONObject().apply { stored?.let { put("stored", it) }; offered?.let { put("offered", it) }
            put("guidedSince", guidedSince) })?.let { json ->
            runCatching {
                val o = JSONObject(json)
                val levels = o.getJSONArray("levels")
                Page(o.getString("level"), o.getString("menu"),
                     (0 until levels.length()).map { i ->
                         levels.getJSONObject(i).let { Level(it.getString("key"), it.getString("title"), it.getString("line")) }
                     },
                     o.getString("everything"),
                     o.optJSONObject("offer")?.let {
                         Offer(it.getString("key"), it.getString("title"), it.getString("body"), it.getString("take"),
                               it.getString("leave"), it.getString("offered"))
                     }, o.optLong("guidedSince"))
            }.getOrNull()
        }

    /** [exercise] and [set] are the draft's ids, null once every set is done; [leads] is false for a circuit. */
    data class Step(val leads: Boolean, val exercise: String?, val set: String?, val label: String, val progress: String,
                    val next: String?, val done: String, val howTo: String, val allDone: String, val finish: String)

    fun step(): Step? = call("training.guidedStep", JSONObject())?.let { json ->
        runCatching {
            val o = JSONObject(json)
            fun text(key: String): String? = if (o.isNull(key)) null else o.getString(key)
            Step(o.getBoolean("leads"), text("exercise"), text("set"), text("label").orEmpty(), text("progress").orEmpty(),
                 text("next"), o.getString("done"), o.getString("howTo"), o.getString("allDone"), o.getString("finish"))
        }.getOrNull()
    }

    /** One step up or down of a set's value by the core's step; [field] is `weight`, `reps`, `left`, `right`, `seconds` or `distance`. */
    fun adjust(set: String, field: String, up: Boolean, stepPrefs: JSONObject): CoreTraining.Draft? =
        call("training.guidedAdjust", JSONObject(stepPrefs.toString()).put("set", set).put("field", field).put("up", up))
            ?.let(CoreTraining::parseDraft)

    private fun call(op: String, args: JSONObject): String? =
        if (SwiftCore.available) SwiftCore.call(op, args.toString()) else null
}
