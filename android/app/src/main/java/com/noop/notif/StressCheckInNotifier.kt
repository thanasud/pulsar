package com.noop.notif

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.noop.R
import com.noop.ui.BiofeedbackPrefs
import com.noop.ui.appLaunchIntent
import kotlinx.coroutines.flow.MutableStateFlow

/** Optional phone notification for the breathing prompt. The channel settings control wrist alerts. */
internal object StressCheckInNotifier {
    const val CHANNEL_ID = "noop_stress_check_in"
    private const val ID = 4251
    private const val OPEN_BREATHE = "noop.openStressCheckIn"
    val openBreathe = MutableStateFlow(false)

    fun accept(intent: Intent?) {
        if (intent?.getBooleanExtra(OPEN_BREATHE, false) == true) {
            intent.removeExtra(OPEN_BREATHE)
            openBreathe.value = true
        }
    }

    fun post(context: Context) {
        if (!BiofeedbackPrefs.automaticCheckIns(context)) return
        // One voice among the others (decision 3, `ConversationGate`), asked off the caller's thread.
        kotlin.concurrent.thread(name = "noop-stress-voice") { runCatching { postVoiced(context) } }
    }

    private fun postVoiced(context: Context) {
        val answer = ConversationGate.voice("stress-checkin", "stress.${System.currentTimeMillis() / 1000}")
        if (!answer.speak) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val title = context.getString(R.string.notif_stress_check_ins)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, title, NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(
            context, ID, appLaunchIntent(context).putExtra(OPEN_BREATHE, true),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_heart)
            .setContentTitle(title)
            .setContentText(context.getString(R.string.l10n_breathe_screen_your_hrv_dipped_while_you_were_231d3c7a))
            .setContentIntent(open)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .stage(answer)
            .build()
        WristNotifications.nudge(context, ID, notification)
    }

    fun cancel(context: Context) {
        WristNotifications.cancel(context, ID)
    }
}
