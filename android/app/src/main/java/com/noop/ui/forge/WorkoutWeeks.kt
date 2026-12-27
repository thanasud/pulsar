package com.noop.ui.forge

import com.noop.data.WorkoutRow
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

/** An instant and the time zone it is read in. */
internal data class LocalMoment(val epochSec: Long, val zone: ZoneId) {
    companion object {
        fun now() = LocalMoment(System.currentTimeMillis() / 1000, ZoneId.systemDefault())
    }
}

/** The local moment now and every minute, so a screen left open follows midnight and a new time zone. */
internal fun localMoments(read: () -> LocalMoment = { LocalMoment.now() }): Flow<LocalMoment> = flow {
    while (true) {
        emit(read())
        delay(60_000)
    }
}

/**
 * The last thirteen weeks of sessions as the Workouts page shows them: the sessions newest first and by week, and what
 * each day of the calendar holds (iOS `ForgeWorkoutsView.Memo`). Each session's day is worked out once.
 */
internal class WorkoutQuarter private constructor(
    val first: LocalDate, val thisWeek: LocalDate, val rows: List<WorkoutRow>,
    /** Newest week first, by its first day. */
    val weeks: List<Pair<LocalDate, List<WorkoutRow>>>,
    /** Active energy per day with a session, Effort times 8 where a session has no energy. */
    val load: Map<LocalDate, Double>,
) {
    /** This week's sessions. */
    val current: List<WorkoutRow> get() = weeks.firstOrNull { it.first == thisWeek }?.second.orEmpty()

    companion object {
        fun of(all: List<WorkoutRow>, zone: ZoneId, today: LocalDate, firstDay: DayOfWeek): WorkoutQuarter {
            fun weekStart(d: LocalDate): LocalDate = d.with(TemporalAdjusters.previousOrSame(firstDay))
            val thisWeek = weekStart(today)
            val first = thisWeek.minusWeeks(12)
            val from = first.atStartOfDay(zone).toEpochSecond()
            val dated = all.filter { it.startTs >= from }.sortedByDescending { it.startTs }
                .map { it to Instant.ofEpochSecond(it.startTs).atZone(zone).toLocalDate() }
            val load = HashMap<LocalDate, Double>()
            for ((row, day) in dated) load[day] = (load[day] ?: 0.0) + (row.energyKcal ?: ((row.strain ?: 0.0) * 8))
            return WorkoutQuarter(first, thisWeek, dated.map { it.first },
                                  dated.groupBy({ weekStart(it.second) }, { it.first }).toList().sortedByDescending { it.first },
                                  load)
        }
    }
}
