package com.noop.widget

import android.content.Context
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.glance.LocalContext
import androidx.glance.appwidget.updateAll
import com.noop.ui.TodayScores
import com.noop.ui.logicalDayNow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/**
 * The handful of numbers the home-screen widget shows, persisted to SharedPreferences so the
 * widget can render after a process restart (Glance recomposes from disk, not from app memory).
 */
data class WidgetSnapshot(
    /** Today's recovery / Charge 0–100, null until NOOP has scored enough nights (honest-blank). */
    val recoveryPct: Int? = null,
    /** Today's Rest 0–100 (the sleep_performance composite), null until last night is scored (#516). */
    val restPct: Int? = null,
    /** Today's Effort 0–100 (the day's strain on the 0–100 scale), null until there's a HR window (#516). */
    val effortPct: Int? = null,
    /** The same Effort unrounded, so the 0–21 readout rounds once, as Today does (#114): 51.3 shows 10.8, while
     *  rounding to 51 first showed 10.7. Null where [effortPct] is null; the ring itself draws [effortPct]. */
    val effortScore: Double? = null,
    /** Heart rate to show: the live sample when streaming, else the last-known reading carried over so a
     *  momentary quiet patch (5/MG HR-profile lull, a reconnect) doesn't blank the widget. Null only when
     *  there is no recent reading at all. See [HrDisplay]. */
    val heartRate: Int? = null,
    /** True when [heartRate] is a carried-over reading rather than a fresh live sample — the widget dims it. */
    val heartRateStale: Boolean = false,
    /** Strap battery 0–100, null until the strap reports it. */
    val batteryPct: Int? = null,
    val connected: Boolean = false,
    /** The last [HrTrace.WINDOW_SEC] of heart rate, one point per minute, for the trace widget (#1957).
     *  Maintained by the STORE rather than by producers: `save` folds each live sample in and `load`
     *  hands back the pruned series, so nothing that pushes a snapshot had to learn about it. Empty
     *  until a live sample lands, which is also what a fresh install and a quiet strap look like. */
    val hrSeries: List<HrPoint> = emptyList(),
    /** Today's hourly stress curve for the stress widget (#2040), earliest to latest.
     *
     *  Unlike [hrSeries] this is NOT folded by the store. It arrives complete from whichever producer
     *  scored the day, so a push either carries a whole day or says nothing about stress at all, and
     *  `save` leaves the stored curve alone in the second case. That matters because the background
     *  service pushes heart rate without ever scoring stress, and a naive write would blank the curve
     *  every time the strap reported a beat. */
    val stressSeries: List<StressPoint> = emptyList(),
    /** Local epoch-day [stressSeries] was scored for, or null when this push carries no curve.
     *
     *  The nullability is the write signal, and the value is the staleness one: `load` drops a curve
     *  from any day but today, so the widget cannot show yesterday's afternoon under today's date while
     *  waiting for the first scorable hour after midnight. */
    val stressDay: Long? = null,
    /** Wall-clock millis of the last push, so the widget can show honest staleness. */
    val updatedAtMs: Long = 0L,
    /** The night a carried Charge and a carried Rest come from (`TodayScores.Scores.chargeCarriedDay`,
     *  `restCarriedDay`, `yyyy-MM-dd`), null for today's own; written by a producer, so a widget can name the age. */
    val chargeDay: String? = null,
    val restDay: String? = null,
    /** How old the Charge and the rings together are, in the watch's and the iPhone widgets' words (`ScoreFreshness`
     *  through `widgets.scoreAge`), null while they are today's. Filled by `load` only, never stored. */
    val chargeAge: String? = null,
    val scoresAge: String? = null,
    /** While Charge is still learning its baseline, the nights it needs before the first one, so a widget says when
     *  instead of an empty score. Filled by `load`: the store keeps it itself, producers do not send it. */
    val chargeNightsLeft: Int? = null,
)

/**
 * Persists snapshots and tells Glance to recompose. Both producers funnel through [push]:
 * [com.noop.ble.WhoopConnectionService] (long-lived — the widget's heartbeat while the app UI is
 * closed) and [com.noop.ui.AppViewModel] (covers foreground use with the background service off).
 *
 * Throttled by [PushGate] (see its KDoc). CALLER CONTRACT (#82): collect with backpressure
 * (`conflate()` + `collect`), NEVER `collectLatest` — push suspends in Glance machinery longer than
 * the live-HR emission interval (~1/s), so collectLatest cancels every push mid-flight and the
 * widget starves on stale prefs forever while the strap streams.
 */
