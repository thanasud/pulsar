package com.noop.notif

/**
 * Decides when a battery check has to run again: whenever what it looks at changed, and once more after a while when
 * the last run got no answer. The live state arrives about once a second and the strap reports its battery every few
 * minutes, so a check that ran on every arrival would ask the same settled question all day; one that counted a
 * failed run as done would lose the alert until the next change.
 *
 * Pure and without a clock of its own ([nowMs] is monotonic time), so the decision is tested on the JVM. Used from
 * one coroutine. Analysis migration required: no.
 */
internal class BatteryCheckGate<K : Any>(private val retryAfterMs: Long = 60_000L) {
    private var answered: K? = null
    private var failed: K? = null
    private var failedAtMs = 0L

    /** Whether the check has to run for [key] now. */
    fun due(key: K, nowMs: Long): Boolean = when (key) {
        answered -> false
        failed -> nowMs - failedAtMs >= retryAfterMs
        else -> true
    }

    /** What came of the run for [key]: [ok] false keeps it open, to be asked again after [retryAfterMs]. */
    fun ran(key: K, ok: Boolean, nowMs: Long) {
        if (ok) {
            answered = key
            failed = null
        } else {
            // What was answered before is no longer what the strap says, so going back to it counts as a change.
            answered = null
            failed = key
            failedAtMs = nowMs
        }
    }
}

/** What the battery alerts look at: a change in any of them can change an alert. */
internal data class BatteryCheckKey(
    val percent: Int?,
    val charging: Boolean?,
    /** The alert switches: turned on while the strap is already low, the check has to run without waiting for a drop. */
    val alerts: Boolean,
    val predictive: Boolean = false,
)
