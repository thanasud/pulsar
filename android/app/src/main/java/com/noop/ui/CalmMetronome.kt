package com.noop.ui

import com.noop.analytics.HrDownPacer
import kotlinx.coroutines.delay

/** How a "Calm me" session ended: why, the heart rate it ended on, and how long it really ran. */
internal data class CalmSessionEnd(
    val reason: HrDownPacer.StopReason?,
    val heartRate: Int?,
    val elapsedSeconds: Int,
)

/**
 * Runs one "Calm me" session: ask [HrDownPacer] for a step, pulse, wait [HrDownPacer.BEATS_PER_PULSE] beats, until the pacer stops.
 *
 * The session time is read from [nowMs], never summed from the beat intervals. Above 60 bpm a beat is
 * shorter than a second, so a sum of whole seconds stays at 0: the pace never ramps and the session
 * never times out.
 *
 * [nowMs] must be a clock that only moves forward. [wait] is a parameter so a test can run a session
 * without waiting for it.
 */
internal suspend fun runCalmSession(
    nowMs: () -> Long,
    heartRate: () -> Int?,
    onBeat: (HrDownPacer.Step) -> Unit,
    config: HrDownPacer.Config = HrDownPacer.Config.DEFAULT,
    wait: suspend (Long) -> Unit = { delay(it) },
): CalmSessionEnd {
    val startedAtMs = nowMs()
    while (true) {
        val hr = heartRate()
        val elapsedMs = nowMs() - startedAtMs
        val step = HrDownPacer.next((hr ?: 0).toDouble(), elapsedMs / 1000.0, config)
        if (step.stop) return CalmSessionEnd(step.stopReason, hr, (elapsedMs / 1000).toInt())
        onBeat(step)
        wait((step.intervalMs ?: 1000).toLong() * HrDownPacer.BEATS_PER_PULSE)
    }
}
