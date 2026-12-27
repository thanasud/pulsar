package com.noop.core

import android.content.Context
import com.noop.analytics.IllnessDistance
import com.noop.analytics.IllnessSignalEngine
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import org.json.JSONObject

/**
 * Fork (DX23876), training plan phase 3 (Q70, Q76): the illness heads-up from the shared core (`health.illness` over
 * `IllnessSignalReading`, the reading the iPhone runs), in place of the Kotlin z-scores. The cycle context (the
 * wearer's own second-half rise from earlier cycles) is worked out there too. Kotlin keeps the result types for the
 * cards. Blocking; call off the main thread. Analysis migration required: no.
 */
object CoreIllness {
    data class Output(
        val result: IllnessSignalEngine.Result,
        val distance: IllnessDistance.Result,
        val baselineTrusted: Boolean,
        /** True when the heads-up is lower because the wearer's own cycle rise explains it. */
        val cycleAdjusted: Boolean,
        /** A body signal for the messages page (plan B2), worked out by the core's `BodySignalRule`. */
        val body: BodySignal? = null,
    )

    /** A body signal as the message it becomes: kind, episode id, figures and the day to record as the family's last. */
    data class BodySignal(val kind: String, val id: String, val numbers: Map<String, Number>, val day: String)

    /**
     * The early-warning text the banner and the notification show, from the core's one illness reading: the
     * reading's own copy when its level is raised or already unwell, with "probably your cycle" when the wearer's own
     * second-half rise lowered it (Q70); null otherwise. The app and the background service both read it here, so
     * no rule of its own is left on this phone (Q76). Blocking: call it off the main thread.
     */
    fun alertMessage(context: Context, days: List<com.noop.data.DailyMetric>): String? {
        if (days.size < 14) return null
        val reading = runCatching { read(context, journalContext(days)) }.getOrNull() ?: return null
        // The body signals ride on the same reading, so they follow the watch's switch and the same history gate.
        reading.body?.let { com.noop.notif.BodySignalNotifier.raise(context, it) }
        val level = reading.result.level
        if (level != IllnessSignalEngine.Level.RAISED && level != IllnessSignalEngine.Level.ALREADY_UNWELL) return null
        return if (reading.cycleAdjusted)
            "${reading.result.copy} ${context.getString(com.noop.R.string.illness_probably_cycle)}" else reading.result.copy
    }

    /** What the journal adds to the reading: a hard or late day (two or more sessions on the latest day). */
    fun journalContext(days: List<com.noop.data.DailyMetric>): IllnessSignalEngine.Context =
        IllnessSignalEngine.Context(hardOrLateWorkout = (days.lastOrNull()?.exerciseCount ?: 0) >= 2,
                                    alreadyUnwell = false)

    fun read(context: Context, journal: IllnessSignalEngine.Context): Output? {
        if (!SwiftCore.available) return null
        CoreRead.open(context)
        val profile = ProfileStore.from(context)
        val args = JSONObject()
            .put("alcohol", journal.alcohol).put("stress", journal.stress).put("sauna", journal.sauna)
            .put("hardOrLateWorkout", journal.hardOrLateWorkout).put("travel", journal.travelPhaseJump)
            .put("alreadyUnwell", journal.alreadyUnwell)
            .put("labels", JSONObject().put("restingHR", "RHR up").put("skinTemp", "skin temp up")
                .put("hrv", "HRV down").put("respiration", "respiration up"))
            .put("sex", profile.sex).put("bodyFormulaSex", profile.bodyFormulaSex)
            .put("cycleTracking", NoopPrefs.cycleTracking(context))
            .put("context", NoopPrefs.of(context).getString(CoreCycle.KEY_CONTEXT, "") ?: "")
            .put("bodyLastDay", NoopPrefs.of(context).getString(com.noop.notif.BodySignalNotifier.KEY_LAST_DAY, null)
                ?: JSONObject.NULL)
        val json = SwiftCore.call("health.illness", args.toString()) ?: return null
        if (json.trim() == "null") return null
        return runCatching {
            val o = JSONObject(json)
            fun strings(k: String) = o.optJSONArray(k)?.let { a -> (0 until a.length()).map { a.getString(it) } }.orEmpty()
            Output(
                result = IllnessSignalEngine.Result(
                    score = o.getDouble("score"),
                    level = IllnessSignalEngine.Level.entries.firstOrNull { it.raw == o.getString("level") }
                        ?: IllnessSignalEngine.Level.QUIET,
                    firedSignals = strings("firedSignals"), suppressedBy = strings("suppressedBy"),
                    signalCount = o.getInt("signalCount"), copy = o.optString("copy")),
                distance = IllnessDistance.Result(o.getDouble("distance"), o.getInt("deviatingFeatures"),
                                                  o.getBoolean("distanceFires"), o.getBoolean("usedDiagonalFallback")),
                baselineTrusted = o.getBoolean("baselineTrusted"),
                cycleAdjusted = o.optBoolean("cycleAdjusted"),
                body = o.optJSONObject("body")?.let { b ->
                    val n = b.optJSONObject("numbers")
                    BodySignal(b.getString("kind"), b.getString("id"),
                               n?.keys()?.asSequence()?.associateWith { n.getDouble(it) as Number }.orEmpty(),
                               b.getString("day"))
                },
            )
        }.getOrNull()
    }

    /** Today's illness hint in the core's words (`today.illnessHint`, `IllnessHintText`), as the iPhone's card shows it. */
    data class Hint(val title: String, val signals: List<String>, val note: String, val notDiagnosis: String,
                    val doesntFit: String)

    /** The hint for today's reading; null without a core. Blocking: call it off the main thread. */
    fun hint(context: Context): Hint? {
        if (!SwiftCore.available) return null
        CoreRead.open(context)
        val json = SwiftCore.call("today.illnessHint", "{}") ?: return null
        return parseHint(json)
    }

    internal fun parseHint(json: String): Hint? = runCatching {
        val o = JSONObject(json)
        if (o.has("error")) return@runCatching null
        val a = o.optJSONArray("signals")
        Hint(o.getString("title"), a?.let { arr -> (0 until arr.length()).map { arr.getString(it) } }.orEmpty(),
             o.getString("note"), o.getString("notDiagnosis"), o.getString("doesntFit"))
    }.getOrNull()

    /** Where the day the hint was put away with "Doesn't fit" is kept (`TodayIllnessHint.dismissedDayKey`). */
    const val DISMISSED_DAY_KEY = "today.illnessHint.dismissedDay"

    /** Records "Doesn't fit" for [day] in the conversation ledger, as the iPhone does. Blocking. */
    fun doesntFit(context: Context, day: String) {
        NoopPrefs.of(context).edit().putString(DISMISSED_DAY_KEY, day).apply()
        if (!SwiftCore.available) return
        CoreRead.open(context)
        SwiftCore.call("today.illnessDoesntFit", JSONObject().put("day", day).toString())
    }
}