object WidgetSnapshotStore {
    private const val FILE = "noop_widget"

    /** Prefs key for the encoded heart-rate trace (#1957). Its own key so an older build, or a wipe of
     *  the trace, leaves every scalar the other widgets read untouched. */
    private const val KEY_SERIES = "hrSeries"

    /** Prefs keys for the stress curve and the day it belongs to (#2040). Their own keys for the same
     *  reason the trace has one: an older build, or a day with nothing scored, must leave every scalar
     *  the other widgets read untouched. */
    private const val KEY_STRESS = "stressSeries"
    private const val KEY_STRESS_DAY = "stressDay"
    private const val KEY_STRESS_SCORED_AT = "stressScoredAt"
    private const val KEY_STRESS_FINGERPRINT = "stressFingerprint"

    /** The logical day the stored scores belong to, and when a producer last reported the link. */
    private const val KEY_SCORE_DAY = "scoreDay"
    /** The unrounded Effort (#114), beside the rounded `effort` the rings draw. */
    private const val KEY_EFFORT_SCORE = "effortScore"
    private const val KEY_ALIVE_AT = "aliveAt"
    /** When the rings were last brought up to date (a push or a read from the core), and the carried nights' days. */
    private const val KEY_SCORES_AT = "scoresAt"
    private const val KEY_CHARGE_DAY = "chargeDay"
    private const val KEY_REST_DAY = "restDay"
    /** The nights left until the first Charge, and the logical day they were counted on. */
    private const val KEY_CHARGE_NIGHTS = "chargeNightsLeft"
    private const val KEY_CHARGE_NIGHTS_DAY = "chargeNightsLeftDay"

    /** Moves on every write, so a widget Glance is already composing reads the new numbers too: `updateAll` on a
     *  running Glance session does not call `provideGlance` again. */
    private val revision = MutableStateFlow(0L)

    /** The stored snapshot a widget starts with: read before `provideContent`, for [current]. */
    suspend fun first(context: Context): WidgetSnapshot = withContext(Dispatchers.IO) {
        // A corrupt pref must degrade to the empty-state widget, not throw.
        runCatching { load(context) }.getOrDefault(WidgetSnapshot())
    }

    /**
     * The stored snapshot, read again after every write. Call inside `provideContent` with [first]'s answer. Glance
     * composes on the main thread and [load] asks the core how old the scores are, so the read runs beside the
     * composition and the widget keeps what it shows until then.
     */
    @Composable
    fun current(atStart: WidgetSnapshot): WidgetSnapshot {
        val context = LocalContext.current
        val rev by revision.collectAsState()
        val shown by produceState(atStart, rev) { value = first(context) }
        return shown
    }

    /**
     * Today's rings for a producer: as Today resolves them, else (the core did not answer this once) the ones
     * stored last. A failed read must not swap in figures rebuilt in Kotlin, which differ from the app's.
     * Null only without a core.
     */
    suspend fun scoresToShow(context: Context): TodayScores.Scores? = withContext(Dispatchers.IO) {
        if (!com.noop.core.SwiftCore.available) return@withContext null
        TodayScores.current(context)?.also { noteNightsLeft(context, it.chargeNightsLeft) } ?: load(context).let {
            TodayScores.Scores(it.recoveryPct?.toDouble(), it.effortPct?.toDouble(), it.restPct?.toDouble())
        }
    }

    /** Keeps the nights left beside the scores, written only when they moved: both producers and a redraw read them. */
    private fun noteNightsLeft(context: Context, nights: Int?) {
        val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val today = logicalDayNow().toEpochDay()
        if (prefs.getInt(KEY_CHARGE_NIGHTS, -1) == (nights ?: -1) &&
            prefs.getLong(KEY_CHARGE_NIGHTS_DAY, Long.MIN_VALUE) == today) return
        prefs.edit().putInt(KEY_CHARGE_NIGHTS, nights ?: -1).putLong(KEY_CHARGE_NIGHTS_DAY, today).apply()
    }

