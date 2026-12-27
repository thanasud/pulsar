package com.noop.notif

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.noop.R
import com.noop.core.CoreTrainingReminders
import com.noop.ui.AppLanguagePrefs
import com.noop.ui.ProfileStore
import com.noop.ui.appLaunchIntent
import com.noop.ui.forge.dismissedTrainingWorkouts
import kotlinx.coroutines.flow.first
import java.util.concurrent.TimeUnit

/** Local delayed sRPE prompt. Revalidation at delivery protects edits, deletions and preference changes. */
class SessionRatingReminderWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val id = inputData.getString(KEY) ?: return Result.success()
        if (CoreTrainingReminders.prompt(applicationContext) == "off") return Result.success()
        val candidates = read(applicationContext, forDelivery = true)
            ?: return if (runAttemptCount < 3) Result.retry() else Result.failure()
        val candidate = candidates.firstOrNull { it.id == id }
        if (candidate == null) {
            // A backwards clock change can wake a previously scheduled request before its new due time.
            val future = read(applicationContext, forDelivery = false)
            return if (future?.any { it.id == id } == true) Result.retry() else Result.success()
        }
        // A voice of the ledger (decision 3): the dial, a pause and its switch, and the session's moment, so a session
        // the app already asked about inside is not asked about again here. A rated session is no candidate at all.
        val answer = ConversationGate.voice("workout-rating", entryId(candidate.startTs),
                                            momentKey = candidate.startTs.toString())
        if (!answer.speak) return Result.success()
        post(applicationContext, candidate, answer)
        return Result.success()
    }

    companion object {
        private const val TAG = "noop.sessionRatingReminders"
        private const val KEY = "candidateId"
        internal const val CHANNEL = "noop_session_rating"
        internal const val ACTION_RATE = "com.noop.sessionRating.RATE"
        internal const val ACTION_DISMISS = "com.noop.sessionRating.DISMISS"
        internal const val EXTRA_SESSION = "sessionId"
        internal const val EXTRA_START = "startTs"
        internal const val EXTRA_RPE = "rpe"
        internal const val EXTRA_NOTIFICATION = "notificationId"

        /** The ledger id of one session's rating notification, the iPhone's `NotificationVoice.ratingEntryID`. */
        internal fun entryId(startTs: Long) = "workout-rating.$startTs"

        /** Android shows three buttons: the easy, hard and very hard groups; a tap opens the exact rating. */
        private val compact = listOf("easy", "hard", "very-hard")

        private fun label(context: Context, answer: ConversationGate.RatingAnswer): String =
            context.getString(when (answer.key) {
                "easy" -> R.string.c_rating_easy
                "moderate" -> R.string.c_rating_moderate
                "hard" -> R.string.c_rating_hard
                "very-hard" -> R.string.c_rating_very_hard
                else -> R.string.c_rating_max
            }, answer.rpe)

        private suspend fun read(context: Context, forDelivery: Boolean): List<CoreTrainingReminders.Candidate>? =
            CoreTrainingReminders.read(context, ProfileStore.from(context).hrMax.toDouble(),
                dismissedTrainingWorkouts(context), forDelivery)

        /** Called after a Training refresh or rating edit. KEEP never moves an existing deadline. */
        suspend fun synchronize(context: Context) {
            try { reconcile(context) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) {
                android.util.Log.w("SessionRatingReminder", "Local scheduling failed: ${error.javaClass.simpleName}")
            }
        }

        private suspend fun reconcile(context: Context) {
            val candidates = read(context, forDelivery = false) ?: return
            val manager = WorkManager.getInstance(context.applicationContext)
            val ids = candidates.map { it.id }.toSet()
            // Keep a due worker long enough to revalidate and post within Swift's delivery grace period.
            val due = read(context, forDelivery = true)?.map { it.id }?.toSet() ?: return
            manager.getWorkInfosByTagFlow(TAG).first().forEach { info ->
                val key = info.tags.firstOrNull { it.startsWith("session-rpe-reminder-") }
                if (key != null && key !in ids && key !in due && !info.state.isFinished) manager.cancelUniqueWork(key)
            }
            val now = System.currentTimeMillis() / 1000
            candidates.forEach { candidate ->
                val request = OneTimeWorkRequestBuilder<SessionRatingReminderWorker>()
                    .setInputData(workDataOf(KEY to candidate.id))
                    .setInitialDelay((candidate.fireTs - now).coerceAtLeast(0), TimeUnit.SECONDS)
                    .addTag(TAG).addTag(candidate.id).build()
                manager.enqueueUniqueWork(candidate.id, ExistingWorkPolicy.KEEP, request)
            }
        }

        @SuppressLint("MissingPermission") // permission revocation and disabled channels are checked at delivery
        private fun post(context: Context, candidate: CoreTrainingReminders.Candidate, answer: ConversationGate.Answer) {
            runCatching {
                val notifications = NotificationManagerCompat.from(context)
                if (!notifications.areNotificationsEnabled()) return
                val localized = AppLanguagePrefs.wrap(context)
                // One channel per stage (`ConversationGate.stageChannel`): a channel keeps its first importance.
                val channel = ConversationGate.stageChannel(context, CHANNEL,
                    localized.getString(R.string.forge_rating_reminder_channel), answer)
                val intent = appLaunchIntent(context).putExtra(SessionRatingNavigation.EXTRA, candidate.sessionId)
                // Distinct data keeps sessions apart without relying on a platform hash as identity.
                intent.data = android.net.Uri.Builder().scheme("noop").authority("session-rating")
                    .appendPath(candidate.sessionId).build()
                val pending = PendingIntent.getActivity(context, 0, intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                val builder = NotificationCompat.Builder(context, channel)
                    .setSmallIcon(R.drawable.ic_stat_heart)
                    .setContentTitle(localized.getString(R.string.forge_rating_reminder_title))
                    .setContentText(localized.getString(R.string.forge_rating_reminder_body, candidate.sport))
                    .setContentIntent(pending).setAutoCancel(true)
                    .setCategory(NotificationCompat.CATEGORY_REMINDER).stage(answer)
                // Grouped answers write the session's rating as the card does, without opening the app; a swipe away
                // reaches the ledger as put away.
                fun broadcast(code: Int, intent: android.content.Intent) = PendingIntent.getBroadcast(context,
                    (candidate.startTs % 100_000).toInt() * 8 + code, intent.setClass(context, SessionRatingActionReceiver::class.java)
                        .putExtra(EXTRA_SESSION, candidate.sessionId).putExtra(EXTRA_START, candidate.startTs)
                        .putExtra(EXTRA_NOTIFICATION, candidate.id),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                ConversationGate.ratingAnswers().filter { it.key in compact }.forEachIndexed { index, a ->
                    builder.addAction(0, label(localized, a),
                        broadcast(index + 1, android.content.Intent(ACTION_RATE).putExtra(EXTRA_RPE, a.rpe)))
                }
                builder.setDeleteIntent(broadcast(0, android.content.Intent(ACTION_DISMISS)))
                WristNotifications.post(context, candidate.id, 0, builder.build())
            }
        }
    }
}

/** The rating notification's buttons: a grouped answer becomes the session's rating, a swipe away is put away. */
class SessionRatingActionReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: android.content.Intent) {
        val pending = goAsync()
        Thread {
            try { handle(context.applicationContext, intent) }
            catch (e: Exception) { android.util.Log.w("SessionRatingReminder", "action failed: ${e.javaClass.simpleName}") }
            finally { pending.finish() }
        }.start()
    }

    private fun handle(context: Context, intent: android.content.Intent) {
        val start = intent.getLongExtra(SessionRatingReminderWorker.EXTRA_START, 0L)
        val entry = SessionRatingReminderWorker.entryId(start)
        if (intent.action == SessionRatingReminderWorker.ACTION_DISMISS) {
            ConversationGate.mark(entry, "putAway")
            return
        }
        val session = intent.getStringExtra(SessionRatingReminderWorker.EXTRA_SESSION) ?: return
        val rpe = intent.getIntExtra(SessionRatingReminderWorker.EXTRA_RPE, 0).takeIf { it in 1..10 } ?: return
        com.noop.core.CoreRead.open(context)
        val dismissed = kotlinx.coroutines.runBlocking { dismissedTrainingWorkouts(context) }
        if (com.noop.core.CoreTrainingSession.rate(session, rpe.toDouble(), remove = false, dismissed = dismissed)) {
            ConversationGate.mark(entry, "answered", rpe.toString())
            // Posted under the candidate's id as its tag (`WristNotifications.post`).
            NotificationManagerCompat.from(context).cancel(intent.getStringExtra(SessionRatingReminderWorker.EXTRA_NOTIFICATION), 0)
        }
    }
}

/** An activity intent opens the specific session after the ordinary terms and onboarding gates. */
object SessionRatingNavigation {
    const val EXTRA = "noop.sessionRatingId"
    val sessionId = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    fun accept(intent: android.content.Intent?) {
        intent?.getStringExtra(EXTRA)?.takeIf { it.isNotBlank() && it.length <= 1024 }?.let {
            sessionId.value = it
            intent.removeExtra(EXTRA)
        }
    }
}
