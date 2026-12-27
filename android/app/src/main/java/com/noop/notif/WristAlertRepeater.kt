package com.noop.notif

import android.os.Handler
import android.os.SystemClock
import com.noop.core.CoreWrist
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/** Notification keys can survive channel changes. Direct cues and tests have no Android post. */
internal enum class AlertSource { External, Own, Phone, Direct, Test }
internal data class AlertKey(val source: AlertSource, val id: String, val tag: String? = null)

/**
 * The repeat rule's answers (`WristAlertRepeat` in the core): a new alert's course and each tick's step. An interface
 * so the JVM tests, which run without the core, can drive the timers below with fixed answers.
 */
internal interface WristRepeatRules {
    fun plan(pattern: BuzzPattern, source: AlertSource, fresh: Boolean): CoreWrist.Plan?
    fun step(dueMs: Long, nowMs: Long, remainingMs: Long, intervalMs: Long, valid: Boolean): CoreWrist.Step?
}

internal object CoreRepeatRules : WristRepeatRules {
    override fun plan(pattern: BuzzPattern, source: AlertSource, fresh: Boolean) =
        CoreWrist.plan(pattern.type.name, pattern.loops, pattern.delaySeconds, pattern.timeoutSeconds, pattern.dismiss,
                       source.name.lowercase(), fresh)

    override fun step(dueMs: Long, nowMs: Long, remainingMs: Long, intervalMs: Long, valid: Boolean) =
        CoreWrist.step(dueMs, nowMs, remainingMs, intervalMs, valid)
}

/**
 * Each active post owns one timer. An update keeps its deadline only on the same channel. The timers, the posts and the
 * double tap are the host's; how long an alert runs, how often it pulses, when it stops and what a tap does are the
 * core's ([rules]).
 *
 * A repeat's question to the core (the post's pattern and the next step, each a call into the shared core) runs on
 * [work], off the [handler]'s thread; the answer comes back to the handler, which buzzes and keeps the state as before.
 * An answer for an alert that was stopped or replaced meanwhile is dropped, so a stop always wins over a tick in flight.
 */
