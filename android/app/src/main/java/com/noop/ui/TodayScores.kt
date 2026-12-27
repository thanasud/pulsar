package com.noop.ui

import android.content.Context
import com.noop.core.CoreLiveEffort
import com.noop.core.CoreTodaySnapshot
import java.time.LocalDate

/**
 * Charge, Effort and Rest as Today's rings show them, read in ONE place: the shared core's `TodaySnapshot`
 * (`today.snapshot`), the block the iPhone's Today page, home screen widget and watch read theirs from. Charge's carry,
 * its calibrating state and the recalibration floor (#94), Rest and the stored Effort are the core's rules; Effort's
 * live score over today's heart rate is the core's too (`read.liveEffort`), floored at the snapshot's stored row.
 * Today's hero and both widget producers (the app and the background service) read it, so the home screen cannot show
 * other figures than the app, and neither can show other figures than the iPhone. Blocking; call off the main thread.
 */
object TodayScores {
    data class Scores(
        val charge: Double?,
        val effort: Double?,
        val rest: Double?,
        /** The night a carried Charge comes from, and whether it is past the freshness cap ("Latest sleep"). */
        val chargeCarriedDay: String? = null,
        val chargeCarriedStale: Boolean = false,
        /** True while the Charge baseline is still learning: the ring is empty, not missing. */
        val chargeCalibrating: Boolean = false,
        /** The night a carried Rest comes from (`TodaySnapshot.restCarriedDay`), null for last night's own. */
        val restCarriedDay: String? = null,
        /** The line under the day's advice: the nights it stands on (`TrainingGuidanceText.basisLine`). */
        val basisLine: String? = null,
        /** Whose night a carried Charge or Rest is, worded by the core, for the spoken ring and the Rest page. */
        val chargeCaption: String? = null,
        val restCaption: String? = null,
        /** While Charge is learning its baseline, the nights still missing before the first one (`Charge.nightsLeft`). */
        val chargeNightsLeft: Int? = null,
    ) {
        /** Today's own Charge, null when it is carried, calibrating or missing: the one an Effort target reads. */
        val ownCharge: Double? get() = if (chargeCarriedDay == null && !chargeCalibrating) charge else null
    }

    /** The rings for [shown], as the core resolves them. Null without a core. */
    fun resolve(context: Context, shown: LocalDate): Scores? =
        CoreTodaySnapshot.read(context, shown.toString())?.let { scores(it, liveEffort(context, it)) }

    /** The live Effort over today's heart rate, floored at the stored row; the core says which day is today. */
    private fun liveEffort(context: Context, snap: CoreTodaySnapshot.Snapshot): Double? =
        if (snap.isToday) CoreLiveEffort.today(context, snap.storedEffort) ?: snap.effort else snap.effort

    private fun scores(snap: CoreTodaySnapshot.Snapshot, effort: Double?): Scores =
        Scores(charge = snap.charge, effort = effort, rest = snap.rest, chargeCarriedDay = snap.carriedDay,
               chargeCarriedStale = snap.carriedStale, chargeCalibrating = snap.chargeState == "calibrating",
               restCarriedDay = snap.restCarriedDay, basisLine = snap.basisLine,
               chargeCaption = snap.chargeCaption, restCaption = snap.restCaption, chargeNightsLeft = snap.nightsLeft)

    @Volatile private var cachedSnapshot: Pair<String, CoreTodaySnapshot.Snapshot>? = null
    @Volatile private var cached: Pair<String, Scores>? = null

    /**
     * Today's rings for the widget producers, which push at heart-rate cadence. The snapshot is read again only when
     * the logical day, the core's data revision or a recalibration changes; the live Effort once a minute. Null without a core, so a
     * producer keeps its own fallback.
     */
    fun current(context: Context): Scores? {
        if (!com.noop.core.SwiftCore.available) return null
        val today = logicalDayNow()
        // A recalibration moves no stored data but changes what may be carried, so its epochs are part of the key.
        val prefs = NoopPrefs.of(context)
        val epochs = "${prefs.getLong(com.noop.analytics.Baselines.hrvBaselineEpochKey, 0L)}-" +
            "${prefs.getLong(com.noop.analytics.Baselines.recoveryBaselineEpochKey, 0L)}"
        val snapKey = "$today|${com.noop.core.CoreShadow.dataRevision.value}|$epochs"
        val key = "$snapKey|${System.currentTimeMillis() / 60_000}"
        cached?.let { (k, s) -> if (k == key) return s }
        return runCatching {
            com.noop.core.CoreRead.open(context)
            val snap = cachedSnapshot?.takeIf { it.first == snapKey }?.second
                ?: CoreTodaySnapshot.read(context, today.toString())?.also { cachedSnapshot = snapKey to it }
            snap?.let { scores(it, liveEffort(context, it)) }
        }.getOrNull()?.also { cached = key to it }
    }

    private const val LAST_KEY = "forge.today.ringsCache"

    /**
     * The last rings Today drew for [day], so a cold start shows them at once while the first read runs (Forge round
     * 2026-12-17, item 5), as iOS's `ForgeTodayRingsCache`. Another day's are never returned.
     */
    fun lastKnown(context: Context, day: LocalDate): Scores? = runCatching {
        val raw = NoopPrefs.of(context).getString(LAST_KEY, null) ?: return null
        val o = org.json.JSONObject(raw)
        if (o.optString("day") != day.toString()) return null
        fun d(k: String): Double? = if (o.has(k) && !o.isNull(k)) o.getDouble(k) else null
        fun t(k: String): String? = if (o.has(k) && !o.isNull(k)) o.getString(k) else null
        Scores(charge = d("charge"), effort = d("effort"), rest = d("rest"), chargeCarriedDay = t("chargeCarriedDay"),
               chargeCarriedStale = o.optBoolean("chargeCarriedStale"), chargeCalibrating = o.optBoolean("chargeCalibrating"),
               restCarriedDay = t("restCarriedDay"), basisLine = t("basisLine"), chargeCaption = t("chargeCaption"),
               restCaption = t("restCaption"))
    }.getOrNull()

    /** Keeps [scores] as today's last known rings. */
    fun saveLast(context: Context, day: LocalDate, scores: Scores) {
        val o = org.json.JSONObject().put("day", day.toString())
            .put("charge", scores.charge ?: org.json.JSONObject.NULL).put("effort", scores.effort ?: org.json.JSONObject.NULL)
            .put("rest", scores.rest ?: org.json.JSONObject.NULL)
            .put("chargeCarriedDay", scores.chargeCarriedDay ?: org.json.JSONObject.NULL)
            .put("chargeCarriedStale", scores.chargeCarriedStale).put("chargeCalibrating", scores.chargeCalibrating)
            .put("restCarriedDay", scores.restCarriedDay ?: org.json.JSONObject.NULL)
            .put("basisLine", scores.basisLine ?: org.json.JSONObject.NULL)
            .put("chargeCaption", scores.chargeCaption ?: org.json.JSONObject.NULL)
            .put("restCaption", scores.restCaption ?: org.json.JSONObject.NULL)
        NoopPrefs.of(context).edit().putString(LAST_KEY, o.toString()).apply()
    }
}