    /**
     * Read today's rings from the core as the widget is drawn, so a widget the system redraws while no producer is
     * running (the app was closed, the service stopped) shows what the app would. Leaves the strap fields alone.
     */
    suspend fun refreshScores(context: Context) {
        val scores = runCatching { withContext(Dispatchers.IO) { TodayScores.current(context) } }.getOrNull() ?: return
        noteNightsLeft(context, scores.chargeNightsLeft)
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
            .putInt("recovery", scores.charge?.roundToInt() ?: -1)
            .putInt("rest", scores.rest?.roundToInt() ?: -1)
            .putInt("effort", scores.effort?.roundToInt() ?: -1)
            .putFloat(KEY_EFFORT_SCORE, scores.effort?.toFloat() ?: -1f)
            .putLong(KEY_SCORE_DAY, logicalDayNow().toEpochDay())
            .putLong(KEY_SCORES_AT, System.currentTimeMillis())
            .putString(KEY_CHARGE_DAY, scores.chargeCarriedDay)
            .putString(KEY_REST_DAY, scores.restCarriedDay)
            .apply()
        revision.update { it + 1 }
    }

    /** What the ring widgets were last sent by [refreshRings]. */
    @Volatile private var ringsSent: String? = null

    /**
     * The scores read again after the store took in new data ([WidgetRefresh]) and the widgets that draw them redrawn
     * when one changed: without a connected strap no producer pushes, so a night from Health Connect or a late pass
     * waited for the app. Ends at once when none of those widgets is placed. Blocking reads; call off the main thread.
     */
    suspend fun refreshRings(context: Context) {
        val app = context.applicationContext
        val manager = GlanceAppWidgetManager(app)
        suspend fun placed(kind: Class<out androidx.glance.appwidget.GlanceAppWidget>) =
            runCatching { manager.getGlanceIds(kind).isNotEmpty() }.getOrDefault(false)
        val standard = placed(NoopGlanceWidget::class.java)
        val compact = placed(NoopCompactGlanceWidget::class.java)
        val rings = placed(RingsGlanceWidget::class.java) || placed(ForgeTodayGlanceWidget::class.java)
        if (!standard && !compact && !rings) return
        refreshScores(app)
        val shown = load(app)
        val key = "${shown.recoveryPct}|${shown.restPct}|${effortTenths(shown)}|${shown.chargeAge}|${shown.scoresAge}|" +
            "${shown.chargeNightsLeft}"
        if (key == ringsSent) return
        ringsSent = key
        if (standard) runCatching { NoopGlanceWidget().updateAll(app) }
        if (compact) runCatching { NoopCompactGlanceWidget().updateAll(app) }
        if (rings) DayWidgets.redrawRings(app)
    }

