package com.noop.notif

import com.noop.notif.NotificationOpen.opensVoice
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat
import com.noop.R
import com.noop.ui.InactivityPrefs
import com.noop.ui.appLaunchIntent

/**
 * Posts the phone reminder when the detector finds an eligible sedentary stretch.
 * The channel settings independently control wrist alerts.
 */
object InactivityNotifier {
    internal const val CHANNEL_ID = "noop_inactivity"
    private const val NOTIF_ID = 4203   // 4201 = ongoing connection, 4202 = illness watch

    fun onNudged(context: Context, minutes: Int) {
        if (!InactivityPrefs.enabled(context)) return
        val body = if (minutes > 0) context.getString(R.string.notif_inactivity_body_minutes, minutes)
                   else context.getString(R.string.notif_inactivity_body)
        // On the messages page first, as the iPhone's `AlertInbox` does: a denied notification hides the banner,
        // never the entry. Information only, so it never counts against the day's notifications.
        runCatching {
            com.noop.ui.UpdateStore.from(context).postMessage("inactivity", title = context.getString(R.string.inactivity_title),
                                                            body = body)
        }
        // One voice among the others (decision 3, `ConversationGate`), asked off the caller's thread since the ledger
        // reads the store. Defensive: never let a notify() throw (revoked POST_NOTIFICATIONS, OEM quirk) crash it.
        kotlin.concurrent.thread(name = "noop-inactivity-voice") { runCatching {
            val answer = ConversationGate.voice("inactivity", "inactivity-nudge.${System.currentTimeMillis() / 60_000}")
            if (!answer.speak) return@runCatching
            ensureChannel(context)
            val openApp = PendingIntent.getActivity(
                context, 5,
                appLaunchIntent(context).opensVoice("inactivity"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(context.getString(R.string.inactivity_title))
                .setContentText(body)
                .setContentIntent(openApp)
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .stage(answer)
                .build()
            WristNotifications.nudge(context, NOTIF_ID, n)
        } }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        runCatching {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            // Set every time, so a channel made in English earlier takes the wearer's language.
            mgr.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, context.getString(R.string.notif_inactivity_channel_name),
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = context.getString(R.string.notif_inactivity_channel_desc)
                },
            )
        }
    }
}
