package com.noop.core

import com.noop.data.WhoopRepository
import org.json.JSONObject

/**
 * Fork (DX23876), Android parity plan 1.3: one metric resolved across every compatible source as the iPhone's
 * `Repository.resolvedSeries` does (`MetricResolver`, `read.resolvedSeries`). Behind the same Lab switch as the daily
 * rows ([CoreDailyRows.coreReads]); Health, Lab Book and Compare read it through [WhoopRepository.resolvedSeries].
 * Blocking; call off the main thread.
 */
object CoreResolvedSeries {
    fun read(key: String, source: String, from: String, to: String, whoopSource: String): WhoopRepository.MetricSeriesResolution? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call("read.resolvedSeries", JSONObject().put("key", key).put("source", source)
            .put("from", from).put("to", to).put("whoopSource", whoopSource).toString()) ?: return null
        return parse(json)
    }

    /**
     * The source each day of [points] is shown under in a readings table, keyed by day (`read.readingsSources`,
     * `ScoreProvenance.readingsSources`): a day NOOP computed from a watch's readings names that watch, every other
     * day keeps its own source. Null without a core or for an unexpected answer; the caller then keeps the
     * points' own sources. Blocking; call off the main thread.
     */
    fun readingsSources(key: String, points: List<WhoopRepository.ResolvedMetricPoint>): Map<String, String>? {
        if (!SwiftCore.available) return null
        val wire = org.json.JSONArray()
        for (point in points) wire.put(org.json.JSONArray().put(point.day).put(point.source))
        val json = SwiftCore.call("read.readingsSources", JSONObject().put("key", key).put("points", wire).toString())
            ?: return null
        val o = runCatching { JSONObject(json) }.getOrNull() ?: return null
        if (o.has("error")) return null
        return o.keys().asSequence().associateWith { o.optString(it) }
    }

    /** Null for anything but the expected shape (a missing field included), so the caller reads Room instead. */
    internal fun parse(json: String): WhoopRepository.MetricSeriesResolution? = runCatching { parseOrThrow(json) }.getOrNull()

    private fun parseOrThrow(json: String): WhoopRepository.MetricSeriesResolution? {
        val o = runCatching { JSONObject(json) }.getOrNull() ?: return null
        if (!o.has("points")) return null
        val c = o.getJSONArray("candidates"); val p = o.getJSONArray("points")
        return WhoopRepository.MetricSeriesResolution(
            o.getString("requestedSource"),
            (0 until c.length()).map { c.getJSONObject(it).let { x -> WhoopRepository.MetricSourceCandidate(x.getString("source"), x.getString("key")) } },
            (0 until p.length()).map { p.getJSONObject(it).let { x ->
                WhoopRepository.ResolvedMetricPoint(x.getString("day"), x.getDouble("value"), x.getString("source"), x.getString("sourceKey")) } },
        )
    }
}
