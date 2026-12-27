package com.noop.widget

import android.content.Context
import com.noop.core.CoreRevisions
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * Keeps the home-screen widgets' stored figures current while the app is closed: they were read only when it came to
 * the front, so a night scored at 07:00 in the background reached the Sleep widget when the app was next opened.
 *
 * It follows work that has already happened. The core counts what its store took in ([CoreRevisions]: the daily pass's
 * commit, a sync, new steps from Health Connect, a weigh-in) and this reads again only the widgets whose kind of data
 * moved. No timer, no worker, no wake-up and no analysis pass of its own: a process Android has stopped stays
 * stopped. Each refresh ends at once when none of its widgets is on a home screen, and redraws only when a figure
 * changed.
 */
object WidgetRefresh {
    /** The writes of one pass arrive in several commits; read once they are through. */
    private const val SETTLE_MS = 5_000L
    /** The least time between two reads while data keeps arriving; the newest state is never lost ([StateFlow]). */
    private const val SPACING_MS = 60_000L

    /** What is read again, and the kinds of data (`DataRevisions.Kind`) it is drawn from. */
    internal enum class Part(vararg kinds: String) {
        Rings("daily", "sleep", "series", "profile"),
        Fitness("daily", "sleep", "workouts", "body", "series", "profile"),
        Energy("energy", "daily", "workouts", "body", "profile"),
        Weight("body", "profile"),
        Goals("daily", "sleep", "workouts", "strength", "body", "food", "energy", "series", "journal", "profile");

        val kinds: Set<String> = kinds.toSet()
    }

    /** The parts whose data moved between two readings of the store's counters. */
    internal fun due(before: Map<String, Int>, after: Map<String, Int>): Set<Part> =
        Part.entries.filter { part -> part.kinds.any { before[it] != after[it] } }.toSet()

    private var job: Job? = null

    /** Starts following the store, once per process. */
    @Synchronized
    fun start(context: Context) {
        if (job?.isActive == true) return
        val app = context.applicationContext
        job = CoroutineScope(SupervisorJob() + Dispatchers.IO).launch { follow(CoreRevisions.kinds) { refresh(app, it) } }
    }

    internal suspend fun follow(kinds: StateFlow<Map<String, Int>>, settleMs: Long = SETTLE_MS, spacingMs: Long = SPACING_MS,
                                refresh: suspend (Part) -> Unit) {
        var seen = emptyMap<String, Int>()
        kinds.collect { first ->
            // Empty until the core answered once.
            if (first.isEmpty()) return@collect
            delay(settleMs)
            val now = kinds.value
            val due = due(seen, now)
            if (due.isEmpty()) return@collect
            seen = now
            due.forEach { refresh(it) }
            delay(spacingMs)
        }
    }

    private suspend fun refresh(app: Context, part: Part) {
        runCatching {
            when (part) {
                Part.Rings -> {
                    WidgetSnapshotStore.refreshRings(app)
                    // A new night moves the sleep need the bedtime counts back from.
                    TonightWidget.refresh(app)
                }
                Part.Fitness -> FitnessWidgets.refresh(app)
                Part.Energy -> DayWidgets.refreshEnergy(app)
                Part.Weight -> WeightWidgets.refresh(app)
                Part.Goals -> com.noop.ui.forge.refreshGoalsWidget(app)
            }
        }
    }
}
