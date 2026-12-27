package com.noop.notif

import android.app.PendingIntent
import com.noop.ui.appLaunchIntent
import com.noop.notif.NotificationOpen.opensMessage
import android.annotation.SuppressLint
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.noop.R
import com.noop.core.CoreRhythm
import com.noop.ui.UpdateStore
import java.util.concurrent.TimeUnit

/**
 * Raises a message from the app's one list (messages page step A) on Android: it lands on the page, and when its
 * priority allows a notification, the day's one budget (`notify.decide` in the core) decides whether it goes out now,
 * waits for the morning (a one-off worker posts it then) or stays on the page only. Twin of the Swift
 * `AppMessageNotifier`. Blocking; call off the main thread. Analysis migration required: no.
 */
object AppMessageNotifier {
    private const val HELD_TAG = "noop-held-message"
    private const val NOTIF_ID_STRAP_LOCKED = 4261   // 4251 is the stress check-in

    /**
     * Posts [kind] with [numbers] under [id] (default: one per kind and day) to the page and, when it is new and the
     * budget allows, as notification [notifId]. [mayNotify] false keeps it on the page only; [notBeforeSeconds] holds
     * the notification until then (the budget is asked for that time), and [onNotified] runs once it is sent or
     * scheduled. Returns false when the core could not answer.
     */
    fun raise(context: Context, kind: String, numbers: Map<String, Number>, notifId: Int, id: String? = null,
              title: String? = null, body: String? = null, mayNotify: Boolean = true,
              notBeforeSeconds: Long? = null, onNotified: (() -> Unit)? = null): Boolean {
        // A title and body only for a kind whose words the core cannot make from figures (the illness heads-up).
        val posted = UpdateStore.from(context).postMessage(kind, numbers, id, title, body) ?: return false
        // Only a message new to the list may notify: a check that repeats the same finding refreshes the page.
        if (!posted.isNew || !mayNotify) return true
        // A topic switched off stays on the page only.
        if (com.noop.ui.NoopPrefs.of(context).getBoolean(com.noop.core.CoreMessages.topicOffKey(posted.topic), false)) return true
        val budgetKind = posted.notifyKind ?: return true
        val now = System.currentTimeMillis()
        val at = maxOf(now / 1000, notBeforeSeconds ?: 0L)
        val decision = CoreRhythm.decide(context, budgetKind, posted.id, atSeconds = at)
        // When it goes out (epoch seconds): now when the core could not answer, at the asked time when it may be sent,
        // the morning when it is held; nothing when it is dropped.
        val sendAt = when {
            decision == null -> 0L
            decision.sends -> at
            decision.holds && decision.until != null -> decision.until
            else -> null
        } ?: return true
        // The dial, a pause, the voice's switch and the day's one budget (decision 3), asked for the day it goes out.
        if (!ConversationGate.message(kind, "message.${posted.id}", fireAtSeconds = sendAt.takeIf { it > 0 }).speak) {
            return true
        }
        if (sendAt * 1000 <= now) {
            deliver(context, kind, posted.title, posted.body, notifId, posted.id)
        } else {
            // Held for the morning or waiting for the evening: a one-off worker posts it then.
            val request = OneTimeWorkRequestBuilder<HeldMessageWorker>()
                .setInitialDelay((sendAt * 1000 - now).coerceAtLeast(60_000L), TimeUnit.MILLISECONDS)
                .setInputData(workDataOf("kind" to kind, "title" to posted.title, "body" to posted.body,
                                         "notifId" to notifId, "messageId" to posted.id))
                .addTag(HELD_TAG)
                .build()
            WorkManager.getInstance(context.applicationContext)
                .enqueueUniqueWork("$HELD_TAG-$kind", ExistingWorkPolicy.REPLACE, request)
        }
        onNotified?.invoke()
        return true
    }

