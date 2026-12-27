package com.noop.notif

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.Settings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class QuietHoursTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun scheduleOpensTheSpecificRuleBeforeSystemFallbacks() {
        val intents = QuietHoursDnd.scheduleIntents("noop-rule", sdk = 35)
        assertEquals(Settings.ACTION_AUTOMATIC_ZEN_RULE_SETTINGS, intents.first().action)
        assertEquals("noop-rule", intents.first().getStringExtra(Settings.EXTRA_AUTOMATIC_ZEN_RULE_ID))
        assertEquals(QuietHoursDnd.scheduleIntents(null, sdk = 35).map { it.action }, intents.drop(1).map { it.action })
    }

    @Test fun olderAndroidOpensSchedulesThenGeneralDnd() {
        assertEquals(listOf("android.settings.ZEN_MODE_AUTOMATION_SETTINGS", "android.settings.ZEN_MODE_SETTINGS"),
            QuietHoursDnd.scheduleIntents("noop-rule", sdk = 34).map { it.action })
    }

    @Test fun opensOnlyThisAppsDndPageWhenAvailable() {
        val opened = mutableListOf<Intent>()
        assertTrue(QuietHoursDnd.openSettings(context) { opened.add(it) })
        assertEquals("android.settings.NOTIFICATION_POLICY_ACCESS_DETAIL_SETTINGS", opened.single().action)
        assertEquals("package:${context.packageName}", opened.single().dataString)
    }

    @Test fun fallsBackToTheStandardListWhenDetailsAreMissingOrRestricted() {
        for (failure in listOf(ActivityNotFoundException(), SecurityException())) {
            val attempts = mutableListOf<Intent>()
            assertTrue(QuietHoursDnd.openSettings(context) {
                attempts.add(it)
                if (attempts.size == 1) throw failure
            })
            assertEquals(2, attempts.size)
            assertEquals(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS, attempts.last().action)
            assertNull(attempts.last().data)
        }
        assertFalse(QuietHoursDnd.openSettings(context) { throw ActivityNotFoundException() })
    }

    // The window itself (the lead before bedtime, the end at the smart alarm or a confirmed wake, the limit after
    // waking, the next boundary across a clock change) is the core's `QuietHours`, pinned in StrandAnalytics'
    // `QuietHoursAlertTests` and NoopCore's `CoreWristTests`.
}
