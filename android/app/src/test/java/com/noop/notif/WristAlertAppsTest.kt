package com.noop.notif

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.os.Process
import android.telecom.TelecomManager
import android.service.notification.StatusBarNotification
import com.noop.alarm.SmartAlarmReceiver
import com.noop.alarm.SmartAlarmStore
import com.noop.analytics.SedentaryDetector
import com.noop.ble.LiveState
import com.noop.ui.BiofeedbackPrefs
import com.noop.ui.forge.RestNotification
import com.noop.ui.HapticPrefs
import com.noop.ui.InactivityPrefs
import com.noop.ui.NoopPrefs
import com.noop.ui.notificationAppLabel
import com.noop.ui.notificationApps
import com.noop.ui.ownChannelListIndex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class WristAlertAppsTest {
    private val context get() = RuntimeEnvironment.getApplication()

    private fun observeChannels(
        app: String, labels: Map<String, String> = emptyMap(), update: (List<WristAlertChannel>) -> Unit,
    ) = kotlinx.coroutines.runBlocking { NotifPrefs.observeChannelIndex(context, labels) { id, rows -> if (id == app) update(rows) } }

    private fun NotificationManager.activeKey(tag: String?, id: Int, channel: String) =
        activeNotifications.firstOrNull { it.id == id && it.tag == tag && it.notification.channelId == channel }?.key

    @Test
    fun bulkCancelIncludesOldUntaggedPostsButNotUnrelatedChannels() {
        val manager = context.getSystemService(NotificationManager::class.java)!!
        fun notification(channel: String): Notification {
            manager.createNotificationChannel(NotificationChannel(channel, channel, NotificationManager.IMPORTANCE_DEFAULT))
            return Notification.Builder(context, channel).setSmallIcon(android.R.drawable.ic_dialog_info).build()
        }
        WristNotifications.post(context, 1, notification("coach"))
        WristNotifications.post(context, "coach", 2, notification("coach"))
        WristNotifications.post(context, 2, notification("other"))
        WristNotifications.cancelChannel(context, "coach", 1, 2)
        assertNull(manager.activeKey(null, 1, "coach"))
        assertNull(manager.activeKey("coach", 2, "coach"))
        assertTrue(manager.activeKey(null, 2, "other") != null)
    }

    @Test
    fun blockedPhoneNudgesStillUseTheWristChannelWithoutDoubleDelivery() {
        val manager = context.getSystemService(NotificationManager::class.java)!!
        val channels = listOf(InactivityNotifier.CHANNEL_ID, StressCheckInNotifier.CHANNEL_ID)
        val direct = mutableListOf<String>()
        for ((id, channel) in channels.withIndex()) {
            manager.createNotificationChannel(NotificationChannel(channel, channel, NotificationManager.IMPORTANCE_DEFAULT))
            val notification = Notification.Builder(context, channel).setSmallIcon(android.R.drawable.ic_dialog_info).build()
            shadowOf(manager).setNotificationsEnabled(false)
            WristNotifications.nudge(context, id, notification) { direct.add(it) }
            assertNull(manager.activeKey(null, id, channel))
            shadowOf(manager).setNotificationsEnabled(true)
            WristNotifications.nudge(context, id, notification) { direct.add(it) }
            assertTrue(manager.activeKey(null, id, channel) != null)
        }
        assertEquals(channels, direct)
    }

    @Test
    fun channelTagSeparatesFoodRemindersFromConnectionAndIllnessIds() {
        val manager = context.getSystemService(NotificationManager::class.java)!!
        val food = com.noop.ui.forge.FoodReminderWorker.CHANNEL
        fun notification(channel: String): Notification {
            manager.createNotificationChannel(NotificationChannel(channel, channel, NotificationManager.IMPORTANCE_DEFAULT))
            return Notification.Builder(context, channel).setSmallIcon(android.R.drawable.ic_dialog_info).build()
        }
        for (id in listOf(4201, 4202)) {
            WristNotifications.post(context, id, notification("existing"))
            WristNotifications.post(context, food, id, notification(food))
            assertTrue(manager.activeKey(food, id, food) != null)
            WristNotifications.cancel(context, id, food)
            assertNull(manager.activeKey(food, id, food))
            assertTrue(manager.activeKey(null, id, "existing") != null)
        }
    }

    @Test
    fun ownPostsCanBeTrackedByTagWithoutListenerAccess() {
        val manager = context.getSystemService(NotificationManager::class.java)!!
        val channel = "own-test"
        manager.createNotificationChannel(NotificationChannel(channel, "Own", NotificationManager.IMPORTANCE_DEFAULT))
        val notification = Notification.Builder(context, channel).setSmallIcon(android.R.drawable.ic_dialog_info).build()
        WristNotifications.post(context, "first", 0, notification)
        WristNotifications.post(context, "second", 0, notification)
        assertTrue(manager.activeKey("first", 0, channel) != null)
        assertNull(manager.activeKey("first", 0, "other"))
        manager.cancel("first", 0)
        assertNull(manager.activeKey("first", 0, channel))
        assertTrue(manager.activeKey("second", 0, channel) != null)
    }

    @Test
    fun withoutAccessOnlyOwnEnabledChannelsCountAndTheListenerIgnoresOwnPosts() {
        val own = context.packageName
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        NotifPrefs.setChannelEnabled(context, APP, "news", true)
        var count = 0
        val stop = NotifPrefs.observeEnabledChannels(context, includeExternal = false) { count = it }
        val service = Robolectric.buildService(NoopNotificationListener::class.java).create()
        try {
            val initial = count
            NotifPrefs.setChannelEnabled(context, APP, "chat", true)
            assertEquals(initial, count)
            NotifPrefs.setChannelEnabled(context, own, "local", true)
            assertEquals(initial + 1, count)
            service.get().onNotificationPosted(StatusBarNotification(own, own, 1, null, 10001, 0, 0,
                Notification.Builder(context, "local").build(), Process.myUserHandle(), 0L))
            NotifPrefs.observeApps(context) { assertFalse(own in it) }.invoke()
            assertTrue(NotifPrefs.channelEnabled(context, APP, "news"))
        } finally {
            service.destroy()
            stop()
        }
    }

    @Test
    fun shortcutUsesTheDisplayedChannelOrderAndSkipsMissingTargets() {
        val rows = listOf("b", "a").map { WristAlertChannel(it, "Same name", false, BuzzPattern.Single) }
        assertEquals(3, ownChannelListIndex(rows, "b"))
        assertEquals(4, ownChannelListIndex(rows, "a"))
        assertNull(ownChannelListIndex(rows, "hidden"))
        assertNull(ownChannelListIndex(emptyList(), "b"))
    }

    @Test
    fun shortcutObservesOnlyItsOwnChannelUntilDisposed() {
        val id = ScheduledReportNotifier.CHANNEL_ID
        val own = context.packageName
        val updates = mutableListOf<Pair<Boolean, BuzzPattern>>()
        val stop = NotifPrefs.observeOwnChannel(context, id) {
            updates.add(NotifPrefs.channelEnabled(context, own, id) to NotifPrefs.channelPattern(context, own, id))
        }
        try {
            assertEquals(1, updates.size)
            updates.clear()
            NotifPrefs.setChannelEnabled(context, APP, id, true)
            NotifPrefs.setChannelEnabled(context, own, IllnessAlertNotifier.CHANNEL_ID, true)
            NotifPrefs.setChannelEnabled(context, own, id, true)
            NotifPrefs.setChannelPattern(context, own, id, BuzzPattern.UntilTapped)
            assertEquals(listOf(true to BuzzPattern.Single, true to BuzzPattern.UntilTapped), updates)
        } finally {
            stop()
        }
        NotifPrefs.setChannelEnabled(context, own, id, false)
        assertEquals(2, updates.size)
    }

    @Test
    fun indexPublishesOnlyTheChangedAppAndStopsAfterDisposal() {
        val other = "$APP.extra"
        for (id in listOf(APP, other)) NotifPrefs.rememberApp(context, id, "chat:direct", "Chat")
        val changes = mutableListOf<Pair<String, List<WristAlertChannel>>>()
        val stop = kotlinx.coroutines.runBlocking { NotifPrefs.observeChannelIndex(context, emptyMap()) { id, rows -> changes.add(id to rows) } }
        try {
            assertEquals(setOf(APP, other, context.packageName), changes.map { it.first }.toSet())
            changes.clear()
            NotifPrefs.setChannelEnabled(context, APP, "chat:direct", true)
            assertEquals(APP, changes.single().first)
            assertTrue(changes.single().second.single().enabled)
            changes.clear()
            NotifPrefs.removeApp(context, APP)
            assertEquals(APP, changes.single().first)
            assertTrue(changes.single().second.isEmpty())
        } finally {
            stop()
        }
        changes.clear()
        NotifPrefs.setChannelEnabled(context, other, "chat:direct", true)
        assertTrue(changes.isEmpty())
    }

    @Test
    fun addingAnAppOnlyResolvesNewOrPreviouslyMissingLabels() {
        val first = notificationApps(context, setOf(APP, "unknown"), "NOOP") {
            if (it == APP) "Known" else it
        }
        val lookups = mutableSetOf<String>()
        val second = notificationApps(context, setOf(APP, "unknown", "new"), "NOOP", first) {
            lookups.add(it)
            "Resolved $it"
        }
        assertEquals(setOf("unknown", "new"), lookups)
        assertEquals("Known", second.single { it.id == APP }.name)
        assertEquals("Resolved unknown", second.single { it.id == "unknown" }.name)
    }

    @Test
    fun customBuzzCountsStayWithTheirChannelAndPreserveOldLongPatterns() {
        assertEquals(BuzzPattern(loops = 5), BuzzPattern.fromStored("Long"))
        assertEquals(BuzzPattern.Double, BuzzPattern.fromStored("Custom:0"))
        assertEquals(BuzzPattern.Double, BuzzPattern.fromStored("Custom:2147483648"))
        assertNull(BuzzPattern.parseCount("0"))
        for (value in listOf(9, 123, Int.MAX_VALUE)) {
            assertNull(BuzzPattern.parseCount(value.toString()))
            assertEquals(BuzzPattern(loops = 8), BuzzPattern.fromStored("Custom:$value"))
        }
        for (value in 1..8) {
            assertEquals(value, BuzzPattern.parseCount(value.toString()))
            val pattern = BuzzPattern(loops = value)
            NotifPrefs.setChannelPattern(context, APP, "messages", pattern)
            assertEquals(pattern, NotifPrefs.channelPattern(context, APP, "messages"))
            assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "other"))
        }
    }

    @Test
    fun noopIsFirstEvenBeforePostingAndCannotAppearTwice() {
        val own = context.packageName
        val initial = notificationApps(context, emptySet(), "NOOP Forge")
        assertEquals(listOf(own), initial.map { it.id })
        val later = notificationApps(context, setOf("aaa.app", own, "zzz.app"), "NOOP Forge")
        assertEquals(listOf(own, "aaa.app", "zzz.app"), later.map { it.id })
        assertEquals("NOOP Forge", later.first().name)
    }

    @Test
    fun builtInChannelsMergeWithSystemAndDiscoveredChannelsWithoutResettingChoices() {
        val own = context.packageName
        val manager = context.getSystemService(NotificationManager::class.java)!!
        val before = manager.notificationChannels.size
        val initial = NoopWristChannels.labels(context) { it.toString() }
        assertEquals(before, manager.notificationChannels.size)
        assertEquals(32, initial.size)
        assertTrue(StressCheckInNotifier.CHANNEL_ID in initial)
        assertTrue("noop_report_answer" in initial)
        assertTrue("noop_battery_alert" in initial)
        // Without sound twice, the phone's own sound twice, and each of the two tones with and without vibration.
        assertEquals(8, initial.keys.count { it.startsWith("training_rest_") })
        manager.createNotificationChannel(NotificationChannel("extra", "Extra", NotificationManager.IMPORTANCE_LOW))
        val labels = NoopWristChannels.labels(context) { it.toString() }
        assertEquals("Extra", labels["extra"])

        NoopPrefs.setMorningReportEnabled(context, true)
        var rows = emptyList<WristAlertChannel>()
        val stop = observeChannels(own, labels) { rows = it }
        try {
            val id = "noop_scheduled_reports"
            val visible = rows.size
            assertTrue(visible < labels.size)
            assertTrue(rows.any { it.id == "extra" })
            val timer = rows.single { it.enabled }
            assertEquals(RestNotification.activeChannel(context), timer.id)
            assertEquals(BuzzPattern.Triple, timer.pattern)
            NotifPrefs.setChannelEnabled(context, own, id, true)
            NotifPrefs.setChannelPattern(context, own, id, BuzzPattern.Triple)
            NotifPrefs.rememberApp(context, own, id, "Daily reports")
            assertEquals(visible, rows.size)
            val reports = rows.single { it.id == id }
            assertTrue(reports.enabled)
            assertEquals(BuzzPattern.Triple, reports.pattern)
            NotifPrefs.rememberApp(context, own, "future", "Future channel")
            assertEquals(visible + 1, rows.size)
            assertFalse(NotifPrefs.channelEnabled(context, APP, id))
        } finally {
            stop()
        }
    }

    @Test
    fun disablingIllnessHidesRegisteredAndRememberedChannelAndRestoresItsChoiceOnEnable() {
        val own = context.packageName
        val id = IllnessAlertNotifier.CHANNEL_ID
        NoopPrefs.setIllnessWatch(context, false)
        context.getSystemService(NotificationManager::class.java)!!.createNotificationChannel(
            NotificationChannel(id, "Illness", NotificationManager.IMPORTANCE_DEFAULT)
        )
        for (app in listOf(own, APP)) {
            NotifPrefs.rememberApp(context, app, id, "Illness")
            NotifPrefs.setChannelEnabled(context, app, id, true)
        }
        NotifPrefs.setChannelPattern(context, own, id, BuzzPattern.Triple)
        var rows = emptyList<WristAlertChannel>()
        var counts = 0
        val labels = NoopWristChannels.labels(context) { it.toString() }
        val stopRows = observeChannels(own, labels) { rows = it }
        val stopCounts = NotifPrefs.observeEnabledChannels(context) { counts = it }
        try {
            assertTrue(rows.none { it.id == id })
            assertEquals(2, counts)
            NoopPrefs.setIllnessWatch(context, true)
            assertEquals(3, counts)
            assertEquals(BuzzPattern.Triple, rows.single { it.id == id && it.enabled }.pattern)
            NoopPrefs.setIllnessWatch(context, false)
            NotifPrefs.rememberApp(context, own, id, "Updated name")
            assertTrue(rows.none { it.id == id })
            assertEquals(2, counts)
            assertTrue(NotifPrefs.channelEnabled(context, own, id))
        } finally {
            stopRows()
            stopCounts()
        }
    }

    @Test
    fun builtInCuesMigrateOnceAndRespectExplicitChoices() {
        val own = context.packageName
        val stress = StressCheckInNotifier.CHANNEL_ID
        val inactivity = InactivityNotifier.CHANNEL_ID
        HapticPrefs.setEnabled(context, "haptics.liftRest", false)
        InactivityPrefs.setBool(context, InactivityPrefs.ENABLED, true)
        InactivityPrefs.setInt(context, "inactivity.buzzLoops", 4)
        BiofeedbackPrefs.setCheckInEnabled(context, true)
        BiofeedbackPrefs.setAutoNudge(context, true)
        val timer = RestNotification.activeChannel(context)
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("notif.channelSettingsV1", true)
            .putBoolean("notif.channelEnabled.$own:$timer", true)
            .putString("notif.channelPattern.$own:$timer", "UntilTapped").apply()
        assertTrue(NotifPrefs.channelEnabled(context, own, inactivity))
        assertEquals(BuzzPattern(loops = 4), NotifPrefs.channelPattern(context, own, inactivity))
        assertTrue(NotifPrefs.channelEnabled(context, own, stress))
        assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, own, stress))
        assertEquals(BuzzPattern.UntilTapped, NotifPrefs.channelPattern(context, own, timer))
        for (id in NoopWristChannels.restChannelIds) {
            assertEquals(id == timer, NotifPrefs.channelEnabled(context, own, id))
        }
        NotifPrefs.setChannelEnabled(context, own, stress, false)
        assertFalse(NotifPrefs.channelEnabled(context, own, stress))
        assertFalse(NotifPrefs.getBool(context, NotifPrefs.MASTER, false))
    }

    @Test
    fun phoneReminderDoesNotRequireWristAlertsOrChannelOptIn() {
        assertFalse(NotifPrefs.channelEnabled(context, context.packageName, InactivityNotifier.CHANNEL_ID))
        InactivityPrefs.setBool(context, InactivityPrefs.ENABLED, true)
        InactivityPrefs.setBool(context, InactivityPrefs.ACTIVE_HOURS_ENABLED, false)
        NotifPrefs.setBool(context, NotifPrefs.MASTER, false)
        NotifPrefs.setBool(context, NotifPrefs.QUIET, true)
        NotifPrefs.setBool(context, NotifPrefs.WORN, false)
        val config = InactivityPrefs.config(context)
        assertTrue(SedentaryDetector.mayBuzz(config, worn = true, boutEndEpochSec = 0L, tzOffsetSec = 0L))
        assertFalse(SedentaryDetector.mayBuzz(config, worn = false, boutEndEpochSec = 0L, tzOffsetSec = 0L))
        assertFalse(NotifPrefs.channelEnabled(context, context.packageName, InactivityNotifier.CHANNEL_ID))
    }

    @Test
    fun parentCountTracksInactivityAndReportReplySwitchesInTheirOwnPreferences() {
        val own = context.packageName
        InactivityPrefs.setBool(context, InactivityPrefs.ENABLED, false)
        ReportAnswerNotifier.setOn(context, false)
        NotifPrefs.setChannelEnabled(context, own, InactivityNotifier.CHANNEL_ID, true)
        NotifPrefs.setChannelEnabled(context, own, ReportAnswerNotifier.CHANNEL_ID, true)
        var counts = 0
        val stop = NotifPrefs.observeEnabledChannels(context) { counts = it }
        try {
            assertEquals(1, counts)
            InactivityPrefs.setBool(context, InactivityPrefs.ENABLED, true)
            assertEquals(2, counts)
            ReportAnswerNotifier.setOn(context, true)
            assertEquals(3, counts)
            InactivityPrefs.setBool(context, InactivityPrefs.ENABLED, false)
            assertEquals(2, counts)
        } finally {
            stop()
        }
    }

    @Test
    fun sharedReportsChannelRemainsUntilLastSourceIsOff() {
        NoopPrefs.setMorningReportEnabled(context, true)
        NoopPrefs.setPostWorkoutReportEnabled(context, true)
        NoopPrefs.setStrainTargetEnabled(context, true)
        val id = ScheduledReportNotifier.CHANNEL_ID
        var visible = false
        val stop = observeChannels(context.packageName, mapOf(id to "Reports")) { rows ->
            visible = rows.any { it.id == id }
        }
        try {
            assertTrue(visible)
            NoopPrefs.setMorningReportEnabled(context, false)
            assertTrue(visible)
            NoopPrefs.setPostWorkoutReportEnabled(context, false)
            assertTrue(visible)
            NoopPrefs.setStrainTargetEnabled(context, false)
            assertFalse(visible)
            NoopPrefs.setPostWorkoutReportEnabled(context, true)
            assertTrue(visible)
        } finally {
            stop()
        }
    }

    @Test
    fun labelsAreResolvedForAlreadyDiscoveredPackagesWhenTheyBecomeVisible() {
        val manager = context.packageManager
        val id = "com.razeeman.util.simpletimetracker"
        assertEquals(id, notificationAppLabel(manager, id))
        shadowOf(manager).installPackage(PackageInfo().apply {
            packageName = id
            applicationInfo = ApplicationInfo().apply {
                packageName = id
                nonLocalizedLabel = "Simple Time Tracker"
            }
        })
        assertEquals("Simple Time Tracker", notificationAppLabel(manager, id))
    }

    @Test
    fun firstUserFacingPostAddsAnAppEvenWithoutAStrapOrAppOptIn() {
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        val listener = Robolectric.buildService(NoopNotificationListener::class.java).create()
        val updates = mutableListOf<Set<String>>()
        val stopObserving = NotifPrefs.observeApps(context) { updates.add(it) }
        try {
            listener.get().onNotificationPosted(post())
            listener.get().onNotificationPosted(post())
            assertEquals(listOf(emptySet<String>(), setOf(APP)), updates)
            assertFalse(NotifPrefs.channelEnabled(context, APP, ""))
        } finally {
            stopObserving()
            listener.destroy()
        }

        val stopReopenedObserver = NotifPrefs.observeApps(context) {
            assertEquals(setOf(APP), it)
        }
        stopReopenedObserver()
    }

    @Test
    fun masterOffStopsDiscoveryAndAllPostTypesAreListedWhenOn() {
        val listener = Robolectric.buildService(NoopNotificationListener::class.java).create()
        val updates = mutableListOf<Set<String>>()
        val stopObserving = NotifPrefs.observeApps(context) { updates.add(it) }
        try {
            listener.get().onNotificationPosted(post())
            assertEquals(listOf(emptySet<String>()), updates)
            NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
            listener.get().onNotificationPosted(post(Notification.FLAG_ONGOING_EVENT, "ongoing"))
            listener.get().onNotificationPosted(post(Notification.FLAG_FOREGROUND_SERVICE, "service"))
            listener.get().onNotificationPosted(post(Notification.FLAG_GROUP_SUMMARY, "summary"))
            assertEquals(setOf(APP), updates.last())
            val stopChannels = observeChannels(APP) { channels ->
                assertEquals(setOf("ongoing", "service", "summary"), channels.map { it.id }.toSet())
            }
            stopChannels()
        } finally {
            stopObserving()
            listener.destroy()
        }
    }

    @Test
    fun repeatOptionsRoundTripIndependentlyPerChannel() {
        val chat = BuzzPattern.UntilTapped.copy(loops = 8, delaySeconds = 7, timeoutSeconds = 61, dismiss = false)
        val calls = BuzzPattern.UntilDismissed.copy(loops = 1, dismiss = true)
        NotifPrefs.setChannelPattern(context, APP, "chat", chat)
        NotifPrefs.setChannelPattern(context, APP, "calls", calls)
        assertEquals(chat, NotifPrefs.channelPattern(context, APP, "chat"))
        assertEquals(calls, NotifPrefs.channelPattern(context, APP, "calls"))
        assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "other"))
        assertEquals(BuzzPattern.UntilTapped, BuzzPattern.fromStored("UntilTapped"))
        assertEquals(BuzzPattern.UntilDismissed, BuzzPattern.fromStored("UntilDismissed"))
    }

    @Test
    fun newAppDefaultFollowsLegacySwitchAndOnlyAppliesOnDiscovery() {
        val own = context.packageName
        assertFalse(NotifPrefs.getBool(context, NotifPrefs.ENABLE_NEW_APPS, false))
        NotifPrefs.rememberApp(context, APP, "existing")
        NotifPrefs.setBool(context, NotifPrefs.ENABLE_NEW_APPS, true)
        NotifPrefs.rememberApp(context, APP, "later")
        assertFalse(NotifPrefs.channelEnabled(context, APP, "later"))
        NotifPrefs.rememberApp(context, own, "internal")
        assertFalse(NotifPrefs.channelEnabled(context, own, "internal"))
        NotifPrefs.rememberApp(context, "new", "first")
        assertTrue(NotifPrefs.channelEnabled(context, "new", "first"))
        NotifPrefs.setChannelEnabled(context, "new", "first", false)
        NotifPrefs.setBool(context, NotifPrefs.ENABLE_NEW_APPS, false)
        NotifPrefs.rememberApp(context, "new", "second")
        assertTrue(NotifPrefs.channelEnabled(context, "new", "second"))
        assertFalse(NotifPrefs.channelEnabled(context, "new", "first"))
        NotifPrefs.rememberApp(context, "another", "first")
        assertFalse(NotifPrefs.channelEnabled(context, "another", "first"))
    }

    @Test
    fun upgradeListsEnabledTeamsBeforeItsFirstChannelArrives() {
        val teams = "com.microsoft.teams"
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("app.$teams.enabled", true)
            .putBoolean("app.com.whatsapp.enabled", false)
            .apply()
        var apps = emptyList<String>()
        val stop = NotifPrefs.observeApps(context) { ids ->
            apps = notificationApps(context, ids, "NOOP Forge") { it }.map { it.id }
        }
        var channels = emptyList<WristAlertChannel>()
        val stopChannels = observeChannels(teams) { channels = it }
        try {
            assertEquals(listOf(context.packageName, teams), apps)
            assertTrue(channels.isEmpty())
            NotifPrefs.rememberApp(context, teams, "chat", "Chat")
            assertEquals(listOf(context.packageName, teams), apps)
            assertEquals("chat", channels.single().id)
            assertEquals(1, channels.single().pattern.loops)
            assertTrue(channels.single().enabled)
        } finally {
            stopChannels()
            stop()
        }
    }

    @Test
    fun upgradeKeepsSavedCountsAndUntouchedPickerDefaultsForEveryLegacyApp() {
        val defaults = mapOf(
            "com.google.android.gm" to 2, "com.microsoft.office.outlook" to 2,
            "com.whatsapp" to 1, "com.google.android.apps.messaging" to 1, "com.Slack" to 1,
            "org.telegram.messenger" to 1, "com.microsoft.teams" to 1,
            "us.zoom.videomeetings" to 3, "com.google.android.calendar" to 2,
        )
        val prefs = context.getSharedPreferences("noop_notif_prefs", 0)
        for ((pattern, count) in listOf(null to 0, "Single" to 1, "Double" to 2, "Triple" to 3, "Long" to 5)) {
            val edit = prefs.edit().clear().putBoolean("notif.allOtherApps", true)
            for (app in defaults.keys) {
                edit.putBoolean("app.$app.enabled", true)
                if (pattern != null) edit.putString("app.$app.pattern", pattern)
            }
            edit.apply()
            for ((app, defaultCount) in defaults) {
                for (channel in listOf("first", "second")) {
                    NotifPrefs.rememberApp(context, app, channel)
                    assertTrue(NotifPrefs.channelEnabled(context, app, channel))
                    val expected = if (pattern == null) defaultCount else count
                    assertEquals("$app $pattern $channel", expected, NotifPrefs.channelPattern(context, app, channel).loops)
                }
            }
        }
    }

    @Test
    fun mainAppOptInAppliesOnDiscoveryUntilAppRemoval() {
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("app.$APP.enabled", true)
            .putString("app.$APP.pattern", "Long")
            .putBoolean("app.other.enabled", false)
            .apply()
        NotifPrefs.rememberApp(context, APP, "first")
        assertTrue(NotifPrefs.channelEnabled(context, APP, "first"))
        assertEquals(BuzzPattern(loops = 5), NotifPrefs.channelPattern(context, APP, "first"))
        NotifPrefs.setChannelEnabled(context, APP, "first", false)
        NotifPrefs.rememberApp(context, APP, "first", "Renamed")
        assertFalse(NotifPrefs.channelEnabled(context, APP, "first"))
        NotifPrefs.rememberApp(context, APP, "second")
        assertTrue(NotifPrefs.channelEnabled(context, APP, "second"))
        NotifPrefs.rememberApp(context, "other", "second")
        assertFalse(NotifPrefs.channelEnabled(context, "other", "second"))
        NotifPrefs.removeApp(context, APP)
        NotifPrefs.rememberApp(context, APP, "first")
        assertFalse(NotifPrefs.channelEnabled(context, APP, "first"))
    }

    @Test
    fun oldAppAndChannelChoicesMigrateOnceWithoutEnablingNewChannels() {
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("app.$APP.enabled", true)
            .putString("app.$APP.pattern", "Triple")
            .putString("notif.channelName.$APP:messages", "Messages")
            .putString("notif.channelName.$APP:muted", "Muted")
            .putBoolean("notif.channelEnabled.$APP:muted", false)
            .putBoolean("app.other.enabled", false)
            .putString("notif.channelName.other:messages", "Messages")
            .putBoolean("notif.channelEnabled.other:messages", true)
            .putBoolean("notif.allOtherApps", true)
            .apply()
        assertTrue(NotifPrefs.getBool(context, NotifPrefs.ENABLE_NEW_APPS, false))
        val stop = NotifPrefs.observeApps(context) { assertEquals(setOf(APP, "other"), it) }
        stop()
        assertTrue(NotifPrefs.channelEnabled(context, APP, "messages"))
        assertEquals(BuzzPattern.Triple, NotifPrefs.channelPattern(context, APP, "messages"))
        assertFalse(NotifPrefs.channelEnabled(context, APP, "muted"))
        assertFalse(NotifPrefs.channelEnabled(context, "other", "messages"))
        NotifPrefs.rememberApp(context, APP, "new")
        assertFalse(NotifPrefs.channelEnabled(context, APP, "new"))
        assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "new"))
        NotifPrefs.setChannelEnabled(context, APP, "messages", false)
        assertFalse(NotifPrefs.channelEnabled(context, APP, "messages"))
    }

    @Test
    fun onlyIncomingCallsInheritLegacyOptInAndOtherCallsFollowTheirChannel() {
        shadowOf(context.getSystemService(TelecomManager::class.java)!!).setDefaultDialerPackage("phone")
        for (key in listOf("masterEnabled", "voipEnabled")) {
            NotifPrefs.setBool(context, "notif.calls.$key", true)
        }
        val notification = Notification().apply {
            category = Notification.CATEGORY_CALL
            extras = android.os.Bundle()
        }
        fun post(channel: String): Boolean {
            discoverChannel(context, APP, channel, null, notification, callNotification(notification))
            return NotifPrefs.channelEnabled(context, APP, channel)
        }
        assertFalse(post("outgoing"))
        NotifPrefs.setChannelEnabled(context, APP, "outgoing", true)
        assertTrue(post("outgoing"))
        notification.extras.putInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_INCOMING)
        discoverChannel(context, "phone", "ring", null, notification, callNotification(notification))
        assertFalse(NotifPrefs.channelEnabled(context, "phone", "ring"))
        assertTrue(post("ring"))
        notification.extras.putInt(Notification.EXTRA_CALL_TYPE, Notification.CallStyle.CALL_TYPE_ONGOING)
        assertFalse(post("ongoing"))
        NotifPrefs.setChannelEnabled(context, APP, "ongoing", true)
        assertTrue(post("ongoing"))
        assertTrue(post("ring"))
    }

    @Test
    fun legacyPhoneAlertsOnlyMigrateToTheNativeSwitch() {
        shadowOf(context.getSystemService(TelecomManager::class.java)!!).setDefaultDialerPackage(APP)
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("notif.calls.masterEnabled", true)
            .putBoolean("notif.calls.phoneEnabled", true).apply()
        assertTrue(NotifPrefs.getBool(context, NotifPrefs.PHONE_CALLS, false))
        for (app in listOf(APP, "other")) {
            assertNull(NotificationMigration.inheritedPattern(context, app, Notification(), CallNotification.INCOMING))
        }
    }

    @Test
    fun legacyCallsRequireBothSwitchesAndKeepManualChannelChoices() {
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("notif.calls.phoneEnabled", true)
            .putBoolean("notif.calls.voipEnabled", true).apply()
        assertFalse(NotifPrefs.getBool(context, NotifPrefs.PHONE_CALLS, true))
        shadowOf(context.getSystemService(TelecomManager::class.java)!!).setDefaultDialerPackage("phone")
        assertNull(NotificationMigration.inheritedPattern(context, APP, Notification(), CallNotification.INCOMING))
        NotifPrefs.rememberApp(context, APP, "ring")
        NotifPrefs.rememberApp(context, APP, "ring", legacyPattern = BuzzPattern.UntilDismissed)
        assertTrue(NotifPrefs.channelEnabled(context, APP, "ring"))
        assertEquals(BuzzPattern.UntilDismissed, NotifPrefs.channelPattern(context, APP, "ring"))
        NotifPrefs.setChannelPattern(context, APP, "ring", BuzzPattern.Single)
        NotifPrefs.setChannelEnabled(context, APP, "ring", false)
        NotifPrefs.rememberApp(context, APP, "ring", legacyPattern = BuzzPattern.UntilDismissed)
        assertFalse(NotifPrefs.channelEnabled(context, APP, "ring"))
        assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "ring"))
    }

    @Test
    fun legacyAlarmsEnableOnlyExternalAlarmChannelsAndRespectSubsequentEdits() {
        NotifPrefs.setBool(context, NotifPrefs.MASTER, true)
        NotifPrefs.setBool(context, "notif.alarmTimer", true)
        val listener = Robolectric.buildService(NoopNotificationListener::class.java).create()
        try {
            for (category in listOf(Notification.CATEGORY_CALL, Notification.CATEGORY_ALARM)) {
                listener.get().onNotificationPosted(post(channelId = category).apply { notification.category = category })
            }
            val stop = observeChannels(APP) { channels ->
                assertEquals(setOf(Notification.CATEGORY_CALL, Notification.CATEGORY_ALARM), channels.map { it.id }.toSet())
            }
            stop()
            assertFalse(NotifPrefs.channelEnabled(context, APP, Notification.CATEGORY_CALL))
            assertTrue(NotifPrefs.channelEnabled(context, APP, Notification.CATEGORY_ALARM))
            assertEquals(BuzzPattern.Triple, NotifPrefs.channelPattern(context, APP, Notification.CATEGORY_ALARM))
            NotifPrefs.rememberApp(context, context.packageName, "own", legacyPattern = BuzzPattern.Triple)
            assertFalse(NotifPrefs.channelEnabled(context, context.packageName, "own"))
            NotifPrefs.setChannelEnabled(context, APP, Notification.CATEGORY_ALARM, false)
            listener.get().onNotificationPosted(post(channelId = Notification.CATEGORY_ALARM).apply {
                notification.category = Notification.CATEGORY_ALARM
            })
            assertFalse(NotifPrefs.channelEnabled(context, APP, Notification.CATEGORY_ALARM))
        } finally {
            listener.destroy()
        }
    }

    @Test
    fun removalResetsOnlyThatAppAndRediscoveryStartsDisabled() {
        val other = "$APP.extra"
        for (id in listOf(APP, other)) {
            NotifPrefs.rememberApp(context, id, "old", "Old")
            NotifPrefs.setChannelEnabled(context, id, "old", true)
            NotifPrefs.setChannelPattern(context, id, "old", BuzzPattern(loops = 5))
        }
        var apps = emptySet<String>()
        val stop = NotifPrefs.observeApps(context) { apps = it }
        try {
            NotifPrefs.removeApp(context, APP)
            assertEquals(setOf(other), apps)
            assertTrue(NotifPrefs.channelEnabled(context, other, "old"))
            assertEquals(BuzzPattern(loops = 5), NotifPrefs.channelPattern(context, other, "old"))
            NotifPrefs.rememberApp(context, APP, "new", "New")
            assertEquals(setOf(APP, other), apps)
            assertFalse(NotifPrefs.channelEnabled(context, APP, "old"))
            assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "old"))
            val stopChannels = observeChannels(APP) {
                assertEquals(listOf(WristAlertChannel("new", "New", false, BuzzPattern.Single)), it)
            }
            stopChannels()
        } finally {
            stop()
        }
    }

    @Test
    fun togglingOneChannelPreservesItsSiblingAndRenamingResortsTheList() {
        NotifPrefs.rememberApp(context, APP, "one", "Alpha")
        NotifPrefs.rememberApp(context, APP, "two", "Beta")
        var rows = emptyList<WristAlertChannel>()
        val stop = observeChannels(APP) { rows = it }
        try {
            val sibling = rows.last()
            NotifPrefs.setChannelEnabled(context, APP, "one", true)
            assertTrue(rows.first().enabled)
            assertTrue(sibling === rows.last())
            NotifPrefs.rememberApp(context, APP, "one", "Zulu")
            assertEquals(listOf("two", "one"), rows.map { it.id })
            assertTrue(rows.last().enabled)
        } finally {
            stop()
        }
    }

    @Test
    fun channelChangesUpdateTheRowAndSurviveAnotherPost() {
        var channels = emptyList<WristAlertChannel>()
        val stop = observeChannels(APP) { channels = it }
        try {
            NotifPrefs.rememberApp(context, APP, "messages")
            assertEquals(listOf(WristAlertChannel("messages", "messages", false, BuzzPattern.Single)), channels)
            NotifPrefs.rememberApp(context, APP, "messages", "Messages")
            NotifPrefs.setChannelEnabled(context, APP, "messages", true)
            NotifPrefs.setChannelPattern(context, APP, "messages", BuzzPattern.Single)
            NotifPrefs.rememberApp(context, APP, "messages")
            assertEquals(listOf(WristAlertChannel("messages", "Messages", true, BuzzPattern.Single)), channels)
        } finally {
            stop()
        }
    }

    @Test
    fun patternsAndSwitchesAreScopedByBothPackageAndChannel() {
        var counts = 0
        val stop = NotifPrefs.observeEnabledChannels(context) { counts = it }
        try {
            assertEquals(1, counts)
            for (id in listOf("one", "two")) {
                NotifPrefs.rememberApp(context, APP, id)
                NotifPrefs.setChannelEnabled(context, APP, id, true)
            }
            assertEquals(3, counts)
            NotifPrefs.setChannelPattern(context, APP, "one", BuzzPattern.Single)
            NotifPrefs.setChannelPattern(context, APP, "two", BuzzPattern.Triple)
            NotifPrefs.setChannelEnabled(context, APP, "one", false)
            assertEquals(2, counts)
            assertTrue(NotifPrefs.channelEnabled(context, APP, "two"))
            assertFalse(NotifPrefs.channelEnabled(context, "other", "two"))
            assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, "other", "two"))
            assertEquals(BuzzPattern.Triple, NotifPrefs.channelPattern(context, APP, "two"))
            assertEquals(BuzzPattern.Single, NotifPrefs.channelPattern(context, APP, "one"))
            NotifPrefs.removeApp(context, APP)
            assertEquals(1, counts)
        } finally {
            stop()
        }
    }

    @Test
    fun initialTotalTracksIndividualChannelsAcrossApps() {
        val other = "$APP.extra"
        for (app in listOf(APP, other)) {
            NotifPrefs.rememberApp(context, app, "chat:direct")
            NotifPrefs.setChannelEnabled(context, app, "chat:direct", true)
        }
        NotifPrefs.rememberApp(context, APP, "group")
        NotifPrefs.setChannelEnabled(context, APP, "group", true)
        var counts = 0
        val stop = NotifPrefs.observeEnabledChannels(context) { counts = it }
        try {
            assertEquals(4, counts)
            NotifPrefs.setChannelEnabled(context, APP, "group", false)
            assertEquals(3, counts)
            NotifPrefs.setChannelEnabled(context, APP, "chat:direct", false)
            assertEquals(2, counts)
        } finally {
            stop()
        }
    }

    @Suppress("DEPRECATION")
    private fun post(flags: Int = 0, channelId: String? = null): StatusBarNotification {
        val notification = if (channelId == null) Notification() else Notification.Builder(context, channelId).build()
        notification.flags = flags
        return StatusBarNotification(APP, APP, 1, null, 10001, 0, 0, notification, Process.myUserHandle(), 0L)
    }

    private companion object {
        const val APP = "com.example.notifying"
    }

    @Test
    fun legacyMenuDisablesOnlySelectedDefaults() {
        context.getSharedPreferences("noop_notif_prefs", 0).edit()
            .putBoolean("app.$APP.enabled", true)
            .putBoolean("notif.calls.masterEnabled", true)
            .putBoolean("notif.calls.phoneEnabled", true)
            .putBoolean("notif.calls.voipEnabled", true)
            .putBoolean("notif.alarmTimer", true).apply()
        NotifPrefs.rememberApp(context, APP, "existing")
        NotifPrefs.setBool(context, NotifPrefs.ENABLE_NEW_APPS, true)
        NotifPrefs.rememberApp(context, "new", "first")
        val appKey = NotifPrefs.APP_DEFAULT_PATTERN + APP
        assertEquals(listOf(NotificationMigration.VOIP, NotificationMigration.ALARMS, appKey),
            NotificationMigration.activeDefaults(context))
        NotificationMigration.disableDefaults(context, setOf(appKey, NotificationMigration.ALARMS))
        assertEquals(listOf(NotificationMigration.VOIP), NotificationMigration.activeDefaults(context))
        NotificationMigration.disableDefaults(context, setOf(NotificationMigration.VOIP))
        assertTrue(NotificationMigration.activeDefaults(context).isEmpty())
        assertTrue(NotifPrefs.getBool(context, NotifPrefs.PHONE_CALLS, false))
        assertTrue(NotifPrefs.channelEnabled(context, APP, "existing"))
        NotifPrefs.rememberApp(context, APP, "later")
        assertFalse(NotifPrefs.channelEnabled(context, APP, "later"))
        NotifPrefs.rememberApp(context, "new", "later")
        assertTrue(NotifPrefs.channelEnabled(context, "new", "later"))
    }

    // Whether a channel may buzz (link, master, channel, hidden feature, test, wear, quiet hours, the smart alarm's
    // exemption, the post rules) is the core's `WristAlertPolicy.decide`, pinned in StrandAnalytics' `WristAlertsTests`.
}