    /** The message for a locked strap (`strap-locked`, Swift `AppModel`'s lock sink): raised once per strap when the
     *  core's `strap.historyAccess` says "locked", taken back only when the strap says it is unlocked
     *  and history arrives. */
    fun updateStrapLocked(context: Context, access: String, lockState: String?, historyEmpty: Boolean) {
        // Only the strap's own word: an empty offload has other causes (a clock never set).
        if (access == "locked") {
            raise(context, "strap-locked", emptyMap(), NOTIF_ID_STRAP_LOCKED, id = "strap-locked")
        } else if (lockState == "unlocked" && !historyEmpty) {
            withdraw(context, "strap-locked", NOTIF_ID_STRAP_LOCKED)
        }
    }

    /** Takes a notification posted for [kind] back, beside its message on the page. */
    fun withdraw(context: Context, kind: String, notifId: Int) {
        UpdateStore.from(context).removeMessages(kind)
        WorkManager.getInstance(context.applicationContext).cancelUniqueWork("$HELD_TAG-$kind")
        runCatching { WristNotifications.cancel(context, notifId) }
    }

    internal const val MESSAGES_CHANNEL = "noop_messages"

    /** The channel for messages that are not about the strap battery, named like the page's section. */
    private fun messagesChannel(context: Context): String {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            runCatching {
                val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                mgr.createNotificationChannel(android.app.NotificationChannel(MESSAGES_CHANNEL,
                    context.getString(R.string.messages_section_title), android.app.NotificationManager.IMPORTANCE_HIGH))
            }
        }
        return MESSAGES_CHANNEL
    }

    /**
     * Posts the notification itself: on the battery channel for the battery, on the illness watch's own channel for
     * the heads-up (with its note that it is no diagnosis) and on the messages channel otherwise. A tap opens the page
     * of the message [messageId] (`NotificationOpen`).
     */
    @SuppressLint("MissingPermission") // guarded by areNotificationsEnabled() + runCatching
    internal fun deliver(context: Context, kind: String, title: String, body: String, notifId: Int,
                         messageId: String?) {
        runCatching {
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            val channel = when {
                kind.startsWith("battery-") -> BatteryAlertNotifier.channel(context)
                kind == "illness" -> IllnessAlertNotifier.channel(context)
                else -> messagesChannel(context)
            }
            val urgent = kind == "battery-critical" || kind == "battery-bedtime" || kind == "night-missing" ||
                kind == "illness"
            val bigText = if (kind == "illness") "$body\n${context.getString(R.string.illness_alert_disclaimer)}" else body
            // The stage's loudness (decision 3): information arrives without a sound.
            val stage = ConversationGate.voice("", "message.$kind", mode = "profile", message = kind)
            val n = NotificationCompat.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(bigText))
                .setContentIntent(PendingIntent.getActivity(context, notifId, appLaunchIntent(context).opensMessage(kind, messageId),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                // The channel is IMPORTANCE_HIGH; an urgent message keeps the heads-up, the rest stay quieter.
                .setPriority(if (urgent) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
                .setSilent(!stage.sound)
                .build()
            WristNotifications.post(context, notifId, n)
        }
    }
}

/**
 * Last night missing, or a strap left off for days (messages page plan B1): asked from the stale-battery worker's
 * half-hourly wake. Never in the demo build, whose history ends on a fixed day. Twin of `AppModel.checkMissingNight`.
 */
object MissingNightNotifier {
    private const val NOTIF_ID_NIGHT = 4214
    private const val NOTIF_ID_NOT_WORN = 4215

    fun check(context: Context) {
        if (com.noop.BuildConfig.TIER == "demo") return
        SleepDebtNotifier.check(context)
        DayStreakNotifier.check(context)
        WeekRecapNotifier.check(context)
        YearLetterNotifier.check(context)
        CoachMessageNotifier.check(context)
        DailyLetterNotifier.check(context)
        HelpTipNotifier.check(context)
        PatternLetterNotifier.check(context)
        runCatching {
            val (answered, finding) = CoreRhythm.nightCheck(context)
            if (!answered) return
            if (finding == null) {
                // The night is there (or it is too early to tell): a message saying otherwise must not stay.
                AppMessageNotifier.withdraw(context, "night-missing", NOTIF_ID_NIGHT)
                AppMessageNotifier.withdraw(context, "not-worn", NOTIF_ID_NOT_WORN)
                return
            }
            val night = finding.kind == "night-missing"
            // One fact told two ways; only the current one stays.
            if (night) AppMessageNotifier.withdraw(context, "not-worn", NOTIF_ID_NOT_WORN)
            else AppMessageNotifier.withdraw(context, "night-missing", NOTIF_ID_NIGHT)
            AppMessageNotifier.raise(context, finding.kind, finding.numbers, if (night) NOTIF_ID_NIGHT else NOTIF_ID_NOT_WORN,
                                     finding.id)
        }
    }
}

/**
 * A resting heart rate or skin temperature above the usual (messages page plan B2), from the core's illness reading:
 * one at a time, and the family's day recorded so the core keeps its shared pause. Twin of
 * `AppModel.applyBodySignals`.
 */
object BodySignalNotifier {
    /** The same key the iPhone keeps it under (`BodySignalRule.lastDayKey`). */
    const val KEY_LAST_DAY = "messages.bodyLastDay"
    private const val NOTIF_ID_RESTING_HR = 4216
    private const val NOTIF_ID_SKIN_TEMP = 4217

    fun raise(context: Context, signal: com.noop.core.CoreIllness.BodySignal) {
        runCatching {
            com.noop.ui.NoopPrefs.of(context).edit().putString(KEY_LAST_DAY, signal.day).apply()
            val restingHR = signal.kind == "resting-hr-up"
            // One body signal on the page at a time.
            if (restingHR) AppMessageNotifier.withdraw(context, "skin-temp-up", NOTIF_ID_SKIN_TEMP)
            else AppMessageNotifier.withdraw(context, "resting-hr-up", NOTIF_ID_RESTING_HR)
            AppMessageNotifier.raise(context, signal.kind, signal.numbers,
                                     if (restingHR) NOTIF_ID_RESTING_HR else NOTIF_ID_SKIN_TEMP, signal.id)
        }
    }
}

/** Posts a message the budget held for the morning. */
class HeldMessageWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val kind = inputData.getString("kind") ?: return Result.success()
        // Put away or no longer true in the meantime: the message left the page, so the notification stays unsent.
        if (UpdateStore.from(applicationContext).messages.none { it.kind == kind }) return Result.success()
        AppMessageNotifier.deliver(applicationContext, kind, inputData.getString("title") ?: "",
                                   inputData.getString("body") ?: "", inputData.getInt("notifId", 4299),
                                   inputData.getString("messageId"))
        return Result.success()
    }
}