    suspend fun push(context: Context, snap: WidgetSnapshot) {
        val app = context.applicationContext
        // Cheap, non-suspending gate FIRST — at live-HR cadence (~1/s) almost every call ends here.
        if (!PushGate.admit(snap)) {
            WidgetTelemetry.notePushGated(snap.updatedAtMs)
            return
        }
        WidgetTelemetry.notePushAdmitted(snap.updatedAtMs)

        // Kept so a push that turns out to carry nothing new can put it back. All three widgets RENDER
        // this stamp — the HR card as a permanent "Updated <time>" line, the 2x2 and compact as their
        // disconnected "last seen" — so it is not the metadata the Apple twin can treat it as.
        val previousUpdatedAt = app.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getLong("updatedAt", 0L)

        // Persist before anything suspending, and only THEN mark the gate (#82: marking before the
        // write let a cancelled push burn the refresh window — the widget starved on stale prefs).
        // Saving even with no widget placed means a widget added later renders fresh data instantly.
        save(app, snap)
        PushGate.markPushed(snap)

        val standardIds = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(NoopGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        val compactIds = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(NoopCompactGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        val hrIds = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(HrGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        val stressIds = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(StressGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        // The rings and Forge Today draw the same three scores (2026-11-28).
        val ringIds = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(RingsGlanceWidget::class.java) +
                GlanceAppWidgetManager(app).getGlanceIds(ForgeTodayGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        if (standardIds.isEmpty() && compactIds.isEmpty() && hrIds.isEmpty() && stressIds.isEmpty() && ringIds.isEmpty()) {
            // Admitted, but there is nowhere for it to go. Recorded rather than returned silently: an
            // export taken with the widget removed is half of the comparison that answers whether it
            // costs anything, and counting this as a send would have made both halves look alike.
            WidgetTelemetry.notePushNoWidget()
            return
        }

        // Nothing the widgets DISPLAY changed, so there is nothing to send. Read back what they will
        // actually render rather than re-deriving it: `load` resolves staleness and prunes the trace,
        // and a guess at either would be the thing that drifts.
        val visible = runCatching { load(app) }.getOrNull()
        if (visible != null && !RenderedGate.changed(visible, WidgetTheme.isDark(app))) {
            // The stamp reads "Updated <time>", so it names when the data is FROM. A push that carried
            // nothing new must not advance it: doing so would tell the reader 14:47 while showing them
            // 14:32's reading. Putting it back also keeps what the prefs hold and what the widget shows
            // in agreement, so a recomposition for some unrelated reason — a launcher restart, a resize
            // — cannot surface a time this push declined to display.
            if (previousUpdatedAt > 0L) {
                runCatching {
                    app.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
                        .putLong("updatedAt", previousUpdatedAt).apply()
                }
            }
            WidgetTelemetry.notePushUnchanged()
            return
        }

        // Update only the providers that actually have a widget placed. The ids are already in hand, and
        // `updateAll` on a provider with none still crosses into GlanceAppWidgetManager to discover that
        // for itself. Someone running just the HR widget was paying for two of those on every push.
        var sent = true
        suspend fun send(draw: suspend () -> Unit) { if (runCatching { draw() }.isFailure) sent = false }
        if (standardIds.isNotEmpty()) send { NoopGlanceWidget().updateAll(app) }
        if (compactIds.isNotEmpty()) send { NoopCompactGlanceWidget().updateAll(app) }
        if (hrIds.isNotEmpty()) send { HrGlanceWidget().updateAll(app) }
        if (stressIds.isNotEmpty()) send { StressGlanceWidget().updateAll(app) }
        if (ringIds.isNotEmpty()) DayWidgets.redrawRings(app)
        // A draw that failed left the old numbers up, so the next push must not read them as already sent.
        if (!sent) RenderedGate.forget()
    }

    /**
     * Whether a stress widget is actually on a home screen.
     *
     * Exposed so a producer can skip SCORING for a widget nobody has placed. [push] already declines to
     * send in that case, but by then the work is done, and stress is the one field whose production
     * costs a day of heart-rate rows rather than a field read.
     */
    suspend fun hasStressWidget(context: Context): Boolean = stressWidgetPlacement(context) ?: false

    /**
     * Whether a stress widget is placed, or NULL when that could not be determined (#2120).
     *
     * [hasStressWidget] collapses the failure into `false`, which is right for a caller deciding whether
     * to do work: no answer means do nothing. It is wrong for a caller deciding when to try AGAIN, because
     * "no widget is placed" and "the widget host did not answer" want opposite things. The first is a
     * settled no; the second is a transient miss that left a placed widget blank, and the wearer sees it
     * until something else fills it.
     *
     * Crossing into GlanceAppWidgetManager is what can fail here, which is exactly the crossing the
     * caller's early stamp exists to keep off a hot collector, so the two decisions are entangled and
     * the uncertainty has to survive the call to be acted on.
     */
    suspend fun stressWidgetPlacement(context: Context): Boolean? = runCatching {
        GlanceAppWidgetManager(context.applicationContext)
            .getGlanceIds(StressGlanceWidget::class.java).isNotEmpty()
    }.getOrNull()

    /**
     * When stress was last scored for the widget, by EITHER path (#2185).
     *
     * The BLE service and the periodic worker both rescore on the same fifteen minutes, and neither can
     * see the other's clock: the service keeps its stamp in a field, which dies with the process and is
     * invisible to a worker anyway. Left alone, an install with background connection on would pay two
     * full passes every quarter hour, each reading a day of heart-rate rows, for one curve. Sharing the
     * stamp through the prefs both already write makes them cooperate rather than race.
     *
     * Zero means "never scored in this install", which is far enough in the past to admit any caller.
     */
    fun lastStressScoredAtMs(context: Context): Long =
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getLong(KEY_STRESS_SCORED_AT, 0L)

    /**
     * The heart-rate fingerprint the last scoring pass saw, as text (#2185).
     *
     * [StressWidgetProducer] already refuses to re-read a day whose heart rate has not moved, but its
     * memo is a process field. A worker woken fifteen minutes after the app was killed starts with an
     * empty one and pays the full pass to rebuild a curve identical to the one on screen. That is the
     * COMMON case for the user this exists for: background connection off means no new rows arrive at
     * all between wakes, so every pass would be pure waste. Persisting the fingerprint gives the memo
     * something to survive on, at the cost of two indexed queries.
     *
     * Empty means "no idea", which admits the pass rather than skipping it.
     */
    fun lastStressFingerprint(context: Context): String =
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getString(KEY_STRESS_FINGERPRINT, "").orEmpty()

    /** Record the fingerprint a scoring pass consumed, for [lastStressFingerprint]. */
    fun noteStressFingerprint(context: Context, fingerprint: String) {
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .edit().putString(KEY_STRESS_FINGERPRINT, fingerprint).apply()
    }

    /** Record a scoring attempt's stamp for [lastStressScoredAtMs]. */
    fun noteStressScored(context: Context, atMs: Long) {
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .edit().putLong(KEY_STRESS_SCORED_AT, atMs).apply()
    }

    /**
     * Write ONLY the stress fields, and refresh only the stress widget (#2185).
     *
     * [save] writes `recovery`, `rest`, `effort`, `battery` and `connected` unconditionally, because
     * every caller of it so far has been a push that knew all of them. A periodic rescore knows none:
     * it reads banked heart-rate rows and produces a curve, with no live link and therefore no battery,
     * no bpm and no connection state. Handing that through [push] would blank the other three widgets
     * every quarter of an hour, so the curve gets its own write instead of a fuller one being faked.
     *
     * `updatedAt` is deliberately untouched. That stamp is what the 2x2, compact and HR widgets render
     * as "Updated <time>" or "last seen", and it names when the READING is from; the stress widget does
     * not display it, so advancing it here would move a timestamp on three widgets whose data this call
     * did not refresh.
     */
    suspend fun pushStressOnly(context: Context, series: List<StressPoint>, epochDay: Long) {
        val app = context.applicationContext
        app.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
            .putString(KEY_STRESS, StressTrace.encode(series))
            .putLong(KEY_STRESS_DAY, epochDay)
            .apply()
        revision.update { it + 1 }
        val ids = runCatching {
            GlanceAppWidgetManager(app).getGlanceIds(StressGlanceWidget::class.java)
        }.getOrDefault(emptyList())
        if (ids.isNotEmpty()) runCatching { StressGlanceWidget().updateAll(app) }
    }

    fun save(context: Context, snap: WidgetSnapshot) {
        val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val e = prefs.edit()
            .putInt("recovery", snap.recoveryPct ?: -1)
            .putInt("rest", snap.restPct ?: -1)
            .putInt("effort", snap.effortPct ?: -1)
            .putFloat(KEY_EFFORT_SCORE, (snap.effortScore ?: snap.effortPct?.toDouble())?.toFloat() ?: -1f)
            .putInt("battery", snap.batteryPct ?: -1)
            .putBoolean("connected", snap.connected)
            .putLong("updatedAt", snap.updatedAtMs)
            .putLong(KEY_ALIVE_AT, snap.updatedAtMs)
            .putLong(KEY_SCORE_DAY, logicalDayNow().toEpochDay())
            .putLong(KEY_SCORES_AT, snap.updatedAtMs)
            .putString(KEY_CHARGE_DAY, snap.chargeDay)
            .putString(KEY_REST_DAY, snap.restDay)
        // Retain the last live HR across a quiet patch: only overwrite `hr`/`hrAt` when this push carries a
        // live sample; a null-HR push (strap quiet / mid-reconnect) leaves the last reading in place, and
        // `hrLive` records that the retained value is now a carry-over so the widget dims it (see HrDisplay).
        val live = (snap.heartRate ?: 0) > 0
        e.putBoolean("hrLive", live)
        if (live) {
            e.putInt("hr", snap.heartRate!!).putLong("hrAt", snap.updatedAtMs)
            // #1957: fold the sample into the trace. Read-modify-write is affordable here precisely
            // because PushGate already throttles an unchanged key to once a minute, which is the same
            // cadence HrTrace buckets at — so this runs about once per point, not once per sample.
            val nowSec = snap.updatedAtMs / 1000
            val folded = HrTrace.append(
                HrTrace.decode(prefs.getString(KEY_SERIES, null)),
                ts = nowSec, bpm = snap.heartRate!!, nowSec = nowSec,
            )
            e.putString(KEY_SERIES, HrTrace.encode(folded))
        }
        // Stress is written only by a push that scored it. A null day means "this push says nothing
        // about stress", which is every push from the BLE service, and overwriting on those would leave
        // the widget blank for all the minutes between one scoring pass and the next.
        if (snap.stressDay != null) {
            e.putString(KEY_STRESS, StressTrace.encode(snap.stressSeries))
                .putLong(KEY_STRESS_DAY, snap.stressDay)
        }
        e.apply()
        revision.update { it + 1 }
    }

    /** The nights left a widget may name: none beside a Charge, and none counted on an earlier day, since a night may
     *  have passed. */
    internal fun nightsLeftToShow(recovery: Int?, stored: Int, countedOn: Long, today: Long): Int? =
        stored.takeIf { recovery == null && it > 0 && countedOn == today }

    fun load(context: Context): WidgetSnapshot {
        val p = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        // Resolved ONCE. Asking twice let the two stress fields straddle midnight and disagree, the
        // same inconsistency the Swift twin avoids by deriving both from a single value.
        val today = java.time.LocalDate.now().toEpochDay()
        val (hr, hrStale) = HrDisplay.resolve(
            lastHr = p.getInt("hr", -1).takeIf { it > 0 },
            lastHrAtMs = p.getLong("hrAt", 0L),
            live = p.getBoolean("hrLive", false),
            nowMs = System.currentTimeMillis(),
        )
        // How old the rings are, by the rule the iPhone widgets and the watch use (`ScoreFreshness`, through the
        // core): past about a day and a half they state no score at all and name the age instead. Without a core,
        // or before anything was stored, no age is claimed.
        val scoresAt = p.getLong(KEY_SCORES_AT, p.getLong("updatedAt", 0L))
        val storedAny = p.getInt("recovery", -1) >= 0 || p.getInt("rest", -1) >= 0
        val ages = if (scoresAt > 0L && storedAny) runCatching {
            com.noop.core.CoreWidgetAge.read(
                scoreDay = p.getLong(KEY_SCORE_DAY, Long.MIN_VALUE).takeIf { it != Long.MIN_VALUE }
                    ?.let { java.time.LocalDate.ofEpochDay(it).toString() },
                chargeDay = p.getString(KEY_CHARGE_DAY, null), restDay = p.getString(KEY_REST_DAY, null),
                asOfSec = scoresAt / 1000,
            )
        }.getOrNull() else null
        val stale = ages?.stale == true
        // Effort belongs to one day; Charge and Rest are carried as Today carries them.
        val effortPct = p.getInt("effort", -1).takeIf {
            it >= 0 && !stale && p.getLong(KEY_SCORE_DAY, Long.MIN_VALUE) == logicalDayNow().toEpochDay()
        }
        val recovery = p.getInt("recovery", -1).takeIf { it >= 0 && !stale }
        return WidgetSnapshot(
            recoveryPct = recovery,
            chargeNightsLeft = nightsLeftToShow(recovery, p.getInt(KEY_CHARGE_NIGHTS, -1),
                countedOn = p.getLong(KEY_CHARGE_NIGHTS_DAY, Long.MIN_VALUE), today = logicalDayNow().toEpochDay()),
            restPct = p.getInt("rest", -1).takeIf { it >= 0 && !stale },
            effortPct = effortPct,
            effortScore = effortPct?.let { pct ->
                // A store from before #114 has no exact figure; the rounded one stands in for it.
                p.getFloat(KEY_EFFORT_SCORE, -1f).takeIf { it >= 0f }?.toDouble() ?: pct.toDouble()
            },
            heartRate = hr,
            heartRateStale = hrStale,
            batteryPct = p.getInt("battery", -1).takeIf { it >= 0 },
            // A producer that stopped reporting cannot vouch for the link any more.
            connected = p.getBoolean("connected", false) &&
                System.currentTimeMillis() - p.getLong(KEY_ALIVE_AT, 0L) <= HrDisplay.STALE_CAP_MS,
            // Pruned on the way OUT as well as on the way in: a widget read hours after the last push
            // would otherwise draw a trace whose newest point is stale, under a header that already
            // dropped the number for being too old (see [HrDisplay.STALE_CAP_MS]).
            hrSeries = HrTrace.prune(
                HrTrace.decode(p.getString(KEY_SERIES, null)),
                nowSec = System.currentTimeMillis() / 1000,
            ),
            // Dropped on the way OUT when it belongs to a past day, the same discipline the trace
            // uses for age: a widget read at 00:30 would otherwise show yesterday's curve as today's
            // until the first hour of the new day happens to be scorable.
            stressSeries = p.getLong(KEY_STRESS_DAY, Long.MIN_VALUE)
                .takeIf { it == today }
                ?.let { StressTrace.decode(p.getString(KEY_STRESS, null)) }
                ?: emptyList(),
            // Surfaced only when it IS today, so this field can never disagree with the series above:
            // a loaded snapshot reporting yesterday's day beside an emptied curve would be a trap for
            // anything that later treated the pair as writable state.
            stressDay = p.getLong(KEY_STRESS_DAY, Long.MIN_VALUE).takeIf { it == today },
            updatedAtMs = p.getLong("updatedAt", 0L),
            chargeDay = p.getString(KEY_CHARGE_DAY, null),
            restDay = p.getString(KEY_REST_DAY, null),
            chargeAge = ages?.charge?.let { com.noop.core.CoreWidgetAge.words(context, it) },
            scoresAge = ages?.scores?.let { com.noop.core.CoreWidgetAge.words(context, it) },
        )
    }
}

/**
 * Decides what live-HR the widget shows, extracted pure so it's unit-testable (WidgetHrDisplayTest).
 * The last reading is carried over so a brief quiet patch — the 5/MG HR-profile lull at rest, or a
 * reconnect that clears biometrics — doesn't blank the heart. It is DIMMED once it's a carry-over rather
 * than a fresh live sample, and DROPPED entirely once it's too old to stand for the wearer.
 */
internal object HrDisplay {
    /** A reading counts as a fresh live sample only if the last live push was within this window; past it
     *  (e.g. the app was killed mid-stream and never flipped `live` off) it's shown dimmed, not as live. */
    const val LIVE_MS = 2 * 60_000L

    /** Beyond this age the reading is dropped (widget shows "-") — too stale to represent HR at all. */
    const val STALE_CAP_MS = 15 * 60_000L

    /** @return (bpm to show or null, stale) — stale = shown but NOT a fresh live sample, so the widget dims it. */
    fun resolve(lastHr: Int?, lastHrAtMs: Long, live: Boolean, nowMs: Long): Pair<Int?, Boolean> {
        if (lastHr == null || lastHr <= 0) return null to false
        val age = nowMs - lastHrAtMs
        if (age > STALE_CAP_MS) return null to false          // too old regardless of the `live` flag
        val fresh = live && age <= LIVE_MS                    // a live push AND recent — not a stale carry-over
        return lastHr to !fresh
    }
}

/**
 * The finest Effort step a widget can show: a tenth on the 0–21 scale (#114). The gates key on this rather than on the
 * raw score, so a live score moving by hundredths does not redraw every widget for a readout that stands still.
 */
internal fun effortTenths(snap: WidgetSnapshot): Int? = snap.effortScore?.let { (it * 2.1).roundToInt() }

/**
 * The second gate, after [PushGate]: does anything the widgets DISPLAY differ from what they were last
 * sent?
 *
 * [PushGate] deliberately does not know the heart-rate VALUE (only whether there is one), because
 * keying on it would admit a push per sample. That leaves a gap it cannot close: its 60-second timer
 * clause fires whether or not anything moved, so a strap that has gone quiet used to cost a full widget
 * update every minute — on the HR widget, a half-megabyte bitmap across a Binder transaction to draw
 * exactly what was already on screen.
 *
 * The Apple side has had this since #1957 (`WidgetPublish.saveAndReloadIfChanged` +
 * `WidgetSnapshot.renderedContentChanged`); Android did not, and was doing strictly more work per push
 * for identical data.
 *
 * Deliberately NOT the Apple rule, which also declines a reload when only the TRACE advanced. WidgetKit
 * rebuilds a timeline on its own schedule, so a point persisted without a reload still reaches the
 * screen; Glance has no such rebuild (`updatePeriodMillis="0"`), so declining there would freeze the
 * chart at rest until the number itself moved. This skips only when NOTHING changed, which is free.
 * Whether the trace-only case is worth its cost is a question for the widget cost counters.
 *
 * The key spans every field any of the three widgets renders, so "nothing changed" means none of them
 * had anything to show — a narrower per-widget gate would be a different, visible trade.
 *
 * The APPEARANCE is in the key even though it is not in the snapshot. The widgets read
 * `theme.appearance` themselves at composition, and nothing refreshes them when it changes — today a
 * theme flip reaches the screen only because every push updated unconditionally. Leaving it out would
 * have meant a widget sat in the wrong colours until something unrelated moved, which is a regression
 * this gate would have introduced rather than a cost it inherited. Resolved through [WidgetTheme] so it
 * cannot disagree with what the widgets themselves decide.
 *
 * `updatedAtMs` is the one field held OUT, and it is the reason this gate needed thought rather than a
 * port. All three widgets display it, so including it would mean the key changed on every push and the
 * gate could never fire; excluding it naively would freeze a visible clock. The resolution is that the
 * stamp names when the DATA is from, not when the app last woke: [WidgetSnapshotStore.push] restores
 * the previous value when it declines, so a frozen stamp is the truthful one. The Apple twin sidesteps
 * this entirely because no widget family there renders the timestamp.
 */
internal object RenderedGate {
    private var last: String? = null

    /** True when [visible] differs from what was last sent. The first call after a process start always
     *  admits: the widgets may be showing something an earlier process left them. */
    @Synchronized
    fun changed(visible: WidgetSnapshot, dark: Boolean): Boolean {
        val newest = visible.hrSeries.lastOrNull()
        // The stress curve joins the key (#2040). Without it a pass that scored a fresh hour, and
        // changed nothing else, would be declined here as "nothing the widgets display changed" and the
        // curve would sit an hour behind whatever unrelated value moved next.
        val newestStress = visible.stressSeries.lastOrNull { it.level != null }
        val key = "${visible.recoveryPct}|${visible.restPct}|${visible.effortPct}|${effortTenths(visible)}|" +
            "${visible.batteryPct}|${visible.connected}|${visible.heartRate}|" +
            "${visible.heartRateStale}|${visible.hrSeries.size}|${newest?.ts}|${newest?.bpm}|" +
            "${visible.stressSeries.size}|${newestStress?.ts}|${newestStress?.level}|" +
            "${visible.scoresAge}|${visible.chargeAge}|${visible.chargeNightsLeft}|$dark"
        val differs = key != last
        last = key
        return differs
    }

    /** The last send did not reach the widgets. */
    @Synchronized
    fun forget() { last = null }

    @Synchronized
    fun resetForTest() { last = null }
}

/**
 * The push-throttle decision, extracted pure so it's unit-testable (PushGateTests). Meaningful
 * changes (recovery, battery 5%-bucket, connection, and HR presence — so the FIRST heart-rate
 * sample shows immediately, #82) admit straight away; an unchanged key re-admits once per
 * [HR_REFRESH_MS] so the displayed HR still ticks. Glance re-inflation is far heavier than a
 * notification post, hence the gate.
 */
internal object PushGate {
    private const val HR_REFRESH_MS = 60_000L

    private var lastKey: String? = null
    private var lastPushAtMs = 0L

    private fun keyOf(snap: WidgetSnapshot): String =
        // Rest + Effort join the change-key (#516) so a freshly-scored 2x2 score lands immediately, the
        // same way recovery does — not waiting out the HR refresh window.
        // Stress is deliberately NOT in this key. Two producers push snapshots and only one of them
        // scores stress, so keying on the curve would make the count alternate between N and 0 as the
        // BLE service and the view model took turns, flipping the key on every push and admitting all
        // of them — the exact throttle this gate exists to apply. [RenderedGate] covers the curve
        // instead, and covers it better: it reads back what was STORED, so it sees the same thing
        // whichever producer last wrote. A curve that arrives while this gate is closed waits at most
        // HR_REFRESH_MS, against an hourly score.
        "${snap.recoveryPct}|${snap.restPct}|${snap.effortPct}|${effortTenths(snap)}|" +
            "${snap.batteryPct?.div(5)}|${snap.connected}|${snap.heartRate != null}"

    fun admit(snap: WidgetSnapshot): Boolean =
        keyOf(snap) != lastKey || snap.updatedAtMs - lastPushAtMs >= HR_REFRESH_MS

    fun markPushed(snap: WidgetSnapshot) {
        lastKey = keyOf(snap)
        lastPushAtMs = snap.updatedAtMs
    }

    fun resetForTest() {
        lastKey = null
        lastPushAtMs = 0L
    }
}
