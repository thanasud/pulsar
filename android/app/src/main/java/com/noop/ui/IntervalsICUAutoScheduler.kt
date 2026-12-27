package com.noop.ui

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.noop.core.CoreIntervalsICU
import com.noop.core.CoreRead
import com.noop.core.CoreShadow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.concurrent.TimeUnit

/**
 * The automatic intervals.icu runs (docs/fork/intervals-icu/PLAN.md), scheduled as the automatic Hevy import is: a
 * periodic worker with a network constraint, armed only while a key is stored and a direction is set to run on its
 * own. Each wake waits for the core's queued daily analysis and then asks the core's `automaticRun`, which decides
 * what goes (wellness for yesterday and today, held back when unchanged, then the other automatic directions). The
 * app opening never runs it.
 */
object IntervalsICUAutoScheduler {
    private const val WORK = "noop_intervals_icu_auto"

    /**
     * How often the worker wakes. A few times a day, so the morning send follows the night's analysis within hours
     * wherever the strap synced; an unchanged day costs one local comparison in the core and no request.
     */
    private const val PERIOD_HOURS = 3L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Schedules, keeps or cancels the worker from the stored key and settings. Cheap and safe on every launch. */
    fun reschedule(context: Context) {
        val wm = WorkManager.getInstance(context.applicationContext)
        if (!CoreIntervalsICU.wantsAutomaticRuns(context)) {
            wm.cancelUniqueWork(WORK)
            return
        }
        val request = PeriodicWorkRequestBuilder<IntervalsICUAutoWorker>(PERIOD_HOURS, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        wm.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
    }

    /**
     * A workout was saved (a native session ended, a strap workout was confirmed, a logged session finished): the
     * core's upload runs as an automatic one, which does nothing unless uploads are on and set to automatic.
     */
    fun afterWorkoutSaved(context: Context) {
        val app = context.applicationContext
        if (!CoreIntervalsICU.connected(app)) return
        scope.launch { runCatching { CoreIntervalsICU.run(app, CoreIntervalsICU.UPLOAD, automatic = true) } }
    }
}

class IntervalsICUAutoWorker(appContext: Context, params: WorkerParameters) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        val context = applicationContext
        if (!CoreIntervalsICU.connected(context)) return Result.success()
        runCatching { CoreRead.open(context) }
        // After the day's analysis: a pass still queued (an offload that just arrived) finishes first, so the values
        // sent are the ones the screens show.
        runCatching { CoreShadow.awaitQueuedAnalysis() }
        val imported = runCatching { CoreIntervalsICU.automaticRun(context) }.getOrDefault(0)
        if (imported > 0) CoreShadow.noteDataChanged()
        // A failed run waits for the next wake rather than retrying; the core keeps the failure in the status and a
        // back-off it was asked for.
        return Result.success()
    }
}
