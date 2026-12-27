package com.noop.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * Fork (DX23876), Forge wave 2: the jet-lag plan from the shared core (Swift `CoreJetLag` over `JetLag` and
 * `JetLagBook`), the same detection, plan, Today card and one notification as the iPhone. Only the phone's own UTC
 * offset is passed in: no location, no network. Blocking; call off the main thread. Analysis migration required: no.
 */
object CoreJetLag {
    data class Trip(val id: String, val homeOffsetMinutes: Int, val destinationOffsetMinutes: Int, val startDay: String,
                    val source: String, val declined: Boolean)

    /** One day of the plan; every time in minutes after midnight on the destination's clock. */
    data class Day(val index: Int, val day: String, val bedMinute: Int, val wakeMinute: Int, val lightStartMinute: Int,
                   val lightEndMinute: Int, val dimStartMinute: Int, val dimEndMinute: Int, val caffeineCutoffMinute: Int?)

    /** [nights] 0 means the standard window 23:00 to 07:00, before the strap has seen enough nights. */
    data class Usual(val bedMinute: Int, val wakeMinute: Int, val nights: Int)

    /** [direction] `earlier`, `later` or `none`. */
    data class Plan(val trip: Trip, val direction: String, val shiftMinutes: Int, val usual: Usual, val days: List<Day>)

    data class Card(val plan: Plan, val day: Day)

    /** [shiftMinutes] the trip's shift from home, east ahead, as the core reckons it (also when no plan is needed). */
    data class Page(val trip: Trip?, val plan: Plan?, val shiftMinutes: Int, val deviceOffsetMinutes: Int)

    data class Observed(val detected: Trip?, val notify: Boolean)

    /** The device's UTC offset now, in minutes. */
    fun deviceOffsetMinutes(): Int = ZonedDateTime.now().offset.totalSeconds / 60

    private fun base(): JSONObject = JSONObject()
        .put("now", System.currentTimeMillis() / 1000)
        .put("today", LocalDate.now(ZoneId.systemDefault()).toString())
        .put("offsetMinutes", deviceOffsetMinutes())

    private fun call(context: Context, op: String, args: JSONObject = base()): String? {
        if (!SwiftCore.available) return null
        CoreRead.open(context)
        return SwiftCore.call(op, args.toString())
    }

    /** One look at the zone; [background] true when no screen of the app is in front. */
    fun observe(context: Context, background: Boolean): Observed? {
        val json = call(context, "jetlag.observe", base().put("background", background)) ?: return null
        return runCatching {
            val o = JSONObject(json)
            Observed(o.optJSONObject("detected")?.let(::trip), o.optBoolean("notify"))
        }.getOrNull()
    }

    /** Today's card, when a plan day falls on today and the conversation ledger lets it speak. */
    fun card(context: Context): Card? {
        val json = call(context, "jetlag.card") ?: return null
        return runCatching {
            if (json.trim() == "null") return null
            val o = JSONObject(json)
            Card(plan(o.getJSONObject("plan")), day(o.getJSONObject("day")))
        }.getOrNull()
    }

    fun page(context: Context): Page? {
        val json = call(context, "jetlag.page") ?: return null
        return runCatching {
            val o = JSONObject(json)
            Page(o.optJSONObject("trip")?.let(::trip), o.optJSONObject("plan")?.let(::plan),
                 o.optInt("shiftMinutes", 0), o.optInt("deviceOffsetMinutes", deviceOffsetMinutes()))
        }.getOrNull()
    }

    /** Enters a trip ahead, from the zone the phone is in now. */
    fun planTrip(context: Context, destinationOffsetMinutes: Int, startDay: String): Boolean =
        call(context, "jetlag.planTrip", base().put("destinationOffsetMinutes", destinationOffsetMinutes)
            .put("startDay", startDay).put("homeOffsetMinutes", deviceOffsetMinutes())) != null

    /** "Don't offer for this trip". */
    fun decline(context: Context): Boolean = call(context, "jetlag.decline") != null

    fun remove(context: Context): Boolean = call(context, "jetlag.remove") != null

    /** The card's "See the plan" was tapped. */
    fun opened(context: Context): Boolean = call(context, "jetlag.opened") != null

    internal fun trip(o: JSONObject) = Trip(o.getString("id"), o.getInt("homeOffsetMinutes"),
                                            o.getInt("destinationOffsetMinutes"), o.getString("startDay"),
                                            o.optString("source", "detected"), o.optBoolean("declined"))

    internal fun day(o: JSONObject) = Day(o.getInt("index"), o.getString("day"), o.getInt("bedMinute"),
                                          o.getInt("wakeMinute"), o.getInt("lightStartMinute"), o.getInt("lightEndMinute"),
                                          o.getInt("dimStartMinute"), o.getInt("dimEndMinute"),
                                          if (o.has("caffeineCutoffMinute") && !o.isNull("caffeineCutoffMinute"))
                                              o.getInt("caffeineCutoffMinute") else null)

    internal fun plan(o: JSONObject): Plan {
        val u = o.getJSONObject("usual")
        val days: JSONArray = o.optJSONArray("days") ?: JSONArray()
        return Plan(trip(o.getJSONObject("trip")), o.optString("direction", "none"), o.optInt("shiftMinutes"),
                    Usual(u.getInt("bedMinute"), u.getInt("wakeMinute"), u.getInt("nights")),
                    (0 until days.length()).map { day(days.getJSONObject(it)) })
    }
}
