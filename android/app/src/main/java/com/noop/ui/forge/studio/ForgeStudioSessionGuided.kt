package com.noop.ui.forge.studio

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.SystemClock
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.tts.TextToSpeech
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.noop.ble.TrainingSensorHub
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.dbl
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.AppLanguagePrefs
import com.noop.ui.UnitPrefs
import com.noop.ui.UnitSystem
import com.noop.ui.WorkoutVoicePrefs
import com.noop.ui.forge.Forge
import com.noop.ui.forge.ForgeTheme
import com.noop.ui.forge.ForgeTokens
import com.noop.ui.rememberReduceMotion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/*
 * Fork (DX23876), Training Studio on Android: iOS `StudioGuidedSessionView.swift` (the guided session) and
 * `StudioLoggedCompletionGate` from `StudioCompletionView.swift`. Full screen and dark: the current step huge, the
 * target band as a gauge with the live strap pulse, the session profile with the current step lit, the next step
 * previewed. The core's `GuidedPlayer` (through the shared `StudioGuidedRun`, ops `studio.session.guided*`) decides
 * every step change and cue; this screen only feeds it a one-second tick and the strap's heart rate, then shows,
 * buzzes (`Vibrator`) and, into headphones, speaks (`TextToSpeech`) what it returns. The screen stays awake while the
 * session runs. Analysis migration required: no.
 */

/**
 * [script] is `{"session": StudioSession, "planId"?: String, "week"?: Int, "profile"?: AthleteProfile,
 * "records"?: Bool}`. The core records the finished session itself (Save with the answers, Not now without, as
 * `StudioController.recordGuided`), then [onFinish] gets `{"finish": {...}, "recorded": Bool}`; End gets
 * `{"ended": true}` and records nothing. The caller only closes.
 */
