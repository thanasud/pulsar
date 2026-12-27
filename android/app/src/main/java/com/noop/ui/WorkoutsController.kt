package com.noop.ui

import android.content.Context
import com.noop.analytics.RouteMath
import com.noop.analytics.Sport
import com.noop.analytics.StrainScorer
import com.noop.analytics.WorkoutSport
import com.noop.ble.LiveState
import com.noop.ble.WhoopBleClient
import com.noop.ble.WhoopConnectionService
import com.noop.core.CoreFitness
import com.noop.core.CoreHealthWrite
import com.noop.core.CoreWorkouts
import com.noop.data.HrSample
import com.noop.data.WhoopRepository
import com.noop.data.WorkoutRow
import com.noop.ingest.ActivityFileImporter
import com.noop.ingest.HealthConnectWriter
import com.noop.ingest.LiftingImporter
import com.noop.location.GpsSession
import com.noop.location.RoutePointStore
import com.noop.notif.ScheduledReportNotifier
import com.noop.notif.ScheduledReportPolicy
import com.noop.ui.AppViewModel.ActiveWorkout
import com.noop.ui.AppViewModel.FitnessTestRun
import com.noop.ui.AppViewModel.GuideView
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/**
 * The workout half of [AppViewModel]: manual workout tracking (start, pause, guided plan, fitness test, end and
 * save), the Workouts screen's list and its edits, and the reads behind a workout's detail sheet.
 *
 * [AppViewModel] owns one instance, created with its own `viewModelScope` as [scope], and forwards the members
 * the screens call, so the screens keep talking to the ViewModel. What the workouts need from the rest of the
 * ViewModel comes in through the constructor: values that change while the ViewModel lives (the smoothed pulse,
 * today's resting heart rates, the Health Connect switch) as functions read at the moment they are needed.
 */
