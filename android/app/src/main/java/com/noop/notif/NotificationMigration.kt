package com.noop.notif

import android.app.Notification
import android.content.Context
import android.content.SharedPreferences
import android.telecom.TelecomManager
import com.noop.notif.NotifPrefs.APP_DEFAULT_PATTERN
import com.noop.notif.NotifPrefs.CHOICES
import com.noop.notif.NotifPrefs.NAMES
import com.noop.notif.NotifPrefs.PATTERNS
import com.noop.notif.NotifPrefs.SEEN_APPS
import com.noop.ui.BiofeedbackPrefs
import com.noop.ui.HapticPrefs
import com.noop.ui.InactivityPrefs

/** Upgrade released preferences once. VoIP calls and alarms acquire a channel ID only on discovery. */
internal object NotificationMigration {
    const val VOIP = "notif.calls.voipEnabled"
    const val ALARMS = "notif.alarmTimer"
    private const val CALLS_MASTER = "notif.calls.masterEnabled"
    private const val APP_PREFIX = "app."
    private const val ENABLED_SUFFIX = ".enabled"
    private const val CHANNELS_MIGRATED = "notif.channelSettingsV1"
    private const val BUILT_INS_MIGRATED = "notif.builtInWristAlertsV1"

    fun applyOnce(ctx: Context, prefs: SharedPreferences) {
        if (!prefs.contains(NotifPrefs.PHONE_CALLS)) migratePhoneCalls(prefs)
        if (!prefs.getBoolean(CHANNELS_MIGRATED, false)) migrateChannels(prefs)
        if (!prefs.getBoolean(BUILT_INS_MIGRATED, false)) migrateBuiltIns(ctx, prefs)
    }

    // These cues used to buzz directly. Seed each channel once, including hidden timer variants.
    @Synchronized
    private fun migrateBuiltIns(ctx: Context, prefs: SharedPreferences) {
        if (prefs.getBoolean(BUILT_INS_MIGRATED, false)) return
        val edit = prefs.edit()
        fun seed(id: String, enabled: Boolean, pattern: BuzzPattern) {
            val suffix = "${ctx.packageName}:$id"
            if (!prefs.contains(CHOICES + suffix)) edit.putBoolean(CHOICES + suffix, enabled)
            if (!prefs.contains(PATTERNS + suffix)) edit.putString(PATTERNS + suffix, pattern.encoded)
        }
        val strength = when (InactivityPrefs.getInt(ctx, "inactivity.buzzLoops", 2)) {
            1 -> BuzzPattern.Single
            3 -> BuzzPattern.Triple
            4 -> BuzzPattern(loops = 4)
            else -> BuzzPattern.Double
        }
        seed(InactivityNotifier.CHANNEL_ID, InactivityPrefs.enabled(ctx), strength)
        seed(StressCheckInNotifier.CHANNEL_ID, BiofeedbackPrefs.automaticCheckIns(ctx), BuzzPattern.Single)
        val restEnabled = HapticPrefs.enabled(ctx, "haptics.liftRest")
        for (id in NoopWristChannels.restChannelIds) seed(id, restEnabled, BuzzPattern.Triple)
        edit.putBoolean(BUILT_INS_MIGRATED, true).apply()
    }

    // Main saved a pattern only when the picker changed. Otherwise use its displayed category default.
    private fun legacyAppPattern(app: String, saved: String?): BuzzPattern {
        if (saved != null) return BuzzPattern.fromStored(saved)
        return when (app) {
            "com.whatsapp", "com.google.android.apps.messaging", "com.Slack",
            "org.telegram.messenger", "com.microsoft.teams" -> BuzzPattern.Single
            "us.zoom.videomeetings" -> BuzzPattern.Triple
            else -> BuzzPattern.Double
        }
    }

