package com.noop.notif

import com.noop.notif.NotificationOpen.opensVoice
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.noop.R
import com.noop.core.CoreActivity
import com.noop.ui.NoopPrefs
import com.noop.ui.appLaunchIntent
import com.noop.ui.forge.ActivitySuggestionState
import com.noop.ui.forge.fill
import com.noop.ui.forge.whenLine
import org.json.JSONObject

/**
 * The lock-screen side of activity detection on Android, with the same rules as iOS (`ActivitySuggestionNotifier`):
 * one notification per suggestion, held through the wind-down and the night (`TrainingNotificationPolicy` in the core,
 * phase 3) and let through by the conversation ledger (decision 3, `ConversationGate`): the dial, the voice's switch
 * and its rest after three put away take the place of the day count and the week's pause this notifier kept by
 * itself. Its buttons answer through the shared core, as the Today prompt does.
 */
object ActivitySuggestionNotifier {
    internal const val CHANNEL_ID = "noop_activity_detection"
    private const val STATE_KEY = "noop.activityDetection.notifyState"
    internal const val ACTION_DISMISS = "com.noop.activity.DISMISS"
    internal const val ACTION_SAVE = "com.noop.activity.SAVE"
    internal const val ACTION_NOT_TRAINING = "com.noop.activity.NOT_TRAINING"
    internal const val EXTRA_ID = "suggestionId"

    internal fun on(context: Context) = CoreActivity.enabled(context) &&
        NoopPrefs.of(context).getBoolean(CoreActivity.KEY_NOTIFY, true)

    private fun notificationId(id: String) = 7400 + (id.hashCode() and 0x7FFF)

    /** The ledger id of a suggestion's notification, as on the iPhone. */
    internal fun entryId(id: String) = "activity.$id"

    @Synchronized
    fun update(context: Context, result: CoreActivity.Result) {
        val next = result.toAsk.firstOrNull() ?: return
        if (!on(context)) return
        val now = System.currentTimeMillis() / 1000
        val prefs = NoopPrefs.of(context)
        val state = runCatching { JSONObject(prefs.getString(STATE_KEY, "{}")!!) }.getOrDefault(JSONObject())
        val notified = state.optJSONObject("notified") ?: JSONObject()
        notified.keys().asSequence().toList().forEach { if (notified.getLong(it) < now - 30 * 86_400) notified.remove(it) }
        if (notified.has(next.id)) { followUpIfDue(context, result); return }
        // The wind-down and the night decide when (`TrainingNotificationPolicy`); a held one is asked again by the next
        // morning's update.
        val decision = com.noop.core.CoreRhythm.decide(context, "activitySuggestion", next.id, now, record = false)
        if (decision != null && !decision.sends) return
        notified.put(next.id, now)
        prefs.edit().putString(STATE_KEY, state.put("notified", notified).toString()).apply()
        // The ledger decides whether: the dial, the voice's switch and a topic resting after three put away.
        val answer = ConversationGate.voice("activity-suggestion", entryId(next.id))
        if (!answer.speak) return
        com.noop.core.CoreRhythm.decide(context, "activitySuggestion", next.id, now, record = true)
        post(context, result, next, answer)
    }

    /**
     * "Stay on it" only: one second reminder for a suggestion notified earlier today and not opened since
     * (`TrainingNotificationPolicy.followUpCandidate` in the core), while it is still open.
     */
    private fun followUpIfDue(context: Context, result: CoreActivity.Result) {
        val (id, kind) = com.noop.core.CoreRhythm.followUpCandidate(context) ?: return
        if (kind != "activitySuggestion") return
        val item = result.toAsk.firstOrNull { it.id == id } ?: return
        val decision = com.noop.core.CoreRhythm.decide(context, "activitySuggestion", id, followUp = true) ?: return
        if (!decision.sends) return
        // The second time is a saying of its own for the ledger.
        val answer = ConversationGate.voice("activity-suggestion", entryId(id) + ".again")
        if (answer.speak) post(context, result, item, answer)
    }

    fun answered(context: Context, id: String) {
        runCatching { com.noop.core.CoreRhythm.opened(context, id) }
        ConversationGate.mark(entryId(id), "answered")
        val prefs = NoopPrefs.of(context)
        val state = runCatching { JSONObject(prefs.getString(STATE_KEY, "{}")!!) }.getOrDefault(JSONObject())
        state.optJSONObject("notified")?.remove(id)
        prefs.edit().putString(STATE_KEY, state.toString()).apply()
        WristNotifications.cancel(context, notificationId(id))
    }

    @SuppressLint("MissingPermission") // guarded by areNotificationsEnabled() + runCatching
    private fun post(context: Context, r: CoreActivity.Result, item: CoreActivity.Item, answer: ConversationGate.Answer) {
        runCatching {
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            val title = com.noop.ui.forge.titleOf(r, item)
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, r.label("section"), NotificationManager.IMPORTANCE_DEFAULT))
            }
            val id = notificationId(item.id)
            fun action(action: String, code: Int) = PendingIntent.getBroadcast(
                context, id * 4 + code,
                Intent(context, ActivitySuggestionActionReceiver::class.java).setAction(action).putExtra(EXTRA_ID, item.id),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val save = if (item.track == "walk") r.label("saveWalk")
                else fill(r.label("saveAs"), listOf(r.label("kind.${item.likelyKind}")), 0)
            val n = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(title)
                .setContentText(whenLine(r, item, withMinutes = true))
                .setContentIntent(PendingIntent.getActivity(context, id, TrainingNotificationOpen.intent(context, item.id).opensVoice("activity-suggestion"),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
                .addAction(0, save, action(ACTION_SAVE, 1))
                .addAction(0, r.label("notTraining"), action(ACTION_NOT_TRAINING, 2))
                // Swiped away: put away in the ledger, which rests the topic after three in a row.
                .setDeleteIntent(action(ACTION_DISMISS, 3))
                .setAutoCancel(true)
                .stage(answer)
                .build()
            WristNotifications.post(context, id, n)
        }
    }

    internal fun handle(context: Context, intent: Intent) {
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        if (intent.action == ACTION_DISMISS) {
            ConversationGate.mark(entryId(id), "putAway")
            return
        }
        ActivitySuggestionState.reload(context)
        val item = ActivitySuggestionState.result.value?.toAsk?.firstOrNull { it.id == id } ?: return
        when (intent.action) {
            ACTION_SAVE -> {
                val kind = item.likelyKind
                CoreActivity.answer(item, if (kind == "walk") "walk" else "sport", "notification",
                                    sport = CoreActivity.sportToken(kind))
            }
            ACTION_NOT_TRAINING -> CoreActivity.answer(item, "everyday", "notification")
        }
        answered(context, id)
        ActivitySuggestionState.reload(context)
    }
}

class ActivitySuggestionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Thread {
            try { ActivitySuggestionNotifier.handle(context.applicationContext, intent) }
            catch (e: Exception) { android.util.Log.w("ActivitySuggestion", "action failed: ${e.javaClass.simpleName}") }
            finally { pending.finish() }
        }.start()
    }
}
