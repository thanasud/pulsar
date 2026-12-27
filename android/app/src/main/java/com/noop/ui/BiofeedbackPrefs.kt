package com.noop.ui

import android.content.Context
import com.noop.analytics.ResonanceEngine
import com.noop.analytics.StressOnsetDetector

/**
 * BiofeedbackPrefs — the small, on-device pref surface for the haptic-biofeedback pillar (the Kotlin twin
 * of Strand/Screens/BiofeedbackPrefs.swift): the locked resonance pace + its date (L1), the
 * stress check-in master/sub toggles + the replay-safe StressOnsetDetector state (L3).
 *
 * SharedPreferences-backed via [NoopPrefs.of] (the same store the rest of the app uses), single-user,
 * on-device — nothing here leaves the device. Toggles default OFF / safe (opt-in, manual-first). A
 * Settings group (Wave 3) writes the same keys; this object is the single reader/writer so the engine
 * config stays consistent. Key strings MATCH the Swift twin so the two platforms read the same prefs.
 *
 * See docs/superpowers/specs/2026-06-19-v5-haptic-biofeedback-design.md.
 */
object BiofeedbackPrefs {

    private const val KEY_LOCKED_PACE = "biofeedback.resonanceBpm"
    private const val KEY_LOCKED_DATE = "biofeedback.resonanceLockedAt"
    internal const val KEY_CHECK_IN = "biofeedback.stressCheckIn"
    internal const val KEY_AUTO_NUDGE = "biofeedback.stressAutoNudge"
    private const val KEY_USE_RESONANCE = "biofeedback.stressUseResonancePace"
    private const val KEY_ST_BASELINE = "biofeedback.stOnsetBaseline"
    private const val KEY_ST_WAS_BELOW = "biofeedback.stOnsetWasBelow"
    private const val KEY_ST_LAST_FIRE = "biofeedback.stOnsetLastFire"
    private const val KEY_ST_PENDING_EDGE = "biofeedback.stOnsetPendingEdge"

    // ── L1 locked resonance pace ──────────────────────────────────────────────

    /** The user's locked resonance pace (br/min), or null if they've never locked one. */
    fun lockedPace(context: Context): Double? {
        val v = NoopPrefs.of(context).getFloat(KEY_LOCKED_PACE, 0f).toDouble()
        return if (v > 0.0) v else null
    }

    /** Epoch-millis when the pace was measured (0 = never) — shown dated; the pace drifts. */
    fun lockedPaceDateMs(context: Context): Long = NoopPrefs.of(context).getLong(KEY_LOCKED_DATE, 0L)

    fun saveLockedPace(context: Context, bpm: Double, dateMs: Long) {
        NoopPrefs.of(context).edit()
            .putFloat(KEY_LOCKED_PACE, bpm.toFloat())
            .putLong(KEY_LOCKED_DATE, dateMs)
            .apply()
    }

    // ── L3 toggles → engine Config ────────────────────────────────────────────

    fun checkInEnabled(context: Context): Boolean = NoopPrefs.of(context).getBoolean(KEY_CHECK_IN, false)
    fun setCheckInEnabled(context: Context, on: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_CHECK_IN, on).apply {
            if (!on) putBoolean(KEY_AUTO_NUDGE, false)
        }.apply()
        if (!on) clearCheckIn(context)
    }

    fun autoNudge(context: Context): Boolean = NoopPrefs.of(context).getBoolean(KEY_AUTO_NUDGE, false)
    fun setAutoNudge(context: Context, on: Boolean) {
        NoopPrefs.of(context).edit().putBoolean(KEY_AUTO_NUDGE, on).apply()
        if (!on) clearCheckIn(context)
    }

    private fun clearCheckIn(context: Context) {
        StressNudgeCenter.dismiss()
        com.noop.notif.StressCheckInNotifier.cancel(context)
    }

    fun automaticCheckIns(context: Context) = checkInEnabled(context) && autoNudge(context)

    fun useResonancePace(context: Context): Boolean = NoopPrefs.of(context).getBoolean(KEY_USE_RESONANCE, true)
    fun setUseResonancePace(context: Context, on: Boolean) =
        NoopPrefs.of(context).edit().putBoolean(KEY_USE_RESONANCE, on).apply()

    /**
     * The locked pace a stress check-in's one-minute breath should run at, or null for the coherence
     * fallback: the user's locked resonance pace only while "Use my resonance pace" is on (default on).
     * Swift twin: `BiofeedbackPrefs.checkInLockedPace`, which the iOS switch of that name drives.
     */
    fun checkInLockedPace(useResonance: Boolean, locked: Double?): Double? = if (useResonance) locked else null

    /** Quiet hours and wrist preferences apply only when mirroring the phone notification. */
    fun stressConfig(context: Context) = StressOnsetDetector.Config(
        enabled = checkInEnabled(context),
        autoNudge = autoNudge(context),
    )

    // ── L3 replay-safe state ──────────────────────────────────────────────────

    fun loadStressState(context: Context): StressOnsetDetector.State {
        val p = NoopPrefs.of(context)
        return StressOnsetDetector.State(
            baselineRMSSD = p.getFloat(KEY_ST_BASELINE, 0f).toDouble(),
            wasBelow = p.getBoolean(KEY_ST_WAS_BELOW, false),
            lastFireAt = p.getLong(KEY_ST_LAST_FIRE, 0L),
            pendingEdgeAt = p.getLong(KEY_ST_PENDING_EDGE, 0L),
        )
    }

    fun saveStressState(context: Context, s: StressOnsetDetector.State) {
        NoopPrefs.of(context).edit()
            .putFloat(KEY_ST_BASELINE, s.baselineRMSSD.toFloat())
            .putBoolean(KEY_ST_WAS_BELOW, s.wasBelow)
            .putLong(KEY_ST_LAST_FIRE, s.lastFireAt)
            .putLong(KEY_ST_PENDING_EDGE, s.pendingEdgeAt)
            .apply()
    }

    /** The coherence fallback pace, re-exported so UI code reads it from one place. */
    val fallbackBpm: Double get() = ResonanceEngine.FALLBACK_BPM
}