/**
 * Growing sleep debt (messages page plan B3), asked with the missing-night check: one message per run of growing
 * nights, a notification at most once a week and held for the evening, the message withdrawn once the run ends. Twin
 * of `AppModel.checkSleepDebt`.
 */
object SleepDebtNotifier {
    /** The same key the iPhone keeps it under (`SleepDebtRule.lastPushKey`). */
    const val KEY_LAST_PUSH = "messages.sleepDebtLastPush"
    private const val NOTIF_ID = 4218

    fun check(context: Context) {
        runCatching {
            val prefs = com.noop.ui.NoopPrefs.of(context)
            val (answered, finding) = CoreRhythm.sleepDebtCheck(context, prefs.getString(KEY_LAST_PUSH, null))
            if (!answered) return
            if (finding == null) {
                AppMessageNotifier.withdraw(context, "sleep-debt", NOTIF_ID)
                return
            }
            AppMessageNotifier.raise(context, finding.kind, finding.numbers, NOTIF_ID, finding.id,
                                     mayNotify = finding.mayNotify, notBeforeSeconds = finding.notBefore,
                                     onNotified = { prefs.edit().putString(KEY_LAST_PUSH, finding.day).apply() })
        }
    }
}

/**
 * A run of recorded days reaching 7, 14, 30, 60 or 100 (messages page plan B4), asked with the missing-night check: a
 * note on the page only, never a notification. Twin of `AppModel.checkDayStreak`.
 */
object DayStreakNotifier {
    private const val NOTIF_ID = 4220

    fun check(context: Context) {
        runCatching {
            val finding = CoreRhythm.streakCheck(context) ?: return
            AppMessageNotifier.raise(context, finding.kind, finding.numbers, NOTIF_ID, finding.id)
        }
    }
}

