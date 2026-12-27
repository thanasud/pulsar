package com.noop.notif

import android.app.Application
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.provider.Settings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class WristAlertAccessTest {
    private val context get() = RuntimeEnvironment.getApplication()
    private val listener get() = ComponentName(context, NoopNotificationListener::class.java)
    private val enabled get() = NotifPrefs.getBool(context, NotifPrefs.MASTER, false)

    private fun grant(value: Boolean) {
        shadowOf(context.getSystemService(NotificationManager::class.java)!!)
            .setNotificationListenerAccessGranted(listener, value)
    }

    @Test
    fun listenerAccessIsIndependentOfMasterAndChannelChoices() {
        grant(false)
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        NotifPrefs.setChannelEnabled(context, "example", "news", true)
        assertFalse(WristAlertAccess.granted(context))
        assertTrue(enabled)
        grant(true)
        assertTrue(WristAlertAccess.granted(context))
        grant(false)
        assertFalse(WristAlertAccess.granted(context))
        assertTrue(enabled)
        assertTrue(NotifPrefs.channelEnabled(context, "example", "news"))
        NotifPrefs.setBool(context, NotifPrefs.MASTER, false)
        grant(true)
        assertTrue(WristAlertAccess.granted(context))
        assertFalse(enabled)
    }

    @Test
    fun opensTheListenerDetailsAndFallsBackToTheListWhenUnavailable() {
        val intents = mutableListOf<Intent>()
        assertTrue(WristAlertAccess.openSettings(context) {
            intents.add(it)
            if (intents.size == 1) throw ActivityNotFoundException()
        })
        assertEquals(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS, intents.first().action)
        assertEquals(listener.flattenToString(),
            intents.first().getStringExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME))
        assertEquals(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS, intents.last().action)
        assertEquals(2, intents.size)
    }

    @Test
    fun unavailableSettingsPreserveMaster() {
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        assertFalse(WristAlertAccess.openSettings(context) { throw SecurityException() })
        assertTrue(enabled)
    }
}
