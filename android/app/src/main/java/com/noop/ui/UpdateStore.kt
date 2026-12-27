package com.noop.ui

import com.noop.core.StudioText
import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors

// MARK: - UpdateItem
//
// Kotlin mirror of Strand/Data/UpdateStore.swift's `UpdateItem`. One entry in the "Updates inbox" —
// the bell in the Today header collects these. An item is either purely informational (a What's New
// note, a "new data" reading) or actionable (a deep link to a screen, or a dismissed Today card the
// user can restore). Everything stays on-device; nothing here is medical, identifying, or a verdict
// — just a calm log of what's new in the app and the data.

/** The flavour of update — drives the row's tinted icon and behaviour. Storage strings match the
 *  Swift `UpdateItem.Kind` raw values exactly, so a future export/import round-trips. */
enum class UpdateKind(val storageValue: String) {
    /** a Today info-card the user swiped into the inbox (restorable) */
    DISMISSED_CARD("dismissedCard"),

    /** a release note (seeded from AppChangelog on first run after an update) */
    WHATS_NEW("whatsNew"),

    /** new data arrived (e.g. "N days backfilled") — links to Trends */
    READING("reading"),

    /** a strap-side heads-up (low battery, sync) — informational */
    STRAP_ALERT("strapAlert"),

    /**
     * A NEWER RELEASE exists that this install does not have (#1659). Deliberately not [WHATS_NEW]: that
     * one means "here is what you just got", this one means "here is what you have not got yet", and
     * giving them the same row would make the bell ambiguous at the moment it matters most.
     */
    NEW_VERSION("newVersion");

    companion object {
        fun fromStorage(raw: String?): UpdateKind =
            entries.firstOrNull { it.storageValue == raw } ?: WHATS_NEW
    }
}

/**
 * One inbox entry. Mirrors the Swift `UpdateItem` struct field-for-field.
 *
 * @property deepLink Optional route key the inbox navigates to when tapped (null = purely
 *   informational). Matches a nav route string (e.g. "trends"); an unknown key just closes the sheet.
 * @property restorePayload For [UpdateKind.DISMISSED_CARD] only: the Today card id to restore (the
 *   stable suffix of the dismissed-flag pref key). "Restore to Today" flips that flag back.
 */
data class UpdateItem(
    val id: String = UUID.randomUUID().toString(),
    val kind: UpdateKind,
    val title: String,
    val message: String,
    /** Epoch millis the item was posted — drives newest-first ordering and the relative time. */
    val date: Long = System.currentTimeMillis(),
    val read: Boolean = false,
    val deepLink: String? = null,
    val restorePayload: String? = null,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("kind", kind.storageValue)
        put("title", title)
        put("message", message)
        put("date", date)
        put("read", read)
        if (deepLink != null) put("deepLink", deepLink)
        if (restorePayload != null) put("restorePayload", restorePayload)
    }

    companion object {
        fun fromJson(o: JSONObject): UpdateItem = UpdateItem(
            id = o.optString("id", UUID.randomUUID().toString()),
            kind = UpdateKind.fromStorage(if (o.has("kind")) o.optString("kind") else null),
            title = o.optString("title", ""),
            message = o.optString("message", ""),
            date = o.optLong("date", System.currentTimeMillis()),
            read = o.optBoolean("read", false),
            deepLink = if (o.has("deepLink")) o.optString("deepLink") else null,
            restorePayload = if (o.has("restorePayload")) o.optString("restorePayload") else null,
        )
    }
}

// MARK: - UpdateStore
//
// The bell's backing store: a single-user, on-device inbox of [UpdateItem]s persisted as a JSON array
// in SharedPreferences. Kotlin mirror of the Swift `UpdateStore` singleton — the same lightweight
// persist-the-whole-list-on-every-mutation approach, just over `org.json` instead of Codable. A
// process singleton ([from]) so any surface (the Today cards, the import path) posts to the SAME
// inbox the UI observes.
//
// The item list is a Compose `mutableStateListOf`, so reads in a composable recompose automatically
// on every mutation — the same snapshot-state idiom `AppearancePrefs`/`ChartStylePrefs` use for a
// scalar, here over a list.
//
// First-run seeding: posts the current What's New (AppChangelog.releases.first) once, tracking
// `lastSeededWhatsNewVersion` so the same version is never double-posted across launches.
class UpdateStore private constructor(private val prefs: SharedPreferences) {

