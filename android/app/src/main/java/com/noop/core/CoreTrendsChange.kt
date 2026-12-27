package com.noop.core

import org.json.JSONObject

/**
 * Fork (DX23876): Trends' "What changed" from the shared core (`trends.changeSummary`, Swift `CoreTrendsChange`
 * over `WhatChanged`): the measures, their verdicts and order, the measure the headline names and the headline's
 * kind, exactly as the iPhone's `TrendsChangeSummary` computes them. Only the words are Android's. Blocking; call
 * off the main thread. Analysis migration required: no.
 */
object CoreTrendsChange {
    enum class Verdict { Better, Worse, Steady, Neutral }
    enum class Headline { Strong, Tougher, Mixed, Steady }

    /** [title], [before], [now] and [readingsLine] are the iPhone's words for the row ("Other measures"). */
    data class Row(val key: String, val source: String, val change: Double, val verdict: Verdict, val split: Int,
                   val beforeMean: Double, val nowMean: Double, val title: String = "", val before: String = "",
                   val now: String = "", val readingsLine: String = "")

    data class Summary(val span: Int, val rows: List<Row>, val lead: Row?, val headline: Headline,
                       val better: Int, val worse: Int, val steady: Int)

    /** The summary over [span] days against the span before; null when the core is not in this build. */
    fun summary(span: Int, today: String? = null): Summary? {
        if (!SwiftCore.available) return null
        val args = JSONObject().put("span", span)
        if (today != null) args.put("today", today)
        val text = SwiftCore.call("trends.changeSummary", args.toString()) ?: return null
        return runCatching { parse(JSONObject(text)) }.getOrNull()
    }

    internal fun parse(json: JSONObject): Summary? {
        if (json.has("error")) return null
        val list = json.optJSONArray("rows")
        val rows = list.jsonObjects().map { r ->
            Row(key = r.optString("key"), source = r.optString("source"), change = r.optDouble("change", 0.0),
                verdict = when (r.optString("verdict")) {
                    "better" -> Verdict.Better
                    "worse" -> Verdict.Worse
                    "neutral" -> Verdict.Neutral
                    else -> Verdict.Steady
                },
                split = r.optInt("split", 0), beforeMean = r.optDouble("beforeMean", 0.0),
                nowMean = r.optDouble("nowMean", 0.0), title = r.optString("title"), before = r.optString("before"),
                now = r.optString("now"), readingsLine = r.optString("readingsLine"))
        }
        // The lead is named by its index into the same rows, so the headline and the card cannot part ways.
        val leadIndex = if (json.has("leadIndex") && !json.isNull("leadIndex")) json.optInt("leadIndex", -1) else -1
        val headline = when (json.optString("headline")) {
            "strong" -> Headline.Strong
            "tougher" -> Headline.Tougher
            "mixed" -> Headline.Mixed
            else -> Headline.Steady
        }
        return Summary(span = json.optInt("span", 0), rows = rows, lead = rows.getOrNull(leadIndex),
                       headline = headline, better = json.optInt("better", 0), worse = json.optInt("worse", 0),
                       steady = json.optInt("steady", 0))
    }
}