/**
 * The year letter offered by itself (wave 2, the long view): in the first two weeks of January, for a year with enough
 * days, when the conversation ledger lets it speak (the core's `YearReviewRead.annual`). On the page only, never a
 * notification. Twin of `YearLetterDelivery.checkAnnual`.
 */
object YearLetterNotifier {
    private const val NOTIF_ID = 4231

    fun check(context: Context) {
        runCatching {
            com.noop.core.CoreRead.open(context)
            val dismissed = kotlinx.coroutines.runBlocking { com.noop.ui.forge.dismissedTrainingWorkouts(context) }
            val letter = com.noop.core.CoreLongView.yearLetter(annual = true, dismissedWorkouts = dismissed) ?: return
            AppMessageNotifier.raise(context, letter.kind, letter.numbers, NOTIF_ID, letter.id, mayNotify = false)
        }
    }
}

/**
 * The weekly review on the first day of the week (messages page plan B5): on the page, and as a notification from 09:00
 * only when the wearer switched that on. Twin of `AppModel.checkWeekRecap`.
 */
object WeekRecapNotifier {
    /** The same key the iPhone keeps the switch under (`WeekRecapRule.notifyKey`). */
    const val KEY_NOTIFY = "messages.weekRecapNotify"
    private const val NOTIF_ID = 4221

    fun check(context: Context) {
        runCatching {
            val prefs = com.noop.ui.NoopPrefs.of(context)
            val firstWeekday = if (prefs.getString("training.weekStartsOn", null) == "sunday") 1 else 2
            val recap = CoreRhythm.weekRecap(context, firstWeekday) ?: return
            AppMessageNotifier.raise(context, recap.kind, recap.numbers, NOTIF_ID, recap.id,
                                     mayNotify = prefs.getBoolean(KEY_NOTIFY, false), notBeforeSeconds = recap.notBefore)
            // The coach writes the week as a letter in its own words, one attempt a week (iOS `checkWeekRecap`).
            if (prefs.getString(com.noop.core.CoreMessages.LETTER_MODE_KEY, "popup") == "off") return
            val store = UpdateStore.from(context)
            val row = store.messages.firstOrNull { it.id == recap.id } ?: return
            // The letter and the words it is written from (`CoachLetterWriting.attempt`): new figures for the week
            // drop the old prose and allow one more attempt.
            val attempt = recap.id + "|" + row.body
            if (prefs.getString(KEY_LETTER_ATTEMPT, null) == attempt) return
            // The attempt counts only once the coach may write (iOS checks `canWriteLetter` first): a key or consent
            // added later in the week still gets this week's letter.
            if (!com.noop.core.CoreCoach.canWriteLetter()) return
            prefs.edit().putString(KEY_LETTER_ATTEMPT, attempt).apply()
            val text = com.noop.core.CoreCoach.writeLetter(recap.kind, recap.id, row.body) ?: return
            store.setLetterText(recap.id, text)
        }
    }

    /** The same key the iPhone keeps the last attempt under (`CoachLetterWriting.attemptKey`). */
    private const val KEY_LETTER_ATTEMPT = "messages.letters.attempt"
}

/**
 * A tip for the inbox (2026-12-12): one a day in the first two weeks, then "Did you know?" once a week, never a
 * notification. Twin of `AppModel.checkHelpTip`.
 */
object HelpTipNotifier {
    fun check(context: Context) {
        runCatching {
            if (!com.noop.core.SwiftCore.available) return
            val json = com.noop.core.SwiftCore.call("messages.tip", "{}") ?: return
            val tip = org.json.JSONObject(json).optJSONObject("tip") ?: return
            UpdateStore.from(context).postMessage(tip.getString("kind"), id = tip.getString("id"),
                                                  title = tip.getString("title"), body = tip.getString("body"))
        }
    }
}

/**
 * The letters of suggestions and experiments (memory coach package 8): an offer that waits and a result that waits for
 * keep or let go, on the page only, while the owner shows hidden patterns. Twin of `AppModel.checkPatternLetters`.
 */
