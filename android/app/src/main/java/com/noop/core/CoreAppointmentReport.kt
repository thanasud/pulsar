package com.noop.core

import android.content.Context
import org.json.JSONObject

/**
 * The wearer's own records for the shareable report (`AppointmentReport.swift`): weight, blood pressure, lab values and
 * medication days, read and counted by the core. Blocking; call off the main thread.
 */
object CoreAppointmentReport {
    /** In the order they are printed. [raw] is what is remembered of the wearer's choice. */
    enum class Part(val raw: String, val key: String) {
        WEIGHT("weight", "Weight"), BLOOD_PRESSURE("bloodPressure", "Blood pressure"),
        LABS("labs", "Lab values"), MEDICATION("medication", "Medication days")
    }

    /** One value and its day; a result without a number carries its words. */
    data class Figure(val day: String, val value: Double?, val text: String?)
    data class Row(
        val id: String, val name: String, val unit: String, val decimals: Int, val count: Int, val first: Figure, val latest: Figure,
        val average: Double?, val low: Figure?, val high: Figure?, val reference: String?, val stretches: List<Pair<String, String>>?,
    )
    data class Section(val part: Part, val rows: List<Row>, val entries: Int)
    data class Content(val sections: List<Section>)

    /** Null when nothing is chosen or the core cannot be read. */
    fun read(context: Context, deviceId: String, parts: Set<Part>, from: String, to: String): Content? {
        if (parts.isEmpty() || !SwiftCore.available) return null
        val args = CoreJournal.base(context).put("deviceId", deviceId).put("parts", parts.joinToString(",") { it.raw })
            .put("from", from).put("to", to)
        val o = SwiftCore.call("report.appointment", args.toString())?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return null
        val sections = o.optJSONArray("sections") ?: return null
        return Content((0 until sections.length()).map { sections.getJSONObject(it) }.mapNotNull { s ->
            val part = Part.entries.firstOrNull { it.raw == s.optString("part") } ?: return@mapNotNull null
            val rows = s.getJSONArray("rows")
            Section(part, (0 until rows.length()).map { row(rows.getJSONObject(it)) }, s.optInt("entries"))
        })
    }

    private fun row(o: JSONObject) = Row(
        o.getString("id"), o.getString("name"), o.getString("unit"), o.getInt("decimals"), o.getInt("count"),
        figure(o.getJSONObject("first")), figure(o.getJSONObject("latest")),
        if (o.isNull("average")) null else o.getDouble("average"), o.optJSONObject("low")?.let(::figure), o.optJSONObject("high")?.let(::figure),
        if (o.isNull("reference")) null else o.getString("reference"),
        o.optJSONArray("stretches")?.let { a -> (0 until a.length()).map { a.getJSONObject(it) }.map { it.getString("from") to it.getString("to") } },
    )

    private fun figure(o: JSONObject) = Figure(o.getString("day"), if (o.isNull("value")) null else o.getDouble("value"),
        if (o.isNull("text")) null else o.getString("text"))
}
