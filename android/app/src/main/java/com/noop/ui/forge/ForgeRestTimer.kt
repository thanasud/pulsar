package com.noop.ui.forge

import com.noop.notif.WristAlertPolicy
import android.content.Context
import android.media.RingtoneManager
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import com.noop.NoopApplication
import com.noop.R
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.delay
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.compose.ui.platform.LocalLifecycleOwner

/**
 * Fork (DX23876), Android parity plan 2.3: the running rest after a completed set, as iOS's native logger draws it
 * (`LiftSessionView.restBand`): an amber "Rest period" band under the set that ended, the time left, −15 s, +15 s and
 * Skip. Phone feedback stays at zero. The optional early reminder uses the rest notification channel.
 */
internal object RestTimerPrefs {
    const val SOUND = "training.timerSound"
    const val HAPTICS = "training.timerHaptics"
    const val KEEP_SCREEN_ON = "workoutKeepScreenOn"
    const val EARLY = "training.restNotifyEarly"
    const val FEEDBACK = "training.timerFeedback"
    const val STRAP_DOUBLE_TAP = "training.strapDoubleTapLogsSet"
    fun feedback(c: Context) = NoopPrefs.of(c).getBoolean(FEEDBACK, true)
    fun strapDoubleTap(c: Context) = NoopPrefs.of(c).getBoolean(STRAP_DOUBLE_TAP, true)
    fun sound(c: Context) = NoopPrefs.of(c).getBoolean(SOUND, true)
    fun haptics(c: Context) = NoopPrefs.of(c).getBoolean(HAPTICS, true)
    fun keepScreenOn(c: Context) = NoopPrefs.of(c).getBoolean(KEEP_SCREEN_ON, false)
    fun early(c: Context) = NoopPrefs.of(c).getBoolean(EARLY, true)
}

/**
 * How the wearer wants the rest timer (`RestTimerRules` in the core, set under Settings › Training › Rest timer). Kept
 * in memory: the end of a rest is drawn and heard on the main thread, which never waits for the core.
 */
internal object RestRules {
    const val KEY = "training.restRules"
    @Volatile var countsPastZero = false
        private set
    /** `standard` is the phone's own notification sound; `soft` and `bell` are the app's. */
    @Volatile var sound = "standard"
        private set
    /** False in a process only an alarm started: nobody read the settings yet. */
    @Volatile var known = false
        private set

    fun take(raw: String?) {
        val o = raw?.let { runCatching { org.json.JSONObject(it) }.getOrNull() }
        countsPastZero = o?.optBoolean("countPastZero") == true
        sound = o?.optString("sound")?.takeIf { it == "soft" || it == "bell" } ?: "standard"
        known = true
    }

    /** Reads what the core holds; blocking. */
    fun load(context: Context) {
        com.noop.core.CorePrefs.readOrNull(context)?.let { take(it.optString(KEY).ifEmpty { null }) }
    }

    /** The chosen sound's file in the app, null for the phone's own. */
    fun uri(context: Context, sound: String = this.sound): android.net.Uri? = when (sound) {
        "soft" -> R.raw.rest_soft
        "bell" -> R.raw.rest_bell
        else -> null
    }?.let { android.net.Uri.parse("android.resource://${context.packageName}/$it") }
}

/** The rest in progress: which set it follows, when it started and ends (epoch ms), and the time left while paused. */
internal data class RunningRest(val setId: String, val endsAtMs: Long, val startedAtMs: Long = System.currentTimeMillis(),
                                val pausedLeftMs: Long? = null) {
    companion object {
        /** Keeps a running rest across an activity recreation (rotation, dark mode, language). */
        val Saver: androidx.compose.runtime.saveable.Saver<RunningRest?, Any> = androidx.compose.runtime.saveable.Saver(
            save = { r -> r?.let(::toSaved) },
            restore = { saved -> fromSaved(saved as? List<*>) },
        )

        internal fun fromSaved(saved: List<*>?): RunningRest? {
            if (saved == null || saved.size != 4) return null
            val setId = saved[0] as? String ?: return null
            val ends = saved[1] as? Long ?: return null
            val started = saved[2] as? Long ?: return null
            val paused = (saved[3] as? Long)?.takeIf { it >= 0 }
            return RunningRest(setId, ends, started, paused)
        }

        internal fun toSaved(rest: RunningRest): List<Any> =
            arrayListOf(rest.setId, rest.endsAtMs, rest.startedAtMs, rest.pausedLeftMs ?: -1L)
    }
}

