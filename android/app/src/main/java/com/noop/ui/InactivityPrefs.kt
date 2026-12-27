package com.noop.ui

import android.content.Context
import com.noop.analytics.SedentaryConfig
import com.noop.analytics.SedentaryDetector
import com.noop.analytics.SedentaryState

/**
 * InactivityPrefs — settings + persisted de-dup state for the inactivity reminder (#419).
 *
 * The detector schedules phone reminders. The notification listener handles all wrist settings.
 * The active-hours window is evaluated against the candidate bout's
 * LOCAL end time, NOT `now` — gravity only reaches the app on the strap's offload flush, so an
 * overnight bout is processed in the morning; keying off the bout's own end time is what makes
 * "active hours excludes nighttime sleep" actually hold.
 */
object InactivityPrefs {
    private const val FILE = "noop_inactivity_prefs"

    const val ENABLED = "inactivity.enabled"
    const val THRESHOLD_MIN = "inactivity.thresholdMinutes"
    const val RENUDGE_MIN = "inactivity.reNudgeMinutes"
    const val ACTIVE_HOURS_ENABLED = "inactivity.activeHoursEnabled"
    const val ACTIVE_START_MIN = "inactivity.activeStartMinutes"
    const val ACTIVE_END_MIN = "inactivity.activeEndMinutes"

    // De-dup / freshness state (persisted so a service/process restart can't repeat a replayed window).
    const val LAST_BUZZ_AT = "inactivity.lastBuzzAt"
    const val LAST_BUZZED_BOUT_START = "inactivity.lastBuzzedBoutStart"
    const val LAST_BUZZED_BOUT_END = "inactivity.lastBuzzedBoutEnd"
    const val LAST_PROCESSED_GRAVITY_TS = "inactivity.lastProcessedGravityTs"

    val intervalMinutes = 15..120
    const val INTERVAL_STEP_MIN = 5

    // Defaults (match SedentaryDetector / the PR #419 numbers).
    const val DEFAULT_THRESHOLD_MIN = SedentaryDetector.DEFAULT_THRESHOLD_MINUTES   // 45
    const val DEFAULT_RENUDGE_MIN = SedentaryDetector.DEFAULT_RENUDGE_MINUTES        // 30
    const val DEFAULT_ACTIVE_START_MIN = SedentaryDetector.DEFAULT_ACTIVE_START_MIN  // 09:00
    const val DEFAULT_ACTIVE_END_MIN = SedentaryDetector.DEFAULT_ACTIVE_END_MIN      // 17:00

    internal fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun getBool(ctx: Context, key: String, default: Boolean) = prefs(ctx).getBoolean(key, default)
    fun setBool(ctx: Context, key: String, value: Boolean) = prefs(ctx).edit().putBoolean(key, value).apply()
    fun getInt(ctx: Context, key: String, default: Int) = prefs(ctx).getInt(key, default)
    fun setInt(ctx: Context, key: String, value: Int) = prefs(ctx).edit().putInt(key, value).apply()
    fun getLong(ctx: Context, key: String, default: Long) = prefs(ctx).getLong(key, default)
    fun setLong(ctx: Context, key: String, value: Long) = prefs(ctx).edit().putLong(key, value).apply()

    fun enabled(ctx: Context) = getBool(ctx, ENABLED, false)
    fun thresholdMinutes(ctx: Context) = getInt(ctx, THRESHOLD_MIN, DEFAULT_THRESHOLD_MIN)
    fun reNudgeMinutes(ctx: Context) = getInt(ctx, RENUDGE_MIN, DEFAULT_RENUDGE_MIN)
    fun activeHoursEnabled(ctx: Context) = getBool(ctx, ACTIVE_HOURS_ENABLED, true)
    fun activeStartMinutes(ctx: Context) = getInt(ctx, ACTIVE_START_MIN, DEFAULT_ACTIVE_START_MIN)
    fun activeEndMinutes(ctx: Context) = getInt(ctx, ACTIVE_END_MIN, DEFAULT_ACTIVE_END_MIN)

    // ── Engine seams ─────────────────────────────────────────────────────────

    // Ignore wrist settings when deciding if a phone reminder is due. Require a worn strap
    // so a stationary strap on a desk cannot generate a sitting reminder.
    fun config(ctx: Context): SedentaryConfig = SedentaryConfig(
        enabled = enabled(ctx),
        notificationsMasterOn = true,
        thresholdMinutes = thresholdMinutes(ctx),
        reNudgeMinutes = reNudgeMinutes(ctx),
        activeHoursEnabled = activeHoursEnabled(ctx),
        activeStartMinutes = activeStartMinutes(ctx),
        activeEndMinutes = activeEndMinutes(ctx),
        quietHoursEnabled = false,
        onlyWhenWorn = true,
    )

    /** Rehydrate the persisted de-dup state (the LAST_* keys) the engine feeds back into `evaluate`. */
    fun state(ctx: Context): SedentaryState = SedentaryState(
        lastProcessedGravityTs = getLong(ctx, LAST_PROCESSED_GRAVITY_TS, 0L),
        lastBuzzAt = getLong(ctx, LAST_BUZZ_AT, 0L),
        lastBuzzedBoutStart = getLong(ctx, LAST_BUZZED_BOUT_START, 0L),
        lastBuzzedBoutEnd = getLong(ctx, LAST_BUZZED_BOUT_END, 0L),
    )

    /** Persist the engine's `nextState` so a process/service restart can't repeat a replayed window. */
    fun saveState(ctx: Context, s: SedentaryState) {
        setLong(ctx, LAST_PROCESSED_GRAVITY_TS, s.lastProcessedGravityTs)
        setLong(ctx, LAST_BUZZ_AT, s.lastBuzzAt)
        setLong(ctx, LAST_BUZZED_BOUT_START, s.lastBuzzedBoutStart)
        setLong(ctx, LAST_BUZZED_BOUT_END, s.lastBuzzedBoutEnd)
    }

    /** Local tz offset (seconds east of UTC) at [epochSec] — the engine evaluates active/quiet hours
     *  against the bout's local end time, so it needs the offset for that instant (DST-correct). */
    fun tzOffsetSec(epochSec: Long): Long =
        java.util.TimeZone.getDefault().getOffset(epochSec * 1000L) / 1000L
}
