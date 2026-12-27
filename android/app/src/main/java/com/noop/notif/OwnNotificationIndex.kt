package com.noop.notif

import android.app.NotificationManager
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification

/** Only routing metadata is retained. A replacement can reuse the same Android notification key. */
internal data class OwnPost(val key: String, val channel: String, val postedAt: Long)

internal fun StatusBarNotification.ownKey() = AlertKey(AlertSource.Own, id.toString(), tag)

private fun StatusBarNotification.metadata() = OwnPost(key, notification.channelId.orEmpty(), postTime)

/** Listener events cover live posts. Without access, queued checks share one short-lived snapshot. */
internal class OwnNotificationIndex(private val handler: Handler) {
    private val observed = mutableMapOf<AlertKey, OwnPost>()
    private var snapshot: MutableMap<AlertKey, OwnPost>? = null
    private var connected = false

    fun listenerConnected(value: Boolean) {
        connected = value
        observed.clear()
        snapshot = null
    }

    fun posted(post: StatusBarNotification) {
        if (!connected) return
        observed[post.ownKey()] = post.metadata()
        snapshot = null
    }

    fun invalidate(key: AlertKey, replacing: Boolean = false) {
        observed.remove(key)
        if (replacing) snapshot = null else snapshot?.remove(key)
    }

    fun removed(post: StatusBarNotification): Boolean {
        val key = post.ownKey()
        val current = observed[key] ?: snapshot?.get(key)
        if (current != null && current.postedAt > post.postTime) return false
        invalidate(key)
        return true
    }

    fun find(manager: NotificationManager, key: AlertKey): OwnPost? =
        find(key) { manager.activeNotifications }

    internal fun find(key: AlertKey, read: () -> Array<StatusBarNotification>): OwnPost? {
        // BLE callbacks outside the main looper must never race listener updates or reuse stale state.
        if (Looper.myLooper() != handler.looper) {
            return runCatching { read().firstOrNull { it.ownKey() == key }?.metadata() }.getOrNull()
        }
        observed[key]?.let { return it }
        val current = snapshot ?: run {
            val posts = runCatching {
                read().associateTo(mutableMapOf()) { it.ownKey() to it.metadata() }
            }.getOrElse { mutableMapOf() }
            snapshot = posts
            // Discard before the next batch. Never carry a positive result over a repeat delay.
            handler.post { if (snapshot === posts) snapshot = null }
            posts
        }
        return current[key]
    }
}
