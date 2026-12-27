package com.noop.notif

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal data class WristAlertChannel(val id: String, val label: String, val enabled: Boolean, val pattern: BuzzPattern)

/** Local settings keyed by package and the channel ID supplied by Android. */
internal object NotifPrefs {
    private const val FILE = "noop_notif_prefs"
    const val ENABLE_NEW_APPS = "notif.allOtherApps"
    const val PHONE_PATTERN = "notif.phoneCallPattern"
    private const val NEW_APP_PATTERN = "notif.newAppPattern."
    const val PHONE_CALLS = "notif.phoneCallAlerts"
    const val MASTER = "notif.masterEnabled"
    internal const val SEEN_APPS = "notif.seenApps"
    const val FOLLOW_DND = "notif.followDnd"
    const val WORN = "notif.onlyWhenWorn"
    const val QUIET = "notif.quietHoursEnabled"
    const val QUIET_LEAD = "notif.quietBedtimeLead"
    // The core's `QuietHours` keys (lead, end when awake, the wake limit, and the facts the app records).
    const val QUIET_END_WHEN_AWAKE = "notif.quietEndWhenAwake"
    const val QUIET_WAKE_EXTENSION = "notif.quietWakeExtension"
    const val QUIET_ALARM_WAKE = "notif.quietAlarmWakeSec"
    const val QUIET_CONFIRMED_WAKE = "notif.quietConfirmedWakeSec"
    const val QUIET_START = "notif.quietStartMinutes"
    const val QUIET_END = "notif.quietEndMinutes"
    internal const val APP_DEFAULT_PATTERN = "notif.legacyAppPattern."
    internal const val NAMES = "notif.channelName."
    internal const val CHOICES = "notif.channelEnabled."
    internal const val PATTERNS = "notif.channelPattern."

    internal fun prefs(ctx: Context): SharedPreferences {
        val prefs = ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        NotificationMigration.applyOnce(ctx, prefs)
        return prefs
    }

    fun getBool(ctx: Context, key: String, default: Boolean) =
        prefs(ctx).getBoolean(key, default)

    fun setBool(ctx: Context, key: String, value: Boolean) =
        prefs(ctx).edit().putBoolean(key, value).apply()

    fun getLong(ctx: Context, key: String, default: Long) =
        prefs(ctx).getLong(key, default)

    fun setLong(ctx: Context, key: String, value: Long) =
        prefs(ctx).edit().putLong(key, value).apply()

    fun getInt(ctx: Context, key: String, default: Int) =
        prefs(ctx).getInt(key, default)

    fun setInt(ctx: Context, key: String, value: Int) =
        prefs(ctx).edit().putInt(key, value).apply()

    fun channelEnabled(ctx: Context, appId: String, channelId: String) =
        channelEnabled(prefs(ctx), appId, channelId)

    fun channelEnabled(prefs: SharedPreferences, appId: String, channelId: String) =
        prefs.getBoolean("$CHOICES$appId:$channelId", false)

    fun setChannelEnabled(ctx: Context, appId: String, channelId: String, enabled: Boolean) =
        prefs(ctx).edit().putBoolean("$CHOICES$appId:$channelId", enabled).apply()

    fun channelPattern(ctx: Context, appId: String, channelId: String) =
        channelPattern(prefs(ctx), appId, channelId)

    fun channelPattern(prefs: SharedPreferences, appId: String, channelId: String) =
        BuzzPattern.fromStored(prefs.getString("$PATTERNS$appId:$channelId", null))

    fun setChannelPattern(ctx: Context, appId: String, channelId: String, pattern: BuzzPattern) =
        prefs(ctx).edit().putString("$PATTERNS$appId:$channelId", pattern.encoded).apply()

