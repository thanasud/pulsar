package com.noop.ui.forge

import com.noop.data.WorkoutRow
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

/** The counting itself is the core's (`WorkoutWeeksTests`, `CoreWorkoutWeeksTests`). */
class WorkoutWeeksTest {
    /** A screen left open sees midnight pass and a new time zone within a minute each. */
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun aScreenLeftOpenSeesTheClockAndTheZoneMove() = runTest {
        val doha = ZoneId.of("Asia/Qatar")
        val newYork = ZoneId.of("America/New_York")
        var zone = doha
        val seen = mutableListOf<LocalMoment>()
        backgroundScope.launch { localMoments { LocalMoment(1_000 + currentTime / 1000, zone) }.toList(seen) }
        runCurrent()
        assertEquals(LocalMoment(1_000, doha), seen.last())
        advanceTimeBy(120_000)
        runCurrent()
        assertEquals(LocalMoment(1_120, doha), seen.last())
        zone = newYork
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(LocalMoment(1_180, newYork), seen.last())
    }

    /** Thirteen weeks from the first weekday, each session on its own local day, energy before Effort. */
    @Test fun theQuarterGroupsByLocalDayAndWeek() {
        val zone = ZoneId.of("Europe/Berlin")
        val today = LocalDate.of(2026, 12, 23)   // a Wednesday
        fun row(day: String, hour: Int, kcal: Double? = null, strain: Double? = null): WorkoutRow {
            val ts = LocalDate.parse(day).atTime(hour, 30).atZone(zone).toEpochSecond()
            return WorkoutRow("d", ts, ts + 60, "Run", "manual", energyKcal = kcal, strain = strain)
        }
        val all = listOf(row("2026-12-21", 0, kcal = 100.0), row("2026-12-20", 23, strain = 10.0),
                         row("2026-12-21", 18, kcal = 50.0), row("2026-09-27", 23, kcal = 9.0), row("2026-09-28", 0))
        val q = WorkoutQuarter.of(all, zone, today, DayOfWeek.MONDAY)
        assertEquals(LocalDate.of(2026, 9, 28), q.first)
        assertEquals(listOf(LocalDate.of(2026, 12, 21), LocalDate.of(2026, 12, 14), LocalDate.of(2026, 9, 28)), q.weeks.map { it.first })
        assertEquals(mapOf(LocalDate.of(2026, 12, 21) to 150.0, LocalDate.of(2026, 12, 20) to 80.0,
                           LocalDate.of(2026, 9, 28) to 0.0), q.load)
        assertEquals(2, q.current.size)
        assertEquals(4, q.rows.size)
        assertEquals(3, WorkoutQuarter.of(all, zone, today, DayOfWeek.SUNDAY).current.size)
    }
}