/**
 * The stress check-in's detector state, held in memory between evaluations, and the rule for when it reaches
 * [BiofeedbackPrefs]: a changed state at most once a minute, one that carries a new nudge at once (so a relaunch
 * cannot repeat it), and whatever is outstanding when the app leaves the foreground or the strap service ends.
 * The owner's rule of 2026-12-03 (Q14), the same on both platforms.
 *
 * A Kotlin mirror of the core's `ThrottledPersistence` (Packages/StrandCore, ThrottledPersistence.swift), which
 * carries the tests. Not called through the core on purpose: this runs on every stress evaluation, and a JNI
 * round trip with JSON for three comparisons would cost more than the write it saves.
 *
 * The baseline is kept at the precision the preferences store it in (a Float), so the detector sees exactly the
 * values it saw when it read the preferences on every evaluation.
 */
object StressStateStore {
    const val INTERVAL_MS = 60_000L

    private val lock = Any()
    private var appContext: Context? = null
    private var value: StressOnsetDetector.State? = null
    private var persisted: StressOnsetDetector.State? = null
    /** When the current minute began; null until the first state after a launch. */
    private var windowStartMs: Long? = null

    init {
        com.noop.core.CoreForeground.addBackgroundListener { flush() }
    }

    /** The latest state, written or not; the detector reads this one. */
    fun current(context: Context): StressOnsetDetector.State = synchronized(lock) { loadedLocked(context) }

    /** Takes the detector's next state and writes it when the rule says so. */
    fun advance(context: Context, next: StressOnsetDetector.State, nowMs: Long = System.currentTimeMillis()) {
        val due = synchronized(lock) {
            loadedLocked(context)
            val kept = next.copy(baselineRMSSD = next.baselineRMSSD.toFloat().toDouble())
            value = kept
            val urgent = kept.lastFireAt != persisted?.lastFireAt
            val start = windowStartMs
            if (start == null) {
                // The first state after a launch starts the minute rather than writing.
                windowStartMs = nowMs
                if (urgent) flushLocked(nowMs) else null
            } else if (urgent || kotlin.math.abs(nowMs - start) >= INTERVAL_MS) {
                // `abs`: a clock set back must not hold the next write off until it has caught up.
                flushLocked(nowMs)
            } else {
                null
            }
        }
        due?.let { appContext?.let { c -> BiofeedbackPrefs.saveStressState(c, it) } }
    }

    /** Writes whatever is outstanding; for leaving the foreground and for the strap service ending. */
    fun flush(nowMs: Long = System.currentTimeMillis()) {
        val due = synchronized(lock) { flushLocked(nowMs) }
        due?.let { appContext?.let { c -> BiofeedbackPrefs.saveStressState(c, it) } }
    }

    private fun loadedLocked(context: Context): StressOnsetDetector.State {
        value?.let { return it }
        val app = context.applicationContext
        appContext = app
        val stored = BiofeedbackPrefs.loadStressState(app)
        value = stored
        persisted = stored
        return stored
    }

    /** The state to write now, or null when the preferences already hold it. Starts a new minute. */
    private fun flushLocked(nowMs: Long): StressOnsetDetector.State? {
        windowStartMs = nowMs
        val v = value ?: return null
        if (v == persisted) return null
        persisted = v
        return v
    }
}
