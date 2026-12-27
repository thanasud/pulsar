package com.noop.notif

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat

/** Notification listener access is independent of permission to post NOOP's own notifications. */
internal object WristAlertAccess {
    private fun listener(context: Context) = ComponentName(context, NoopNotificationListener::class.java)

    fun granted(context: Context): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            context.getSystemService(NotificationManager::class.java)
                ?.isNotificationListenerAccessGranted(listener(context)) == true
        } else {
            // Android 8.0 only exposes package-level access through AndroidX. NOOP has one listener.
            context.packageName in NotificationManagerCompat.getEnabledListenerPackages(context)
        }
    } catch (_: SecurityException) {
        false
    }

    fun openSettings(context: Context, launch: (Intent) -> Unit): Boolean {
        fun tryOpen(intent: Intent): Boolean = try {
            launch(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val detail = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, listener(context).flattenToString())
            if (tryOpen(detail)) return true
        }
        return tryOpen(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
    }
}
