package com.noop.core

import android.content.Context
import com.noop.R
import com.noop.data.SecurePrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId

/**
 * The intervals.icu lane on Android (docs/fork/intervals-icu/FACADE.md): platform credentials, the stored settings and
 * status, and the `intervalsICU.*` ops of the shared core. Every request, every record and every decision (what is
 * sent, what is skipped, when a direction may run) belongs to Swift; Kotlin keeps the API key in its own encrypted
 * store as the Hevy key is kept, keeps the settings and status JSON the core answers in SharedPreferences, and passes
 * both back in. Analysis migration required: no.
 */
object CoreIntervalsICU {
    private const val SECURE_FILE = "noop_intervals_icu_secure_prefs"
    private const val API_KEY = "api_key"
    private const val PREFS = "noop_intervals_icu"
    private const val SETTINGS = "settings"
    private const val STATUS = "status"
    private const val ATHLETE_NAME = "athleteName"
    /** How sending the plan last went, beside the four directions' status. */
    private const val PLAN_OUT_STATUS = "planOutStatus"
    /** The day the three-day failure line last went to the inbox, and that line's id. */
    private const val INBOX_DAY = "inboxDay"
    private const val INBOX_ITEM = "inboxItem"

    /** The four directions, by the core's raw value (`IntervalsICUDirection`). */
    const val WELLNESS = "wellness"
    const val UPLOAD = "upload"
    const val DOWNLOAD = "download"
    const val PLAN = "plan"
    val DIRECTIONS = listOf(WELLNESS, UPLOAD, DOWNLOAD, PLAN)

    /**
     * The wellness switches the page offers, in the core's wire order (`IntervalsICUWellnessField`). `avgSleepingHR`
     * has no switch: Forge never fills it.
     */
    val FIELDS = listOf("hrv", "restingHR", "sleepSecs", "sleepScore", "spO2", "respiration", "weight", "steps",
                        "readiness", "kcalConsumed")

    data class Settings(val athleteId: String, val enabled: Map<String, Boolean>, val modes: Map<String, String>,
                        val fields: Map<String, Boolean>, val sendsPlannedSessions: Boolean = false) {
        fun isEnabled(direction: String): Boolean = enabled[direction] ?: true
        fun isAutomatic(direction: String): Boolean = modes[direction] == "automatic"
        fun isOn(field: String): Boolean = fields[field] ?: (field != "readiness" && field != "kcalConsumed")
        /** Whether anything should run on its own, which decides whether the worker is scheduled at all. */
        val anyAutomatic: Boolean
            get() = sendsPlannedSessions || DIRECTIONS.any { isEnabled(it) && isAutomatic(it) }

        companion object {
            val EMPTY = Settings("", emptyMap(), emptyMap(), emptyMap())
        }
    }

    /**
     * One direction's status (the core's `IntervalsICUDirectionStatus`): [lastSuccessAt] is the last run without
     * error ("Last checked"), [lastSentAt] the last one that moved something ("Last sent").
     */
    data class DirectionStatus(val lastSuccessAt: Long?, val lastAttemptAt: Long?, val lastError: String?,
                               val failingSince: Long?, val lastCount: Int?, val lastSkipped: Map<String, Int>,
                               val lastFailed: Map<String, Int>, val lastSentAt: Long? = null) {
        companion object {
            val EMPTY = DirectionStatus(null, null, null, null, null, emptyMap(), emptyMap())
        }
    }

    data class Status(val directions: Map<String, DirectionStatus>, val inbox: Set<String>) {
        operator fun get(direction: String): DirectionStatus = directions[direction] ?: DirectionStatus.EMPTY

        companion object {
            val EMPTY = Status(emptyMap(), emptySet())
        }
    }

    data class PreviewItem(val key: String, val value: String)
    data class PreviewDay(val day: String, val items: List<PreviewItem>)

    /** What a wellness send did: the days that went, those already up to date and those with nothing to send. */
    data class WellnessResult(val sentDays: Int, val unchangedDays: Int, val emptyDays: Int)

    /** One run of a direction: [count] is null when it did not run (switched off). */
    data class RunResult(val count: Int?, val uploaded: Int, val imported: Int, val skipped: Int, val failed: Int,
                         val wellness: WellnessResult?, val error: String?)

