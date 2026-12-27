package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Blood pressure in the health records (`LabBloodPressure.swift`): the readings with their mmHg axis, and the readings
 * Health Connect holds, which the core files beside the typed ones without touching them. Blocking; call off the main
 * thread.
 */
object CoreBloodPressure {
    data class Reading(val takenAt: Long, val day: String, val systolic: Double, val diastolic: Double, val imported: Boolean)
    /** [ticks] are the axis lines in mmHg; every reading lies between the first and the last. */
    data class Course(val readings: List<Reading>, val ticks: List<Int>)
    data class Record(val id: String, val takenAt: Long, val day: String, val systolic: Double, val diastolic: Double)

    private fun call(op: String, args: JSONObject): JSONObject? {
        if (!SwiftCore.available) return null
        return SwiftCore.call(op, args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() }?.takeIf { !it.has("error") }
    }

    /** The readings from [from] on, all without it. Null when the core cannot be read. */
    fun course(deviceId: String, from: String? = null): Course? {
        val o = call("read.bloodPressure", JSONObject().put("deviceId", deviceId).apply { from?.let { put("from", it) } }) ?: return null
        val readings = o.optJSONArray("readings") ?: return null
        val ticks = o.optJSONArray("ticks") ?: JSONArray()
        return Course((0 until readings.length()).map { readings.getJSONObject(it) }.map {
            Reading(it.getLong("takenAt"), it.getString("day"), it.getDouble("systolic"), it.getDouble("diastolic"), it.optBoolean("imported"))
        }, (0 until ticks.length()).map { ticks.getInt(it) })
    }

    /** Files what Health Connect holds for the days [from] to [to], deletions included. Only after a read that went
     *  through: an empty list empties the window. Null when it could not be stored, else whether anything changed. */
    fun replace(records: List<Record>, from: String, to: String): Boolean? {
        val list = JSONArray(records.map {
            JSONObject().put("id", it.id).put("takenAt", it.takenAt).put("day", it.day).put("systolic", it.systolic).put("diastolic", it.diastolic)
        })
        return call("labs.importBloodPressure", JSONObject().put("readings", list).put("from", from).put("to", to))?.optBoolean("changed")
    }

    /** Takes every reading from Health Connect out again; typed ones stay. */
    fun removeImported(): Boolean = call("labs.removeBloodPressure", JSONObject())?.optBoolean("ok") == true
}