    // Carry forward the effective choices for known channels once.
    @Synchronized
    private fun migrateChannels(prefs: SharedPreferences) {
        if (prefs.getBoolean(CHANNELS_MIGRATED, false)) return
        val old = prefs.all
        val appsWithChannels = old.keys.filter { it.startsWith(NAMES) }
            .mapTo(mutableSetOf()) { it.removePrefix(NAMES).substringBefore(':') }
        val seen = prefs.getStringSet(SEEN_APPS, emptySet()).orEmpty().toMutableSet()
        val edit = prefs.edit()
        for (key in old.keys) {
            when {
                key.startsWith(NAMES) -> {
                    val suffix = key.removePrefix(NAMES)
                    val app = suffix.substringBefore(':')
                    val enabled = old["app.$app.enabled"] == true && old[CHOICES + suffix] != false
                    edit.putBoolean(CHOICES + suffix, enabled)
                    (old["app.$app.pattern"] as? String)?.let { edit.putString(PATTERNS + suffix, it) }
                }
                key.startsWith(APP_PREFIX) && key.endsWith(ENABLED_SUFFIX) -> {
                    val app = key.removePrefix(APP_PREFIX).removeSuffix(ENABLED_SUFFIX)
                    if (old[key] == true || app in appsWithChannels) seen.add(app)
                    // Main stored one switch per app, with no channel IDs. Keep its delivery
                    // pattern for discovery. Later versions already had individual channel choices.
                    if (old[key] == true && app !in appsWithChannels) {
                        val pattern = legacyAppPattern(app, old["app.$app.pattern"] as? String)
                        edit.putString(APP_DEFAULT_PATTERN + app, pattern.encoded)
                    }
                    edit.remove(key)
                }
                key.startsWith(APP_PREFIX) && key.endsWith(".pattern") -> edit.remove(key)
            }
        }
        edit.putStringSet(SEEN_APPS, seen).putBoolean(CHANNELS_MIGRATED, true).apply()
    }

    @Synchronized
    private fun migratePhoneCalls(prefs: SharedPreferences) {
        if (prefs.contains(NotifPrefs.PHONE_CALLS)) return
        val enabled = prefs.getBoolean(CALLS_MASTER, false) && prefs.getBoolean("notif.calls.phoneEnabled", false)
        prefs.edit().putBoolean(NotifPrefs.PHONE_CALLS, enabled).apply()
    }

    // Only include defaults still consulted when discovering channels.
    fun activeDefaults(ctx: Context): List<String> {
        val saved = NotifPrefs.prefs(ctx)
        return buildList {
            if (saved.getBoolean(CALLS_MASTER, false) && saved.getBoolean(VOIP, false)) add(VOIP)
            if (saved.getBoolean(ALARMS, false)) add(ALARMS)
            addAll(saved.all.keys.filter { it.startsWith(APP_DEFAULT_PATTERN) }.sorted())
        }
    }

    fun disableDefaults(ctx: Context, keys: Set<String>) {
        val edit = NotifPrefs.prefs(ctx).edit()
        for (key in keys) {
            if (key == VOIP || key == ALARMS) edit.putBoolean(key, false)
            else if (key.startsWith(APP_DEFAULT_PATTERN)) edit.remove(key)
        }
        edit.apply()
    }

    private fun inheritVoip(ctx: Context, app: String): Boolean {
        val prefs = NotifPrefs.prefs(ctx)
        if (!prefs.getBoolean(CALLS_MASTER, false) || !prefs.getBoolean(VOIP, false)) return false
        // Without a known dialler, an incoming notification could be a native phone call.
        val dialler = runCatching { ctx.getSystemService(TelecomManager::class.java)?.defaultDialerPackage }.getOrNull()
        return !dialler.isNullOrBlank() && app != dialler
    }

    fun inheritedPattern(ctx: Context, app: String, n: Notification, call: CallNotification): BuzzPattern? {
        return when {
            call == CallNotification.INCOMING && inheritVoip(ctx, app) -> BuzzPattern.UntilDismissed
            call == CallNotification.NON_CALL && n.category == Notification.CATEGORY_ALARM &&
                NotifPrefs.getBool(ctx, ALARMS, false) -> BuzzPattern.Triple
            else -> null
        }
    }
}