object PatternLetterNotifier {
    fun check(context: Context) {
        runCatching {
            if (!com.noop.core.SwiftCore.available) return
            val prefs = context.getSharedPreferences(com.noop.core.CorePatternSuggestions.PREFS, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(com.noop.core.CorePatternSuggestions.SHOW_KEY, false)) return
            // Letters off: suggestions and results wait on the coach's memory page only.
            if (com.noop.core.CoreMessages.letterMode(context) == "off") return
            val store = UpdateStore.from(context)
            for (letter in com.noop.core.CorePatternSuggestions.letters(context)) {
                store.postMessage(letter.kind, id = letter.id, title = letter.title, body = letter.body)
            }
        }
    }
}

/**
 * The coach's morning and evening letters (2026-12-12): the morning one once the night is scored and never before its
 * time, the evening one from the wind-down time (19:00 without one). The shared coach writes and posts them; this
 * delivers the key sentence as a notification unless the coach topic is off. Call off the main thread.
 * Twin of the iPhone's `dailyLetterIfDue` in `runForgeNotesIfDue`.
 */
object DailyLetterNotifier {
    private const val NOTIF_ID = 4223

    fun check(context: Context) {
        runCatching {
            if (!com.noop.core.SwiftCore.available || !com.noop.ui.NoopPrefs.coachEnabled(context)) return
            val store = UpdateStore.from(context)
            val alarms = com.noop.alarm.SmartAlarmStore.from(context)
            val tomorrow = java.util.Calendar.getInstance().apply { add(java.util.Calendar.DAY_OF_YEAR, 1) }
            val wake = if (alarms.hasSetWakeTime) alarms.targetFor(tomorrow.get(java.util.Calendar.DAY_OF_WEEK)) else null
            val draft = com.noop.core.CoreCoach.dailyLetter(store.inboxJson(), eveningStart(context, wake), wake,
                                                           com.noop.ui.ProfileStore.from(context).name) ?: return
            val letter = store.postDailyLetter(draft) ?: return
            if (!letter.isNew || !letter.notify) return
            if (com.noop.ui.NoopPrefs.of(context).getBoolean(com.noop.core.CoreMessages.topicOffKey("coach"), false)) return
            // The letter is on the page either way; its notification asks the ledger, so a morning the app already
            // spoke inside gets no push (iOS `AppMessageNotifier.letterMayPush`).
            val morning = letter.kind == "morning-letter"
            if (!ConversationGate.voice(if (morning) "morning-letter" else "evening-letter", "letter.${letter.id}").speak) return
            AppMessageNotifier.deliver(context, letter.kind, letter.title, letter.headline, NOTIF_ID, letter.id)
        }
    }

    /** Epoch seconds of tonight's evening letter: the wind-down time when that reminder is on, 19:00 otherwise. */
    internal fun eveningStart(context: Context, wakeTomorrow: Int?): Long {
        val windDown = com.noop.alarm.WindDownStore.from(context)
        val minute = wakeTomorrow?.takeIf { windDown.enabled }?.let { windDown.nudgeMinuteOfDay(it) }
            ?.takeIf { it in (15 * 60) until (24 * 60) } ?: (19 * 60)
        return java.time.LocalDate.now().atStartOfDay(java.time.ZoneId.systemDefault()).toEpochSecond() + minute * 60L
    }
}

/**
 * The coach's own message for the page (`CoachMessagePlan`, messages page plan C): the shared coach words at most one
 * a day and five a week, from these wakes and never on opening the page. Only the plan offer may notify, held for the
 * morning. Blocking (one cheap model call); call off the main thread. Twin of `AppModel.checkCoachMessages`.
 */
object CoachMessageNotifier {
    private const val NOTIF_ID = 4222

    fun check(context: Context) {
        runCatching {
            val m = com.noop.core.CoreCoach.composeMessage() ?: return
            val morning = java.time.LocalDate.now().atTime(9, 0).atZone(java.time.ZoneId.systemDefault()).toEpochSecond()
            AppMessageNotifier.raise(context, m.kind, emptyMap(), NOTIF_ID, m.id, title = m.title, body = m.body,
                                     mayNotify = m.mayNotify, notBeforeSeconds = morning)
        }
    }
}