    data class PlanItem(val id: String, val day: String, val name: String?, val sport: String?, val description: String?,
                        val plannedSeconds: Int?, val guided: Boolean, val reason: String?)
    data class Plan(val fetchedAt: Long?, val items: List<PlanItem>)

    data class LedgerDay(val day: String, val sentAt: Long, val fields: List<String>)

    /** A workout's upload state: `sent` (with [sentAt]), `notSent`, or `unavailable` with its [reason]. */
    data class WorkoutState(val state: String, val sentAt: Long?, val reason: String?)

    /** A per-workout upload: `sent`, `alreadySent` or `refused` (with [reason]), or an [error] key. */
    data class UploadOutcome(val outcome: String?, val reason: String?, val error: String?)

    /** Everything the page shows, read in one go off the main thread. */
    data class Snapshot(val connected: Boolean, val athleteName: String?, val settings: Settings, val status: Status,
                        val plan: Plan?, val ledger: List<LedgerDay>)

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun secure(context: Context) = SecurePrefs.of(context, SECURE_FILE)

    private fun call(op: String, args: JSONObject): JSONObject {
        if (!SwiftCore.available) return JSONObject().put("error", "coreUnavailable")
        val answer = SwiftCore.call(op, args.toString()) ?: return JSONObject().put("error", "coreUnavailable")
        return runCatching { JSONObject(answer) }.getOrElse { JSONObject().put("error", "decode") }
    }

    private fun JSONObject.text(key: String): String? = if (!has(key) || isNull(key)) null else optString(key)
    private fun JSONObject.long(key: String): Long? = if (!has(key) || isNull(key)) null else optLong(key)
    private fun JSONObject.int(key: String): Int? = if (!has(key) || isNull(key)) null else optInt(key)
    private fun JSONObject.error(): String? = text("error")?.takeIf { it.isNotBlank() }

    // MARK: credentials

    private fun apiKey(context: Context): String? =
        try { secure(context).getString(API_KEY, null)?.takeIf { it.isNotBlank() } } catch (_: Exception) { null }

    fun connected(context: Context): Boolean = apiKey(context) != null

    fun athleteName(context: Context): String? = prefs(context).getString(ATHLETE_NAME, null)?.takeIf { it.isNotBlank() }

    /**
     * Tests [athleteId] with [key] against intervals.icu and keeps both only when intervals.icu accepts them. Returns
     * null on success, else the error key (`unauthorized`, `network`, `rateLimited`, `server`, ...).
     */
    suspend fun connect(context: Context, athleteId: String, key: String): String? = withContext(Dispatchers.IO) {
        try {
            val athlete = athleteId.trim()
            val trimmed = key.trim()
            val reply = call("intervalsICU.test", JSONObject().put("athleteId", athlete).put("key", trimmed)
                .put("settings", settingsJson(context)))
            if (!reply.optBoolean("ok")) return@withContext reply.error() ?: "network"
            if (!secure(context).edit().putString(API_KEY, trimmed).commit()) return@withContext "credentialUnavailable"
            writeSettings(context, JSONObject().put("athleteId", athlete))
            prefs(context).edit().putString(ATHLETE_NAME, reply.text("name") ?: athlete).apply()
            null
        } catch (_: Exception) { "credentialUnavailable" }
    }

    /**
     * Disconnect: the core forgets the ledger, its run cursors and the kept plan; the key, the settings and the status
     * go here. Removing the key works even when the core or its store is unavailable.
     */
    suspend fun disconnect(context: Context): Boolean = withContext(Dispatchers.IO) {
        val forgotten = runCatching {
            CoreRead.open(context)
            call("intervalsICU.forget", JSONObject()).optBoolean("ok")
        }.getOrDefault(false)
        val removed = runCatching { secure(context).edit().remove(API_KEY).commit() }.getOrDefault(false)
        prefs(context).edit().clear().apply()
        removed && (forgotten || !SwiftCore.available)
    }

    // MARK: settings and status

    private fun settingsJson(context: Context): JSONObject =
        prefs(context).getString(SETTINGS, null)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

    private fun statusJson(context: Context): JSONObject =
        prefs(context).getString(STATUS, null)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

