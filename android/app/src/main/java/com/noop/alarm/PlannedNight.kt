package com.noop.alarm

import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * The night ahead as the planner sees it: the wake time set in Alarms, whether or not an alarm is on, and the bedtime
 * for a full night before it. The Sleep page and the Tonight widget read it here (iOS `ForgeToday.wake`/`bedtime`), so
 * both name one bedtime.
 */
object PlannedNight {
    /** The wake time the night of [logicalDay] ends with. The caller passes the app's day, which rolls at 04:00: at
     *  01:00 the night ahead is still the one just begun. [overrides] are keyed by `Calendar.DAY_OF_WEEK`, Sunday 1. */
    fun wake(logicalDay: LocalDate, baseMinutes: Int, overrides: Map<Int, Int>, zone: ZoneId): ZonedDateTime {
        val tomorrow = logicalDay.plusDays(1)
        val dow = tomorrow.dayOfWeek.value % 7 + 1
        return tomorrow.atStartOfDay(zone).plusMinutes((overrides[dow] ?: baseMinutes).toLong())
    }

    fun bedtime(wake: ZonedDateTime, sleepNeedMinutes: Int): ZonedDateTime = wake.minusMinutes(sleepNeedMinutes.toLong())
}