    /** The inbox, in insertion order. Snapshot state — every `Palette`-style read recomposes on
     *  mutation. Newest-first ordering is derived at read time ([sortedItems]). */
    val items: androidx.compose.runtime.snapshots.SnapshotStateList<UpdateItem> = mutableStateListOf()

    /** A restore signal TodayScreen observes: set to a card id when "Restore to Today" is tapped, so
     *  the Today screen (which holds the dismissed flags in local state) can flip the matching flag
     *  back. Cleared by the observer once handled. Mirrors the Swift `restoreRequest`. */
    var restoreRequest: String? by mutableStateOf(null)

    /** The app's own messages (`CoreMessages`, messages page step A), newest first, as the page shows them. The
     *  list itself is the core's JSON under [KEY_MESSAGES]; this is its visible part, snapshot state so the bell
     *  and the page recompose. Mirrors the Swift `UpdateStore.messages`. */
    val messages: androidx.compose.runtime.snapshots.SnapshotStateList<com.noop.core.CoreMessages.Row> = mutableStateListOf()

    /** Moves on every change of the messages, a letter's coach words included, so an open letter reads itself again.
     *  0 until the list was read once. */
    var messagesRevision by androidx.compose.runtime.mutableIntStateOf(0)
        private set

    @Volatile private var messagesRead = false
    @Volatile private var readQueued = false