internal class WorkoutsController(
    private val appContext: Context,
    /** The owning ViewModel's `viewModelScope`; every job here is cancelled with it. */
    private val scope: CoroutineScope,
    private val ble: WhoopBleClient,
    private val repository: WhoopRepository,
    private val profileStore: ProfileStore,
    private val live: StateFlow<LiveState>,
    private val hrCeilingMonitor: HrCeilingMonitor,
    /** The ViewModel's active strap source id, resolved once at its start. */
    private val deviceId: String,
    /** The smoothed live pulse ([AppViewModel.bpm]). */
    private val currentBpm: () -> Int?,
    /** Today's shown resting heart rate, null before today has a row. */
    private val todayRestingHr: () -> Double?,
    /** Today's Effort resting heart rate (core `EffortRestingHR`). */
    private val effortRestingHRToday: () -> Double,
    /** Whether Health Connect write-back is on ([AppViewModel.hcWriteback]). */
    private val hcWriteback: () -> Boolean,
    /** [AppViewModel.buzz] with a haptic cue gate. */
    private val buzz: (loops: Int, gate: String) -> Unit,
    /** [AppViewModel.writebackHealthConnectNow]. */
    private val writebackHealthConnectNow: (everything: Boolean) -> Unit,
    /** The Lab switch for the core's lists, as [AppViewModel.mergedDays] reads it. */
    private val coreReadsReady: suspend () -> Boolean,
    /** The ViewModel's rescore after an edit: only the days the named workouts touch, or every recent day for none. */
    private val rescoreAfterEdit: suspend (List<WorkoutRow>) -> Unit,
) {
    private val _activeWorkout = MutableStateFlow<ActiveWorkout?>(null)
    val activeWorkout: StateFlow<ActiveWorkout?> = _activeWorkout.asStateFlow()
    private val _lastWorkout = MutableStateFlow<WorkoutRow?>(null)
    val lastWorkout: StateFlow<WorkoutRow?> = _lastWorkout.asStateFlow()
    private val _finishedWorkout = MutableStateFlow<Long?>(null)
    /** The start of the recording just saved, whose summary opens once; null after it was shown. */
    val finishedWorkout: StateFlow<Long?> = _finishedWorkout.asStateFlow()
    fun finishedWorkoutShown() { _finishedWorkout.value = null }

    /** One-shot: the Today "workout in progress" indicator card raises this (via [openActiveWorkout]) so the
     *  Live screen presents the in-exercise overlay for an ALREADY-RUNNING workout. The overlay normally only
     *  opens at workout start (StartWorkoutSheet), so this is the single path that re-opens it for a session
     *  already in flight, the Android analogue of iOS NavRouter.presentActiveWorkout. LiveScreen consumes it
     *  on appear via [consumeActiveWorkoutRequest]; a normal Live visit never raises it, so it is inert. */
    private val _presentActiveWorkout = MutableStateFlow(false)
    val presentActiveWorkout: StateFlow<Boolean> = _presentActiveWorkout.asStateFlow()

    /** Raise the one-shot so the Live screen opens the in-exercise overlay on its next appearance. */
    fun openActiveWorkout() { _presentActiveWorkout.value = true }

    /** Consume the one-shot (called by LiveScreen on appear). Returns true exactly once per raise, and ONLY
     *  while a workout is actually active, so a stale flag can never open an empty overlay. */
    fun consumeActiveWorkoutRequest(): Boolean {
        if (!_presentActiveWorkout.value) return false
        _presentActiveWorkout.value = false
        return _activeWorkout.value != null
    }

    /** Durable store for an in-flight NON-GPS workout (#529). The GPS path is already process-durable via
     *  [GpsSession] + the foreground service; a non-GPS session lives only in [_activeWorkout], so it is
     *  journaled through the core (start, pause, every ten seconds of samples, leaving the app) and
     *  rehydrated on launch so an interrupted session can still be ended and saved. */
    private val activeWorkoutStore = ActiveWorkoutStore.from(appContext)

    /** Mirrors the process-level [GpsSession] route into [_activeWorkout] for live display. The route
     *  itself is collected by [WhoopConnectionService], not here, so it survives the screen turning off
     *  (#215) — this observer just republishes it to the UI while the ViewModel is alive. */
    private var gpsJob: Job? = null

    /** Emit one Workouts & GPS test-mode line tagged .workouts iff the mode is on. The cheap
     *  TestCentre.active(WORKOUTS) gate is read here, so nothing is built when the mode is off. The line
     *  is built lazily by the caller (already a short String, no heavy work). Diagnostic only. */
    private fun emitWorkoutsTrace(build: () -> String) {
        if (com.noop.testcentre.TestCentre.from(appContext)
                .active(com.noop.testcentre.TestDomain.WORKOUTS)
        ) {
            ble.externalLog(build(), com.noop.testcentre.TestDomain.WORKOUTS)
        }
    }

    private val _fitnessTest = MutableStateFlow<FitnessTestRun?>(null)
    val fitnessTest: StateFlow<FitnessTestRun?> = _fitnessTest.asStateFlow()
    private var fitnessTestJob: Job? = null

    /**
     * Starts the fitness test (Q78, owner 2026-12-01: nothing typed): a walking or running workout with its route,
     * then once a second the core's rule (`fitness.progress`) reads the elapsed time, the route's distance and the
     * pulse until the walk reaches a mile or the run twelve minutes. The result is stored and the strap buzzes; the
     * workout goes on until the wearer ends it. [onStarted] runs once a workout is running, so the page that shows it
     * opens on one: the core names the sport first, off the main thread.
     */
    fun startFitnessTest(kind: String, onStarted: () -> Unit = {}) {
        if (_activeWorkout.value != null) { onStarted(); return }
        scope.launch {
            val sportName = withContext(Dispatchers.IO) { com.noop.core.CoreFitness.sport(kind) }
            val sport = WorkoutSport.all.firstOrNull { it.name == sportName } ?: WorkoutSport.default
            // A workout started meanwhile, or an interrupted one coming back, is not a test.
            if (_activeWorkout.value == null) {
                startWorkout(sport, gpsEnabled = true) { trackFitnessTest(kind, sport); onStarted() }
            } else onStarted()
        }
    }

    /** Follows the test in the workout that just started for it, once a second. */
    private fun trackFitnessTest(kind: String, sport: Sport) {
        val started = _activeWorkout.value?.takeIf { it.sport == sport && it.gpsEnabled } ?: return
        _fitnessTest.value = FitnessTestRun(kind, started.startMs)
        fitnessTestJob?.cancel()
        fitnessTestJob = scope.launch {
            val profile = ProfileStore.from(appContext)
            while (true) {
                val w = _activeWorkout.value
                val test = _fitnessTest.value
                if (w == null || test == null || w.startMs != test.startMs || test.finished) break
                val now = System.currentTimeMillis()
                val paused = w.pausedDurationMs + (w.pausedAtMs?.let { now - it } ?: 0L)
                val p = withContext(Dispatchers.IO) {
                    CoreFitness.progress(kind, (now - w.startMs - paused) / 1000.0, w.distanceM, currentBpm(),
                                         profile.weightKg, profile.age, profile.bodyEquation == "male")
                }
                if (p != null) {
                    _fitnessTest.value = test.copy(line = p.line, vo2max = p.vo2max, failed = p.state == "failed")
                    if (p.state != "going") {
                        p.vo2max?.let { v -> withContext(Dispatchers.IO) { CoreFitness.record(appContext, kind, v) } }
                        buzz(3, HapticPrefs.WORKOUT)
                        break
                    }
                }
                delay(1000)
            }
        }
    }

    /**
     * Begin a workout for [sport]; start GPS route tracking when [gpsEnabled]. Single buzz confirms. [onStarted] runs
     * once a workout is running, which is at once except in the moment after a launch while an interrupted one is
     * still being read back: the start then follows that read, so it neither freezes the tap nor overwrites it.
     */
    fun startWorkout(sport: Sport = WorkoutSport.default, gpsEnabled: Boolean = false,
                     targetZone: Int? = WorkoutVoicePrefs.targetZone(appContext), onStarted: () -> Unit = {}) {
        interrupted?.takeIf { !it.isCompleted }?.let { reading ->
            scope.launch { reading.join(); startWorkout(sport, gpsEnabled, targetZone, onStarted) }
            return
        }
        restoreInterrupted()
        if (_activeWorkout.value != null) { onStarted(); return }
        _lastWorkout.value = null
        val startMs = System.currentTimeMillis()
        _activeWorkout.value = ActiveWorkout(startMs = startMs, sport = sport, gpsEnabled = gpsEnabled,
                                             targetZone = targetZone?.takeIf { it in 1..5 })
        runCatching { activeWorkoutStore.saveTargetZone(targetZone) }
        com.noop.ble.TrainingSensorHub.beginRecording(startMs / 1000)
        // Raw-motion donation, if the wearer ticked THIS sport. The core answers null otherwise. The recorder looks for
        // its plan every second, so the start does not wait for the answer.
        scope.launch(Dispatchers.IO) { runCatching { RawDonationRecorder.begin(sport.name) } }
        buzz(1, HapticPrefs.WORKOUT)
        startWorkoutVoice()
        // The guided plan, when the wearer picked intervals for an endurance or HIIT workout: its first phase is
        // announced from the core. A pick serves one workout; the next start offers "No intervals" again.
        GuidedPlanPrefs.startJson(appContext, gpsEnabled)?.let { plan ->
            scope.launch(kotlinx.coroutines.Dispatchers.Default) {
                if (!IntervalCore.offered(sport.name)) return@launch
                GuidedPlanPrefs.setEnabled(appContext, false)
                _activeWorkout.value?.takeIf { it.startMs == startMs }
                    ?.let { runCatching { guideTick(it, skip = false, start = plan) } }
            }
        }
        // Workouts & GPS test mode (Test Centre): one session-start line tagged .workouts. Zero-cost when off.
        emitWorkoutsTrace {
            com.noop.analytics.WorkoutsTrace.sessionLine(
                event = "start", sportKey = WorkoutEditing.traceSportKey(sport.name), hrSamples = 0,
            )
        }
        if (gpsEnabled) {
            // Hand the route to the process-level session and make sure the foreground service is up to
            // collect it — even if the user hasn't opted into background connection, the route must keep
            // tracking with the screen off (#215). Then mirror the shared route back into the UI state.
            GpsSession.start(startMs, sport.name)
            WhoopConnectionService.start(appContext)
            observeGpsSession()
        } else {
            // A non-GPS session has no process-level GpsSession backing it, so make it durable: snapshot
            // it now (and on every captured sample) so an OS kill mid-session can be rehydrated + ended
            // on relaunch (#529). GPS sessions are already covered by GpsSession's process durability.
            persistNonGpsWorkout(_activeWorkout.value)
        }
        onStarted()
    }

    /** The live workout's voice (iOS `WorkoutVoiceCoach`): announcements and range warnings, decided in the core. */
    private val workoutVoice by lazy { WorkoutVoice(appContext) }
    private var voiceJob: kotlinx.coroutines.Job? = null

    private fun workoutVoiceSnapshot(w: ActiveWorkout, nowMs: Long): WorkoutVoice.Snapshot {
        val pausedNow = w.pausedAtMs?.let { nowMs - it } ?: 0L
        val elapsed = ((nowMs - w.startMs - w.pausedDurationMs - pausedNow) / 1000).toInt().coerceAtLeast(0)
        val hasRoute = w.gpsEnabled && w.track.size > 1
        // Heart rate only when a sample arrived in the last five seconds, so a dropout is never spoken as a number.
        val bpm = w.samples.lastOrNull()?.takeIf { nowMs / 1000 - it.ts <= 5 }?.bpm
        // The profile's zones, the one zone model live heart rate and the zone bar read.
        val zone = bpm?.let { ProfileStore.from(appContext).hrZoneSet.zoneNumber(it.toDouble()) }
        return WorkoutVoice.Snapshot(elapsed, if (hasRoute) w.distanceM else null, hasRoute && w.paceSecPerKm != null,
                                     w.pausedAtMs != null, w.paceSecPerKm?.takeIf { it > 0 }?.let { 1000.0 / it }, bpm,
                                     w.sport.name, w.gpsEnabled, zone, w.targetZone)
    }

    /** Runs the voice each second while a workout is active; it primes first so nothing old is spoken. */
    private fun startWorkoutVoice() {
        voiceJob?.cancel()
        val first = _activeWorkout.value ?: return
        voiceJob = scope.launch(kotlinx.coroutines.Dispatchers.Default) {
            workoutVoice.begin(workoutVoiceSnapshot(first, System.currentTimeMillis()))
            while (true) {
                kotlinx.coroutines.delay(1_000)
                val w = _activeWorkout.value ?: break
                workoutVoice.tick(workoutVoiceSnapshot(w, System.currentTimeMillis()))
                runCatching { guideTick(w, skip = false) }
                runCatching { zoneTrainingTick(w) }
                runCatching {
                    RawDonationRecorder.tick((System.currentTimeMillis() - w.startMs) / 1000.0,
                                             ble, live.value.connected)
                }
                // GPS auto-pause, decided in the core as on iOS; a manual pause never resumes by itself.
                when (workoutVoice.autoPauseAction(w.sport.name, w.gpsEnabled, w.pausedAtMs != null, w.autoPaused)) {
                    "pause" -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { setWorkoutPaused(true, automatically = true) }
                    "resume" -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { setWorkoutPaused(false, automatically = true) }
                }
            }
        }
    }

    /** Skips the current guided phase, as iOS's `skipWorkoutPhase`. */
    fun skipWorkoutPhase() {
        val w = _activeWorkout.value ?: return
        if (w.pausedAtMs != null || w.guidance == null) return
        scope.launch(kotlinx.coroutines.Dispatchers.Default) { runCatching { guideTick(w, skip = true) } }
    }

    /** "Longer": thirty more seconds (or one hundred metres) for the running phase, as iOS's `extendWorkoutPhase`. */
    fun extendWorkoutPhase() {
        val w = _activeWorkout.value ?: return
        if (w.pausedAtMs != null || w.guidance == null) return
        scope.launch(kotlinx.coroutines.Dispatchers.Default) { runCatching { guideTick(w, skip = false, extend = true) } }
    }

    /** The countdown number last said, so each of 3, 2, 1 is said once (iOS `workoutCountdownSpoken`). */
    @Volatile private var guideCountdownSpoken: Int? = null

    /**
     * One second of the guided plan (Training Load plan §9.3 Paket 3), as iOS's `advanceWorkoutGuidance`: the core
     * (`workout.guide`) moves through the phases and decides when to say "faster" or "slower"; here the answer is
     * kept, spoken, and the strap buzzes twice at a phase change, which also hands the phase's zone to the zone coach.
     * With `start` the saved phases begin a new plan.
     */
    private fun guideTick(w: ActiveWorkout, skip: Boolean, start: String? = null, extend: Boolean = false) {
        val pacer = GuidedPlanPrefs.pacer(appContext, w.gpsEnabled)
        if (!com.noop.core.SwiftCore.available || (w.guidance == null && start == null && pacer == null)) return
        val nowMs = System.currentTimeMillis()
        val pausedNow = w.pausedAtMs?.let { nowMs - it } ?: 0L
        val seconds = ((nowMs - w.startMs - w.pausedDurationMs - pausedNow) / 1000.0).coerceAtLeast(0.0)
        val fresh = w.gpsEnabled && w.track.size > 1 && w.paceSecPerKm != null
        val args = org.json.JSONObject().put("seconds", seconds).put("meters", w.distanceM).put("distanceFresh", fresh)
            .put("paused", w.pausedAtMs != null).put("skip", skip).put("extend", extend)
            .put("imperial", UnitPrefs.distanceSystem(appContext) == UnitSystem.IMPERIAL)
            .apply {
                start?.let { put("phases", it) } ?: put("guidance", w.guidance)
                w.guideCoach?.let { put("coach", it) }
                pacer?.let { put("pacerMeters", it.first).put("pacerSeconds", it.second) }
                if (fresh) w.paceSecPerKm?.takeIf { it > 0 }?.let { put("speedMps", 1000.0 / it) }
                // The pulse for a phase that ends when it falls, only a reading from the last five seconds.
                w.samples.lastOrNull()?.takeIf { nowMs / 1000 - it.ts <= 5 }?.bpm?.let { put("heartRate", it) }
            }
        val o = com.noop.core.SwiftCore.call("workout.guide", args.toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return
        val guidance = o.optString("guidance").takeIf { o.has("guidance") && !o.isNull("guidance") }
        fun str(k: String) = o.optString(k).takeIf { o.has(k) && !o.isNull(k) }
        val pacerLine = str("pacerLine")
        val view = if (guidance == null && pacerLine == null) null else
            GuideView(str("phaseTitle"), o.optInt("phaseIndex"), o.optInt("phaseCount"),
                      if (o.has("remaining") && !o.isNull("remaining")) o.optDouble("remaining") else null,
                      o.optBoolean("remainingIsMeters"), str("paceText"), o.optBoolean("complete"),
                      hasPlan = guidance != null, pacerTitle = str("pacerTitle"), pacerGoal = str("pacerGoal"),
                      pacerLine = pacerLine,
                      pacerAhead = if (o.has("pacerAhead") && !o.isNull("pacerAhead")) o.optDouble("pacerAhead") else null,
                      untilBpm = if (o.has("untilBpm") && !o.isNull("untilBpm")) o.optInt("untilBpm") else null,
                      untilLine = if (o.has("untilLine") && !o.isNull("untilLine")) o.optString("untilLine") else null)
        val changed = o.optBoolean("changed")
        val zone = if (o.has("targetZone") && !o.isNull("targetZone")) o.optInt("targetZone") else null
        _activeWorkout.update { cur ->
            if (cur == null || cur.startMs != w.startMs) cur
            else cur.copy(guidance = guidance, guideCoach = o.optString("coach"), guide = view,
                          targetZone = if (changed && start == null) (zone ?: WorkoutVoicePrefs.targetZone(appContext)) else cur.targetZone)
        }
        if (changed) {
            o.optString("announcement").takeIf { it.isNotEmpty() && !o.isNull("announcement") }?.let { workoutVoice.guidance(it) }
            if (start == null) buzzStrapPhase(complete = o.optBoolean("complete"))
        }
        // The 3-2-1 before a timed phase ends, once per number: the voice says it and the phone taps.
        val countdown = if (o.has("countdown") && !o.isNull("countdown")) o.optInt("countdown") else null
        if (countdown != null && countdown != guideCountdownSpoken) {
            workoutVoice.guidance(countdown.toString())
            phoneTap()
        }
        guideCountdownSpoken = countdown
        o.optString("cue").takeIf { o.has("cue") && !o.isNull("cue") && it.isNotEmpty() }?.let { workoutVoice.guidance(it) }
    }

    /** The strap at a phase change, under the intervals cue, as iOS: once, three times when the plan is done. */
    private fun buzzStrapPhase(complete: Boolean) { buzz(if (complete) 3 else 1, HapticPrefs.INTERVALS) }

    /** A short tap of the phone itself for the countdown, under the same intervals cue. */
    private fun phoneTap() {
        if (!HapticPrefs.enabled(appContext, HapticPrefs.INTERVALS)) return
        runCatching {
            val vibrator = appContext.getSystemService(android.os.Vibrator::class.java) ?: return
            vibrator.vibrate(android.os.VibrationEffect.createPredefined(android.os.VibrationEffect.EFFECT_TICK))
        }
    }

    /** The buzzes of the last target-zone cue, cancelled when a newer cue or the ceiling takes over. */
    private var zoneHapticJob: kotlinx.coroutines.Job? = null
    private var zoneHapticUntilMs = 0L

    /**
     * The target zone on the strap, as iOS's `evaluateHRZoneTraining` (2026-11-30): the core's `HRZoneTrainingEngine`
     * decides each second whether the wearer just reached the target (one buzz), sits under it (two short) or over it
     * (three long). The heart-rate ceiling owns the strap while its episode runs (iOS `HRCoachingHapticOwner`).
     * Unverified without a strap.
     */
    private fun zoneTrainingTick(w: ActiveWorkout) {
        if (!com.noop.core.SwiftCore.available) return
        val state = live.value
        val nowMs = System.currentTimeMillis()
        val bpm = w.samples.lastOrNull()?.takeIf { nowMs / 1000 - it.ts <= 5 }?.bpm
        val gate = w.targetZone != null && state.bonded && state.worn && w.pausedAtMs == null &&
            HapticPrefs.enabled(appContext, HapticPrefs.TARGET_ZONE)
        val zones = profileStore.hrZoneSet.zones
        val args = org.json.JSONObject().put("now", nowMs / 1000.0).put("enabled", gate)
            .put("lower", org.json.JSONArray(zones.map { it.lower })).put("upper", org.json.JSONArray(zones.map { it.upper }))
            .apply { bpm?.let { put("bpm", it) }; w.targetZone?.let { put("targetZone", it) } }
        val answer = com.noop.core.SwiftCore.call("workout.voice.zoneHaptic", args.toString())
            ?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return
        if (!gate) { cancelZoneHaptics(stopCurrent = true); return }
        val buzzes = answer.optJSONArray("buzzes") ?: return
        if (hrCeilingMonitor.episodeActive) return
        cancelZoneHaptics(stopCurrent = answer.optBoolean("stopCurrent"))
        var lastMs = 0L
        zoneHapticJob = scope.launch(kotlinx.coroutines.Dispatchers.Main) {
            var waited = 0L
            for (i in 0 until buzzes.length()) {
                val b = buzzes.optJSONObject(i) ?: continue
                val at = b.optLong("atMs")
                kotlinx.coroutines.delay((at - waited).coerceAtLeast(0)); waited = at
                if (hrCeilingMonitor.episodeActive || _activeWorkout.value?.targetZone == null) return@launch
                buzz(b.optInt("loops", 1), HapticPrefs.TARGET_ZONE)
            }
        }
        for (i in 0 until buzzes.length()) lastMs = maxOf(lastMs, buzzes.optJSONObject(i)?.optLong("atMs") ?: 0L)
        zoneHapticUntilMs = nowMs + lastMs + 600
    }

    private fun cancelZoneHaptics(stopCurrent: Boolean) {
        zoneHapticJob?.cancel(); zoneHapticJob = null
        if (stopCurrent && System.currentTimeMillis() < zoneHapticUntilMs) ble.stopHaptics()
        zoneHapticUntilMs = 0L
    }

    /** Snapshot the in-flight NON-GPS workout to durable storage (#529): [now] writes at once (start, pause),
     *  otherwise the journal writes at most every ten seconds and when the app leaves the foreground. No-op for
     *  a GPS session (the process-level [GpsSession] already makes that durable) or when nothing is running. */
    private fun persistNonGpsWorkout(w: ActiveWorkout?, now: Boolean = true) {
        if (w == null || w.gpsEnabled) return
        runCatching {
            val snapshot = ActiveWorkoutStore.Snapshot(
                    startMs = w.startMs,
                    sportName = w.sport.name,
                    deviceId = deviceId,
                    samples = w.samples,
                    avgHr = w.avgHr,
                    peakHr = w.peakHr,
                    liveStrain = w.liveStrain,
                    pausedAtMs = w.pausedAtMs,
                    pausedDurationMs = w.pausedDurationMs,
                )
            if (now) activeWorkoutStore.save(snapshot) else activeWorkoutStore.offer(snapshot)
        }
    }

    /** Mirror the process-level [GpsSession] route into [_activeWorkout] while the ViewModel is alive.
     *  Re-attachable: also used by [rehydrateActiveGpsWorkout] after a VM/process restart. */
    private fun observeGpsSession() {
        gpsJob?.cancel()
        gpsJob = scope.launch {
            GpsSession.state.collect { s ->
                val w = _activeWorkout.value ?: return@collect
                _activeWorkout.value = w.copy(track = s.track, distanceM = s.distanceM, paceSecPerKm = s.paceSecPerKm)
            }
        }
    }

    /**
     * If a GPS workout is still tracking in the background (process kept alive by the foreground
     * service) but this ViewModel was recreated, rebuild the active-workout card from [GpsSession] so
     * reopening the app doesn't hide an in-flight ride. HR samples that elapsed while the UI was gone
     * aren't recoverable here (they stream live), but the route — the thing #215 was about — is intact.
     */
    fun rehydrateActiveGpsWorkout() {
        val s = GpsSession.state.value
        if (!s.active || _activeWorkout.value != null) return
        val sport = WorkoutSport.all.firstOrNull { it.name == s.sportName } ?: WorkoutSport.default
        _activeWorkout.value = ActiveWorkout(
            startMs = s.startMs, sport = sport, gpsEnabled = true,
            track = s.track, distanceM = s.distanceM, paceSecPerKm = s.paceSecPerKm,
            pausedAtMs = s.pausedAtMs, pausedDurationMs = s.pausedDurationMs,
            targetZone = runCatching { activeWorkoutStore.targetZone() }.getOrNull(),
        )
        observeGpsSession()
        startWorkoutVoice()
        com.noop.ble.TrainingSensorHub.need(com.noop.ble.TrainingSensorHub.Need.WORKOUT)
    }

    /**
     * If a NON-GPS manual workout was in flight when the OS killed the process, rebuild its active-workout
     * card from the durable snapshot so reopening the app doesn't lose it — the session can still be ended
     * and saved (#529). The non-GPS analogue of [rehydrateActiveGpsWorkout], lighter: there's no route /
     * foreground service to reattach, just the persisted HR window + running stats. A GPS session takes
     * the GPS rehydrate path instead and is never persisted here, so the two never collide. No-op if a
     * workout is already live (a live session wins over a stale snapshot) or nothing is stored.
     */
    fun rehydrateActiveNonGpsWorkout() {
        if (_activeWorkout.value != null) return
        // Read off the main thread: this runs while the app opens, and the core answers only once the work queued
        // before it is done. Waiting for it here froze the opening app until Android called it not responding.
        val reading = scope.async(Dispatchers.IO) { runCatching { activeWorkoutStore.load() }.getOrNull() }
        interrupted = reading
        scope.launch { reading.join(); restoreInterrupted() }
    }

    /** The interrupted workout being read back, until [restoreInterrupted] took it. Main thread only. */
    private var interrupted: Deferred<ActiveWorkoutStore.Snapshot?>? = null

    /**
     * Shows the interrupted workout once, after its read is done (both callers wait for that first, without holding the
     * main thread): a new workout would otherwise overwrite the interrupted one before anyone saw it.
     */
    private fun restoreInterrupted() {
        val reading = interrupted ?: return
        interrupted = null
        val snap = kotlinx.coroutines.runBlocking { reading.await() } ?: return
        if (_activeWorkout.value != null) return
        val sport = WorkoutSport.all.firstOrNull { it.name == snap.sportName } ?: WorkoutSport.default
        _activeWorkout.value = ActiveWorkout(
            startMs = snap.startMs, sport = sport, gpsEnabled = false,
            samples = snap.samples, avgHr = snap.avgHr, peakHr = snap.peakHr, liveStrain = snap.liveStrain,
            pausedAtMs = snap.pausedAtMs, pausedDurationMs = snap.pausedDurationMs,
            targetZone = runCatching { activeWorkoutStore.targetZone() }.getOrNull(),
        )
        com.noop.ble.TrainingSensorHub.restoreRecording(snap.startMs / 1000, paused = snap.pausedAtMs != null)
        startWorkoutVoice()
    }

    fun toggleWorkoutPause() = setWorkoutPaused(_activeWorkout.value?.pausedAtMs == null, automatically = false)

    /** Pauses or resumes; [automatically] marks an auto-pause, which only moving again (or the wearer) undoes. */
    private fun setWorkoutPaused(pause: Boolean, automatically: Boolean) {
        val w = _activeWorkout.value ?: return
        if (pause == (w.pausedAtMs != null)) return
        val now = System.currentTimeMillis()
        val updated = if (pause) {
            if (w.gpsEnabled) GpsSession.pause()
            workoutVoice.paused()
            w.copy(pausedAtMs = now, autoPaused = automatically)
        } else {
            if (w.gpsEnabled) GpsSession.resume()
            workoutVoice.resumed()
            w.copy(pausedAtMs = null, pausedDurationMs = w.pausedDurationMs + (now - (w.pausedAtMs ?: now)), autoPaused = false)
        }
        _activeWorkout.value = updated
        com.noop.ble.TrainingSensorHub.pauseRecording(pause)
        persistNonGpsWorkout(updated)
    }

    /** Abort the active workout and discard all in-flight data. */
    fun discardWorkout() {
        val w = _activeWorkout.value ?: return
        _activeWorkout.value = null
        com.noop.ble.TrainingSensorHub.discardRecording()
        voiceJob?.cancel(); voiceJob = null; workoutVoice.stop(); workoutVoice.clearWarning()
        gpsJob?.cancel(); gpsJob = null
        activeWorkoutStore.clear()
        if (w.gpsEnabled) {
            GpsSession.stop()
            if (!NoopPrefs.backgroundConnection(appContext)) WhoopConnectionService.stop(appContext)
        }
        _lastWorkout.value = null
    }

    /** Finish the active workout: score the captured HR window + finalize the GPS route, save a
     *  WorkoutRow, and (opt-in) write it to Health Connect. A session with no HR AND no track is
     *  discarded quietly. Double-buzz confirms the save. */
    fun endWorkout() {
        // Leaves a pending donation when a window recorded; sending is a separate press on the page.
        runCatching {
            RawDonationRecorder.finish(appContext, ble,
                                       if (live.value.whoop5Detected) "whoop5" else "whoop4", null)
        }
        val w = _activeWorkout.value ?: return
        // The target zone ends with the workout, as iOS's `endZoneTraining`.
        cancelZoneHaptics(stopCurrent = true)
        // Off the main thread, as the spoken recap below: both ask the core, and the save does not depend on them.
        if (com.noop.core.SwiftCore.available) scope.launch(Dispatchers.Default) {
            runCatching { com.noop.core.SwiftCore.call("workout.voice.zoneHaptic", """{"reset":true}""") }
        }
        _activeWorkout.value = null
        voiceJob?.cancel(); voiceJob = null
        workoutVoice.clearWarning()
        run {
            // The spoken recap, as iOS's `WorkoutVoiceCoach.ended`: active time, the route and the average heart rate.
            val activeMs = System.currentTimeMillis() - w.startMs - w.pausedDurationMs
            val dist = if (w.gpsEnabled) RouteMath.totalMeters(w.track) else null
            scope.launch(Dispatchers.Default) {
                workoutVoice.ended((activeMs / 1000).toInt(), dist, w.sport.name, w.avgHr.takeIf { it > 0 })
            }
        }
        gpsJob?.cancel(); gpsJob = null
        // Drop the durable non-GPS snapshot the instant the session ends — whether it saves below or is
        // discarded as too-short — so a relaunch never rehydrates an already-finished session (#529).
        activeWorkoutStore.clear()
        // The process-level session is authoritative for the route: it kept accumulating even if this
        // ViewModel was cleared mid-ride (screen off), so [w.track] may be stale. Stop it and take its
        // final track. A non-GPS workout has nothing in the session, so fall back to the local track. (#215)
        val (track, routePoints) = if (w.gpsEnabled) GpsSession.stopWithPoints() else w.track to emptyList()
        val distanceM = if (w.gpsEnabled) RouteMath.totalMeters(track) else w.distanceM
        // If we promoted the foreground service ONLY to keep GPS tracking alive (the user hasn't opted
        // into the background connection), drop it now the route is finished — otherwise a lingering
        // "Connected" notification would outlive the workout. With background-connection on, leave it
        // up. Done here (before the discard early-return) so an empty GPS session tears down too. (#215)
        if (w.gpsEnabled && !NoopPrefs.backgroundConnection(appContext)) {
            WhoopConnectionService.stop(appContext)
        }
        com.noop.ble.TrainingSensorHub.endRecording()
        val samples = w.samples
        if (samples.size < 2 && track.size < 2) {
            com.noop.ble.TrainingSensorHub.discardRecording()
            // Workouts & GPS test mode: record WHY a session vanished (too short / no track), tagged .workouts.
            emitWorkoutsTrace {
                com.noop.analytics.WorkoutsTrace.sessionLine(
                    event = "discarded", sportKey = WorkoutEditing.traceSportKey(w.sport.name),
                    hrSamples = samples.size, gpsPoints = if (w.gpsEnabled) track.size else null,
                )
            }
            _lastWorkout.value = null
            return
        }
        val endMs = System.currentTimeMillis()
        // A session under a minute is a start/stop nobody meant to keep. Twin of Swift
        // `AppModel.endWorkout`, and the same floor the manual doors enforce, so a workout is treated
        // identically whether it was tracked or typed in. Discarded at SAVE rather than pruned later:
        // nothing that ever held training data is removed.
        val elapsedSeconds = (endMs - w.startMs) / 1000L
        if (elapsedSeconds < WorkoutEditing.MIN_MANUAL_SPAN_SECONDS) {
            com.noop.ble.TrainingSensorHub.discardRecording()
            emitWorkoutsTrace {
                com.noop.analytics.WorkoutsTrace.sessionLine(
                    event = "discarded", sportKey = WorkoutEditing.traceSportKey(w.sport.name),
                    hrSamples = samples.size, durationSec = elapsedSeconds.toInt(),
                    gpsPoints = if (w.gpsEnabled) track.size else null,
                )
            }
            _lastWorkout.value = null
            return
        }
        val pausedMs = w.pausedDurationMs + (w.pausedAtMs?.let { endMs - it } ?: 0L)
        val activeDurationMs = (endMs - w.startMs - pausedMs).coerceAtLeast(0L)
        val avg = if (samples.isNotEmpty()) samples.sumOf { it.bpm } / samples.size else null
        // `w.peakHr` can exceed every sample: a repeated second's higher reading is folded into it, not recorded.
        val peak = if (samples.isNotEmpty()) maxOf(samples.maxOf { it.bpm }, w.peakHr) else null
        // #983: score the SAVED workout with the wearer's measured resting HR, not the hardcoded
        // default of 60. %HRR is (bpm - resting) / (max - resting), so the default moves every zone
        // boundary — at 136 bpm with maxHR 190 it is the difference between zone 1 and zone 2. Today's
        // Effort and the manual rescore (#972) already thread this, so the stored number used to
        // disagree with its own re-score. Read once here, at save time; the live readout during the
        // session is a transient running estimate and deliberately left alone.
        // Null before today has one; the core takes the default then, as the iPhone's save does.
        val restingHR = todayRestingHr()
        val effortRestingHR = effortRestingHRToday()
        val maxHR = profileStore.hrMax.toDouble()
        val sex = profileStore.sex
        // Workouts & GPS test mode: one session-end summary tagged .workouts (the lastSessionSummary readout
        // source) carrying the captured HR window size, the duration, and the accepted GPS point count (the
        // final track), so the lifecycle of a saved session is visible end to end. Zero-cost when off.
        emitWorkoutsTrace {
            com.noop.analytics.WorkoutsTrace.sessionLine(
                event = "end", sportKey = WorkoutEditing.traceSportKey(w.sport.name), hrSamples = samples.size,
                durationSec = (activeDurationMs / 1000L).toInt(),
                gpsPoints = if (w.gpsEnabled) track.size else null,
            )
        }
        buzz(2, HapticPrefs.WORKOUT)
        // Scored and saved off the main thread; leaving the app in that moment must not lose the session.
        scope.launch { withContext(NonCancellable) {
            // Effort on its day's Effort resting heart rate (core `EffortRestingHR`), so the day never shows less
            // than this session; calories keep the day's shown resting HR.
            val strain = if (samples.size < 2) null else withContext(Dispatchers.IO) {
                StrainScorer.strain(samples, maxHR = maxHR, restingHR = effortRestingHR,
                    method = NoopPrefs.effortMethod(appContext), sex = sex, workout = true)
            }
            // What the session cost, so a recorded workout shows energy too (#117): the core's price, the one the
            // iPhone stores with the same session. The day's measured resting HR, not the default (#983), and the
            // GPS distance, which prices a session on foot by its pace.
            val energyKcal = if (samples.size < 2) null else withContext(Dispatchers.IO) {
                CoreWorkouts.energy(appContext, profileStore, samples, w.sport.name, w.startMs / 1000, restingHR,
                                    distanceM.takeIf { it > 0 })
            }
            val row = WorkoutRow(
                deviceId = deviceId, startTs = w.startMs / 1000, endTs = endMs / 1000,
                sport = w.sport.name, source = "manual", durationS = activeDurationMs / 1000.0,
                energyKcal = energyKcal,
                avgHr = avg, maxHr = peak, strain = strain,
                distanceM = distanceM.takeIf { it > 0 },
                routePolyline = if (track.size >= 2) RouteMath.encode(track) else null,
            )
            // Not over a workout started in the meantime, which cleared the last one.
            if (_activeWorkout.value == null) _lastWorkout.value = row
            val saved = runCatching { repository.upsertWorkouts(listOf(row)) }.isSuccess
            if (saved) com.noop.ble.TrainingSensorHub.saveRecording(row.deviceId, row.startTs, row.sport, row.endTs)
            // The phases of a guided workout as its laps, the one record both phones read (core `workoutLap`).
            if (saved && w.guidance != null) withContext(Dispatchers.Default) {
                IntervalCore.saveLaps(w.guidance, row, activeDurationMs / 1000.0, distanceM)
            }
            // The fixes with their times and heights, beside the row's polyline, for exports and Health Connect.
            if (saved && row.routePolyline != null) {
                withContext(Dispatchers.IO) {
                    // The earlier routes are read before this one is written, so it never compares with itself.
                    val previous = RoutePointStore.loadSportBefore(appContext, row.sport, row.startTs)
                    RoutePointStore.save(appContext, row.startTs, row.sport, routePoints)
                    // A best split beside the earlier recordings of this sport is a note on the messages page, as
                    // the iPhone raises it when a recording is saved (`AppModel` personal best, plan B4).
                    runCatching {
                        com.noop.core.CoreTrainingSession.personalBest(
                            row.sport, row.startTs, routePoints, previous,
                            UnitPrefs.distanceSystem(appContext) == UnitSystem.IMPERIAL)?.let { best ->
                            com.noop.notif.AppMessageNotifier.raise(appContext, best.kind, best.numbers, PERSONAL_BEST_NOTIF_ID, best.id)
                        }
                    }
                }
            }
            // #528: persist the live 1 Hz workout HR into hrSample so it can export to Health Connect
            // at full resolution NOW (the HR export keeps workout-window samples un-decimated), instead
            // of only after the next strap offload sync. IGNORE-on-conflict makes a later sync of the
            // same seconds a no-op.
            runCatching { if (samples.isNotEmpty()) repository.insertHr(samples) }
            // The summary, as the iPhone opens it after every recording: once the row, its route and its heart rate
            // are stored, since the page reads all three back. Not over a workout started in the meantime.
            if (saved && _activeWorkout.value == null) _finishedWorkout.value = row.startTs
            // intervals.icu: the core uploads it now when uploads are on and automatic; otherwise nothing happens.
            if (saved) IntervalsICUAutoScheduler.afterWorkoutSaved(appContext)
            // The Workouts screen collects this list even while the live capture sheet is open. Refresh
            // after the row and HR are persisted so its sessions, stats and first-workout empty state
            // update without leaving and re-entering the screen.
            if (saved) loadWorkouts()
            if (hcWriteback()) {
                runCatching { HealthConnectWriter.writeExercise(appContext, row, w.sport.exerciseType) }
                // #528: export the just-captured HR series now (workout row already upserted above, so
                // the export's window logic keeps these samples at full 1 Hz rather than ~1/30 s). Only what
                // changed: a full write of the 60-day window after every workout is the churn the ledger removed.
                writebackHealthConnectNow(/* everything = */ false)
            }
        } }
    }

    /** The running Effort of the live workout being computed; the next second waits for it instead of queueing. */
    private var liveStrainJob: Job? = null

    /**
     * The live workout's running Effort, off the main thread: the core scores the whole window again, which grows with
     * every second of the workout. One at a time; a second that arrives meanwhile is covered by the next one.
     */
    private fun scoreLiveStrain(w: ActiveWorkout) {
        if (liveStrainJob?.isActive == true) return
        val maxHR = profileStore.hrMax.toDouble()
        val sex = profileStore.sex
        liveStrainJob = scope.launch {
            val strain = withContext(Dispatchers.IO) {
                StrainScorer.strain(w.samples, maxHR = maxHR, method = NoopPrefs.effortMethod(appContext), sex = sex,
                                    workout = true)
            } ?: 0.0
            _activeWorkout.update { cur -> if (cur != null && cur.startMs == w.startMs) cur.copy(liveStrain = strain) else cur }
        }
    }

    /** Append the current smoothed bpm to the active workout and recompute its running strain. Called
     *  from ingestHr on every fresh sample; a no-op when no workout is running. */
    fun captureWorkoutSample(bpm: Int) {
        val w = _activeWorkout.value ?: return
        if (w.pausedAtMs != null) return
        // One sample a second. This runs on every LiveState emission that carries a heart rate — any field
        // changing, not only the rate — so a second often arrives more than once with one `ts`, and Effort
        // credits a zero gap with a full second (`StrainScorer.sampleDurationsMinutes`): each repeat counted
        // as another second of effort, live and in the saved workout. A refused reading still reaches the peak: the
        // rate moving is often why this ran, so it can be a within-second high; only the peak is published for it,
        // with no rescore and no snapshot. Twin of iOS `ActiveWorkout.recordSample`.
        val ts = System.currentTimeMillis() / 1000
        if (w.samples.lastOrNull()?.ts == ts) {
            if (bpm > w.peakHr) _activeWorkout.value = w.copy(peakHr = bpm)
            return
        }
        val s = w.samples + HrSample(deviceId = deviceId, ts = ts, bpm = bpm)
        val updated = w.copy(
            // Grown by comparison, not recomputed from `s`, so a peak folded in from a repeated second is kept.
            samples = s, avgHr = s.sumOf { it.bpm } / s.size, peakHr = maxOf(w.peakHr, bpm),
        )
        _activeWorkout.value = updated
        scoreLiveStrain(updated)
        // Hand the durable non-GPS session its latest state (#529): the journal appends the new samples every
        // ten seconds and when the app leaves, instead of rewriting the whole snapshot each second.
        persistNonGpsWorkout(updated, now = false)
    }

    // MARK: - Workouts screen (load + manual edit · relabel · dismiss · delete) (#107)
    //
    // The screen observes [workouts]; every mutation re-loads it so the list reflects the new state
    // immediately. Loads ALL sources — strap (imported + manual), Apple Health / Health Connect, and
    // grandfathered DETECTED bouts under "<deviceId>-noop" — then filters out dismissed detected bouts
    // so legacy history remains visible and removable. Mirrors macOS
    // Repository.workoutRows.

    private val _workouts = MutableStateFlow<List<WorkoutRow>>(emptyList())
    /** All workouts for the Workouts screen (newest first), dismissed detected bouts removed. */
    val workouts: StateFlow<List<WorkoutRow>> = _workouts.asStateFlow()

    private val _workoutsRead = MutableStateFlow(false)
    /** Whether [workouts] was read once: until then its emptiness means "loading", not "no sessions". */
    val workoutsRead: StateFlow<Boolean> = _workoutsRead.asStateFlow()

    /**
     * The rescore after a workout change, without waiting for it: the pass takes seconds, and the closing dialog must
     * not stand behind it. The list reloads once the pass is done. [changed] are the workouts the change touched,
     * before and after (iOS `analyzeRecent(editedWorkouts:)`); empty derives every recent day, for a removed import,
     * which can take readings with it.
     */
    private fun launchRescoreAfterEdit(changed: List<WorkoutRow>) {
        scope.launch {
            rescoreAfterEdit(changed)
            loadWorkouts()
        }
    }

    fun loadWorkouts() {
        scope.launch {
            // Parity plan 1.3: with the Lab switch on, the list is the shared core's (`Repository.workoutRows`);
            // Room's own assembly, with its strap HR fill, runs only when the switch is off or the core cannot answer.
            val sorted = withContext(Dispatchers.IO) {
                (if (coreReadsReady()) coreWorkouts() else null) ?: roomWorkouts()
            }
            _workouts.value = sorted
            _workoutsRead.value = true
            // Post-workout summary (#517) — opt-in, default OFF. The newest session (by start) drives a
            // one-shot Effort + duration + avg-HR notification when it's strictly newer than the last one
            // summarised, so a re-sync of the same backlog never re-fires. Honest timing: a strap-only
            // workout only surfaces on the next history offload, so the copy says "after your strap synced".
            sorted.firstOrNull()?.let { newest -> withContext(Dispatchers.IO) { maybeNotifyWorkout(newest) } }
        }
    }

    /** Room's and the core's workout lists side by side for the Lab check; null without a core. */
    suspend fun compareWorkoutsWithCore(): List<com.noop.core.CoreWorkoutRows.Deviation>? {
        val core = coreWorkouts() ?: return null
        return withContext(Dispatchers.IO) { com.noop.core.CoreWorkoutRows.compare(roomWorkouts(), core) }
    }

    /**
     * The shared core's workout list, each row keyed back onto the Room row it mirrors (device id and GPS route), so
     * delete, dismiss and the HR lookups find it; null without a core.
     */
    private suspend fun coreWorkouts(): List<WorkoutRow>? {
        val core = withContext(Dispatchers.IO) {
            com.noop.core.CoreWorkoutRows.rows(4000, com.noop.ui.forge.dismissedTrainingWorkouts(appContext))
        } ?: return null
        return com.noop.core.CoreWorkoutRows.withRoomKeys(core, storedWorkouts().all)
    }

    /** Room's stored workout rows across every namespace the Workouts list reads, before any HR fill or dedup. */
    private class StoredWorkouts(val cardio: List<WorkoutRow>, val lifting: List<WorkoutRow>) {
        val all get() = cardio + lifting
    }

    private suspend fun storedWorkouts(): StoredWorkouts {
        val now = System.currentTimeMillis() / 1000
        // #28: read across the strap-id + "my-whoop" union (like HR/sleep), so a re-added/newly-paired
        // strap whose workouts live under "my-whoop" isn't shown an empty Workouts screen.
        val whoop = repository.workoutsUnion(deviceId, 0L, now)
        val apple = repository.workouts("apple-health", 0L, now) +
            repository.workouts("health-connect", 0L, now)
        val detected = repository.detectedWorkoutsUnion(deviceId, 0L, now)
        // Imported lifting sessions (Hevy / Liftosaur) carry a volume-load note but no HR — they're
        // a strength-volume estimate, not cardio. Kept OUT of the strap HR-fill below so we never
        // fabricate a heart rate the lift never measured.
        val lifting = repository.workouts(LiftingImporter.SOURCE_ID, 0L, now)
        // #29: imported activity FILES (FIT / GPX / TCX) live under their own "activity-file" source, so
        // without reading it a successful file import never appears in the Workouts list (Data Sources
        // counts it, the load didn't). They're cardio (often GPS + HR), so they go through the strap
        // HR-fill below like the imported Apple sessions — a GPX with no HR borrows the strap's, while a
        // FIT that already carries HR is untouched (fill only fills nulls).
        val activityFiles = repository.workouts(ActivityFileImporter.SOURCE_ID, 0L, now)
        return StoredWorkouts(whoop + apple + detected + activityFiles, lifting)
    }

    /** The Workouts list as Android assembled it from Room before the shared core, newest first. The whole
     *  history, as `Repository.workoutRows` reads 4000 days. */
    private suspend fun roomWorkouts(): List<WorkoutRow> {
        val stored = storedWorkouts()
        val markers = repository.dismissedDetectedUnion(deviceId)
        // Fill imported sessions' missing HR from strap samples (#77), same as before; detected /
        // manual rows already carry their own HR so they pass through unchanged. #961: also backfill a
        // strap-native row's Effort (strain) from the strap trace when it's null, so a live/manual
        // session that ended with sparse HR can't show a blank Effort while the day total counted it.
        // #1601: pass the ACTIVE strap id. Left to its "my-whoop" default, the fill resolved
        // `importedSourceIdsFor("my-whoop")` = the canonical id ALONE, while the detail sheet's chart,
        // zones and HR-recovery all resolve `importedSourceIdsFor(deviceId)` = active ∪ canonical. On
        // an install whose strap banks under a non-canonical id the chart therefore found HR and this
        // fill did not, and an imported session rendered "AVG –" beside a populated graph, a full zone
        // split and a peak — every one of them derived from the samples the average claimed not to
        // have. The fill's own doc promises "display == graph == zones == effort by construction";
        // this is the line that has to pass the same id for that to hold.
        val filled = repository.fillWorkoutHrFromStrap(
            stored.cardio,
            strapDeviceId = deviceId,
            strainMaxHR = profileStore.hrMax.toDouble(),
            strainSex = profileStore.sex,
            effortMethod = NoopPrefs.effortMethod(appContext),
        )
        // #687: collapse the SAME activity tracked live under the strap AND imported from Health
        // Connect / Apple Health into one richer entry — they sit under different sources so without
        // this they show as two sessions. Dedup runs on the dismissed-filtered set, before the sort.
        val filteredRows = WorkoutEditing.filterDismissed(filled + stored.lifting, markers)
        // Workouts & GPS test mode: when on, run the dedup twin which returns the BYTE-IDENTICAL kept list
        // plus a trace line per collapsed cross-source pair, tagged .workouts. Zero-cost when off (the gate
        // is one SharedPreferences bool read), and the kept list equals dedupCrossSource exactly, so the
        // workout list the screen shows is unchanged. Mirrors the macOS Repository.workoutRows wiring.
        val deduped = if (com.noop.testcentre.TestCentre.from(appContext)
                .active(com.noop.testcentre.TestDomain.WORKOUTS)
        ) {
            val (kept, trace) = WorkoutEditing.dedupCrossSourceTrace(filteredRows)
            for (line in trace) ble.externalLog(line, com.noop.testcentre.TestDomain.WORKOUTS)
            kept
        } else {
            WorkoutEditing.dedupCrossSource(filteredRows)
        }
        return deduped.sortedByDescending { it.startTs }
    }

    /** Seed the post-workout notification frontier to the newest existing workout WITHOUT notifying, so
     *  enabling the toggle doesn't immediately fire a summary for a session already in history (#517).
     *  Called from the Settings toggle. Reads the already-loaded list; only advances the marker forward. */
    fun seedWorkoutReportFrontier() {
        ScheduledReportNotifier.seedWorkoutFrontier(appContext, _workouts.value.maxOfOrNull { it.startTs })
    }

    /** Build the opt-in post-workout summary copy from [row] (Effort on the user's scale, duration, avg HR)
     *  and hand it to the notifier, which applies the strictly-newer gate. avgHr is omitted when absent —
     *  never invented. No-op when the toggle is off (gated inside the notifier). */
    @Synchronized
    private fun maybeNotifyWorkout(row: WorkoutRow) {
        // Effort is the workout's stored 0–100 strain, shown on the user's chosen scale (0–100 or 0–21).
        // A session with no scored strain still gets a summary (duration + HR), but without an Effort line.
        val scale = UnitPrefs.effortScale(appContext)
        val durMin = ((row.durationS ?: (row.endTs - row.startTs).toDouble()) / 60.0).roundToInt()
        // No strain: a leaner summary (no Effort piece) that still tells the user the session landed.
        val text = com.noop.notif.NotifText.of(appContext)
        val (title, body) = ScheduledReportPolicy.workoutCopy(
            sportLabel = WorkoutEditing.localizedSport(row.sport),
            effortDisplay = row.strain?.let { UnitFormatter.effortDisplay(it, scale) },
            effortMaxLabel = UnitFormatter.effortScaleMax(scale),
            durationLabel = ScheduledReportPolicy.durationLabel(durMin, text),
            avgHr = row.avgHr,
            text = text,
        )
        ScheduledReportNotifier.onWorkout(appContext, row.startTs, title, body)
    }

    // MARK: - Workout detail reads (#410) — suspend helpers, additive

    /** Downsampled HR (mean bpm per bucket) over ONE workout's [from, to] window for the detail
     *  HR-curve. A short session wants a finer bucket than the Today 24h chart (300 s would flatten a
     *  30-min run to ~6 points), so the bucket scales with duration: ~120 buckets across the window,
     *  floored at 15 s and capped at 300 s. Mirrors macOS Repository.workoutHrBuckets. */
    suspend fun workoutHrBuckets(
        from: Long,
        to: Long,
        source: String = "",
        rowDeviceId: String = deviceId,
    ): List<com.noop.data.HrBucket> {
        if (to <= from) return emptyList()
        val span = to - from
        val bucket = (span / 120).coerceIn(15L, 300L)
        // #856: read the ids this row actually belongs to. A bout detected on a SECOND WHOOP charts
        // from the strap that recorded it; an imported row gets the active ∪ canonical union, since it
        // has no strap of its own and the worn strap may bank under either after a re-add. Previously
        // this read the single active id, so both cases could chart the wrong data — and disagree with
        // the Avg HR on the same card. Defaults keep any caller without a row on today's behaviour.
        val ids = WhoopRepository.workoutHrDeviceIds(source, rowDeviceId, deviceId)
        return runCatching { repository.hrBucketsFor(ids, from, to, bucket) }.getOrDefault(emptyList())
    }

    /** The highest single reading over a workout's window, for a workout whose source stored none (iOS reads the same
     *  samples); null without readings. */
    suspend fun workoutPeakHr(from: Long, to: Long, source: String = "", rowDeviceId: String = deviceId): Int? {
        if (to <= from) return null
        val ids = WhoopRepository.workoutHrDeviceIds(source, rowDeviceId, deviceId)
        return runCatching { repository.hrSamplesFor(ids, from, to) }.getOrDefault(emptyList()).maxOfOrNull { it.bpm }
    }

    /** Per-zone MINUTES for a workout window, binning the strap's raw HR samples into the age-derived
     *  (Tanaka) %HRmax zones — the same display zone model the Workouts screen uses for imported zone
     *  percentages, but from the strap's own samples so a session WITHOUT imported zones still gets a
     *  real time-in-zone split. null when the window carries no HR. age <= 0 falls back to 30 y.
     *  Mirrors macOS Repository.workoutZoneMinutes. */
    suspend fun workoutZoneMinutes(
        from: Long,
        to: Long,
        source: String = "",
        rowDeviceId: String = deviceId,
    ): List<Double>? {
        if (to <= from) return null
        // #856: the same resolved ids the chart and Avg HR use. Binning a different strap's samples
        // than the curve plots would put three different answers on one card.
        val ids = WhoopRepository.workoutHrDeviceIds(source, rowDeviceId, deviceId)
        val samples = runCatching { repository.hrSamplesFor(ids, from, to) }.getOrDefault(emptyList())
        if (samples.isEmpty()) return null
        val tiz = withContext(Dispatchers.IO) {
            com.noop.analytics.HrZones.timeInZone(samples, profileStore.hrZoneSet)
        }
        val minutes = tiz.seconds.map { it / 60.0 }
        return if (minutes.any { it > 0.0 }) minutes else null
    }

    /** HRR for one workout (#516), derived from a narrow workout-end + post-workout HR read. The pure
     *  engine owns the intensity and coverage gates, so a disconnect after exercise returns null rather
     *  than an interpolated value. Mirrors macOS Repository.workoutHeartRateRecovery. */
    suspend fun workoutHeartRateRecovery(
        from: Long,
        to: Long,
        source: String = "",
        rowDeviceId: String = deviceId,
    ): com.noop.analytics.HeartRateRecovery.Result? {
        if (to <= from) return null
        val readFrom = maxOf(from, to - com.noop.analytics.HeartRateRecovery.eligibilityLookbackSeconds)
        val readTo = to + 5 * 60 + com.noop.analytics.HeartRateRecovery.measurementToleranceSeconds
        // #856: the same resolved ids as the chart, zones and Avg HR — the fourth surface on this card.
        // The recovery window extends PAST the bout, but the strap that recorded it is still the one on
        // the wrist a few minutes later, so a detected bout reads its own strap here too.
        val ids = WhoopRepository.workoutHrDeviceIds(source, rowDeviceId, deviceId)
        val samples = runCatching {
            repository.hrSamplesFor(ids, readFrom, readTo, limit = 2_000)
        }.getOrDefault(emptyList())
        return withContext(Dispatchers.IO) {
            com.noop.analytics.HeartRateRecovery.calculate(
                samples = samples,
                workoutStart = from,
                workoutEnd = to,
                maxHr = profileStore.hrMax.toDouble(),
            )
        }
    }

    /** Steps over a manual-workout window `[from, to]` from the strap's own `step_motion_counter@57`
     *  (#398): the shared wrap-aware `StepsCounter` delta-sum, then the per-user `stepTicksPerStep`
     *  calibration the daily total applies (#139, floor 0.5). null when no strap counter covers the window
     *  — a WHOOP 4.0 (no @57 counter) or an MG/5.0 that hasn't offloaded the window yet. Mirrors Swift
     *  `Repository.strapStepTicks` + the WorkoutDetailView scaling; the phone-pedometer fallback iOS adds is
     *  not available on Android (no cheap windowed step source), so a 4.0 window simply shows no steps. */
    suspend fun workoutSteps(from: Long, to: Long): Int? {
        if (to <= from) return null
        val samples = runCatching { repository.stepSamples(deviceId, from, to) }.getOrDefault(emptyList())
        val ticks = withContext(Dispatchers.IO) { com.noop.analytics.StepsCounter.stepsInWindow(samples) } ?: return null
        val scaled = (ticks.toDouble() / maxOf(profileStore.stepTicksPerStep, 0.5)).roundToInt()
        return if (scaled > 0) scaled else null
    }

    /** Save a retroactive / edited manual workout, then reload. [replacing] is the original on edit. */
    fun saveManualWorkout(row: WorkoutRow, replacing: WorkoutRow? = null) {
        scope.launch {
            val stored = runCatching { repository.saveManualWorkout(row, replacing) }.isSuccess
            // The measured route is a file named by start and sport: a corrected sport or start takes it along.
            if (stored && replacing != null) withContext(Dispatchers.IO) {
                RoutePointStore.move(appContext, replacing.startTs, replacing.sport, row.startTs, row.sport)
            }
            // #598: rescore the just-added workout from the strap's HR for its window NOW, so its average /
            // peak HR, strain and calories appear immediately instead of waiting for the next analyze tick.
            // No-ops when there's no strap HR for the window; never overrides a value the user typed.
            // Not waited for: the pass takes seconds. The saved row shows at once, its scores when it is done.
            loadWorkouts()
            launchRescoreAfterEdit(listOfNotNull(row, replacing))
            // #1195 follow-up: a manually added/edited workout writes back to Health Connect too, mirroring
            // the live endWorkout path (iOS already syncs manual workouts to HealthKit via its query-based
            // export). Opt-in; writes the same session + distance the live path does, under the same
            // "noop-workout-*" client id (so a re-import skips it, no double-count). On ANY edit, delete the
            // OLD workout's records first, then write fresh — matching iOS's delete-before-write. Deleting
            // only when the start MOVED would leave a stale distance record when a same-start edit clears or
            // drops the distance (writeExercise upserts the session but writes no distance record to
            // overwrite it), or a moved-start record orphaned.
            // While workouts are switched off, the old copy stays as it is instead of being deleted unreplaced.
            if (hcWriteback() && CoreHealthWrite.WORKOUTS in CoreHealthWrite.enabled(appContext)) {
                runCatching {
                    replacing?.let { HealthConnectWriter.deleteExercise(appContext, it.startTs) }
                    HealthConnectWriter.writeExercise(appContext, row, WorkoutSport.exerciseTypeForName(row.sport))
                }
            }
        }
    }

    /** Re-label a detected bout to [sport] (becomes a durable manual session), then reload. */
    fun relabelDetected(row: WorkoutRow, sport: String) {
        scope.launch {
            runCatching { repository.relabelDetected(row, sport, deviceId) }
            loadWorkouts()
            // A confirmed strap workout is the wearer's own recording: intervals.icu gets it when uploads are automatic.
            IntervalsICUAutoScheduler.afterWorkoutSaved(appContext)
        }
    }

    /** Dismiss a detected bout ("not a workout") durably, then reload. */
    fun dismissDetected(row: WorkoutRow) {
        scope.launch {
            runCatching { repository.dismissDetected(row) }
            loadWorkouts()
        }
    }

    /** Delete one workout (manual delete, or durable dismiss for a detected bout), then reload. */
    fun deleteWorkout(row: WorkoutRow) {
        scope.launch {
            val deleted = runCatching { repository.deleteWorkout(row) }.isSuccess
            loadWorkouts()
            // Its day counts the workout until a pass runs, and without a strap in reach none would.
            if (deleted) launchRescoreAfterEdit(listOf(row))
            // #1195 follow-up: a workout removed in NOOP is removed from Health Connect too, so a session
            // we wrote (manual or live) doesn't linger there after the user deletes it here. Opt-in, keyed
            // on the same "noop-workout-*" client id; a no-op for a workout we never wrote.
            if (hcWriteback()) {
                runCatching { HealthConnectWriter.deleteExercise(appContext, row.startTs) }
            }
        }
    }

    /**
     * Remove an imported session from NOOP only (DX23876/noop#73): the core marks its start so no later import brings
     * it back. The session stays in the health store, the Hevy account or its file, so unlike [deleteWorkout] this
     * never calls [HealthConnectWriter.deleteExercise].
     */
    fun removeImportedWorkout(row: WorkoutRow, onRemoved: () -> Unit = {}) {
        scope.launch {
            val done = withContext(Dispatchers.IO) { com.noop.core.CoreWorkouts.removeImported(row.source, row.startTs) }
            if (!done) return@launch
            onRemoved()
            loadWorkouts()
            launchRescoreAfterEdit(emptyList())
        }
    }

    /**
     * Edit an imported session NOOP can remove ([com.noop.core.CoreWorkouts.canRemove]) without leaving it twice in the
     * list. [edited] is the form's manual row, built from [WorkoutEditing.asManualCopy]; it is saved first, and only
     * once it is stored is [original] removed from NOOP and marked so no later import brings it back. A failed save
     * keeps the original; a failed removal keeps both, and the original can still be deleted from its menu. The
     * original stays in Health Connect, Apple Health or its file.
     *
     * The Health Connect write-back follows [saveManualWorkout], except for a session that came from Health Connect:
     * it is already there, so writing the edit back would show it twice in Health Connect.
     */
    fun replaceImportedWorkout(edited: WorkoutRow, original: WorkoutRow) {
        scope.launch {
            val saved = runCatching { repository.saveManualWorkout(edited) }
                .onFailure { if (it is kotlin.coroutines.cancellation.CancellationException) throw it }
                .isSuccess
            if (saved) {
                withContext(Dispatchers.IO) { com.noop.core.CoreWorkouts.removeImported(original.source, original.startTs, keepReadings = true) }
            }
            loadWorkouts()
            launchRescoreAfterEdit(listOf(edited, original))
            if (saved && !com.noop.core.CoreWorkouts.isHealthConnect(original.source) &&
                hcWriteback() && CoreHealthWrite.WORKOUTS in CoreHealthWrite.enabled(appContext)) {
                runCatching {
                    HealthConnectWriter.writeExercise(appContext, edited, WorkoutSport.exerciseTypeForName(edited.sport))
                }
            }
        }
    }

    /**
     * #64: merge the selected MANUAL / DETECTED sessions into one manual session, then reload. [sport] is
     * passed only when every selected row is a bare detected bout and the user picked a label. No-op when
     * the selection can't merge (fewer than two, or any imported row) — imported history is never touched.
     */
    fun mergeWorkouts(rows: List<WorkoutRow>, sport: String? = null) {
        if (!WorkoutMerge.canMerge(rows)) return
        val merged = WorkoutMerge.merge(rows, sport = sport, strapDeviceId = deviceId) ?: return
        scope.launch {
            val stored = runCatching { repository.mergeWorkouts(rows, merged) }.isSuccess
            // The merged session keeps the longest route (`WhoopRepository.mergeWorkouts`), with its measured points.
            rows.filter { it.routePolyline != null }.maxByOrNull { it.routePolyline!!.length }?.takeIf { stored }?.let { kept ->
                withContext(Dispatchers.IO) {
                    RoutePointStore.move(appContext, kept.startTs, kept.sport, merged.startTs, merged.sport)
                }
            }
            // #598: rescore the merged row's strain from the strap's HR over its window now, so its Effort
            // appears without waiting for the next analyze tick. The merged row itself shows at once.
            loadWorkouts()
            launchRescoreAfterEdit(rows + merged)
        }
    }

    /** #64: bulk-delete the selected sessions (per-class routing), then reload. Imported rows are never
     *  selectable, so a stray one is skipped by the repository. */
    fun bulkDeleteWorkouts(rows: List<WorkoutRow>) {
        scope.launch {
            val deleted = runCatching { repository.bulkDeleteWorkouts(rows) }.isSuccess
            loadWorkouts()
            if (deleted && rows.isNotEmpty()) launchRescoreAfterEdit(rows)
        }
    }

    /**
     * The undo bar's commit (decision 7, 2026-12-17; iOS `WorkoutsView.deleteWithUndo`): deletes the sessions now, one
     * as [deleteWorkout] does (Health Connect write-back included), several as [bulkDeleteWorkouts] does, and answers
     * whether the write went through. The list reloads either way, so a failed delete shows its sessions again.
     */
    suspend fun deleteWorkoutsNow(rows: List<WorkoutRow>): Boolean {
        if (rows.isEmpty()) return true
        val single = rows.singleOrNull()
        val deleted = withContext(Dispatchers.IO) {
            runCatching {
                if (single != null) repository.deleteWorkout(single) else repository.bulkDeleteWorkouts(rows)
            }.isSuccess
        }
        loadWorkouts()
        if (deleted) launchRescoreAfterEdit(rows)
        if (deleted && single != null && hcWriteback()) {
            runCatching { HealthConnectWriter.deleteExercise(appContext, single.startTs) }
        }
        return deleted
    }

    private companion object {
        /** The best split note's notification (the messages notifiers use 4218 to 4222). */
        const val PERSONAL_BEST_NOTIF_ID = 4223
    }
}
