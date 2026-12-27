package com.noop.ui

import com.noop.analytics.HrDownPacer
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** [runCalmSession] on a clock that moves only when the session waits. */
class CalmMetronomeTest {

    private val cfg = HrDownPacer.Config.DEFAULT   // start Δ 3, max Δ 8, ramp 120s, calm 60, max 180s.

    private class Session(val end: CalmSessionEnd, val targets: List<Double>, val ranMs: Long)

    private fun run(heartRateAt: (elapsedMs: Long) -> Int?): Session {
        val startMs = 5_000_000L
        var now = startMs
        val targets = mutableListOf<Double>()
        val end = runBlocking {
            runCalmSession(
                nowMs = { now },
                heartRate = { heartRateAt(now - startMs) },
                onBeat = { step ->
                    targets += step.targetBpm!!
                    check(targets.size < 1_000) { "the session never ended" }
                },
                config = cfg,
                wait = { now += it },
            )
        }
        return Session(end, targets, now - startMs)
    }

    // Every beat here is shorter than a second, which is where a sum of whole seconds stays at 0.
    @Test fun a_steady_heart_rate_above_60_times_out_after_three_minutes() {
        for (hr in listOf(68, 75, 90, 120)) {
            val session = run { hr }
            assertEquals("HR $hr", HrDownPacer.StopReason.TIMEOUT, session.end.reason)
            assertTrue("HR $hr", session.end.elapsedSeconds in 180..182)
            assertTrue("HR $hr ran ${session.ranMs} ms", session.ranMs in 180_000L..182_000L)
        }
    }

    /** The strap plays about one buzz a second: at any heart rate the session allows, the buzzes lie further apart. */
    @Test fun buzzes_never_come_faster_than_the_strap_plays_them() {
        for (hr in 61..120) {
            val session = run { hr }
            assertTrue("HR $hr", session.ranMs / session.targets.size >= 1_000)
        }
    }

    @Test fun the_pace_ramps_to_its_full_distance_below_the_heart() {
        val targets = run { 75 }.targets
        assertEquals(72.0, targets.first(), 1e-9)   // 75 − 3
        assertEquals(67.0, targets.last(), 1e-9)    // 75 − 8
    }

    @Test fun a_settled_heart_ends_the_session_with_the_time_it_took() {
        val session = run { elapsedMs -> if (elapsedMs < 90_000) 75 else 60 }
        assertEquals(HrDownPacer.StopReason.SETTLED, session.end.reason)
        assertEquals(60, session.end.heartRate)
        assertTrue(session.end.elapsedSeconds in 90..91)
    }

    @Test fun a_lost_heart_rate_ends_the_session() {
        val session = run { elapsedMs -> if (elapsedMs < 10_000) 75 else null }
        assertEquals(HrDownPacer.StopReason.INVALID_HR, session.end.reason)
        assertEquals(null, session.end.heartRate)
    }
}