/**
 * Whether a rest band leaving the screen withdraws its alarm: not when the activity is only being recreated for a
 * configuration change (the saved rest comes straight back and schedules it again), nor for a rest that ran out
 * (its alarm fires now); otherwise a rest skipped, changed or left early does.
 */
internal fun restDisposeCancels(changingConfigurations: Boolean, paused: Boolean, nowMs: Long, endsAtMs: Long): Boolean =
    !changingConfigurations && (paused || nowMs < endsAtMs)

private tailrec fun Context.activity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.activity()
    else -> null
}

/**
 * The running rest, pinned above the bottom edge so it never scrolls away while logging (iOS `WorkoutRestDock`):
 * "Rest" over the time left, −15, +15, pause and Skip, and the share of the rest gone as a bar.
 */
@Composable
internal fun RestDock(rest: RunningRest, onChange: (RunningRest?) -> Unit,
                      modifier: Modifier = Modifier,
                      cue: com.noop.core.CoreGymCoach.Cue = com.noop.core.CoreGymCoach.Cue.NONE) {
    val context = LocalContext.current
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val alertAt = remember(rest) { RestNotification.alertTime(rest.endsAtMs, RestTimerPrefs.early(context)) }
    val paused = rest.pausedLeftMs != null
    DisposableEffect(rest) {
        if (!paused) RestNotification.schedule(context, rest.endsAtMs, alertAt)
        onDispose {
            val recreating = context.activity()?.isChangingConfigurations == true
            if (restDisposeCancels(recreating, paused, System.currentTimeMillis(), rest.endsAtMs)) RestNotification.cancel(context)
        }
    }
    LaunchedEffect(rest) {
        var alerted = false
        // A rest that comes back past its end (a rotation) was already heard.
        var ended = System.currentTimeMillis() - rest.endsAtMs > 1_500
        while (!paused) {
            now = System.currentTimeMillis()
            val left = rest.endsAtMs - now
            // AlarmManager may be inexact. The live countdown and receiver share one delivery.
            if (!alerted && now >= alertAt) {
                alerted = true
                RestNotification.deliver(context, rest.endsAtMs)
            }
            if (left <= 0) {
                if (!ended) { ended = true; timerEnded(context) }
                // Counting on past zero shows how much longer than planned the rest is; Skip or the next set ends it.
                if (!RestRules.countsPastZero) { onChange(null); break }
            }
            delay(250)
        }
    }
    val leftMs = rest.pausedLeftMs ?: (rest.endsAtMs - now)
    val over = RestRules.countsPastZero && !paused && leftMs < 0
    val totalMs = (rest.endsAtMs - rest.startedAtMs).coerceAtLeast(1)
    val accent = Forge.colors.accent
    Column(modifier.fillMaxWidth().padding(horizontal = ForgeMetrics.screenPadding).padding(bottom = ForgeMetrics.space2)
               .background(Forge.colors.surfaceTop, RoundedCornerShape(20.dp))
               .border(1.dp, Forge.colors.border, RoundedCornerShape(20.dp))
               .padding(16.dp),
           verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Column(Modifier.weight(1f)) {
                // "Ready" once the gym coach's cue says the heart rate is back most of the way (W2-1).
                GymRestCaption(cue, stringResource(R.string.forge_lg_rest))
                Text(if (over) "+" + clock(-leftMs / 1000) else clock((leftMs / 1000).coerceAtLeast(0)), color = Forge.colors.text,
                     style = Forge.type.title1.copy(fontSize = 30.sp, fontFeatureSettings = "tnum"),
                     modifier = Modifier.semantics { contentDescription = context.getString(R.string.forge_lg_rest_remaining) })
            }
            if (!over) Text("−15", style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = accent,
                 modifier = Modifier.clickable {
                     onChange(if (paused) rest.copy(pausedLeftMs = (rest.pausedLeftMs!! - 15_000).coerceAtLeast(0))
                              else rest.copy(endsAtMs = maxOf(System.currentTimeMillis(), rest.endsAtMs - 15_000)))
                 }.semantics { contentDescription = context.getString(R.string.forge_lg_minus15) })
            Text("+15", style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = accent,
                 modifier = Modifier.clickable {
                     onChange(if (paused) rest.copy(pausedLeftMs = rest.pausedLeftMs!! + 15_000, endsAtMs = rest.endsAtMs + 15_000)
                              else rest.copy(endsAtMs = maxOf(rest.endsAtMs, System.currentTimeMillis()) + 15_000))
                 }.semantics { contentDescription = context.getString(R.string.forge_lg_plus15) })
            if (!over) Icon(if (paused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                 stringResource(if (paused) R.string.forge_lg_resume else R.string.forge_lg_pause), tint = accent,
                 modifier = Modifier.size(22.dp).clickable {
                     val t = System.currentTimeMillis()
                     // Resuming keeps the rest's length: it ends the time left from now and started that length before.
                     onChange(if (paused) (t + rest.pausedLeftMs!!).let { end -> rest.copy(endsAtMs = end, startedAtMs = end - totalMs, pausedLeftMs = null) }
                              else rest.copy(pausedLeftMs = (rest.endsAtMs - t).coerceAtLeast(0)))
                 })
            Text(stringResource(R.string.forge_lg_skip), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = Forge.colors.onDark,
                 modifier = Modifier.background(accent, RoundedCornerShape(50)).clickable { onChange(null) }
                     .padding(horizontal = 14.dp, vertical = 7.dp))
        }
        LoggerBar((1f - leftMs.toFloat() / totalMs).coerceIn(0f, 1f), accent)
        GymRestLine(cue)
    }
}