    /** The store's own thread for core calls asked for on the main thread, one after another in their order. */
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "updates-inbox").apply { isDaemon = true } }

    init {
        load()
    }

    private fun onMain() = Looper.myLooper() != null && Looper.myLooper() == Looper.getMainLooper()

    /**
     * The first read of the messages, which waits for the core: seconds while the app opens. A background caller gets
     * the store with them read. The main thread never waits (`NoopRoot` asks for the store in the app's first moments,
     * and waiting there froze it): the list follows, and [unreadCount] uses the last known count until then.
     */
    private fun readMessagesFirst() {
        if (messagesRead) return
        if (!onMain()) return readMessagesOnce()
        if (readQueued) return
        readQueued = true
        // Posted, so a composition that is making this store is applied before another thread writes its state.
        Handler(Looper.getMainLooper()).post { worker.execute { readMessagesOnce(); readQueued = false } }
    }

    @Synchronized
    private fun readMessagesOnce() {
        if (!messagesRead) runCatching { refreshMessages() }
    }

    /** Runs a change of the messages, a core call: at once off the main thread, else on [worker]. */
    private fun change(edit: () -> Unit) {
        if (onMain()) worker.execute { runCatching { changeNow(edit) } } else changeNow(edit)
    }

    @Synchronized
    private fun changeNow(edit: () -> Unit) {
        readMessagesOnce()
        edit()
    }

    // MARK: Derived

    /** Items newest-first (the inbox list order). */
    val sortedItems: List<UpdateItem> get() = items.sortedByDescending { it.date }

    /** How many unread — drives the bell badge. */
    val unreadCount: Int
        // Until the messages are read, the count they had last: the bell asks as the app opens.
        get() = items.count { !it.read } +
            if (messagesRevision == 0) prefs.getInt(KEY_MESSAGES_UNREAD, 0) else messages.count { !it.read }

    // MARK: Mutations

    /** Add a new item (unread). Informational rows ([UpdateKind.READING]/[UpdateKind.WHATS_NEW]) are
     *  deduped and capped (#521): an identical informational post (same kind + deepLink) within
     *  [DEDUP_WINDOW_MS] of an existing one just refreshes that row's date (and re-arms its unread badge)
     *  instead of appending a duplicate, and the informational backlog is trimmed to [MAX_ITEMS] newest.
     *  Actionable rows ([UpdateKind.DISMISSED_CARD]/[UpdateKind.STRAP_ALERT]) always append and are never
     *  auto-evicted. Mirrors the Swift `UpdateStore.post`. */
    fun post(item: UpdateItem) {
        val dup = if (isInformational(item.kind)) {
            items.indexOfFirst {
                it.kind == item.kind && it.deepLink == item.deepLink &&
                    (item.date - it.date) in 0 until DEDUP_WINDOW_MS
            }
        } else -1
        if (dup >= 0) {
            // Collapse into the existing row: bump its date + message, re-mark unread so the badge shows.
            items[dup] = items[dup].copy(
                title = item.title, message = item.message, date = item.date, read = false,
            )
        } else {
            items.add(item)
        }
        evictOverflow()
        persist()
    }

    private fun isInformational(kind: UpdateKind): Boolean =
        // NEW_VERSION is informational: it dedupes and is evictable like the others. It cannot spam on its
        // own (UpdateAvailability posts once per version), but a user who ignores several releases should
        // not have them crowd out the actionable rows.
        kind == UpdateKind.READING || kind == UpdateKind.WHATS_NEW || kind == UpdateKind.NEW_VERSION

    /** Trim the informational backlog to the newest [MAX_ITEMS]. Actionable rows
     *  ([UpdateKind.DISMISSED_CARD]/[UpdateKind.STRAP_ALERT]) are exempt — only READING/WHATS_NEW are
     *  auto-evicted, oldest first. Mirrors the Swift `evictOverflow`. */
    private fun evictOverflow() {
        val informationalCount = items.count { isInformational(it.kind) }
        if (informationalCount <= MAX_ITEMS) return
        var toRemove = informationalCount - MAX_ITEMS
        val removeIds = mutableSetOf<String>()
        for (it in items.sortedBy { it.date }) {           // oldest first
            if (toRemove <= 0) break
            if (isInformational(it.kind)) {
                removeIds.add(it.id)
                toRemove--
            }
        }
        if (removeIds.isNotEmpty()) items.removeAll { it.id in removeIds }
    }

    /** Mark one item read (no-op if already read / not found). */
    fun markRead(id: String) {
        val i = items.indexOfFirst { it.id == id }
        if (i < 0 || items[i].read) return
        items[i] = items[i].copy(read = true)
        persist()
    }

    /** Mark every item read, the messages with them. */
    fun markAllRead() {
        change { if (messages.any { !it.read }) updateMessages(com.noop.core.CoreMessages.readAll(messageInbox())) }
        if (items.none { !it.read }) return
        for (i in items.indices) {
            if (!items[i].read) items[i] = items[i].copy(read = true)
        }
        persist()
    }

    /** Remove one item (e.g. after restoring a dismissed card). */
    fun remove(id: String) {
        val removed = items.removeAll { it.id == id }
        if (removed) persist()
    }

    /** Empty the inbox; the messages on it are put away. */
    fun clearAll() {
        messages.toList().forEach { dismissMessage(it.id) }
        if (items.isEmpty()) return
        items.clear()
        persist()
    }

    // MARK: Messages

    private fun messageInbox(): String? = prefs.getString(KEY_MESSAGES, null)

    /** Stores the core's new list and redraws what the page shows. */
    @Synchronized
    private fun updateMessages(inbox: String?) {
        if (inbox == null) return
        prefs.edit().putString(KEY_MESSAGES, inbox).apply()
        refreshMessages()
    }

    /** Replaces the messages on the page in one step: this runs beside the main thread, and a screen drawn between
     *  the clearing and the filling would take the bell away for a moment. */
    internal fun show(rows: List<com.noop.core.CoreMessages.Row>) = Snapshot.withMutableSnapshot {
        messages.clear()
        messages.addAll(rows)
        messagesRevision++
    }

    /** Re-reads the visible messages (expired ones leave). */
    @Synchronized
    fun refreshMessages() {
        val listed = com.noop.core.CoreMessages.list(messageInbox()) ?: return
        show(listed.rows)
        messagesRead = true
        prefs.edit().putInt(KEY_MESSAGES_UNREAD, listed.rows.count { !it.read }).apply()
    }

    /** Removes the letter one answer to a suggestion or experiment settles, and only that one
     *  (`PatternSuggestionsText.answeredLetterPrefix`, the same rule as the iPhone). */
    fun removeAnsweredLetter(id: String, action: String) =
        updateMessages(com.noop.core.CoreMessages.removeAnswered(messageInbox(), id, action))

    /**
     * Adds a message of [kind] to the page, or refreshes today's one; null when the core cannot answer. The answer
     * carries the words and the budget kind the caller asks `CoreRhythm.decide` with. Mirrors the Swift
     * `UpdateStore.postMessage`.
     */
    @Synchronized
    fun postMessage(kind: String, numbers: Map<String, Number> = emptyMap(), id: String? = null,
                    title: String? = null, body: String? = null): com.noop.core.CoreMessages.Posted? {
        val posted = com.noop.core.CoreMessages.post(messageInbox(), kind, numbers, id, title, body) ?: return null
        updateMessages(posted.inbox)
        return posted
    }

    fun markMessageRead(id: String) = change {
        if (messages.any { it.id == id && !it.read }) updateMessages(com.noop.core.CoreMessages.read(messageInbox(), id))
    }

    /** The letter [id] laid out for its page (`CoachLetter`), or null. */
    fun letter(id: String, coachName: String): com.noop.core.CoreMessages.Letter? =
        com.noop.core.CoreMessages.letter(messageInbox(), id, coachName)

    /** The unread letter to open by itself now, marked so it opens once (iOS `UpdateStore.popupLetter`). */
    @Synchronized
    fun popupLetter(mode: String): String? {
        val (inbox, id) = com.noop.core.CoreMessages.popupLetter(messageInbox(), mode) ?: return null
        updateMessages(inbox)
        return id
    }

    /** Puts a daily letter's new list in place (`coach.dailyLetter` posted it). */
    fun storeInbox(inbox: String) = updateMessages(inbox)

    /** The raw list the core reads, for a core call that posts into it. */
    fun inboxJson(): String? = messageInbox()

    /** Posts a written daily letter into the list as it is now and stores it. */
    @Synchronized
    fun postDailyLetter(draft: com.noop.core.CoreCoach.DailyLetterDraft): com.noop.core.CoreCoach.DailyLetter? {
        val letter = com.noop.core.CoreCoach.postDailyLetter(messageInbox(), draft) ?: return null
        updateMessages(letter.inbox)
        return letter
    }

    /** Keeps the answer on the letter and returns the journal row and day it belongs to. */
    @Synchronized
    fun answerLetterQuestion(id: String, yes: Boolean): com.noop.core.CoreMessages.Answered? {
        val a = com.noop.core.CoreMessages.answerQuestion(messageInbox(), id, yes) ?: return null
        updateMessages(a.inbox)
        return a
    }

    /** Stores the coach's own words for a letter. */
    fun setLetterText(id: String, text: String) =
        updateMessages(com.noop.core.CoreMessages.setLetterText(messageInbox(), id, text))

    /** Puts a message away: it leaves the page and a repeat the same day stays away. */
    fun dismissMessage(id: String) = change { updateMessages(com.noop.core.CoreMessages.dismiss(messageInbox(), id)) }

    /** Takes every message of [kind] off the page, for a fact that stopped being true (a full strap that drained). */
    fun removeMessages(kind: String) = change {
        if (messages.any { it.kind == kind }) updateMessages(com.noop.core.CoreMessages.remove(messageInbox(), kind))
    }

    // MARK: Seeding

    /**
     * Post the current What's New as a [UpdateKind.WHATS_NEW] item ONCE per version. Idempotent:
     * tracks the last version it seeded in prefs, so a relaunch on the same version never
     * double-posts. Call on app start, after the changelog version is known. Mirrors the Swift
     * `seedWhatsNewIfNeeded`.
     */
    fun seedWhatsNewIfNeeded(
        version: String = AppChangelog.CURRENT_VERSION,
        title: String = AppChangelog.releases.firstOrNull()?.title ?: "",
    ) {
        if (version.isEmpty()) return
        if (prefs.getString(KEY_LAST_SEEDED, null) == version) return
        // Mark seeded FIRST so a re-entrant call (or a crash mid-post) can't double-post this version.
        prefs.edit().putString(KEY_LAST_SEEDED, version).apply()

        post(
            UpdateItem(
                kind = UpdateKind.WHATS_NEW,
                title = if (title.isEmpty()) StudioText.t("What's new in NOOP %@", version) else title,
                message = StudioText.t("NOOP %@ is here. Tap to read what is new.", version),
                // #984: this row promised "tap to read what's new" while carrying NO deep link, so the
                // tap resolved to nothing and only marked it read. Every release since the inbox shipped
                // has posted an entry that could not be opened.
                deepLink = WHATS_NEW_DEEP_LINK,
            ),
        )
    }

    // MARK: Persistence

    private fun load() {
        items.clear()
        val raw = prefs.getString(KEY_ITEMS, null) ?: return
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            items.add(UpdateItem.fromJson(o))
        }
    }

    private fun persist() {
        val arr = JSONArray()
        items.forEach { arr.put(it.toJson()) }
        prefs.edit().putString(KEY_ITEMS, arr.toString()).apply()
    }

    companion object {
        private const val FILE = "noop_updates"
        private const val KEY_ITEMS = "updates.items"
        /** The core's message list (`AppMessageInbox.key`), the same key the iPhone keeps it under. */
        private const val KEY_MESSAGES = "messages.inbox"
        /** How many messages were unread at the last read, for [unreadCount] before the first one of a process. */
        private const val KEY_MESSAGES_UNREAD = "messages.unread"
        private const val KEY_LAST_SEEDED = "updates.lastSeededWhatsNewVersion"

        /** Deep-link key a What's New row routes to (#984). The inbox's `onDeepLink` receives it; any key the
         *  host does not know is ignored, so this must stay in step with it. */
        const val WHATS_NEW_DEEP_LINK = "whatsNew"

        /**
         * What a tap on [item] should open, or null when the row is purely informational (#984).
         *
         * Pure and separate from the Compose row so the rule is unit-testable — the store's own I/O is
         * SharedPreferences + org.json and therefore not reachable from a plain JVM test (same
         * constraint `NapStoreTest` documents), so this is the part of the fix that CAN be pinned.
         *
         * The kind fallback exists for rows posted BEFORE the fix: a What's New item already sitting in
         * someone's inbox carries no `deepLink`, and without this it would stay inert until the next
         * release replaced it. New rows carry the key themselves.
         */
        fun deepLinkTarget(item: UpdateItem): String? =
            item.deepLink ?: WHATS_NEW_DEEP_LINK.takeIf { item.kind == UpdateKind.WHATS_NEW }

        /** Inbox guard-rails (#521). Cap the informational ([UpdateKind.READING]/[WHATS_NEW]) backlog and
         *  collapse an identical informational post landing within this window into the existing row, so
         *  background recompute ticks can't grow the inbox unbounded or re-post the same row on a loop. */
        private const val MAX_ITEMS = 50
        private const val DEDUP_WINDOW_MS = 30L * 60L * 1000L   // 30 minutes

        @Volatile
        private var instance: UpdateStore? = null

        /** The app-wide instance, so non-UI code (an import-complete path) posts to the SAME inbox
         *  the UI observes. Matches the `ProfileStore.from` / `SmartAlarmStore.from` accessor shape. */
        fun from(context: Context): UpdateStore =
            // The core is asked outside the lock, so the main thread never waits here for a background caller's read.
            held(context).also { it.readMessagesFirst() }

        /** Makes the instance without asking the core, so its state is older than any screen ([SharedUiState]). */
        internal fun prepare(context: Context) { held(context) }

        private fun held(context: Context): UpdateStore = instance ?: synchronized(this) {
            instance ?: UpdateStore(
                context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE),
            ).also { instance = it }
        }
    }
}
