package com.noop.notif

import com.noop.notif.NotificationOpen.opensVoice
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.noop.R
import com.noop.core.CoreJetLag
import com.noop.ui.appLaunchIntent

/**
 * Fork (DX23876), Forge wave 2: the one jet-lag notification, as the iPhone's `JetLagWatch`. When the phone's time zone
 * changes (the system's broadcast, which reaches the app even when it is closed), the core looks at the new offset; a
 * move of two hours or more is a trip, and while no screen of the app is in front the core decides whether the one
 * notification for it may go out (the dial, a pause, the sleep notices' switch; never twice, never after Today's card
 * spoke). In front, Today's card says it instead. Analysis migration required: no.
 */
object JetLagNotifier {
    private const val CHANNEL_ID = "noop_jetlag"
    private const val NOTICE_ID = 4310

    /** One look at the zone. Blocking; call off the main thread. */
    fun check(context: Context) {
        val app = context.applicationContext
        val observed = runCatching { CoreJetLag.observe(app, background = !appIsActive()) }.getOrNull() ?: return
        if (observed.detected != null && observed.notify) post(app)
    }

    private fun appIsActive(): Boolean {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        return info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    @SuppressLint("MissingPermission") // guarded by areNotificationsEnabled() + runCatching
    private fun post(context: Context) {
        runCatching {
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            // The stage's loudness (the core asked the ledger already; this reads only the profile).
            val stage = ConversationGate.voice("sleep-notices", "jetLag.profile", mode = "profile", priority = 1)
            // One channel per stage (`ConversationGate.stageChannel`): a channel keeps its first importance.
            val channel = ConversationGate.stageChannel(context, CHANNEL_ID, context.getString(R.string.w2_jetlag_channel),
                stage)
            val shift = shiftWords(context) ?: return
            val body = context.getString(R.string.w2_jetlag_notification_body, shift)
            val open = PendingIntent.getActivity(context, NOTICE_ID, appLaunchIntent(context).opensVoice("sleep-notices"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val n = NotificationCompat.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(context.getString(R.string.w2_jetlag_notification_title))
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setContentIntent(open)
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
                .stage(stage)
                .build()
            WristNotifications.post(context, NOTICE_ID, n)
        }.onFailure { android.util.Log.w("JetLag", "post failed: ${it.javaClass.simpleName}") }
    }

    /** "3 hours ahead", the trip's shift as the core reckons it, worded as the card words it (`jetLagShift`). */
    private fun shiftWords(context: Context): String? {
        val page = runCatching { CoreJetLag.page(context) }.getOrNull() ?: return null
        if (page.trip == null) return null
        val minutes = page.shiftMinutes
        val hours = kotlin.math.abs(minutes) / 60
        val rest = kotlin.math.abs(minutes) % 60
        val r = context.resources
        return when {
            minutes >= 0 && rest == 0 -> r.getQuantityString(R.plurals.w2_jetlag_hours_ahead, hours, hours)
            minutes >= 0 -> context.getString(R.string.w2_jetlag_hm_ahead, hours, rest)
            rest == 0 -> r.getQuantityString(R.plurals.w2_jetlag_hours_behind, hours, hours)
            else -> context.getString(R.string.w2_jetlag_hm_behind, hours, rest)
        }
    }
}

/** The system's time zone change: one look at the new zone (see [JetLagNotifier]). */
class JetLagZoneReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_TIMEZONE_CHANGED) return
        val pending = goAsync()
        Thread {
            try { JetLagNotifier.check(context.applicationContext) }
            catch (e: Exception) { android.util.Log.w("JetLag", "check failed: ${e.javaClass.simpleName}") }
            finally { pending.finish() }
        }.start()
    }
}
