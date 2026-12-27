package com.noop.core

import android.content.Context
import com.noop.ui.ProfileStore
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import org.json.JSONArray
import org.json.JSONObject

/**
 * The shared core's sensor calls (`sensors.*`, `measures.*`, `thresholds.*`, `radar.*`, `trainer.*`). Kotlin carries the
 * Bluetooth packets and draws the answers; what they mean, and every word, comes from the core.
 */
object CoreSensors {
    fun call(op: String, args: JSONObject = JSONObject()): JSONObject? {
        if (!SwiftCore.available) return null
        val out = SwiftCore.call(op, args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        return if (out.has("error")) null else out
    }

    fun imperial(context: Context): Boolean = UnitPrefs.distanceSystem(context) == UnitSystem.IMPERIAL

    /** Every kind of sensor with its name, symbol and test, as `SensorCheck`. */
    fun devices(context: Context): List<JSONObject> {
        if (!SwiftCore.available) return emptyList()
        val raw = SwiftCore.call("sensors.link.devices", JSONObject().put("imperial", imperial(context)).toString()) ?: return emptyList()
        val list = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until list.length()).mapNotNull { list.optJSONObject(it) }
    }

    /** `WorkoutMeasuresCard` of the session that started at [startTs]; null when nothing was measured. */
    fun workoutCard(context: Context, startTs: Long): JSONObject? {
        CoreRead.open(context)
        return call("measures.card", JSONObject().put("startTs", startTs).put("maxHR", ProfileStore.from(context).hrMax.toDouble())
            .put("imperial", imperial(context)))
    }

    /** The learned thresholds with their offers; [setup] is the plan's, so a typed value is not offered back. */
    fun thresholds(context: Context, setup: JSONObject?): List<JSONObject> {
        CoreRead.open(context)
        val args = wearer(context)
        setup?.let { args.put("setup", it) }
        val cards = call("thresholds.cards", args)?.optJSONArray("cards") ?: return emptyList()
        return (0 until cards.length()).mapNotNull { cards.optJSONObject(it) }
    }

    fun answer(context: Context, offer: JSONObject, accepted: Boolean) {
        CoreRead.open(context)
        call("thresholds.answer", JSONObject().put("offer", offer).put("answer", if (accepted) "accepted" else "declined"))
    }

    /** The wearer typed the value, or wants the accepted one gone: the learned one no longer counts. */
    fun clear(context: Context, kind: String) {
        CoreRead.open(context)
        call("thresholds.clear", JSONObject().put("kind", kind))
    }

    /** `RadarCard` of the next race with a target time in [plan]; null when there is none. */
    fun radar(context: Context, plan: JSONObject, goalId: String? = null): JSONObject? {
        CoreRead.open(context)
        val args = wearer(context).put("goals", plan.optJSONObject("goals") ?: return null).put("imperial", imperial(context))
        plan.optJSONObject("setup")?.let { args.put("setup", it) }
        goalId?.let { args.put("goalId", it) }
        return call("radar.card", args)
    }

    private fun wearer(context: Context): JSONObject {
        val profile = ProfileStore.from(context)
        return JSONObject().put("maxHR", profile.hrMax.toDouble())
            .apply { if (profile.hasWeight) put("weightKg", profile.weightKg) }
    }

    fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it) }

    fun bytes(hex: String): ByteArray = ByteArray(hex.length / 2) { hex.substring(2 * it, 2 * it + 2).toInt(16).toByte() }
}