    /**
     * Keeps the status an answer carries, as every answer that has one must be stored again: the directions the op
     * recorded (`touched`) replace theirs in the stored status, the others stay as another op may have left them.
     */
    @Synchronized
    private fun keepStatus(context: Context, reply: JSONObject) {
        val status = reply.optJSONObject("status") ?: return
        val touched = reply.optJSONArray("touched")
        val kept = if (touched == null) status else statusJson(context).also { stored ->
            for (i in 0 until touched.length()) {
                val direction = touched.optString(i)
                status.optJSONObject(direction)?.let { stored.put(direction, it) }
            }
        }
        prefs(context).edit().putString(STATUS, kept.toString()).apply()
    }

    private fun parseSettings(o: JSONObject): Settings {
        fun bools(key: String): Map<String, Boolean> = o.optJSONObject(key)?.let { m ->
            m.keys().asSequence().associateWith { m.optBoolean(it) }
        } ?: emptyMap()
        val modes = o.optJSONObject("modes")?.let { m -> m.keys().asSequence().associateWith { m.optString(it) } } ?: emptyMap()
        return Settings(o.optString("athleteID"), bools("enabled"), modes, bools("wellnessFields"),
                        o.optBoolean("sendsPlannedSessions"))
    }

    private fun parseDirection(o: JSONObject?): DirectionStatus {
        if (o == null) return DirectionStatus.EMPTY
        fun counts(key: String): Map<String, Int> = o.optJSONObject(key)?.let { m ->
            m.keys().asSequence().associateWith { m.optInt(it) }
        } ?: emptyMap()
        return DirectionStatus(o.long("lastSuccessAt"), o.long("lastAttemptAt"), o.text("lastError"),
                               o.long("failingSince"), o.int("lastCount"), counts("lastSkipped"), counts("lastFailed"),
                               o.long("lastSentAt"))
    }

    /** The settings with every switch spelled out (the core's `normalized`). */
    suspend fun settings(context: Context): Settings = withContext(Dispatchers.IO) {
        val reply = call("intervalsICU.settings.read", JSONObject().put("settings", settingsJson(context)))
        if (reply.error() != null) parseSettings(settingsJson(context)) else parseSettings(reply)
    }

    /** One change through the core; the normalized answer is what is stored. Null when the core refused it. */
    private fun writeSettings(context: Context, change: JSONObject): Settings? {
        val reply = call("intervalsICU.settings.write", change.put("settings", settingsJson(context)))
        if (reply.error() != null) return null
        prefs(context).edit().putString(SETTINGS, reply.toString()).apply()
        return parseSettings(reply)
    }

    suspend fun setEnabled(context: Context, direction: String, on: Boolean): Settings? = withContext(Dispatchers.IO) {
        writeSettings(context, JSONObject().put("direction", direction).put("enabled", on))
    }

    suspend fun setAutomatic(context: Context, direction: String, automatic: Boolean): Settings? = withContext(Dispatchers.IO) {
        writeSettings(context, JSONObject().put("direction", direction).put("mode", if (automatic) "automatic" else "onButton"))
    }

    suspend fun setField(context: Context, field: String, on: Boolean): Settings? = withContext(Dispatchers.IO) {
        writeSettings(context, JSONObject().put("field", field).put("on", on))
    }

    /** The stored status, and which directions have failed for three days (`needsInbox`). */
    suspend fun status(context: Context): Status = withContext(Dispatchers.IO) {
        val reply = call("intervalsICU.status.read", JSONObject().put("status", statusJson(context)))
        val o = reply.optJSONObject("status") ?: statusJson(context)
        val inbox = reply.optJSONArray("inbox")?.let { a -> (0 until a.length()).map { a.optString(it) }.toSet() } ?: emptySet()
        Status(DIRECTIONS.associateWith { parseDirection(o.optJSONObject(it)) }, inbox)
    }

    /** Whether the worker has anything to do: a key, and a direction switched on and set to run on its own. */
    fun wantsAutomaticRuns(context: Context): Boolean =
        connected(context) && runCatching { parseSettings(settingsJson(context)).anyAutomatic }.getOrDefault(false)

    // MARK: arguments