@Composable
fun StudioGuidedSessionView(script: JSONObject, heartRate: () -> Int?, onFinish: (JSONObject) -> Unit) {
    val context = LocalContext.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val pulse by rememberUpdatedState(heartRate)
    var page by remember { mutableStateOf<JSONObject?>(null) }
    var speaks by remember { mutableStateOf(true) }
    var recap by remember { mutableStateOf<JSONObject?>(null) }
    var closing by remember { mutableStateOf(false) }
    val voice = remember { StudioGuidedVoice(context) }
    val buzz = remember { StudioGuidedHaptics(context) }
    DisposableEffect(Unit) {
        onDispose {
            voice.shutdown()
            // The page went without an answer (the activity is gone): the core lets go of the session and its sensors.
            val token = page?.str("token")
            if (!closing && token != null) {
                val app = context.applicationContext
                kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch {
                    CoreStudio.call(app, "studio.session.guidedEnd", JSONObject().put("token", token))
                }
            }
        }
    }
    // The wearer's power meter and foot pod are connected as long as the session is on screen.
    DisposableEffect(Unit) {
        TrainingSensorHub.need(TrainingSensorHub.Need.GUIDED)
        onDispose { TrainingSensorHub.done(TrainingSensorHub.Need.GUIDED) }
    }

    fun call(op: String, extra: JSONObject = JSONObject()): JSONObject? =
        CoreStudio.call(context, op, extra.put("token", page?.optString("token")).put("heartRate", pulse() ?: 0))

    LaunchedEffect(script.toString()) {
        page = withContext(Dispatchers.IO) {
            CoreStudio.call(context, "studio.session.guidedStart",
                            JSONObject().put("script", script).put("heartRate", pulse() ?: 0))
        }
    }
    val token = page?.str("token")
    val finished = page?.optBoolean("finished") == true

    // One tick a second while the session runs; the core answers the step, the figure and the cue to say. Each tick
    // carries the whole seconds that passed since the last one on the monotonic clock, so a slow core call does not
    // stretch the session (iOS ticks on a fixed-rate timer).
    LaunchedEffect(token, finished) {
        if (token == null || finished) return@LaunchedEffect
        var last = SystemClock.elapsedRealtime()
        while (true) {
            delay(1000 - ((SystemClock.elapsedRealtime() - last) % 1000).coerceIn(0, 999))
            val now = SystemClock.elapsedRealtime()
            val seconds = ((now - last) / 1000).toInt()
            if (seconds < 1) continue
            last += seconds * 1000L
            val next = withContext(Dispatchers.IO) {
                call("studio.session.guidedTick", JSONObject().put("seconds", seconds))
            } ?: continue
            page = next
            if (speaks) next.str("spoken")?.let(voice::speak)
            if (next.optBoolean("finished")) break
        }
    }
    // A buzz when the step changes, by the new step's haptic (iOS `sensoryFeedback(trigger: player.current)`).
    val current = page?.optInt("current", -1) ?: -1
    var lastCurrent by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(current) {
        if (current < 0) return@LaunchedEffect
        if (lastCurrent != null && lastCurrent != current) buzz.play(page?.str("haptic"))
        lastCurrent = current
    }
    // Awake and without the system bars while the session runs; the completion screen lets the screen sleep again.
    DisposableEffect(finished) {
        val window = context.findActivity()?.window
        val insets = window?.let { WindowCompat.getInsetsController(it, view) }
        if (!finished) {
            view.keepScreenOn = true
            insets?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            insets?.hide(WindowInsetsCompat.Type.navigationBars())
        } else view.keepScreenOn = false
        onDispose {
            view.keepScreenOn = false
            insets?.show(WindowInsetsCompat.Type.navigationBars())
        }
    }
    LaunchedEffect(finished, token) {
        if (finished && token != null) {
            recap = withContext(Dispatchers.IO) { call("studio.session.guidedRecap") }?.optJSONObject("recap")
        }
    }
    fun end() {
        if (closing) return
        closing = true
        scope.launch {
            withContext(Dispatchers.IO) { call("studio.session.guidedEnd") }
            onFinish(JSONObject().put("ended", true))
        }
    }
    fun finish(answers: JSONObject?) {
        if (closing) return
        closing = true
        scope.launch {
            val out = withContext(Dispatchers.IO) {
                call("studio.session.guidedFinish", JSONObject().put("answers", answers ?: JSONObject.NULL))
            }
            onFinish(out ?: JSONObject().put("recorded", false))
        }
    }
    BackHandler { if (finished) finish(null) else end() }

    ForgeTheme(dark = true) {
        val p = page
        val tint = studioTint(p?.str("tint"))
        Box(Modifier.fillMaxSize().background(Forge.colors.canvas)) {
            if (p == null) return@Box
            if (finished) {
                Box(Modifier.statusBarsPadding().padding(24.dp)) {
                    StudioCompletionView(session = p.optJSONObject("session") ?: JSONObject(),
                                         seconds = p.optInt("seconds"), recap = recap, tint = tint,
                                         onSave = { finish(it) }, onNotNow = { finish(null) })
                }
            } else {
                GuidedRunning(p, tint, pulse(), speaks, onEnd = ::end, onToggleSpeaks = { speaks = !speaks },
                              onPause = { scope.launch { withContext(Dispatchers.IO) { call("studio.session.guidedPause") }?.let { page = it } } },
                              onSkip = {
                                  scope.launch {
                                      val next = withContext(Dispatchers.IO) { call("studio.session.guidedSkip") } ?: return@launch
                                      page = next
                                      if (speaks) next.str("spoken")?.let(voice::speak)
                                  }
                              })
            }
        }
    }
}

