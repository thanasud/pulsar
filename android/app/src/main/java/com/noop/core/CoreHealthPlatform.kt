package com.noop.core

import org.json.JSONArray
import org.json.JSONObject

/**
 * A wearable read through Health Connect (NOOP without a strap): a watch, a ring or a band. Its single heart-rate
 * readings, HRV, respiratory rate, skin temperature and nights go to the shared core with their writer, which
 * keeps ONE wearable's readings and stores them under "health-connect-watch" with the same mapping the Apple
 * Watch uses (`HealthPlatformIngest`). Collecting is all that happens here; nothing is decided.
 */
class CoreHealthPlatform {
    private val hr = JSONArray()
    private val hrv = JSONArray()
    private val resp = JSONArray()
    private val sleep = JSONArray()
    private val skinTemp = JSONArray()
    private val movement = JSONArray()
    private val sources = JSONArray()
    private val sourceIndex = HashMap<String, Int>()

    /**
     * The writer of a reading: Health Connect's package as the key, the app's label and what Health Connect says
     * the device is ("watch", "ring", "band", "phone", "other"). Which writer is read the core decides
     * (`HealthWearableSource`); this only numbers them.
     */
    fun source(key: String, name: String, kind: String): Int = sourceIndex.getOrPut(key) {
        sources.put(JSONObject().put("key", key).put("name", name).put("kind", kind))
        sources.length() - 1
    }

    fun heartRate(epochSecond: Long, bpm: Long, src: Int) { hr.put(JSONArray().put(epochSecond).put(bpm).put(src)) }
    /** Health Connect's HRV is RMSSD (kind 1). */
    fun hrvRmssd(epochSecond: Long, ms: Double, src: Int) {
        hrv.put(JSONArray().put(epochSecond).put(ms).put(1).put(src))
    }
    fun respiratoryRate(epochSecond: Long, rate: Double, src: Int) {
        resp.put(JSONArray().put(epochSecond).put(rate).put(src))
    }
    /**
     * One skin-temperature record as Health Connect stores it: its span, its baseline in °C when the writer gave
     * one (null otherwise), its measurement location constant and its deltas as (epoch second, °C change). The
     * core decides what the record means (`HealthStreamMapping.skinTemperatureSpans`); a missing baseline is
     * passed as missing, never as zero. A value org.json cannot hold (NaN, infinite) is left out rather than thrown.
     */
    fun skinTemperature(start: Long, end: Long, baselineC: Double?, location: Int, deltas: List<Pair<Long, Double>>,
                        src: Int) {
        val points = JSONArray()
        for ((ts, delta) in deltas) if (delta.isFinite()) points.put(JSONArray().put(ts).put(delta))
        val record = JSONObject().put("start", start).put("end", end).put("location", location).put("deltas", points)
            .put("src", src)
        if (baselineC != null && baselineC.isFinite()) record.put("baseline", baselineC)
        skinTemp.put(record)
    }

    /**
     * One steps or active-energy record over its span. The core spreads it over five-minute movement buckets
     * (`HealthPlatformIngest.movementBuckets`), which tell a walked hour from a tense one in the hourly stress.
     */
    fun movement(start: Long, end: Long, steps: Long?, kcal: Double?, src: Int) {
        val record = JSONObject().put("start", start).put("end", end).put("src", src)
        if (steps != null) record.put("steps", steps)
        if (kcal != null && kcal.isFinite()) record.put("kcal", kcal)
        movement.put(record)
    }

    fun sleepStage(start: Long, end: Long, stage: String, source: String, src: Int) {
        sleep.put(JSONObject().put("start", start).put("end", end).put("stage", stage).put("source", source)
            .put("src", src))
    }

    val isEmpty: Boolean get() = hr.length() == 0 && sleep.length() == 0

    /** What one ingest stored, and the wearable it read. */
    data class Stored(val heartRate: Int, val nights: Int, val switched: Boolean)