    @Synchronized
    fun rememberApp(ctx: Context, id: String, channelId: String, channelName: String? = null,
                    legacyPattern: BuzzPattern? = null) {
        if (id.isBlank()) return
        val prefs = prefs(ctx)
        val seen = prefs.getStringSet(SEEN_APPS, emptySet()).orEmpty()
        val nameKey = "$NAMES$id:$channelId"
        val oldName = prefs.getString(nameKey, null)
        val name = channelName?.takeIf { it.isNotBlank() } ?: oldName ?: channelId
        val suffix = "$id:$channelId"
        val inherited = legacyPattern?.takeIf {
            id != ctx.packageName && !prefs.contains(CHOICES + suffix) && !prefs.contains(PATTERNS + suffix)
        }
        if (id in seen && oldName == name && inherited == null) return
        val edit = prefs.edit()
        if (id !in seen) edit.putStringSet(SEEN_APPS, seen + id)
        if (oldName == null && id != ctx.packageName) {
            // Take the default once per app so later channels follow the same choice.
            val defaultPattern = if (id !in seen && prefs.getBoolean(ENABLE_NEW_APPS, false)) {
                edit.putString(NEW_APP_PATTERN + id, BuzzPattern.Single.encoded)
                BuzzPattern.Single.encoded
            } else prefs.getString(NEW_APP_PATTERN + id, null) ?: prefs.getString(APP_DEFAULT_PATTERN + id, null)
            if (inherited == null) defaultPattern?.let { pattern ->
                if (!prefs.contains(CHOICES + suffix)) edit.putBoolean(CHOICES + suffix, true)
                if (!prefs.contains(PATTERNS + suffix)) edit.putString(PATTERNS + suffix, pattern)
            }
        }
        if (inherited != null) {
            edit.putBoolean(CHOICES + suffix, true)
            edit.putString(PATTERNS + suffix, inherited.encoded)
        }
        if (oldName != name) edit.putString(nameKey, name)
        edit.apply()
    }