@Composable
private fun GuidedRunning(p: JSONObject, tint: Color, bpm: Int?, speaks: Boolean, onEnd: () -> Unit,
                          onToggleSpeaks: () -> Unit, onPause: () -> Unit, onSkip: () -> Unit) {
    val stage = Forge.colors.canvas
    val white = Forge.colors.onDark
    Column(Modifier.fillMaxSize()) {
        // The session's photo melts into the dark stage (design round 2026-12-11, "big photos, bold").
        Box {
            StudioPhotoHeader(photo = p.optString("photo"), title = p.optString("title"),
                              eyebrow = StudioText.t("Step %lld of %lld", p.optInt("step"), p.optInt("stepCount")),
                              height = 190.dp, fadesInto = stage)
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 12.dp).padding(top = 10.dp)) {
                GuidedCircleButton("xmark", StudioText.t("End"), onEnd)
                Spacer(Modifier.weight(1f))
                GuidedCircleButton(if (speaks) "speaker.wave.2.fill" else "speaker.slash.fill",
                                   if (speaks) StudioText.t("Mute cues") else StudioText.t("Speak cues"), onToggleSpeaks)
            }
        }
        Column(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 24.dp),
               verticalArrangement = Arrangement.spacedBy(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.weight(1f))
            GuidedCurrent(p, tint, bpm, white)
            Spacer(Modifier.weight(1f))
            val bars = p.optJSONArray("bars").objects()
            if (bars.isNotEmpty()) {
                StudioStepProfile(bars = bars, tint = tint, highlight = p.int("currentBar"),
                                  modifier = Modifier.fillMaxWidth().height(56.dp))
            }
            val paused = p.optBoolean("paused")
            // Pause and resume are the session's own action, so they take Training's orange; skipping a step is the
            // exception and stays a quiet white outline on the dark stage.
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                SessionCapsuleButton(if (paused) StudioText.t("Resume") else StudioText.t("Pause"), prominent = true,
                                     icon = studioSymbol(if (paused) "play.fill" else "pause.fill"), minHeight = 56.dp,
                                     bold = true, modifier = Modifier.weight(1f), onClick = onPause)
                SessionCapsuleButton(StudioText.t("Skip"), prominent = false, icon = studioSymbol("forward.end.fill"),
                                     minHeight = 56.dp, tint = white, bold = true, modifier = Modifier.weight(1f),
                                     onClick = onSkip)
            }
        }
    }
}

@Composable
private fun GuidedCircleButton(symbol: String, label: String, onClick: () -> Unit) {
    Box(Modifier.size(44.dp).background(Forge.colors.canvas.copy(alpha = 0.35f), CircleShape)
            .clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        Icon(studioSymbol(symbol), contentDescription = null, tint = Forge.colors.onDark, modifier = Modifier.size(20.dp))
    }
}

/** The step's name, the big figure in its ring, the aim, the pulse gauge and the next step. */
@Composable
private fun GuidedCurrent(p: JSONObject, tint: Color, bpm: Int?, white: Color) {
    val stepTitle = p.str("stepTitle") ?: return
    val reduceMotion = rememberReduceMotion()
    val big = p.optString("big")
    val nextTitle = p.str("nextTitle")
    val pacing = p.optJSONObject("pacing")
    val pace = pacing?.let { "${it.optString("value")} · ${it.optString("advice")}" }
    val described = listOfNotNull(stepTitle, big, p.str("aim"), p.str("tip"), pace, pacing?.str("standing"), nextTitle?.let { StudioText.t("Next: %@", it) }).joinToString(", ")
    Column(Modifier.clearAndSetSemantics { contentDescription = described },
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(contentAlignment = Alignment.Center) {
            StudioTileBackground(tint, Modifier.matchParentSize(), 18.dp)
            Text(stepTitle, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = white,
                 modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
        }
        Box(Modifier.size(248.dp), contentAlignment = Alignment.Center) {
            // A timed step fills its ring as it runs, so the time left reads at a glance.
            p.dbl("progress")?.let { share ->
                val shown by animateFloatAsState(share.toFloat(), tween(if (reduceMotion) 0 else 1000, easing = LinearEasing),
                                                 label = "ring")
                Canvas(Modifier.fillMaxSize().padding(4.dp)) {
                    val w = 8.dp.toPx()
                    drawCircle(white.copy(alpha = 0.12f), radius = (size.minDimension - w) / 2, style = Stroke(w))
                    drawArc(tint, -90f, 360f * shown, false, topLeft = Offset(w / 2, w / 2),
                            size = androidx.compose.ui.geometry.Size(size.width - w, size.height - w),
                            style = Stroke(w, cap = StrokeCap.Round))
                }
            }
            // 88 points as on the iPhone, scaled down to half for a long figure (iOS `minimumScaleFactor(0.5)`).
            val scale = when { big.length <= 5 -> 1f; big.length <= 7 -> 0.75f; else -> 0.5f }
            Text(big, style = Forge.type.heroNumber.copy(fontSize = (88 * scale).sp, fontWeight = FontWeight.Bold),
                 color = white, maxLines = 1, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 24.dp))
        }
        p.str("aim")?.let {
            Text(it, style = Forge.type.headline.copy(fontWeight = FontWeight.SemiBold), color = white)
        }
        // The one thing to think of in this step (a drill's technique, looking ahead in open water).
        p.str("tip")?.let {
            Text(it, style = Forge.type.subhead, color = white.copy(alpha = 0.8f), textAlign = TextAlign.Center)
        }
        // What the power meter or foot pod says against the step's range.
        pace?.let {
            Text(it, style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = white, textAlign = TextAlign.Center)
            pacing.str("standing")?.let { s -> Text(s, style = Forge.type.footnote, color = white.copy(alpha = 0.7f), textAlign = TextAlign.Center) }
        }
        // The live pulse against the step's band (or the recovery's target), as a short gauge.
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(studioSymbol("heart.fill"), contentDescription = null, tint = Forge.colors.food, modifier = Modifier.size(20.dp))
            Text(bpm?.let { StudioText.t("%lld", it) } ?: "–", style = Forge.type.title2.copy(fontWeight = FontWeight.SemiBold),
                 color = white)
            p.dbl("gauge")?.let { at ->
                BoxWithConstraints(Modifier.widthIn(max = 160.dp).fillMaxWidth().height(12.dp)) {
                    Box(Modifier.align(Alignment.Center).fillMaxWidth().height(4.dp)
                            .background(Brush.horizontalGradient(listOf(white.copy(alpha = 0.4f), tint, white.copy(alpha = 0.4f))),
                                        CircleShape))
                    Box(Modifier.offset(x = (maxWidth - 12.dp) * at.toFloat().coerceIn(0f, 1f)).size(12.dp)
                            .background(white, CircleShape))
                }
            }
        }
        nextTitle?.let {
            Text(StudioText.t("Next: %@", it), style = Forge.type.footnote, color = white.copy(alpha = 0.6f),
                 modifier = Modifier.padding(top = 6.dp))
        }
    }
}