    /**
     * Hands the readings over with the wearer's pick and the source read last ([WearableSourcePrefs]); the core
     * keeps one wearable's readings and says which. Null without a core.
     */
    fun store(context: android.content.Context, windowStart: Long, windowEnd: Long): Stored? {
        if (!SwiftCore.available || isEmpty) return null
        val input = JSONObject().put("hr", hr).put("hrv", hrv).put("resp", resp).put("sleep", sleep)
            .put("skinTempDeltas", skinTemp).put("sources", sources).put("movement", movement)
            .put("preferredSource", WearableSourcePrefs.preferred(context))
            .put("windowStart", windowStart).put("windowEnd", windowEnd)
        WearableSourcePrefs.previous(context)?.let { input.put("previousSource", it) }
        val args = JSONObject().put("deviceId", DEVICE_ID).put("input", input)
        val answer = SwiftCore.call("healthPlatform.ingest", args.toString()) ?: return null
        val json = runCatching { JSONObject(answer) }.getOrNull() ?: return null
        if (json.has("error")) return null
        WearableSourcePrefs.remember(context, json.optString("source").ifEmpty { null },
                                     json.optJSONArray("candidates"))
        return Stored(json.optInt("heartRate"), json.optInt("nights"), json.optBoolean("switched"))
    }

    companion object {
        /** `HealthPlatformDevice.healthConnectWatch` in the core. */
        const val DEVICE_ID = "health-connect-watch"
        /**
         * Setup ended with the watch chosen (`HealthPlatformIngest.chooseInSetup`): the watch is registered and made
         * the device where it may, before any import. True when it is the active device afterwards. Blocking.
         */
        fun chooseInSetup(): Boolean {
            if (!SwiftCore.available) return false
            val answer = SwiftCore.call("healthPlatform.chooseInSetup", JSONObject().put("deviceId", DEVICE_ID).toString())
                ?: return false
            return runCatching { JSONObject(answer).optBoolean("active") }.getOrDefault(false)
        }

        /** Whether [activeId], the registry's active device, is the Health Connect watch. */
        fun isActive(activeId: String?): Boolean = activeId == DEVICE_ID
        /** The rows NOOP computes from that watch's readings. */
        const val COMPUTED_ID = "$DEVICE_ID-noop"
    }
}

/**
 * The wearer's pick of wearable in Health Connect and what the last import found, kept for the next import and
 * the picker. `HealthWearableSource` in the core decides; these are only remembered.
 */
object WearableSourcePrefs {
    private const val PREFS = "noop_wearable_source"
    private const val PREFERRED = "preferred"
    private const val READ = "read"
    private const val CANDIDATES = "candidates"
    /** `HealthWearableSource.automatic`. */
    const val AUTOMATIC = "auto"

    data class Candidate(val key: String, val name: String, val kind: String, val nights: Int)

    private fun prefs(context: android.content.Context) =
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE)

    fun preferred(context: android.content.Context): String = prefs(context).getString(PREFERRED, AUTOMATIC) ?: AUTOMATIC
    fun setPreferred(context: android.content.Context, key: String) { prefs(context).edit().putString(PREFERRED, key).apply() }
    fun previous(context: android.content.Context): String? = prefs(context).getString(READ, null)

    fun remember(context: android.content.Context, read: String?, candidates: JSONArray?) {
        val edit = prefs(context).edit()
        if (read != null) edit.putString(READ, read)
        if (candidates != null) edit.putString(CANDIDATES, candidates.toString())
        edit.apply()
    }

    /** The wearables the last import found, a phone left out. */
    fun candidates(context: android.content.Context): List<Candidate> {
        val raw = prefs(context).getString(CANDIDATES, null) ?: return emptyList()
        val array = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until array.length()).mapNotNull { i ->
            val o = array.optJSONObject(i) ?: return@mapNotNull null
            if (o.optString("kind") == "phone") null
            else Candidate(o.optString("key"), o.optString("name"), o.optString("kind"),
                           o.optInt("heartRateNights") + o.optInt("sleepNights"))
        }
    }

    /** The name of the wearable read last, null before the first import. */
    fun readName(context: android.content.Context): String? {
        val key = previous(context) ?: return null
        return candidates(context).firstOrNull { it.key == key }?.name
    }
}
