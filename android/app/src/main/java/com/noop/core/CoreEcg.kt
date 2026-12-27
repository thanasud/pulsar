package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * Fork (DX23876), Android parity plan 2.3: saved WHOOP MG ECG readings from the shared core (`CoreEcg`): the list,
 * one reading's strip with the strap's result and the measurements taken from it. Blocking; call off the main thread.
 */
object CoreEcg {
    data class Reading(
        val id: String, val startTs: Long, val category: String, val title: String, val tone: String,
        val averageHr: Int?, val variability: Int?, val seconds: Int, val wrist: String, val resultCode: Int,
        val quality: Int?, val missingSegments: Int, val interruptions: Int, val status: String, val unreadable: List<String>,
        val excerpt: List<Int> = emptyList(),
    )
    data class Analysis(
        val meanHeartRate: Double, val minHeartRate: Double, val maxHeartRate: Double, val irregularBeats: Int,
        val rmssdMs: Double?, val sdnnMs: Double?, val pnn50: Double?, val template: List<Double>, val templateRIndex: Int,
        val beatsAveraged: Int, val beatsDetected: Int, val fiducialsMs: List<Pair<String, Double>>,
        val prMs: Double?, val qrsMs: Double?, val qtMs: Double?, val qtcFridericiaMs: Double?,
        val beats: List<Double>, val intervals: List<Interval>, val intervalLowMs: Double, val intervalHighMs: Double,
    )
    /** The time from the beat before to the one at [seconds]. */
    data class Interval(val seconds: Double, val ms: Double, val irregular: Boolean)
    /** [trace] is the strip as it is drawn, lost stretches null. */
    data class Detail(val reading: Reading, val trace: List<Int?>, val analysis: Analysis?)
    data class ComparisonRow(val measure: String, val first: Int?, val second: Int?, val difference: Int?)
    data class Comparison(val first: Detail, val second: Detail, val rows: List<ComparisonRow>)

    /** A reading being recorded (`CoreEcgCapture.Snapshot`), texts in the app's language. */
    data class Capture(
        val phase: String = "idle", val running: Boolean = false, val title: String = "", val hint: String = "",
        val progress: Int = 0, val remaining: Int? = null, val elapsed: Int = 0, val liveHr: Int? = null,
        val quality: Int = 0, val interruptions: Int = 0, val failure: String? = null,
        val unreadable: List<String> = emptyList(), val savedReadingId: String? = null,
        val cleanupIncomplete: Boolean = false, val mayBeRunning: Boolean = false, val live: List<Int> = emptyList(),
    )
    class Send(val token: Int, val opcode: Int, val payload: ByteArray, val cleanup: Boolean)
    class CaptureUpdate(val state: Capture, val send: Send?, val logs: List<String>)

    /** Every saved reading, newest first; with [endingFrom] (unix seconds) only those that ended at or after it. */
    fun readings(endingFrom: Long? = null): List<Reading>? =
        call("ecg.readings", JSONObject().apply { endingFrom?.let { put("endingFrom", it) } }.toString())?.let(::parseList)
    fun delete(id: String): List<Reading>? = call("ecg.delete", JSONObject().put("id", id).toString())?.let(::parseList)
    fun reading(id: String): Detail? = call("ecg.reading", JSONObject().put("id", id).toString())?.let(::parseDetail)

    fun compare(id: String, other: String): Comparison? =
        call("ecg.compare", JSONObject().put("id", id).put("other", other).toString())?.let(::parseComparison)

    internal fun parseComparison(json: String): Comparison? = runCatching {
        val o = JSONObject(json)
        val rows = o.getJSONArray("rows")
        Comparison(checkNotNull(parseDetail(o.getJSONObject("first").toString())) { "first reading did not parse" },
                   checkNotNull(parseDetail(o.getJSONObject("second").toString())) { "second reading did not parse" },
                   (0 until rows.length()).map { rows.getJSONObject(it) }.map {
                       ComparisonRow(it.getString("measure"), it.int("first"), it.int("second"), it.int("difference"))
                   })
    }.getOrNull()

