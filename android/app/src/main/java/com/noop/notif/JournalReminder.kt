package com.noop.notif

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
import com.noop.R
import com.noop.data.WhoopRepository
import com.noop.ui.AppLanguagePrefs
import com.noop.ui.JOURNAL_DEVICE_ID
import com.noop.ui.NoopPrefs
import com.noop.ui.appLaunchIntent
import com.noop.ui.journalDayKey
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException

/**
 * The evening journal reminder, as iOS `JournalReminder`: one notification a day at the chosen time (21:00), quiet on
 * a day the wearer already made an entry on. Off by default. It fires once and arms the next. Analysis migration required: no.
 */
object JournalReminder {
    internal const val ENABLED = "journal.reminder.enabled"
    private const val MINUTES = "journal.reminder.minutes"
    /** The calendar day the last entry was made on, and a day answered before it came. */
    private const val SAVED_ON = "journal.reminder.savedOn"
    private const val AHEAD_DAY = "journal.reminder.aheadDay"
    internal const val ID = "journal-daily"

    fun enabled(c: Context) = NoopPrefs.of(c).getBoolean(ENABLED, false)
    fun minutes(c: Context) = NoopPrefs.of(c).getInt(MINUTES, 21 * 60).coerceIn(0, 24 * 60 - 1)

    fun setMinutes(c: Context, minutes: Int) {
        NoopPrefs.of(c).edit().putInt(MINUTES, minutes.coerceIn(0, 24 * 60 - 1)).apply()
        refresh(c)
    }

    /** An answer was saved for [day]; today's and one made ahead count for tonight, a late one for an earlier day does not. */
    fun noteLogged(c: Context, day: String) {
        val today = journalDayKey()
        if (day < today) return
        val edit = NoopPrefs.of(c).edit().putString(SAVED_ON, today)
        if (day > today) edit.putString(AHEAD_DAY, day)
        edit.apply()
    }

    internal fun quietTonight(c: Context, today: String, hasRows: Boolean): Boolean =
        quiet(today, NoopPrefs.of(c).getString(SAVED_ON, null), NoopPrefs.of(c).getString(AHEAD_DAY, null), hasRows)

    /**
     * The day an entry is made on decides, not the day it is filed under: whoever fills in tomorrow every evening
     * would otherwise be reminded only every other day. Rows nobody noted here (the coach's) count unless they are
     * the ones made ahead.
     */
    internal fun quiet(today: String, savedOn: String?, aheadDay: String?, hasRows: Boolean): Boolean =
        savedOn == today || (hasRows && aheadDay != today)

    /** The day a reminder shown at [now] asks about, as on iOS: the evening asks about today, one before noon about
     *  yesterday. */
    internal fun dayAskedAt(now: java.time.LocalDateTime): String =
        (if (now.hour < 12) now.toLocalDate().minusDays(1) else now.toLocalDate()).toString()

    /** False when notifications are off for NOOP: nothing is armed that would never arrive. */
    fun setEnabled(c: Context, on: Boolean): Boolean {
        val allowed = !on || NotificationManagerCompat.from(c).areNotificationsEnabled()
        NoopPrefs.of(c).edit().putBoolean(ENABLED, on && allowed).apply()
        refresh(c)
        return allowed
    }

    /** Arms the next firing, or clears it. Safe on launch and after a change. */
    fun refresh(c: Context, now: ZonedDateTime = ZonedDateTime.now(ZoneId.systemDefault())) {
        val manager = runCatching { WorkManager.getInstance(c.applicationContext) }.getOrNull() ?: return
        val next = if (enabled(c)) BodyMeasurementReminder.fallbackNext(now, minutes(c), emptySet()) else null
        if (next == null) { manager.cancelUniqueWork(ID); return }
        val delay = next.toInstant().toEpochMilli() - now.toInstant().toEpochMilli()
        manager.enqueueUniqueWork(ID, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<JournalReminderWorker>()
            .setInitialDelay(delay, TimeUnit.MILLISECONDS).build())
    }
}

class JournalReminderWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val context = applicationContext
        if (JournalReminder.enabled(context)) {
            val today = journalDayKey()
            val rows: Boolean? = try {
                // The core's journal (journal plan 2026-12-07); the old question journal's rows count too.
                // Android may have started NOOP only for this reminder: the core's store is opened first.
                runCatching { com.noop.core.CoreRead.open(context) }
                val core = com.noop.core.CoreJournal.loggedDays(context, today, today, filledIn = true)
                val old = runCatching { WhoopRepository.from(context).journal(JOURNAL_DEVICE_ID, today, today) }.getOrNull()
                if (core == null && old == null) null else (today in core.orEmpty() || !old.isNullOrEmpty())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                // Unreadable is not "nothing logged": no claim about the day, so no notification.
                null
            }
            if (rows != null && !JournalReminder.quietTonight(context, today, rows)) post(context)
        }
        // Arms the next one a minute on, so this firing is never picked again.
        JournalReminder.refresh(context, ZonedDateTime.now(ZoneId.systemDefault()).plusMinutes(1))
        return Result.success()
    }

    @SuppressLint("MissingPermission") // permission revocation and disabled channels are checked at delivery
    private fun post(context: Context) {
        runCatching {
            val notifications = NotificationManagerCompat.from(context)
            if (!notifications.areNotificationsEnabled()) return
            // The dial, a pause and its own switch govern it (decision 3, `ConversationGate`), asked when it fires.
            val answer = ConversationGate.voice("journal", "journal.${java.time.LocalDate.now()}")
            if (!answer.speak) return
            val localized = AppLanguagePrefs.wrap(context)
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, localized.getString(R.string.journal_reminder_title), NotificationManager.IMPORTANCE_DEFAULT))
            val pending = PendingIntent.getActivity(context, REQUEST, appLaunchIntent(context).putExtra(JournalNavigation.EXTRA, true),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val now = java.time.LocalDateTime.now()
            val day = JournalReminder.dayAskedAt(now)
            val steps = com.noop.core.CoreQuickLog.board(context)?.items
                ?.firstOrNull { it.id == com.noop.core.CoreQuickLog.MOOD }?.steps.orEmpty()
            val body = when {
                steps.size != FACES.size -> localized.getString(R.string.journal_reminder_body)
                day == now.toLocalDate().toString() -> com.noop.core.StudioText.t("How was today? Tap a face or open the journal.")
                else -> com.noop.core.StudioText.t("How was yesterday? Tap a face or open the journal.")
            }
            val builder = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(localized.getString(R.string.journal_reminder_title))
                .setContentText(body)
                .setContentIntent(pending).setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_REMINDER)
                .stage(answer)
            if (steps.size == FACES.size) {
                // Five answers, as on the iPhone; a notification has room for only three buttons, so they are a row.
                val faces = android.widget.RemoteViews(context.packageName, R.layout.notification_journal_mood)
                faces.setTextViewText(R.id.journal_mood_question, body)
                steps.forEachIndexed { i, step ->
                    faces.setTextViewText(FACES[i], step.emoji)
                    faces.setContentDescription(FACES[i], step.word)
                    faces.setOnClickPendingIntent(FACES[i], JournalMoodReceiver.pending(context, day, step.value))
                }
                builder.setStyle(NotificationCompat.DecoratedCustomViewStyle()).setCustomBigContentView(faces)
            }
            WristNotifications.post(context, JournalReminder.ID, 0, builder.build())
        }
    }

    internal companion object {
        const val CHANNEL = "noop_journal"
        private const val REQUEST = 4310
        private val FACES = listOf(R.id.journal_mood_1, R.id.journal_mood_2, R.id.journal_mood_3, R.id.journal_mood_4, R.id.journal_mood_5)
    }
}

/**
 * A face on the reminder: the day check's mood is written for the day the notification asked about, without opening
 * NOOP (iOS `JournalReminder.handle`). A second tap replaces the first, so a day never holds two moods. The reminder
 * then says what was logged and goes by itself.
 */
class JournalMoodReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: android.content.Intent) {
        val path = intent.data?.takeIf { it.scheme == SCHEME }?.pathSegments ?: return
        val day = path.getOrNull(0) ?: return
        val scale = path.getOrNull(1)?.toIntOrNull()?.takeIf { it in 1..5 } ?: return
        val app = context.applicationContext
        val pending = goAsync()
        Thread {
            try { store(app, day, scale) }
            catch (e: Exception) { android.util.Log.w("JournalReminder", "mood failed: ${e.javaClass.simpleName}") }
            finally { pending.finish() }
        }.start()
    }

    @SuppressLint("MissingPermission") // it answers a notification that is on screen
    private fun store(context: Context, day: String, scale: Int) {
        com.noop.core.CoreRead.open(context)
        // Not stored: the reminder stays as it is, so the face can be tapped again.
        if (!com.noop.core.CoreJournal.answer(context, day, com.noop.core.CoreQuickLog.MOOD, yes = true, scale = scale)) return
        JournalReminder.noteLogged(context, day)
        ConversationGate.mark("journal.${java.time.LocalDate.now()}", "answered", scale.toString())
        val mood = com.noop.core.CoreQuickLog.board(context)?.items?.firstOrNull { it.id == com.noop.core.CoreQuickLog.MOOD }
        val step = mood?.steps?.firstOrNull { it.value == scale }
        val notifications = NotificationManagerCompat.from(context)
        if (step == null || !notifications.areNotificationsEnabled()) { notifications.cancel(JournalReminder.ID, 0) } else {
            notifications.notify(JournalReminder.ID, 0, NotificationCompat.Builder(context, JournalReminderWorker.CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(AppLanguagePrefs.wrap(context).getString(R.string.journal_reminder_title))
                .setContentText(listOf("✓", mood.name, step.emoji, step.word).joinToString(" "))
                .setSilent(true).setAutoCancel(true).setTimeoutAfter(4_000).build())
        }
        com.noop.widget.QuickLogWidgets.refreshSoon(context)
    }

    companion object {
        private const val SCHEME = "noop-mood"
        /** The day and the face stand in the address, so the five intents stay apart. */
        internal fun pending(context: Context, day: String, scale: Int): PendingIntent = PendingIntent.getBroadcast(context, 0,
            android.content.Intent(context, JournalMoodReceiver::class.java).setData(
                android.net.Uri.Builder().scheme(SCHEME).authority("day").appendPath(day).appendPath(scale.toString()).build()),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

/** The reminder's tap opens the journal, once, the way `WeightNavigation` opens the weight page. */
object JournalNavigation {
    const val EXTRA = "noop.openJournal"
    val open = kotlinx.coroutines.flow.MutableStateFlow(false)
    fun accept(intent: android.content.Intent?) {
        if (intent?.getBooleanExtra(EXTRA, false) == true) {
            open.value = true
            intent.removeExtra(EXTRA)
        }
    }
}