/** Minutes and seconds left, as the rest clock shows them. */
private fun clock(seconds: Long): String = "%d:%02d".format(seconds / 60, seconds % 60)

/** iOS: while the workout is open a timer ends with the sound only, no banner; vibration as set. A timed set too. */
internal fun timerEnded(context: Context) {
    // In the background the notification carries the sound; the band only speaks while the logger is seen.
    if (!RestNotification.loggerOnScreen) return
    if (RestTimerPrefs.sound(context)) runCatching {
        RingtoneManager.getRingtone(context, RestRules.uri(context)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))?.play()
    }
    if (RestTimerPrefs.haptics(context)) runCatching {
        @Suppress("DEPRECATION")
        val v = context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 180, 120, 180), -1))
    }
}

/** A visible workout uses the channel directly. Background posts use the shared NOOP notification path. */
internal object RestNotification {
    /**
     * A channel's sound and vibration are fixed once it exists, so each combination of the two Training settings has
     * its own channel, and a change in Settings picks the matching one instead of re-creating a channel the system
     * keeps as it was first made. The two channels before this split carried whatever vibration they were created
     * with; they are deleted. A [tone] of the app's own has its channels beside them for the same reason.
     */
    internal fun channelId(sound: Boolean, haptics: Boolean, tone: String = "standard"): String =
        "training_rest_" + (if (sound) "sound" else "silent") + "_" + (if (haptics) "vibrate" else "still") +
            (if (sound && tone != "standard") "_$tone" else "")
    internal val TONES = listOf("soft", "bell")
    internal val LEGACY_CHANNEL_IDS = listOf("training_rest", "training_rest_silent")
    private const val NOTIFICATION_ID = 7310
    @Volatile var loggerOnScreen = false

    private const val PENDING_END = "pendingEnd"
    private const val DELIVERED_END = "deliveredEnd"
    /** Whether the pending end is a timed set's; a rest and a timed set never run at once. */
    private const val PENDING_TIMED_SET = "pendingTimedSet"
    /** The chosen sound, for an alarm that starts the app and cannot wait for the core. */
    private const val PENDING_TONE = "pendingTone"

    internal fun alertTime(endMs: Long, early: Boolean) = if (early) endMs - 5_000L else endMs

    // Keep transient alarm state separate from user preferences across process recreation.
    private fun state(context: Context) = context.getSharedPreferences("rest_timer_alarm", Context.MODE_PRIVATE)

