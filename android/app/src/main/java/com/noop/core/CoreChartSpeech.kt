package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/** How a chart's values are said: the kinds of the core's `ChartSpeech.Figure`. */
sealed interface ChartFigure {
    data class Number(val decimals: Int = 0, val unit: String = "") : ChartFigure
    data object Percent : ChartFigure
    /** Minutes, said as hours and minutes. */
    data object Duration : ChartFigure
    /** Kilograms, said in kg or lb. */
    data class Mass(val pounds: Boolean) : ChartFigure
}

/** The line a chart is read against. */
enum class ChartReference(internal val wire: String) { USUAL("usual"), NEED("need"), GOAL("goal") }

/** One line of a chart; [name] is said only where a chart holds several. */
data class ChartLine(val name: String, val values: List<Double>)

/**
 * The sentence TalkBack says about a chart ("Lowest 41, highest 88, latest 72, rising, usually 60"), worded and
 * judged by the core's `ChartSpeech`, the one VoiceOver reads on the iPhone. A core call: never on the main thread.
 */
object CoreChartSpeech {
    fun args(lines: List<ChartLine>, figure: ChartFigure, reference: Pair<ChartReference, Double>?): String {
        val o = JSONObject()
        fun numbers(values: List<Double>) = JSONArray().apply { values.forEach { if (it.isFinite()) put(it) } }
        if (lines.size == 1) o.put("values", numbers(lines[0].values))
        else o.put("series", JSONArray().apply {
            lines.forEach { put(JSONObject().put("name", it.name).put("values", numbers(it.values))) }
        })
        when (figure) {
            is ChartFigure.Number -> o.put("figure", "number").put("decimals", figure.decimals).put("unit", figure.unit)
            ChartFigure.Percent -> o.put("figure", "percent")
            ChartFigure.Duration -> o.put("figure", "duration")
            is ChartFigure.Mass -> o.put("figure", "mass").put("pounds", figure.pounds)
        }
        reference?.let { (kind, value) -> if (value.isFinite()) o.put("reference", kind.wire).put("referenceValue", value) }
        return o.toString()
    }

    fun text(lines: List<ChartLine>, figure: ChartFigure, reference: Pair<ChartReference, Double>?): String? =
        SwiftCore.call("read.chartSpeech", args(lines, figure, reference))
            ?.let { runCatching { JSONObject(it).optString("text") }.getOrNull() }?.takeIf { it.isNotBlank() }
}