    /** One answer of the running reading; the trace of [before] stays when the answer carries none. */
    internal fun parseCapture(json: String, before: Capture): CaptureUpdate? = runCatching {
        val o = JSONObject(json)
        val send = o.optJSONObject("send")?.let { s ->
            val bytes = s.getJSONArray("payload")
            Send(s.getInt("token"), s.getInt("opcode"), ByteArray(bytes.length()) { bytes.getInt(it).toByte() }, s.getBoolean("cleanup"))
        }
        CaptureUpdate(
            Capture(
                o.getString("phase"), o.getBoolean("running"), o.optString("title"), o.optString("hint"), o.optInt("progress"),
                o.int("remaining"), o.optInt("elapsed"), o.int("liveHr"), o.optInt("quality"), o.optInt("interruptions"),
                if (o.isNull("failure")) null else o.getString("failure"), o.strings("unreadable"),
                if (o.isNull("savedReadingId")) null else o.getString("savedReadingId"),
                o.optBoolean("cleanupIncomplete"), o.optBoolean("mayBeRunning"),
                o.optJSONArray("live")?.let { a -> (0 until a.length()).map { a.getInt(it) } } ?: before.live,
            ),
            send, o.strings("logs"),
        )
    }.getOrNull()

    private fun JSONObject.strings(k: String): List<String> =
        optJSONArray(k).let { a -> a.jsonStrings() }
    private fun JSONObject.dbl(k: String) = if (has(k) && !isNull(k)) getDouble(k) else null
    private fun JSONObject.int(k: String) = if (has(k) && !isNull(k)) getInt(k) else null

    internal fun parseList(json: String): List<Reading>? {
        val a = runCatching { JSONObject(json).getJSONArray("readings") }.getOrNull() ?: return null
        return (0 until a.length()).map { reading(a.getJSONObject(it)) }
    }

    private fun reading(o: JSONObject) = Reading(
        o.getString("id"), o.getLong("startTs"), o.optString("category"), o.optString("title"), o.optString("tone"),
        o.int("averageHr"), o.int("variability"), o.optInt("seconds"), o.optString("wrist"), o.optInt("resultCode"),
        o.int("quality"), o.optInt("missingSegments"), o.optInt("interruptions"), o.optString("status"),
        o.strings("unreadable"),
        o.optJSONArray("excerpt").let { e -> e.jsonInts() },
    )

    internal fun parseDetail(json: String): Detail? {
        val o = runCatching { JSONObject(json) }.getOrNull() ?: return null
        val samples = o.optJSONArray("trace") ?: JSONArray()
        val analysis = o.optJSONObject("analysis")?.let { a ->
            val t = a.optJSONArray("template") ?: JSONArray()
            Analysis(
                a.getDouble("meanHeartRate"), a.getDouble("minHeartRate"), a.getDouble("maxHeartRate"), a.optInt("irregularBeats"),
                a.dbl("rmssdMs"), a.dbl("sdnnMs"), a.dbl("pnn50"), (0 until t.length()).map { t.getDouble(it) },
                a.optInt("templateRIndex"), a.optInt("beatsAveraged"), a.optInt("beatsDetected"),
                listOf("P" to "pOnsetMs", "Q" to "qrsOnsetMs", "J" to "jPointMs", "T" to "tEndMs")
                    .mapNotNull { (label, key) -> a.dbl(key)?.let { label to it } },
                a.dbl("prMs"), a.dbl("qrsMs"), a.dbl("qtMs"), a.dbl("qtcFridericiaMs"),
                a.optJSONArray("beats").let { b -> b.jsonDoubles() },
                a.optJSONArray("intervals").let { b -> b.jsonObjects() }
                    .map { Interval(it.getDouble("seconds"), it.getDouble("ms"), it.optBoolean("irregular")) },
                a.optDouble("intervalLowMs", 600.0), a.optDouble("intervalHighMs", 1200.0),
            )
        }
        return Detail(reading(o.getJSONObject("reading")),
                      (0 until samples.length()).map { if (samples.isNull(it)) null else samples.getInt(it) }, analysis)
    }

    private fun call(op: String, args: String): String? = if (SwiftCore.available) SwiftCore.call(op, args) else null
}
