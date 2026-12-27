package com.noop.notif

import com.noop.core.CoreWrist

/**
 * The core's repeat rule (`WristAlertRepeat.plan`, `step`) as fixed answers for the JVM tests, which run without the
 * shared core. It drives the host's timers only; the rule itself is pinned by StrandAnalytics' `WristAlertsTests`.
 */
internal object FakeRepeatRules : WristRepeatRules {
    override fun plan(pattern: BuzzPattern, source: AlertSource, fresh: Boolean): CoreWrist.Plan {
        val kind = pattern.type.name
        val oneShot = kind == "Once" ||
            (kind == "UntilDismissed" && (source == AlertSource.Direct || source == AlertSource.Test))
        val timeout = pattern.timeoutSeconds.coerceIn(1, 300)
        val delay = pattern.delaySeconds.coerceIn(1, timeout)
        return CoreWrist.Plan(
            pulses = pattern.loops.coerceIn(1, 8), repeats = !oneShot, intervalMs = delay * 1000L,
            timeoutMs = timeout * 1000L, stopOnTap = !oneShot && kind == "UntilTapped",
            dismissOnTap = !oneShot && pattern.dismiss,
            remembersSilence = when (source) {
                AlertSource.External, AlertSource.Phone -> true
                AlertSource.Own -> !fresh
                AlertSource.Direct, AlertSource.Test -> false
            },
        )
    }

    override fun step(dueMs: Long, nowMs: Long, remainingMs: Long, intervalMs: Long, valid: Boolean): CoreWrist.Step {
        if (remainingMs <= 0) return CoreWrist.Step.TimedOut
        if (!valid) return CoreWrist.Step.Gone
        val interval = maxOf(intervalMs, 1)
        val missed = (maxOf(nowMs - dueMs, 0) + interval / 2) / interval
        return CoreWrist.Step.Buzz(minOf(dueMs + (missed + 1) * interval, nowMs + remainingMs))
    }
}

/** The core's `WristAlertPolicy.decide` as fixed answers for the JVM tests; the rule is pinned in `WristAlertsTests`. */
internal object FakeWristDecider : (CoreWrist.Facts) -> String? {
    private val exempt = setOf("haptics.breathing", "haptics.intervals", "haptics.liveSession", "haptics.workout",
                               "haptics.targetZone", "noop_smart_alarm")

    override fun invoke(f: CoreWrist.Facts): String = when {
        !f.strapReady -> "notReady"
        !f.channelEnabled -> "channelOff"
        !f.master -> "off"
        f.hidden -> "hidden"
        f.test -> "buzz"
        f.post?.groupSummary == true -> "keep"
        f.post?.let { it.update && (it.ongoing || it.onlyAlertOnce) } == true -> "keep"
        !f.worn && f.onlyWhenWorn -> "notWorn"
        f.quiet && f.cue !in exempt -> "quiet"
        else -> "buzz"
    }
}
