package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876): Trends' "did it move" from the shared core (`trends.window.*`, Swift `CoreTrendWindow` over
 * `TrendWindow` in StrandAnalytics), the rule the iPhone's chart chip and change summary read (decision 2026-11-15):
 * split by date, never by how many readings there are, and no answer where a half is too thin to compare. Kotlin
 * only shows the figure. Blocking; call off the main thread. Analysis migration required: no.
 */
object CoreTrendWindow {
    /** The later stretch against the earlier one; [relative] is a share (0.2 = +20 %), null when it started at zero. */
    data class Change(val beforeMean: Double, val nowMean: Double, val beforeCount: Int, val nowCount: Int,
                      val absolute: Double, val relative: Double?)

    /** A chart card's chip (`TrendWindow.halves`): the later half of [points] against the earlier half, by date. */
    fun halves(points: List<CoreRead.Point>): Change? =
        ask("trends.window.halves", JSONObject().put("points", wire(points)))

    /** The [span] days ending on [today] against the [span] days before them (`WhatChanged.change`). */
    fun span(points: List<CoreRead.Point>, span: Int, today: String): Change? =
        ask("trends.window.span", JSONObject().put("points", wire(points)).put("span", span).put("today", today))

    /**
     * The points as one mean per calendar week, dated at the week's first reading (`trends.window.weekly`, the iPhone's
     * `ForgeTrendsView.weeklyMeans`), the week starting on [firstWeekday] (1 Sunday, 2 Monday). Display only; the
     * points unchanged when the core is not in this build.
     */
    fun weekly(points: List<CoreRead.Point>, firstWeekday: Int): List<CoreRead.Point> {
        if (!SwiftCore.available || points.isEmpty()) return points
        val json = SwiftCore.call("trends.window.weekly",
                                  JSONObject().put("points", wire(points)).put("firstWeekday", firstWeekday).toString())
            ?: return points
        return runCatching {
            val list = JSONArray(json)
            (0 until list.length()).map { i -> list.getJSONObject(i).let { CoreRead.Point(it.getString("day"), it.getDouble("value")) } }
        }.getOrDefault(points)
    }

    /** A line as the core draws it: "day", "week" or "month" means, each with the readings it rests on. */
    data class Line(val granularity: String, val points: List<CoreRead.Point>)

    /**
     * The line of a range (`trends.window.buckets`, `TrendLongView.line`, the iPhone's Trends lines): every day under
     * three months, weekly means up to two years, monthly means beyond. [spanDays] is the range's length, null for all
     * history. The points unchanged when the core is not in this build. Display only.
     */
    fun line(points: List<CoreRead.Point>, spanDays: Int?, today: String, firstWeekday: Int): Line {
        if (!SwiftCore.available || points.isEmpty()) return Line("day", points)
        val args = JSONObject().put("points", wire(points)).put("today", today).put("firstWeekday", firstWeekday)
        if (spanDays != null) args.put("spanDays", spanDays)
        val json = SwiftCore.call("trends.window.buckets", args.toString()) ?: return Line("day", points)
        return runCatching {
            val o = JSONObject(json)
            val list = o.getJSONArray("points")
            Line(o.getString("granularity"),
                 (0 until list.length()).map { i -> list.getJSONObject(i).let { CoreRead.Point(it.getString("day"), it.getDouble("value")) } })
        }.getOrDefault(Line("day", points))
    }

    /** Where "Jump to date" lands: the week step that holds a day, and whether two years are worth offering. */
    data class Jump(val offset: Int, val twoYears: Boolean)

    /** `trends.window.jump` (`TrendLongView.weekOffset`, `offersTwoYears`); [day] null asks only about two years. */
    fun jump(day: String?, today: String, earliest: String?, firstWeekday: Int): Jump {
        if (!SwiftCore.available) return Jump(0, false)
        val args = JSONObject().put("today", today).put("firstWeekday", firstWeekday)
        if (day != null) args.put("day", day)
        if (earliest != null) args.put("earliest", earliest)
        val json = SwiftCore.call("trends.window.jump", args.toString()) ?: return Jump(0, false)
        return runCatching { JSONObject(json).let { Jump(it.getInt("offset"), it.getBoolean("twoYears")) } }
            .getOrDefault(Jump(0, false))
    }

    private fun wire(points: List<CoreRead.Point>): JSONArray =
        JSONArray().apply { points.forEach { put(JSONArray().put(it.day).put(it.value)) } }

    private fun ask(op: String, args: JSONObject): Change? {
        if (!SwiftCore.available) return null
        val json = SwiftCore.call(op, args.toString()) ?: return null
        return runCatching { parse(json) }.getOrNull()
    }

    /** The core's answer: an object, or `null` when there is nothing to compare. */
    internal fun parse(json: String): Change? {
        if (json.trim() == "null") return null
        val o = JSONObject(json)
        if (o.has("error")) return null
        return Change(o.getDouble("beforeMean"), o.getDouble("nowMean"), o.getInt("beforeCount"), o.getInt("nowCount"),
                      o.getDouble("absolute"), if (o.has("relative") && !o.isNull("relative")) o.getDouble("relative") else null)
    }
}