    private fun pending(context: Context, endMs: Long) = PendingIntent.getBroadcast(context, NOTIFICATION_ID,
        Intent(context, RestEndReceiver::class.java).putExtra(PENDING_END, endMs),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun schedule(context: Context, endMs: Long, atMs: Long, timedSet: Boolean = false) {
        val state = state(context)
        if (state.getLong(DELIVERED_END, 0L) == endMs) return
        state.edit().putLong(PENDING_END, endMs).putBoolean(PENDING_TIMED_SET, timedSet)
            .putString(PENDING_TONE, RestRules.sound).apply()
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        runCatching {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, pending(context, endMs))
            } else {
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, pending(context, endMs))
            }
        }
    }

    fun cancel(context: Context) {
        state(context).edit().remove(PENDING_END).remove(PENDING_TIMED_SET).apply()
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pending(context, 0L))
    }

    /** The end of a timed set, on time and never early: the set is held until then (iOS `TrainingRestNotification`). */
    fun scheduleTimedSet(context: Context, endMs: Long) = schedule(context, endMs, endMs, timedSet = true)

    /** Withdraws a timed set's end and leaves a rest's alone. */
    fun cancelTimedSet(context: Context) {
        if (state(context).getBoolean(PENDING_TIMED_SET, false)) cancel(context)
    }

    /** Whether the notification of an end reaches the strap by itself, so the page need not buzz it too. */
    fun reachesStrap(context: Context) = !loggerOnScreen && RestTimerPrefs.feedback(context) &&
        NotificationManagerCompat.from(context).areNotificationsEnabled() &&
        WristAlertPolicy.enabled(context, context.packageName, activeChannel(context))

    /** Creates the channel for these settings (a no-op when it exists) and drops the pre-split ones; its id. */
    internal fun ensureChannel(context: Context, sound: Boolean, haptics: Boolean, tone: String = "standard",
                               name: () -> String = { context.getString(R.string.forge_rest_channel) }): String {
        val id = channelId(sound, haptics, tone)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            LEGACY_CHANNEL_IDS.forEach { legacy -> if (manager.getNotificationChannel(legacy) != null) manager.deleteNotificationChannel(legacy) }
            if (manager.getNotificationChannel(id) == null) {
                val c = NotificationChannel(id, name(), NotificationManager.IMPORTANCE_HIGH)
                if (!sound) c.setSound(null, null)
                else RestRules.uri(context, tone)?.let {
                    c.setSound(it, android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                }
                c.enableVibration(haptics)
                manager.createNotificationChannel(c)
            }
        }
        return id
    }

    fun receive(context: Context, intent: Intent) {
        deliver(context, intent.getLongExtra(PENDING_END, 0L))
    }

    // Both the receiver and the Compose countdown run on the main thread.
    private fun claim(context: Context, endMs: Long): Boolean {
        val state = state(context)
        if (endMs <= 0L || state.getLong(PENDING_END, 0L) != endMs) return false
        state.edit().remove(PENDING_END).putLong(DELIVERED_END, endMs).apply()
        return true
    }

    private fun tone(context: Context): String =
        if (RestRules.known) RestRules.sound else state(context).getString(PENDING_TONE, null) ?: RestRules.sound

    internal fun activeChannel(context: Context) =
        channelId(RestTimerPrefs.sound(context), RestTimerPrefs.haptics(context), tone(context))

    @SuppressLint("MissingPermission") // guarded by areNotificationsEnabled()
    fun deliver(context: Context, endMs: Long, playChannel: (String) -> Unit = { id ->
        (context.applicationContext as? NoopApplication)?.ble?.playChannelAlert(context.packageName, id)
    }) {
        val timedSet = state(context).getBoolean(PENDING_TIMED_SET, false)
        if (!claim(context, endMs)) return
        if (loggerOnScreen) {
            // The page counts a timed set down itself and says its end on the phone and on the strap.
            if (timedSet) return
            val id = activeChannel(context)
            if (WristAlertPolicy.enabled(context, context.packageName, id)) {
                playChannel(id)
            }
            return
        }
        if (!RestTimerPrefs.feedback(context) || !NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        val early = System.currentTimeMillis() < endMs
        val channel = ensureChannel(context, RestTimerPrefs.sound(context), RestTimerPrefs.haptics(context), RestRules.sound)
        val n = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_stat_heart)
            .setContentTitle(context.getString(if (timedSet) R.string.strength_timed_done_title
                else if (early) R.string.forge_rest_channel else R.string.forge_rest_done_title))
            .setContentText(context.getString(if (timedSet) R.string.strength_timed_done_body
                else if (early) R.string.forge_rest_ending else R.string.forge_rest_done_body))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(PendingIntent.getActivity(context, NOTIFICATION_ID, com.noop.ui.appLaunchIntent(context),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .setAutoCancel(true)
            .build()
        runCatching { com.noop.notif.WristNotifications.post(context, NOTIFICATION_ID, n) }
    }
}

class RestEndReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = RestNotification.receive(context, intent)
}

/** Marks the logger as seen while its page is resumed, so a rest ending then needs no notification. */
@Composable
internal fun TrackLoggerOnScreen() {
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> RestNotification.loggerOnScreen = true
                Lifecycle.Event.ON_PAUSE -> RestNotification.loggerOnScreen = false
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(observer)
        RestNotification.loggerOnScreen = owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        onDispose { owner.lifecycle.removeObserver(observer); RestNotification.loggerOnScreen = false }
    }
}

/** Keeps the display awake while the session page is open, when Settings › Training asks for it. */
@Composable
internal fun KeepScreenOnWhileLogging() {
    val context = LocalContext.current
    val view = LocalView.current
    DisposableEffect(Unit) {
        val on = RestTimerPrefs.keepScreenOn(context)
        if (on) view.keepScreenOn = true
        onDispose { if (on) view.keepScreenOn = false }
    }
}
