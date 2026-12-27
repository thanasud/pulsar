package com.noop.ui.forge.studio

import com.noop.notif.NotificationOpen.opensVoice
import com.noop.notif.stage
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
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
import com.noop.analytics.ClockFormat
import com.noop.core.CoreStudio
import com.noop.core.CoreStudio.int
import com.noop.core.CoreStudio.objects
import com.noop.core.CoreStudio.str
import com.noop.core.StudioText
import com.noop.ui.ClockPrefs
import com.noop.ui.NoopPrefs
import com.noop.ui.appLaunchIntent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.concurrent.TimeUnit

/**
 * Fork (DX23876), Training Studio on Android: iOS `StudioReminderScheduler`. Notes before planned Studio sessions
 * (round-2 plan A.7). Which notes the coming days hold is the core's (`StudioReminders.plan`, op
 * `studio.session.reminderNotes`); this file words them with the iPhone's catalogue keys and delivers them through
 * WorkManager, as the journal reminder does. Off by default like every notification in the project, a device setting
 * rather than part of the backup, and on only while notifications are allowed. The next seven days are planned again
 * on launch, after every change to the plan (`replanIfChanged`) and from the reminder sheet, so a moved, answered or
 * removed session never keeps a stale note. Analysis migration required: no.
 */
object StudioReminderScheduler {
    const val KEY = "studio.reminders"
    /** Every note's work carries this tag, so a new plan of the days replaces all of them. */
    private const val TAG = "studio-remind"

    fun isOn(context: Context): Boolean = NoopPrefs.of(context).getBoolean(KEY, false)

    /**
     * Turns the notes on or off. On stays off when notifications are not allowed for NOOP (the sheet asks for the
     * Android 13 permission first). Plans the notes again either way.
     */
    suspend fun set(context: Context, on: Boolean): Boolean {
        val allowed = !on || NotificationManagerCompat.from(context).areNotificationsEnabled()
        NoopPrefs.of(context).edit().putBoolean(KEY, on && allowed).apply()
        replan(context)
        return allowed
    }

    /** After a plan change the core flagged (`studio.remindersChanged`), the notes are planned again. */
    suspend fun replanIfChanged(context: Context) {
        if (withContext(Dispatchers.IO) { CoreStudio.remindersChanged(context) }) replan(context)
    }

    /** Plans the coming days' notes from the store; removes them all while the switch is off. */
    suspend fun replan(context: Context, now: ZonedDateTime = ZonedDateTime.now(ZoneId.systemDefault())) =
        withContext(Dispatchers.IO) {
            val manager = runCatching { WorkManager.getInstance(context.applicationContext) }.getOrNull() ?: return@withContext
            manager.cancelAllWorkByTag(TAG)
            if (!isOn(context)) return@withContext
            val answer = CoreStudio.call(context, "studio.session.reminderNotes",
                                         JSONObject().put("nowMinute", now.hour * 60 + now.minute)) ?: return@withContext
            for (note in answer.optJSONArray("notes").objects()) {
                val day = runCatching { LocalDate.parse(note.optString("day")) }.getOrNull() ?: continue
                val minute = note.optInt("minute")
                val fire = day.atTime(minute / 60, minute % 60).atZone(now.zone)
                val delay = fire.toInstant().toEpochMilli() - now.toInstant().toEpochMilli()
                if (delay <= 0) continue
                val id = note.optString("id")
                manager.enqueueUniqueWork(id, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<StudioReminderWorker>()
                    .setInitialDelay(delay, TimeUnit.MILLISECONDS).addTag(TAG)
                    .setInputData(workDataOf(StudioReminderWorker.ID to id, StudioReminderWorker.TITLE to title(context, note),
                                             StudioReminderWorker.BODY to body(note)))
                    .build())
            }
        }

    /** "Today at 18:00: Easy run". */
    fun title(context: Context, note: JSONObject): String =
        StudioText.t("Today at %@: %@", clock(context, note.optInt("sessionMinute")), note.optString("sessionTitle"))

    /** "45 min, at the gym. If today does not suit, you can move it in the plan." */
    fun body(note: JSONObject): String {
        val length = note.int("minutes")?.let { StudioText.t("%lld min", it) } ?: note.optString("sessionTitle")
        val place = note.str("place")
            ?: return StudioText.t("%@. If today does not suit, you can move it in the plan.", length)
        return StudioText.t("%@, %@. If today does not suit, you can move it in the plan.", length, place)
    }

    /** A minute of the day as the device writes times ("18:00", "6:00 PM"). */
    fun clock(context: Context, minute: Int): String =
        LocalTime.of((minute / 60).coerceIn(0, 23), minute % 60)
            .format(DateTimeFormatter.ofPattern(ClockFormat.hourMinutePattern(ClockPrefs.uses24Hour(context))))
}

/** Posts one note, as worded when it was planned; the switch is read again at delivery. */
class StudioReminderWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        if (StudioReminderScheduler.isOn(applicationContext)) post()
        return Result.success()
    }

    @SuppressLint("MissingPermission") // permission revocation and disabled channels are checked at delivery
    private fun post() {
        val context = applicationContext
        runCatching {
            val notifications = NotificationManagerCompat.from(context)
            if (!notifications.areNotificationsEnabled()) return
            // The dial, a pause and the planned sessions' own switch (decision 3, `ConversationGate`), asked when it
            // fires.
            val answer = com.noop.notif.ConversationGate.voice("training-plan", "plan.${inputData.getString(ID) ?: "studio"}")
            if (!answer.speak) return
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, StudioText.t("Reminders"), NotificationManager.IMPORTANCE_DEFAULT))
            val pending = PendingIntent.getActivity(context, REQUEST, appLaunchIntent(context).opensVoice("training-plan"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val body = inputData.getString(BODY).orEmpty()
            com.noop.notif.WristNotifications.post(context, inputData.getString(ID) ?: "studio-remind", 0, NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(inputData.getString(TITLE).orEmpty())
                .setContentText(body).setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setContentIntent(pending).setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_REMINDER)
                .stage(answer).build())
        }
    }

    companion object {
        const val ID = "id"
        const val TITLE = "title"
        const val BODY = "body"
        internal const val CHANNEL = "noop_studio_reminders"
        private const val REQUEST = 4320
    }
}