    /** The wearer's maximum and zone edges, so a planned workout with heart-rate targets can be guided. */
    fun zoneArgs(context: Context, args: JSONObject = JSONObject()): JSONObject {
        runCatching {
            val profile = com.noop.ui.ProfileStore.from(context)
            val maxHR = profile.hrMax.toDouble()
            if (maxHR > 0) args.put("maxHR", maxHR)
            profile.hrZoneLowerBounds?.let { it + maxOf(maxHR, it.last()) }?.takeIf { it.size == 6 }?.let {
                args.put("zoneBpmEdges", JSONArray(it))
            }
        }
        return args
    }

    /** The wake days of nights the wearer deleted, so a deleted night is never sent. Blocking; call off the main thread. */
    private suspend fun deletedWakeDays(context: Context): List<String> = runCatching {
        val app = context.applicationContext as com.noop.NoopApplication
        val zone = ZoneId.systemDefault()
        app.repository.dismissedSleeps(app.activeDeviceId)
            .map { Instant.ofEpochSecond(it.endTs).atZone(zone).toLocalDate().toString() }.distinct()
    }.getOrDefault(emptyList())

    /** The common arguments, or null without a key. */
    private suspend fun base(context: Context): JSONObject? {
        val key = apiKey(context) ?: return null
        CoreRead.open(context)
        return JSONObject().put("key", key).put("settings", settingsJson(context)).put("status", statusJson(context))
            .put("suppressedWakeDays", JSONArray(deletedWakeDays(context)))
    }

    private fun pounds(context: Context): Boolean =
        runCatching { com.noop.ui.UnitPrefs.system(context) == com.noop.ui.UnitSystem.IMPERIAL }.getOrDefault(false)

    private fun parseWellness(o: JSONObject?): WellnessResult? = o?.let {
        fun size(key: String) = it.optJSONArray(key)?.length() ?: 0
        WellnessResult(size("sentDays"), size("unchangedDays"), size("emptyDays"))
    }

    // MARK: wellness

