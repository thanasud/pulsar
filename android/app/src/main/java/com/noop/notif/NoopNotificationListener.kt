package com.noop.notif

import android.app.Notification
import android.content.Context
import android.os.Build
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import androidx.core.app.NotificationCompat
import com.noop.NoopApplication
import com.noop.core.CoreWrist

/** Mirrors selected channels using notification metadata without reading message or caller text. */
class NoopNotificationListener : NotificationListenerService() {

    private var alerts: WristAlertRepeater? = null
    private val ringingKeys = mutableSetOf<String>()
    // Posts already shown since the listener connected, so an update in place is told from a first post.
    private val shownKeys = mutableSetOf<String>()

    override fun onListenerConnected() {
        super.onListenerConnected()
        WristNotifications.listenerConnected(true)
        // Posts already on screen count as shown, so their next update in place is not taken for a first post.
        runCatching { activeNotifications?.forEach { shownKeys.add(it.key) } }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return WristNotifications.removed(sbn)
        PhoneCallAlerts.priority.cancel(sbn.key)
        ringingKeys.remove(sbn.key)
        shownKeys.remove(sbn.key)
        // "Until dismissed" ends here: the post went away.
        alerts?.remove(AlertKey(AlertSource.External, sbn.key))
    }

    private fun clearExternal() {
        PhoneCallAlerts.priority.clearPending()
        ringingKeys.clear()
        shownKeys.clear()
        alerts?.clear(AlertSource.External)
    }

    override fun onListenerDisconnected() {
        WristNotifications.listenerConnected(false)
        clearExternal()
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        WristNotifications.listenerConnected(false)
        clearExternal()
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) = onNotificationPosted(sbn, null)

    override fun onNotificationPosted(sbn: StatusBarNotification, rankingMap: RankingMap?) {
        val ctx = applicationContext
        if (sbn.packageName == ctx.packageName) return WristNotifications.observed(sbn)
        val n = sbn.notification ?: return

        if (!NotifPrefs.getBool(ctx, NotifPrefs.MASTER, false)) {
            clearExternal()
            return
        }

        // Discover every post, including calls, alarms, summaries and ongoing notifications.
        val ranking = Ranking()
        val channel = if (rankingMap?.getRanking(sbn.key, ranking) == true) ranking.channel else null
        val channelId = channel?.id ?: n.channelId.orEmpty()
        val app = sbn.packageName
        val key = AlertKey(AlertSource.External, sbn.key)
        val call = callNotification(n)
        val incoming = call == CallNotification.INCOMING
        // An answered call may reuse the ringing key even on a different channel.
        if (!incoming && ringingKeys.remove(sbn.key)) alerts?.remove(key)
        discoverChannel(ctx, app, channelId, channel?.name?.toString(), n, call)
        // Android binds this listener as the process starts, so it never builds the client: that waits for the core on
        // the main thread the opening app needs. Without one no strap is linked, and nothing below could buzz.
        val ble = (application as? NoopApplication)?.bleIfBuilt
        ble?.let { alerts = it.wristAlerts }
        if (incoming) ringingKeys.add(sbn.key)
        // The post's facts for the core: a group summary never buzzes, a status post or one that asked to alert once
        // only when it first appears.
        val post = CoreWrist.Post(
            update = !shownKeys.add(sbn.key),
            groupSummary = n.flags and Notification.FLAG_GROUP_SUMMARY != 0,
            ongoing = n.flags and (Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE) != 0,
            onlyAlertOnce = n.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0,
        )
        if (ble == null) return
        when (WristAlertPolicy.arrival(ctx, app, channelId, ble.state.value, post)) {
            "buzz" -> Unit
            "keep" -> return
            else -> return alerts?.remove(key) ?: Unit
        }
        // Call before message: a call post waits for the phone's own ringing alert (`WristAlertPolicy.waitsForPhone`).
        val phoneAlerts = PhoneCallAlerts.enabled(ctx)
        val waitForPhone = CoreWrist.waitsForPhone(incoming = incoming, untyped = n.untypedCall(call),
                                                   phoneCallAlerts = phoneAlerts) ?: false
        if (waitForPhone && PhoneCallAlerts.priority.ringing) alerts?.remove(key)
        PhoneCallAlerts.priority.post(key.id, waitForPhone) {
            ble.playChannelAlert(app, channelId, key = key, present = {
                CoreWrist.mayBuzzBesideCall(waitForPhone, PhoneCallAlerts.priority.ringing,
                                            PhoneCallAlerts.enabled(ctx)) ?: false
            }, dismiss = {
                try {
                    cancelNotification(key.id)
                } catch (_: SecurityException) {
                    Log.w("WristAlerts", "Android denied notification dismissal")
                }
            })
        }
    }
}

internal fun discoverChannel(
    ctx: Context, app: String, channelId: String, channelName: String?,
    n: Notification, call: CallNotification,
) {
    val legacyPattern = NotificationMigration.inheritedPattern(ctx, app, n, call)
    NotifPrefs.rememberApp(ctx, app, channelId, channelName, legacyPattern)
}

internal enum class CallNotification { INCOMING, OTHER_CALL, NON_CALL }

internal fun callNotification(notification: Notification): CallNotification {
    val callType = if (Build.VERSION.SDK_INT >= 34) {
        notification.extras?.getInt(Notification.EXTRA_CALL_TYPE) ?: Notification.CallStyle.CALL_TYPE_UNKNOWN
    } else 0
    if (Build.VERSION.SDK_INT >= 34 && callType == Notification.CallStyle.CALL_TYPE_INCOMING &&
        notification.flags and Notification.FLAG_GROUP_SUMMARY == 0
    ) return CallNotification.INCOMING
    return if (callType != 0 || notification.category == Notification.CATEGORY_CALL) CallNotification.OTHER_CALL
    else CallNotification.NON_CALL
}

// Some diallers share a channel and omit the call type: a call post without it. Explicit ongoing calls carry theirs.
internal fun Notification.untypedCall(call: CallNotification): Boolean =
    call == CallNotification.OTHER_CALL &&
        extras?.getInt(NotificationCompat.EXTRA_CALL_TYPE) == NotificationCompat.CallStyle.CALL_TYPE_UNKNOWN