internal class WristAlertRepeater(
    private val handler: Handler,
    private val buzz: (Int) -> Unit,
    private val watch: ((() -> Unit) -> (() -> Unit))? = null,
    private val rules: WristRepeatRules = CoreRepeatRules,
    private val work: Executor = TickWorker,
) {
    private data class Selection(val channel: String, val pattern: BuzzPattern)
    private val active = mutableMapOf<AlertKey, Alert>()
    // Retain no service references or callbacks after a post has been silenced.
    private val silenced = mutableMapOf<AlertKey, Selection>()
    // A queued dismissal belongs to one instance even if the next post has identical settings.
    private val queuedTaps = mutableMapOf<AlertKey, Alert>()
    private var unsubscribe: (() -> Unit)? = null

    private inner class Alert(
        val key: AlertKey,
        val selection: Selection,
        val plan: CoreWrist.Plan,
        val resolve: () -> BuzzPattern?,
        val dismiss: (() -> Unit)?,
        val present: () -> Boolean,
    ) : Runnable {
        val pattern = selection.pattern
        val deadline = SystemClock.elapsedRealtime() + plan.timeoutMs
        // Written on the handler's thread, read by the tick's question on [work].
        @Volatile var due = SystemClock.uptimeMillis()

        /** The core's step. Past the deadline the answer is the timeout whatever else holds, so the post is not asked. */
        fun step(): CoreWrist.Step? {
            val remaining = deadline - SystemClock.elapsedRealtime()
            val valid = remaining > 0 && resolve() == pattern && present()
            return rules.step(due, SystemClock.uptimeMillis(), remaining, plan.intervalMs, valid)
        }

        /** Whether it may still run: the core's step without buzzing, stopping it when not. */
        fun alive(): Boolean = when (step()) {
            is CoreWrist.Step.Buzz -> true
            CoreWrist.Step.TimedOut -> { silence(this); false }
            else -> { remove(key); false }
        }

        override fun run() {
            if (!isActive()) return
            work.execute {
                val next = step()
                onHandler {
                    synchronized(this@WristAlertRepeater) {
                        if (active[key] === this@Alert) tick(next)
                    }
                }
            }
        }

        private fun isActive() = synchronized(this@WristAlertRepeater) { active[key] === this }

        fun tick(next: CoreWrist.Step?) {
            when (val s = next) {
                is CoreWrist.Step.Buzz -> {
                    buzz(plan.pulses)
                    due = s.nextDueMs
                    if (!handler.postAtTime(this, due)) remove(key)
                }
                CoreWrist.Step.TimedOut -> silence(this)
                else -> remove(key)
            }
        }
    }

    /** The caller already verified presence for the first pulse. Check again on repeats and taps. */
    @Synchronized
    fun play(
        key: AlertKey, channel: String, fresh: Boolean = false,
        present: () -> Boolean = { true }, dismiss: (() -> Unit)? = null,
        resolve: () -> BuzzPattern?,
    ) {
        val pattern = resolve() ?: return remove(key)
        val selection = Selection(channel, pattern)
        if (!fresh && (silenced[key] == selection || active[key]?.selection == selection)) return
        remove(key)
        val plan = rules.plan(pattern, key.source, fresh) ?: return
        if (!plan.repeats) {
            // Android repeats a ringing broadcast; the one buzz for this call stays the one.
            if (key.source == AlertSource.Phone) silenced[key] = selection
            buzz(plan.pulses)
            return
        }
        val alert = Alert(key, selection, plan, resolve, dismiss.takeIf { plan.dismissOnTap }, present)
        if (active.isEmpty()) unsubscribe = watch?.invoke(::revalidate)
        active[key] = alert
        // The caller verified the first pulse, so it goes out without asking again.
        alert.tick(rules.step(alert.due, alert.due, plan.timeoutMs, plan.intervalMs, valid = true))
    }

    /** Runs [block] on the handler's thread: at once when already there (a direct [work] in the tests), else posted. */
    private fun onHandler(block: () -> Unit) {
        if (handler.looper.isCurrentThread) block() else handler.post(block)
    }

    @Synchronized
    fun remove(key: AlertKey) {
        silenced.remove(key)
        queuedTaps.remove(key)
        active.remove(key)?.let { handler.removeCallbacks(it) }
        if (active.isEmpty()) {
            unsubscribe?.invoke()
            unsubscribe = null
        }
    }

    private fun silence(alert: Alert) {
        remove(alert.key)
        // Only posts updated in place remember a stop, so an update with the same pattern does not restart it.
        if (alert.plan.remembersSilence) silenced[alert.key] = alert.selection
    }

    @Synchronized
    fun revalidate() {
        active.values.toList().forEach { it.alive() }
    }

    @Synchronized
    fun onDoubleTap(): Boolean {
        var handled = false
        val batch = mutableListOf<Alert>()
        for (alert in active.values.toList()) {
            val stop = alert.plan.stopOnTap
            if (!stop && alert.dismiss == null) continue
            if (!alert.alive()) continue
            if (stop) silence(alert)
            if (alert.dismiss != null && alert.key !in queuedTaps) {
                queuedTaps[alert.key] = alert
                batch.add(alert)
            }
            handled = true
        }
        if (batch.isNotEmpty()) handler.post { dismissBatch(batch) }
        return handled
    }

    @Synchronized
    private fun dismissBatch(batch: List<Alert>) {
        for (alert in batch) {
            if (queuedTaps[alert.key] !== alert) continue
            queuedTaps.remove(alert.key)
            if (alert.resolve() == alert.pattern && alert.present()) alert.dismiss?.invoke()
        }
    }

    @Synchronized
    fun clear(source: AlertSource? = null) {
        (active.keys + silenced.keys + queuedTaps.keys).filter { source == null || it.source == source }.forEach(::remove)
    }
}

/** The one background thread the repeats ask the core on; a daemon, so it never holds the process up. */
private object TickWorker : Executor by Executors.newSingleThreadExecutor({ task ->
    Thread(task, "WristAlertTicks").apply { isDaemon = true }
})