    /** The days [count] back to today, exactly as they would be sent; empty without a key. */
    suspend fun preview(context: Context, count: Int): List<PreviewDay> = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext emptyList()
        val reply = call("intervalsICU.preview", args.put("count", count).put("pounds", pounds(context)))
        val days = reply.optJSONArray("days") ?: return@withContext emptyList()
        (0 until days.length()).mapNotNull { i ->
            val d = days.optJSONObject(i) ?: return@mapNotNull null
            val items = d.optJSONArray("items")
            PreviewDay(d.optString("day"), (0 until (items?.length() ?: 0)).mapNotNull { j ->
                items?.optJSONObject(j)?.let { PreviewItem(it.optString("key"), it.optString("value")) }
            })
        }
    }

    /** Sends [days] (as the preview listed them). The result, or an error key. */
    suspend fun sendWellness(context: Context, days: List<String>): Pair<WellnessResult?, String?> = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext null to "notConnected"
        val reply = call("intervalsICU.sendWellness", args.put("days", JSONArray(days)))
        keepStatus(context, reply)
        val error = reply.error()
        if (error != null) null to error else parseWellness(reply.optJSONObject("result")) to null
    }

    // MARK: one direction now

    /** Runs [direction] now ([automatic] when the app does it on its own, which the core skips for the button mode). */
    suspend fun run(context: Context, direction: String, automatic: Boolean = false): RunResult = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext RunResult(null, 0, 0, 0, 0, null, "notConnected")
        if (direction == PLAN) zoneArgs(context, args)
        val reply = call("intervalsICU.run", args.put("direction", direction).put("automatic", automatic))
        keepStatus(context, reply)
        val summary = reply.optJSONObject("summary")
        fun total(key: String) = summary?.optJSONObject(key)?.let { m -> m.keys().asSequence().sumOf { m.optInt(it) } } ?: 0
        val result = RunResult(reply.int("count"), summary?.optInt("uploaded") ?: 0, summary?.optInt("imported") ?: 0,
                               total("skipped"), total("failed"), parseWellness(reply.optJSONObject("result")), reply.error())
        if (result.imported > 0) CoreShadow.noteDataChanged()
        result
    }

    /**
     * The automatic run after the day's analysis: wellness, then every other direction that is on and automatic. The
     * core decides what runs; this only stores the status. Returns what came down, for a data-changed note.
     */
    suspend fun automaticRun(context: Context): Int = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext 0
        calendarArgs(context, zoneArgs(context, args))
        val reply = call("intervalsICU.automaticRun", args)
        keepStatus(context, reply)
        reply.optJSONObject("calendar")?.let { keepPlanOutStatus(context, it) }
        runCatching { noteLongFailures(context) }
        reply.optJSONObject("counts")?.optInt(DOWNLOAD) ?: 0
    }

    /**
     * A direction that has kept failing for three days (the core's `needsInbox`) gets one inbox line a day, as on the
     * iPhone (`IntervalsICUAutoRunner.noteLongFailures`); the page says the same under that direction. The line of an
     * earlier day goes, so a long outage stays one line.
     */
    private suspend fun noteLongFailures(context: Context) {
        val inbox = call("intervalsICU.status.read", JSONObject().put("status", statusJson(context)))
            .optJSONArray("inbox") ?: return
        val named = (0 until inbox.length()).map { inbox.optString(it) }.toSet()
        val failing = DIRECTIONS.filter { it in named }
        if (failing.isEmpty()) return
        val day = java.time.LocalDate.now().toString()
        val prefs = prefs(context)
        if (prefs.getString(INBOX_DAY, null) == day) return
        val names = failing.joinToString(", ") { context.getString(directionName(it)) }
        val item = com.noop.ui.UpdateItem(kind = com.noop.ui.UpdateKind.STRAP_ALERT,
                                          title = context.getString(R.string.icu_inbox_title),
                                          message = context.getString(R.string.icu_inbox_message, names))
        // The inbox is the bell's snapshot state: changed on the main thread, as the screens read it.
        withContext(Dispatchers.Main) {
            val store = com.noop.ui.UpdateStore.from(context)
            prefs.getString(INBOX_ITEM, null)?.let { store.remove(it) }
            store.post(item)
        }
        prefs.edit().putString(INBOX_DAY, day).putString(INBOX_ITEM, item.id).apply()
    }

    /** A direction as the inbox line names it (the iPhone's `IntervalsICUText.direction`). */
    private fun directionName(direction: String): Int = when (direction) {
        WELLNESS -> R.string.icu_inbox_wellness
        UPLOAD -> R.string.icu_inbox_upload
        DOWNLOAD -> R.string.icu_inbox_download
        else -> R.string.icu_inbox_plan
    }

    // MARK: planned sessions on the calendar

    /** One session a send would put on the calendar; [stepsMissing] when no device can guide it. */
    data class PlannedRow(val day: String, val name: String, val minutes: Int, val stepsMissing: Boolean)

    /** What a send changes: [rows] go, [removing] come off; [left] sessions of Forge's are there from today on. */
    data class CalendarPreview(val rows: List<PlannedRow>, val removing: Int, val empty: Boolean, val left: Int,
                               val error: String?)

    data class CalendarResult(val sent: Int, val removed: Int, val error: String?)

    private fun calendarArgs(context: Context, args: JSONObject): JSONObject {
        runCatching { com.noop.ui.ProfileStore.from(context).hrMax }.getOrNull()?.takeIf { it > 0 }
            ?.let { args.put("populationMaxHR", it) }
        return args.put("planOutStatus", planOutJson(context))
    }

    private fun planOutJson(context: Context): JSONObject =
        prefs(context).getString(PLAN_OUT_STATUS, null)?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

    private fun keepPlanOutStatus(context: Context, reply: JSONObject) {
        val status = reply.optJSONObject("planOutStatus") ?: return
        prefs(context).edit().putString(PLAN_OUT_STATUS, status.toString()).apply()
    }

    suspend fun planOutStatus(context: Context): DirectionStatus = withContext(Dispatchers.IO) {
        parseDirection(planOutJson(context))
    }

    /** What pressing Send would do, read as if the switch were on; nothing is sent. */
    suspend fun calendarPreview(context: Context): CalendarPreview = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext CalendarPreview(emptyList(), 0, true, 0, "notConnected")
        val reply = call("intervalsICU.calendar.preview", calendarArgs(context, args))
        val rows = reply.optJSONArray("rows")
        CalendarPreview((0 until (rows?.length() ?: 0)).mapNotNull { i ->
            rows?.optJSONObject(i)?.let {
                PlannedRow(it.optString("day"), it.optString("name"), it.optInt("minutes"), it.optBoolean("stepsMissing"))
            }
        }, reply.optInt("removing"), reply.optBoolean("empty"), reply.optInt("left"), reply.error())
    }

    /** The wearer pressed Send under the preview: the switch goes on and the plan goes out. */
    suspend fun sendPlan(context: Context): CalendarResult = withContext(Dispatchers.IO) {
        if (writeSettings(context, JSONObject().put("sendsPlannedSessions", true)) == null) {
            return@withContext CalendarResult(0, 0, "coreUnavailable")
        }
        calendarCall(context, "intervalsICU.calendar.send")
    }

    /** Stops the sending; with [takeOff] what Forge put there from today on comes off the calendar too. */
    suspend fun stopSendingPlan(context: Context, takeOff: Boolean): CalendarResult = withContext(Dispatchers.IO) {
        writeSettings(context, JSONObject().put("sendsPlannedSessions", false))
        if (takeOff) calendarCall(context, "intervalsICU.calendar.clear") else CalendarResult(0, 0, null)
    }

    private suspend fun calendarCall(context: Context, op: String): CalendarResult {
        val args = base(context) ?: return CalendarResult(0, 0, "notConnected")
        val reply = call(op, calendarArgs(context, args))
        keepPlanOutStatus(context, reply)
        return CalendarResult(reply.optInt("sent"), reply.optInt("removed"), reply.error())
    }

    // MARK: one workout

    private fun workoutArgs(args: JSONObject, row: com.noop.data.WorkoutRow): JSONObject =
        args.put("source", row.source).put("startTs", row.startTs).put("sport", row.sport)

    /** The workout page's button state; null when not connected or uploads are switched off. */
    suspend fun workoutState(context: Context, row: com.noop.data.WorkoutRow): WorkoutState? = withContext(Dispatchers.IO) {
        if (!connected(context)) return@withContext null
        if (!parseSettings(settingsJson(context)).isEnabled(UPLOAD)) return@withContext null
        val args = base(context) ?: return@withContext null
        val reply = call("intervalsICU.workoutState", workoutArgs(args, row))
        if (reply.error() != null) return@withContext null
        WorkoutState(reply.optString("state"), reply.long("sentAt"), reply.text("reason"))
    }

    suspend fun uploadWorkout(context: Context, row: com.noop.data.WorkoutRow): UploadOutcome = withContext(Dispatchers.IO) {
        val args = base(context) ?: return@withContext UploadOutcome(null, null, "notConnected")
        val reply = call("intervalsICU.uploadWorkout", workoutArgs(args, row))
        keepStatus(context, reply)
        UploadOutcome(reply.text("outcome"), reply.text("reason"), reply.error())
    }

    // MARK: plan and ledger

    /** The kept plan from today on, read against the wearer's zones (offline; [run] with [PLAN] fetches it). */
    suspend fun plan(context: Context): Plan? = withContext(Dispatchers.IO) {
        val reply = call("intervalsICU.plan", zoneArgs(context, JSONObject().put("status", statusJson(context))))
        if (reply.error() != null) return@withContext null
        val items = reply.optJSONArray("items")
        Plan(reply.long("fetchedAt"), (0 until (items?.length() ?: 0)).mapNotNull { i ->
            val o = items?.optJSONObject(i) ?: return@mapNotNull null
            PlanItem(o.optString("id"), o.optString("day"), o.text("name"), o.text("sport"), o.text("description"),
                     o.int("plannedSeconds"), o.optBoolean("guided"), o.text("reason"))
        })
    }

    /** What was sent, newest day first. */
    suspend fun ledger(context: Context): List<LedgerDay> = withContext(Dispatchers.IO) {
        CoreRead.open(context)
        val days = call("intervalsICU.ledger", JSONObject()).optJSONArray("days") ?: return@withContext emptyList()
        (0 until days.length()).mapNotNull { i ->
            val o = days.optJSONObject(i) ?: return@mapNotNull null
            val fields = o.optJSONArray("fields")
            LedgerDay(o.optString("day"), o.optLong("sentAt"), (0 until (fields?.length() ?: 0)).map { fields!!.optString(it) })
        }
    }

    /** The page's whole state. */
    suspend fun snapshot(context: Context): Snapshot = withContext(Dispatchers.IO) {
        val connected = connected(context)
        Snapshot(connected, athleteName(context), settings(context), status(context),
                 if (connected) plan(context) else null, if (connected) ledger(context) else emptyList())
    }
}
