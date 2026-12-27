package com.noop.core

import android.content.Context
import com.noop.analytics.Baselines
import com.noop.ui.NoopPrefs
import org.json.JSONObject

/**
 * Today's rings from the shared core (`today.snapshot`, `TodaySnapshot`): the block the iPhone's Today page, home
 * screen widget and watch read theirs from. Charge with its carried night, its calibrating state and the
 * recalibration floor, Rest and the stored Effort are resolved there; this only passes the wearer's recalibration
 * epochs, which live in Android's preferences, and reads the answer. Blocking; call off the main thread.
 */
object CoreTodaySnapshot {
    data class Snapshot(
        val day: String,
        val isToday: Boolean,
        val charge: Double?,
        /** scored, carried, calibrating or noData. */
        val chargeState: String,
        val carriedDay: String?,
        val carriedStale: Boolean,
        val calibratingNights: Int?,
        val rest: Double?,
        val storedEffort: Double?,
        val effort: Double?,
        /** The night Rest describes, and that night when it is carried from before today (Forge round 2026-12-17). */
        val restDay: String? = null,
        val restCarriedDay: String? = null,
        /** The line under the day's advice (`TrainingGuidanceText.basisLine`), null on a past day. */
        val basisLine: String? = null,
        /** Whose night a carried Charge or Rest is ("Last night · 16 Dec"), worded by the core. */
        val chargeCaption: String? = null,
        val restCaption: String? = null,
        /** While calibrating, the nights still missing before the first Charge. */
        val nightsLeft: Int? = null,
    )

    /** The rings for [day] (`yyyy-MM-dd`), or today's when null. Null without a core. */
    fun read(context: Context, day: String? = null): Snapshot? {
        if (!SwiftCore.available) return null
        val prefs = NoopPrefs.of(context)
        val args = JSONObject()
            .put("hrvEpoch", prefs.getLong(Baselines.hrvBaselineEpochKey, 0L).toDouble())
            .put("recoveryEpoch", prefs.getLong(Baselines.recoveryBaselineEpochKey, 0L).toDouble())
        if (day != null) args.put("day", day)
        return SwiftCore.call("today.snapshot", args.toString())?.let(::parse)
    }

    internal fun parse(json: String): Snapshot? = runCatching {
        val o = JSONObject(json)
        if (o.has("error")) return@runCatching null
        fun double(k: String): Double? = if (o.has(k) && !o.isNull(k)) o.getDouble(k) else null
        fun str(k: String): String? = if (o.has(k) && !o.isNull(k)) o.getString(k) else null
        Snapshot(
            day = o.getString("day"),
            isToday = o.getBoolean("isToday"),
            charge = double("charge"),
            chargeState = o.getString("chargeState"),
            carriedDay = if (o.has("carriedDay") && !o.isNull("carriedDay")) o.getString("carriedDay") else null,
            carriedStale = o.optBoolean("carriedStale", false),
            calibratingNights = if (o.has("calibratingNights") && !o.isNull("calibratingNights"))
                o.getInt("calibratingNights") else null,
            rest = double("rest"),
            storedEffort = double("storedEffort"),
            effort = double("effort"),
            restDay = str("restDay"),
            restCarriedDay = str("restCarriedDay"),
            basisLine = str("basisLine"),
            chargeCaption = str("chargeCaption"),
            restCaption = str("restCaption"),
            nightsLeft = if (o.has("nightsLeft") && !o.isNull("nightsLeft")) o.getInt("nightsLeft") else null,
        )
    }.getOrNull()

    /**
     * Today's one Effort target on the stored axis (`today.effortTarget`, `TodaySnapshot.effortTarget`): the advice's
     * range first, else Charge's band, and none from a carried Charge. Today, the Effort page and the Charge page all
     * read it here, as the iPhone's three read the core's resolver. Pure, so no store is needed; null without a core.
     */
    fun effortTarget(adviceLow: Double?, adviceHigh: Double?, charge: Double?, carried: Boolean): ClosedFloatingPointRange<Double>? {
        if (!SwiftCore.available) return null
        val args = JSONObject().put("carried", carried)
        if (charge != null) args.put("charge", charge)
        if (adviceLow != null && adviceHigh != null) args.put("adviceLow", adviceLow).put("adviceHigh", adviceHigh)
        val json = SwiftCore.call("today.effortTarget", args.toString()) ?: return null
        return parseTarget(json)
    }

    internal fun parseTarget(json: String): ClosedFloatingPointRange<Double>? = runCatching {
        val o = JSONObject(json)
        if (o.isNull("low") || o.isNull("high") || !o.has("low")) null else o.getDouble("low")..o.getDouble("high")
    }.getOrNull()
}
