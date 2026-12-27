package com.noop.ui.forge

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.noop.alarm.NextAlarm
import com.noop.alarm.SmartAlarmStore
import com.noop.ble.PuffinExperiment
import com.noop.core.StudioText
import com.noop.ui.AppViewModel
import com.noop.ui.watchActive
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale

/** What the alarm does next, in words: [line] for a card ("Alarm 7:00", "No alarm set"), [row] for the alarm row. */
internal data class AlarmStatement(val line: String, val row: String,
                                   /** The moment it rings, null when none is set. */
                                   val fireAt: java.time.ZonedDateTime? = null)

/**
 * The next alarm as every bedtime card and the alarm row state it (iOS `NextAlarmStatement`), through [NextAlarm]. Null
 * until the first answer, so nothing claims "No alarm set" before anyone looked. Reads again each minute and whenever
 * an alarm setting changes.
 */
@Composable
internal fun rememberAlarmStatement(viewModel: AppViewModel): AlarmStatement? {
    val context = LocalContext.current
    val clock = rememberClockFormatter()
    val watch = viewModel.watchActive()
    val phoneOn by viewModel.phoneAlarmEnabled.collectAsState()
    val phoneTarget by viewModel.phoneAlarmTargetMinutes.collectAsState()
    val phoneWindow by viewModel.phoneAlarmWindowMinutes.collectAsState()
    val phoneDays by viewModel.phoneAlarmWeekdays.collectAsState()
    val phoneOverrides by viewModel.phoneAlarmDayOverrides.collectAsState()
    val strapOn by viewModel.smartAlarmEnabled.collectAsState()
    val strapTime by viewModel.smartAlarmMinutes.collectAsState()
    val strapDays by viewModel.smartAlarmWeekdays.collectAsState()
    val strapOverrides by viewModel.smartAlarmDayOverrides.collectAsState()
    val follows by viewModel.smartAlarmFollowsPhone.collectAsState()
    val followed by viewModel.followedPhoneAlarmEpochSec.collectAsState()
    val whoop5 by viewModel.strapIsFiveMg.collectAsState()

    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { delay(60_000); now = System.currentTimeMillis() } }
    var read by remember { mutableStateOf<Pair<Boolean, NextAlarm.Fire?>>(false to null) }
    val settings = listOf(phoneOn, phoneTarget, phoneWindow, phoneDays, phoneOverrides, strapOn, strapTime, strapDays,
                          strapOverrides, follows, followed, whoop5, watch)
    LaunchedEffect(now, settings) {
        // The core answers the strap's plan, off the main thread.
        read = true to withContext(Dispatchers.IO) {
            val phone = if (phoneOn && viewModel.canScheduleExactAlarms()) SmartAlarmStore.from(context).scheduledDeadlineMs
                        else null
            // A 5/MG takes a strap alarm only with the protocol probes on, and a watch wearer has no strap.
            val reaches = !watch && (!whoop5 || PuffinExperiment.from(context).isEnabled)
            val strap = if (strapOn && reaches) viewModel.strapAlarmPlan(now).fireEpochSec else null
            NextAlarm.resolve(now, phone, strap, liveStream = !watch)
        }
    }
    if (!read.first) return null
    val fire = read.second ?: return StudioText.t("No alarm set").let { AlarmStatement(it, it) }
    val at = Instant.ofEpochMilli(fire.atMs).atZone(ZoneId.systemDefault())
    val time = if (NextAlarm.isSoon(fire, now)) at.format(clock)
               else at.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.getDefault()) + " " + at.format(clock)
    return AlarmStatement(
        line = StudioText.t("Alarm %@", time),
        row = StudioText.t(if (fire.lightPhase) "Alarm %@, earlier if you sleep lightly" else "Alarm %@", time),
        fireAt = at)
}
