package com.noop.notif

import com.noop.notif.NotificationOpen.opensVoice
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.noop.R
import com.noop.core.CoreRead
import com.noop.core.CoreTrainingGuidance
import com.noop.core.TrainingGuidancePrefs
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import com.noop.ui.appLaunchIntent
import com.noop.ui.forge.dismissedTrainingWorkouts
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Calendar

/**
 * The morning advice as one notification (Training Load plan, phase 2, Q16 and Q25), as the iPhone's
 * `MorningAdviceNotifier`: only when switched on, once a day, as soon as last night is scored, and never while the
 * coach's morning brief is on, which opens with the same advice. Default off. The advice itself is the core's.
 */
object MorningAdviceNotifier {
    internal const val CHANNEL = "noop_morning_advice"
    private const val ID = 4221

    internal fun enabled(context: Context) =
        NoopPrefs.of(context).getBoolean(TrainingGuidancePrefs.MORNING_ADVICE, false) &&
            !com.noop.ui.CoachBriefSettings.from(context).enabled

    suspend fun postIfDue(context: Context) = withContext(Dispatchers.IO) {
        runCatching {
            val prefs = NoopPrefs.of(context)
            if (!enabled(context)) return@runCatching
            val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
            if (hour < 5 || hour >= 12) return@runCatching
            // Already posted today: nothing to read.
            if (prefs.getString(TrainingGuidancePrefs.MORNING_ADVICE_DAY, null) == java.time.LocalDate.now().toString()) {
                return@runCatching
            }
            CoreRead.open(context)
            val profile = ProfileStore.from(context)
            val g = CoreTrainingGuidance.read(context, profile.hrMax.toDouble(), profile.sex, dismissedTrainingWorkouts(context))
                ?: return@runCatching
            if (g.advice.state != "ready" || prefs.getString(TrainingGuidancePrefs.MORNING_ADVICE_DAY, null) == g.today) {
                return@runCatching
            }
            // The day's one training budget and the night decide (`TrainingNotificationPolicy` in the core). Only a
            // sent advice or one the budget or the mode ruled out is done for the day; one the sleep window, the
            // wind-down or the quiet hours held back is asked again on the next pass (`Decision.settles`).
            val id = "morningAdvice-${g.today}"
            // One voice outside the app each morning, none once the app spoke inside, and none while a morning voice
            // before it is on (`ConversationGate`, decision 3).
            if (!ConversationGate.holdsTheMorning(context, "morningAdvice") ||
                !ConversationGate.voice("morningAdvice", id, mode = "peek").speak) {
                prefs.edit().putString(TrainingGuidancePrefs.MORNING_ADVICE_DAY, g.today).apply()
                return@runCatching
            }
            val decision = com.noop.core.CoreRhythm.decide(context, "morningAdvice", id)
            if (decision != null && !decision.settles) return@runCatching
            prefs.edit().putString(TrainingGuidancePrefs.MORNING_ADVICE_DAY, g.today).apply()
            if (decision != null && !decision.sends) return@runCatching
            val answer = ConversationGate.voice("morningAdvice", id)
            if (!answer.speak) return@runCatching
            post(context, g.advice, id, answer)
        }
    }

    @SuppressLint("MissingPermission") // guarded by areNotificationsEnabled() + runCatching
    private fun post(context: Context, a: CoreTrainingGuidance.Advice, id: String, answer: ConversationGate.Answer) {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        ensureChannel(context)
        // The core's sentences where it gave them (the same as iOS and the Today card), the old resources otherwise.
        val stance = a.headline.ifEmpty { null } ?: context.getString(when (a.stance) {
            "push" -> R.string.forge_tg_push
            "easy" -> R.string.forge_tg_easy
            "rest" -> R.string.forge_tg_rest
            else -> R.string.forge_tg_steady
        })
        val body = a.reasonText.ifEmpty { null } ?: context.getString(when (a.reason) {
            "illness" -> R.string.forge_tg_reason_illness
            "strainedRecovery" -> R.string.forge_tg_reason_strained
            "lowCharge" -> R.string.forge_tg_reason_low_charge
            "strengthWellAbove" -> R.string.forge_tg_reason_strength_high
            "cardioWellAbove" -> R.string.forge_tg_reason_cardio_high
            "bothWellAbove" -> R.string.forge_tg_reason_both_high
            "planned" -> R.string.forge_tg_reason_planned
            "plannedShorter" -> R.string.forge_tg_reason_planned_shorter
            "behindGoal" -> R.string.forge_tg_reason_behind
            "noNight" -> R.string.forge_tg_reason_no_night
            else -> R.string.forge_tg_reason_steady
        })
        val open = PendingIntent.getActivity(context, 5, TrainingNotificationOpen.intent(context, id).opensVoice("morningAdvice"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_heart)
            .setContentTitle(stance).setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(open).setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS).stage(answer)
            .build()
        WristNotifications.post(context, CHANNEL, ID, n)
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        runCatching {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (mgr.getNotificationChannel(CHANNEL) != null) return
            mgr.createNotificationChannel(NotificationChannel(CHANNEL, context.getString(R.string.forge_tg_morning_title),
                ConversationGate.importance("morningAdvice")))
        }
    }
}
