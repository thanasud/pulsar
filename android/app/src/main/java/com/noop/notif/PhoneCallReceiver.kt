package com.noop.notif

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import com.noop.NoopApplication
import com.noop.ble.LiveState

/** Only call state is needed. Never read the incoming number, contacts or call log. */
class PhoneCallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        val app = context.applicationContext as? NoopApplication ?: return
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE)
        // Always release a silenced call even if the user turned alerts off while it rang.
        if (!PhoneCallAlerts.priority.ringing && (state != TelephonyManager.EXTRA_STATE_RINGING ||
                !PhoneCallAlerts.enabled(app) || !NotifPrefs.getBool(app, NotifPrefs.MASTER, false))) return
        // Without a client nothing is connected that could buzz; only the ringing state is kept.
        val ble = app.bleIfBuilt
        PhoneCallAlerts.update(app, state, ble?.wristAlerts) { ble?.state?.value ?: LiveState() }
    }
}

/** Phone broadcasts and notification listener callbacks both run on the main thread. */
internal class CallAlertPriority {
    private val handler = Handler(Looper.getMainLooper())
    private inner class Pending(val id: String, var play: () -> Unit) : Runnable {
        override fun run() {
            pending.remove(id)
            play()
        }
    }
    private val pending = mutableMapOf<String, Pending>()
    // Written on the main thread; also read by a repeating alert's presence check on the repeater's worker.
    @Volatile var ringing = false
        private set

    fun setRingingState(active: Boolean) {
        ringing = active
        if (active) clearPending()
    }

    fun cancel(id: String) {
        pending.remove(id)?.let { handler.removeCallbacks(it) }
    }

    fun clearPending() {
        pending.values.forEach { handler.removeCallbacks(it) }
        pending.clear()
    }

    fun post(id: String, waitForPhone: Boolean, play: () -> Unit) {
        if (!waitForPhone) {
            cancel(id)
            play()
            return
        }
        if (ringing) return
        // Replace updates without extending the wait indefinitely.
        pending.getOrPut(id) {
            Pending(id, play).also { handler.postDelayed(it, 500L) }
        }.play = play
    }
}

internal object PhoneCallAlerts {
    val priority = CallAlertPriority()
    private val key = AlertKey(AlertSource.Phone, NotifPrefs.PHONE_CALLS)

    fun granted(context: Context) = ContextCompat.checkSelfPermission(
        context, Manifest.permission.READ_PHONE_STATE,
    ) == PackageManager.PERMISSION_GRANTED

    fun enabled(context: Context) = granted(context) && NotifPrefs.getBool(
        context, NotifPrefs.PHONE_CALLS, false,
    )

    fun pattern(context: Context): BuzzPattern {
        val prefs = NotifPrefs.prefs(context)
        prefs.getString(NotifPrefs.PHONE_PATTERN, null)?.let { return BuzzPattern.fromStored(it) }
        val old = prefs.getString("notif.calls.pattern", null) ?: return BuzzPattern.UntilDismissed
        return BuzzPattern.UntilDismissed.copy(loops = BuzzPattern.fromStored(old).loops)
    }

    fun setPattern(context: Context, pattern: BuzzPattern) {
        NotifPrefs.prefs(context).edit().putString(NotifPrefs.PHONE_PATTERN, pattern.encoded).apply()
    }

    fun update(context: Context, state: String?, alerts: WristAlertRepeater?, live: () -> LiveState) {
        priority.setRingingState(state == TelephonyManager.EXTRA_STATE_RINGING)
        when (state) {
            TelephonyManager.EXTRA_STATE_RINGING -> alerts?.play(key, key.id) {
                val strap = live()
                if (strap.connected && strap.bonded && enabled(context) &&
                    WristAlertPolicy.canBuzz(context, strap.worn)
                ) pattern(context) else null
            }
            TelephonyManager.EXTRA_STATE_OFFHOOK, TelephonyManager.EXTRA_STATE_IDLE -> alerts?.remove(key)
        }
    }
}
