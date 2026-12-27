package com.noop.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.noop.NoopApplication
import com.noop.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The two one-tap entries outside the app, as iOS's "Log Water" and "Rate Workout" App Intents (d7b759c37): held
 * on the launcher icon, "Log water" logs 250 ml (the watch's amount, through the Log sheet's own path,
 * `HydrationStore.log`) without opening the app, and "Rate workout" opens the rating of the session that ended last
 * within a day and a half (`training.latestToRate`, `SessionRatingReminders.latestToRate` in the core). An Android
 * shortcut cannot carry a number, so the rating itself is given on that session's page, as the rating notification
 * opens it. Dynamic shortcuts, because the application id changes with the build flavour and a static
 * `shortcuts.xml` names it.
 */
object QuickShortcuts {
    const val ACTION_WATER = "com.noop.shortcut.LOG_WATER"
    const val ACTION_RATE = "com.noop.shortcut.RATE_WORKOUT"
    /** The watch's default drink and its plausibility bounds (iOS `LogWaterIntent`). */
    const val WATER_ML = 250

    fun publish(context: Context) {
        runCatching {
            val water = ShortcutInfoCompat.Builder(context, "log-water")
                .setShortLabel(context.getString(R.string.w2_shortcut_water))
                .setLongLabel(context.getString(R.string.w2_shortcut_water_long))
                .setIcon(IconCompat.createWithResource(context, R.drawable.ic_shortcut_water))
                .setIntent(Intent(context, QuickLogActivity::class.java).setAction(ACTION_WATER))
                .build()
            val rate = ShortcutInfoCompat.Builder(context, "rate-workout")
                .setShortLabel(context.getString(R.string.w2_shortcut_rate))
                .setLongLabel(context.getString(R.string.w2_shortcut_rate_long))
                .setIcon(IconCompat.createWithResource(context, R.drawable.ic_widget_effort))
                .setIntent(Intent(context, QuickLogActivity::class.java).setAction(ACTION_RATE))
                .build()
            ShortcutManagerCompat.setDynamicShortcuts(context, listOf(water, rate))
        }
    }
}

/**
 * Runs one launcher shortcut and closes: no page of its own, a toast says what happened, as the iPhone's shortcut
 * answers in a dialog. "Rate workout" hands over to the app on the session's page.
 */
class QuickLogActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = applicationContext
        val action = intent?.action
        // The work outlives this invisible page, so it runs on a scope of its own rather than the page's.
        CoroutineScope(SupervisorJob() + Dispatchers.Main).launch {
            when (action) {
                QuickShortcuts.ACTION_WATER -> {
                    val total = withContext(Dispatchers.IO) {
                        runCatching {
                            com.noop.core.CoreRead.open(app)
                            com.noop.analytics.HydrationStore.log((app as NoopApplication).repository, QuickShortcuts.WATER_ML)
                        }.getOrNull()
                    }
                    Toast.makeText(app, if (total == null) app.getString(R.string.w2_shortcut_not_saved)
                                        else app.getString(R.string.w2_shortcut_water_done, QuickShortcuts.WATER_ML,
                                                           total.toInt()), Toast.LENGTH_LONG).show()
                }
                QuickShortcuts.ACTION_RATE -> {
                    val session = withContext(Dispatchers.IO) {
                        runCatching {
                            com.noop.core.CoreTrainingReminders.latestToRate(
                                app, com.noop.ui.forge.dismissedTrainingWorkouts(app))
                        }.getOrNull()
                    }
                    if (session == null) {
                        Toast.makeText(app, R.string.w2_shortcut_rate_none, Toast.LENGTH_LONG).show()
                    } else {
                        startActivity(Intent(app, MainActivity::class.java)
                            .putExtra(com.noop.notif.SessionRatingNavigation.EXTRA, session)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                    }
                }
            }
        }
        finish()
    }
}