/** The guided session's voice: offline TextToSpeech, into headphones unless the speaker is allowed, one cue at a time. */
private class StudioGuidedVoice(context: Context) {
    private val app = context.applicationContext
    private var tts: TextToSpeech? = null
    private var ready = false

    private fun locale(): Locale = AppLanguagePrefs.wrap(app).resources.configuration.locales[0]

    fun speak(text: String) {
        if (text.isBlank()) return
        if (!WorkoutVoicePrefs.speaker(app) && !headphones()) return
        val engine = tts ?: TextToSpeech(app) { status ->
            ready = status == TextToSpeech.SUCCESS
            if (ready) { tts?.language = locale(); tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "noop-studio") }
        }.also { tts = it }
        // A cue still being said is not cut off (iOS keeps the utterance in flight).
        if (!ready || engine.isSpeaking) return
        engine.language = locale()
        engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "noop-studio")
    }

    fun shutdown() { tts?.shutdown(); tts = null; ready = false }

    private fun headphones(): Boolean {
        val am = app.getSystemService(AudioManager::class.java) ?: return false
        return am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type in setOf(AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET,
                             AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_USB_HEADSET) ||
                (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
        }
    }
}

/** A step's haptic (`GuidedStep.Haptic`) on the phone's vibrator: long heavy, double medium, triple success, tap light. */
private class StudioGuidedHaptics(context: Context) {
    @Suppress("DEPRECATION")
    private val vibrator: Vibrator? = context.applicationContext.getSystemService(Vibrator::class.java)

    fun play(haptic: String?) {
        val v = vibrator ?: return
        if (!v.hasVibrator()) return
        val effect = if (Build.VERSION.SDK_INT >= 29) when (haptic) {
            "long" -> VibrationEffect.createPredefined(VibrationEffect.EFFECT_HEAVY_CLICK)
            "double" -> VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK)
            "triple" -> VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK)
            "tap" -> VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK)
            else -> null
        } else when (haptic) {
            "long" -> VibrationEffect.createOneShot(80, 255)
            "double" -> VibrationEffect.createOneShot(40, 180)
            "triple" -> VibrationEffect.createWaveform(longArrayOf(0, 30, 60, 30), -1)
            "tap" -> VibrationEffect.createOneShot(15, 100)
            else -> null
        }
        effect?.let { runCatching { v.vibrate(it) } }
    }
}

private fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/**
 * iOS `StudioLoggedCompletionGate`: after the strength logger saves a routine of the followed Studio plan, the Studio's
 * completion screen in place of the workout summary: the minutes, the best set, the week's goal lines, what comes
 * next, how it felt and "Tell me more". The workout is stored and its effort was asked in the logger, so "Not now"
 * only closes; "See the workout" opens [summary]. A routine from no Studio session shows [summary] as before.
 */
@Composable
fun StudioLoggedCompletionGate(routineIds: List<String>, startedAt: Long, endedAt: Long, onClose: () -> Unit,
                               summary: @Composable () -> Unit, workoutId: String? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var gate by remember { mutableStateOf<JSONObject?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var showsSummary by remember { mutableStateOf(false) }
    LaunchedEffect(routineIds, startedAt, workoutId) {
        gate = withContext(Dispatchers.IO) {
            // Android's logger hands over the saved workout's id; the core reads its routines and times.
            CoreStudio.call(context, "studio.session.loggedGate",
                            JSONObject().put("routineIds", JSONArray(routineIds)).put("startedAt", startedAt)
                                .put("endedAt", endedAt).apply { workoutId?.let { put("workoutId", it) } })
        }
        loaded = true
    }
    val match = gate?.optJSONObject("match")
    when {
        !loaded -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            androidx.compose.material3.CircularProgressIndicator(color = sessionAccent())
        }
        match != null && !showsSummary -> ForgeTheme(dark = true) {
            val g = gate!!
            Column(Modifier.fillMaxSize().background(Forge.colors.canvas).statusBarsPadding()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 24.dp)) {
                    Spacer(Modifier.weight(1f))
                    Text(StudioText.t("See the workout"), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = Forge.colors.textSecondary,
                         modifier = Modifier.heightIn(min = 44.dp).clickable(role = Role.Button) { showsSummary = true }
                             .padding(vertical = 12.dp))
                }
                Box(Modifier.padding(24.dp)) {
                    StudioCompletionView(session = match.optJSONObject("session") ?: JSONObject(),
                                         seconds = g.optInt("seconds"), recap = g.optJSONObject("recap"),
                                         tint = studioTint(match.str("tint")),
                                         onSave = { answers ->
                                             scope.launch(Dispatchers.IO) {
                                                 CoreStudio.call(context, "studio.session.recordAnswers",
                                                     JSONObject().put("answers", answers)
                                                         .put("session", match.optJSONObject("session"))
                                                         .put("plan", match.optJSONObject("plan"))
                                                         .put("week", match.optInt("week")))
                                             }
                                             onClose()
                                         },
                                         onNotNow = onClose, asksEffort = false,
                                         bestSet = bestSet(context, g.dbl("bestKg"), g.int("bestReps")))
                }
            }
        }
        else -> summary()
    }
}

/** "Best set: 100 kg × 5", the heaviest completed work set in the wearer's unit. */
private fun bestSet(context: Context, kg: Double?, reps: Int?): String? {
    if (kg == null || reps == null) return null
    val imperial = UnitPrefs.system(context) == UnitSystem.IMPERIAL
    val locale = AppLanguagePrefs.wrap(context).resources.configuration.locales[0]
    val number = android.icu.text.NumberFormat.getNumberInstance(locale).apply { maximumFractionDigits = 1; minimumFractionDigits = 0 }
    val format = android.icu.text.MeasureFormat.getInstance(locale, android.icu.text.MeasureFormat.FormatWidth.SHORT, number)
    val mass = format.format(android.icu.util.Measure(if (imperial) kg / 0.45359237 else kg,
                                                      if (imperial) android.icu.util.MeasureUnit.POUND else android.icu.util.MeasureUnit.KILOGRAM))
    return StudioText.t("Best set: %@ × %lld", mass, reps)
}