    fun observeOwnChannel(ctx: Context, id: String, onChanged: () -> Unit): () -> Unit {
        val prefs = prefs(ctx)
        val suffix = "${ctx.packageName}:$id"
        val choice = CHOICES + suffix
        val pattern = PATTERNS + suffix
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key == choice || key == pattern) onChanged()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onChanged()
        return { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    fun observeMaster(ctx: Context, onChanged: (Boolean) -> Unit): () -> Unit {
        val prefs = prefs(ctx)
        fun publish() = onChanged(prefs.getBoolean(MASTER, false))
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key == MASTER) publish()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        publish()
        return { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    fun observeApps(ctx: Context, onChanged: (Set<String>) -> Unit): () -> Unit {
        val prefs = prefs(ctx)
        fun publish() = onChanged(prefs.getStringSet(SEEN_APPS, emptySet()).orEmpty())
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key == SEEN_APPS) publish()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        publish()
        return { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    // The parent needs only enabled IDs. Keep the set current without rescanning all preferences per edit.
    fun observeEnabledChannels(ctx: Context, includeExternal: Boolean = true, onChanged: (Int) -> Unit): () -> Unit {
        val prefs = prefs(ctx)
        val ownPrefix = "$CHOICES${ctx.packageName}:"
        var hidden = emptySet<String>()
        val enabled = mutableSetOf<String>()
        fun tracked(key: String) = key.startsWith(if (includeExternal) CHOICES else ownPrefix)
        fun reload() {
            enabled.clear()
            prefs.all.forEach { (key, value) -> if (tracked(key) && value == true) enabled.add(key) }
        }
        fun publish() {
            onChanged(enabled.size - hidden.count { ownPrefix + it in enabled })
        }
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null) {
                reload()
                publish()
            } else if (tracked(key)) {
                val changed = if (prefs.getBoolean(key, false)) enabled.add(key) else enabled.remove(key)
                if (changed) publish()
            }
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        reload()
        val stop = NoopWristChannels.observeHidden(ctx, prefs) { hidden = it; publish() }
        return {
            stop()
            prefs.unregisterOnSharedPreferenceChangeListener(listener)
        }
    }

    private val channelOrder = compareBy(String.CASE_INSENSITIVE_ORDER) { row: WristAlertChannel -> row.label }
        .thenBy { it.id }

    private fun channelIndex(prefs: SharedPreferences, own: String, labels: Map<String, String>)
        : MutableMap<String, List<WristAlertChannel>> {
        val snapshot = prefs.all
        val names = mutableMapOf(own to labels.toMutableMap())
        for ((key, value) in snapshot) {
            if (!key.startsWith(NAMES) || value !is String) continue
            val suffix = key.removePrefix(NAMES)
            names.getOrPut(suffix.substringBefore(':')) { mutableMapOf() }
                .putIfAbsent(suffix.substringAfter(':'), value)
        }
        return names.mapValuesTo(mutableMapOf()) { (app, channels) ->
            channels.map { (id, label) ->
                val suffix = "$app:$id"
                WristAlertChannel(id, label, snapshot[CHOICES + suffix] == true,
                    BuzzPattern.fromStored(snapshot[PATTERNS + suffix] as? String))
            }.sortedWith(channelOrder)
        }
    }

    /** Subscribe on the main thread before loading so a concurrent notification cannot be lost. */
    suspend fun observeChannelIndex(
        ctx: Context,
        initialLabels: Map<String, String>,
        onChanged: (String, List<WristAlertChannel>) -> Unit,
    ): () -> Unit {
        val prefs = prefs(ctx)
        val own = ctx.packageName
        var hidden = emptySet<String>()
        var index = mutableMapOf<String, List<WristAlertChannel>>()
        fun publish(app: String) {
            val rows = index[app].orEmpty()
            onChanged(app, if (app == own) rows.filterNot { it.id in hidden } else rows)
        }
        var loading = true
        var dirty = false
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            val suffix = when {
                key == null -> null
                key.startsWith(NAMES) -> key.removePrefix(NAMES)
                key.startsWith(CHOICES) -> key.removePrefix(CHOICES)
                key.startsWith(PATTERNS) -> key.removePrefix(PATTERNS)
                else -> return@OnSharedPreferenceChangeListener
            }
            if (loading) {
                dirty = true
                return@OnSharedPreferenceChangeListener
            }
            if (suffix == null) {
                val previous = index.keys
                index = channelIndex(prefs, own, initialLabels)
                (previous + index.keys).forEach(::publish)
                return@OnSharedPreferenceChangeListener
            }
            val app = suffix.substringBefore(':')
            if (app != own && app !in prefs.getStringSet(SEEN_APPS, emptySet()).orEmpty()) {
                if (index.remove(app) != null) onChanged(app, emptyList())
                return@OnSharedPreferenceChangeListener
            }
            val id = suffix.substringAfter(':')
            val rows = index[app].orEmpty()
            val position = rows.indexOfFirst { it.id == id }
            val old = rows.getOrNull(position)
            val label = (if (app == own) initialLabels[id] else null) ?: prefs.getString(NAMES + suffix, null)
            val next = label?.let {
                WristAlertChannel(id, it, prefs.getBoolean(CHOICES + suffix, false),
                    BuzzPattern.fromStored(prefs.getString(PATTERNS + suffix, null)))
            }
            if (old == next) return@OnSharedPreferenceChangeListener
            index[app] = rows.toMutableList().apply {
                when {
                    next == null -> removeAt(position)
                    old == null -> add(next)
                    else -> set(position, next)
                }
                if (next != null && old?.label != next.label) sortWith(channelOrder)
            }
            publish(app)
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        val stop = try {
            do {
                dirty = false
                index = withContext(Dispatchers.IO) { channelIndex(prefs, own, initialLabels) }
            } while (dirty)
            loading = false
            index.keys.filterNot { it == own }.forEach(::publish)
            NoopWristChannels.observeHidden(ctx, prefs) { hidden = it; publish(own) }
        } catch (error: Throwable) {
            prefs.unregisterOnSharedPreferenceChangeListener(listener)
            throw error
        }
        return {
            stop()
            prefs.unregisterOnSharedPreferenceChangeListener(listener)
        }
    }

    @Synchronized
    fun removeApp(ctx: Context, id: String) {
        val prefs = prefs(ctx)
        val seen = prefs.getStringSet(SEEN_APPS, emptySet()).orEmpty()
        val edit = prefs.edit().putStringSet(SEEN_APPS, seen - id)
        edit.remove(APP_DEFAULT_PATTERN + id).remove(NEW_APP_PATTERN + id)
        val prefixes = listOf("$NAMES$id:", "$CHOICES$id:", "$PATTERNS$id:")
        for (key in prefs.all.keys) {
            if (prefixes.any { key.startsWith(it) }) edit.remove(key)
        }
        edit.apply()
    }
}
