package com.noop.ui.forge

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.alarm.WindDownStore
import com.noop.core.CoreCoach
import com.noop.core.CoreRead
import com.noop.core.StudioText
import com.noop.ui.AppViewModel
import com.noop.ui.NoopPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/** The card head the new design's wide widgets share, as iOS's `ForgeWidgetCard`: the widget's symbol in its colour,
 *  the title, an optional short figure and a chevron (`ForgeTileHeader`). */
@Composable
internal fun WidgetHead(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
                        tint: Color = Forge.colors.accent, trailing: String? = null) {
    ForgeTileHeader(title, icon, tint, trailing)
    Spacer(Modifier.height(ForgeMetrics.space3))
}

/**
 * Today's "Tonight" card, as iOS's `ForgeTonightWidget`: when to be in bed for a full night, and beside it the alarm
 * that will ring. The bedtime is the planned wake time minus the sleep need, the inputs the wind-down nudge counts back
 * from, so the card and the reminder name one bedtime. Opens the alarms.
 */
@Composable
internal fun TodayTonightForge(viewModel: AppViewModel, onOpen: () -> Unit, compact: TileSize? = null) {
    val context = LocalContext.current
    val colors = Forge.colors
    var now by remember { androidx.compose.runtime.mutableLongStateOf(System.currentTimeMillis() / 1000) }
    LaunchedEffect(Unit) { while (true) { delay(60_000); now = System.currentTimeMillis() / 1000 } }
    val need = remember(now) { WindDownStore.from(context).sleepNeedMinutes }
    // The Sleep tab's own reading, so both cards name the same night between midnight and 04:00.
    val bed = rememberTomorrowWake(viewModel).minusMinutes(need.toLong())
    val clock = rememberClockFormatter()
    // The alarm that will ring, or that none is set: never the planned wake time the bedtime counts back from.
    val alarm = rememberAlarmStatement(viewModel)
    if (compact != null) {
        ForgeCardTile(Icons.Rounded.Bedtime, stringResource(R.string.forge_w_tonight), bed.format(clock), "",
                      StudioText.t("Bedtime"), colors.rest, trailing = alarm?.line.takeIf { compact == TileSize.Medium }, onOpen = onOpen)
        return
    }
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        WidgetHead(stringResource(R.string.forge_w_tonight), Icons.Rounded.Bedtime, colors.rest)
        val minutes = ((bed.toEpochSecond() - now) / 60).toInt()
        // In the evening how long until bed, past it that it is time; earlier in the day the sleep the time makes room for.
        val bedLine = when {
            minutes <= 0 -> stringResource(R.string.forge_tn_now)
            minutes < 60 -> stringResource(R.string.forge_tn_in_min, minutes)
            minutes <= 4 * 60 -> stringResource(R.string.forge_tn_in_h, TodayTimeline.hoursMinutes(minutes.toDouble()))
            else -> StudioText.t("for %@ h of sleep", TodayTimeline.hoursMinutes(need.toDouble()))
        }
        Row(Modifier.height(androidx.compose.foundation.layout.IntrinsicSize.Min)) {
            TonightHalf(StudioText.t("Bedtime"), bed.format(clock), bedLine, Modifier.weight(1f))
            Box(Modifier.padding(horizontal = 16.dp).width(1.dp).fillMaxHeight().background(colors.divider))
            val fire = alarm?.fireAt
            when {
                alarm == null -> Spacer(Modifier.weight(1f))
                fire != null -> TonightHalf(StudioText.t("Alarm"), fire.format(clock), alarmDay(fire), Modifier.weight(1f))
                else -> TonightHalf(StudioText.t("Alarm"), StudioText.t("Off"), StudioText.t("Set an alarm"), Modifier.weight(1f))
            }
        }
    }
}

/** One half of the Tonight card: what it is, the time and a line about it. */
@Composable
private fun TonightHalf(title: String, figure: String, line: String, modifier: Modifier) {
    Column(modifier.semantics(mergeDescendants = true) { }) {
        Text(title, style = Forge.type.caption, color = Forge.colors.textSecondary)
        ShrinkText(figure, Forge.type.title1.copy(fontSize = 28.sp, fontWeight = FontWeight.Normal), Forge.colors.text, minScale = 0.7f)
        Text(line, style = Forge.type.caption, color = Forge.colors.textSecondary)
    }
}

/** The day it rings: a time alone would read as tomorrow's when the next alarm is days away. */
private fun alarmDay(fire: ZonedDateTime): String = when (fire.toLocalDate()) {
    LocalDate.now() -> StudioText.t("Today")
    LocalDate.now().plusDays(1) -> StudioText.t("Tomorrow")
    else -> fire.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL_STANDALONE, java.util.Locale.getDefault())
}

/**
 * Fork (DX23876), Forge parity 2026-11: Today's "This week's plan" card, as iOS's `ForgeWeekPlanWidget`: a dot per
 * day of the training week, filled in the Effort colour where a workout happened, ringed where the coach's plan holds
 * an agreed session, and how many days had one. The week starts on the day Training's own week does.
 */
@Composable
internal fun TodayWeekPlanForge(viewModel: AppViewModel, onOpen: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val workouts by viewModel.workouts.collectAsState()
    val coreRevision = rememberDataKey("workouts", "strength", "profile")
    val zone = ZoneId.systemDefault()
    val today = com.noop.ui.logicalDayNow()
    val sundayFirst = WeekStartPrefs.sundayFirst(context)
    val start = if (sundayFirst) today.minusDays((today.dayOfWeek.value % 7).toLong())
                else today.minusDays((today.dayOfWeek.value - 1).toLong())
    val days = (0L until 7L).map { start.plusDays(it) }
    val done = remember(workouts, start) {
        workouts.map { java.time.Instant.ofEpochSecond(it.startTs).atZone(zone).toLocalDate() }
            .filter { it >= start && it <= start.plusDays(6) }.toSet()
    }
    val scale = remember { com.noop.ui.UnitPrefs.effortScale(context).raw }
    // Opens on the planned days it held when Today was last shown, and reads again behind them.
    val planned by produceCachedState("today.w.weekPlanned.$start", emptySet<LocalDate>(), coreRevision) {
        withContext(Dispatchers.IO) {
            runCatching {
                CoreRead.open(context)
                val agreed = CoreCoach.plan(scale)?.agreed.orEmpty()
                    .mapNotNull { runCatching { LocalDate.parse(it.day) }.getOrNull() }.toSet()
                // Days with a routine from the training plan count as planned too, as the week plan page and the
                // next-session tile count them (iOS `ForgeWeekPlanWidget.routineDays`): with the coach's commitments
                // alone the strip showed an empty week beside a tile listing four planned days.
                val training = com.noop.core.CoreTraining.snapshot(days = 14)
                val byDay = training?.week.orEmpty().associate { it.day to it.routineIds }
                val routineDays = if (training == null) emptySet() else days.filter { day ->
                    (byDay[day.toString()] ?: training.routines.filter { day.dayOfWeek.value in it.weekdays }.map { it.id })
                        .isNotEmpty()
                }.toSet()
                agreed + routineDays
            }.getOrDefault(emptySet())
        }
    }
    val a11y = stringResource(R.string.forge_wp_a11y, done.size)
    val locale = java.util.Locale.getDefault()
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpen)) {
        WidgetHead(stringResource(R.string.forge_w_week_plan), Icons.Rounded.CalendarMonth, colors.effort)
        Box(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = a11y }) {
            ForgeWeekStrip(days.map { day ->
                ForgeWeekDay(day.toString(), day.dayOfWeek.getDisplayName(java.time.format.TextStyle.NARROW, locale),
                             when { day in done -> ForgeWeekDay.State.Done
                                    day in planned -> ForgeWeekDay.State.Planned
                                    else -> ForgeWeekDay.State.Open },
                             isToday = day == today)
            }, colors.effort)
        }
        Spacer(Modifier.height(ForgeMetrics.space2))
        Text(stringResource(R.string.forge_wp_days, done.size), style = Forge.type.caption, color = colors.textSecondary)
    }
}

/** Two calm minutes as a small tile beside the measures, as iOS's `ForgeBreatheWidget`. Opens the breathing exercise. */
@Composable
internal fun TodayBreatheTile(onOpen: () -> Unit, dense: Boolean = false, modifier: Modifier = Modifier.fillMaxWidth()) {
    // iOS's `ForgeBreatheWidget`: two minutes, and how to start, as a Today tile.
    ForgeTodayTile(Icons.Rounded.Air, Forge.colors.charge, stringResource(R.string.forge_w_breathe), "2",
                   stringResource(R.string.forge_goals_u_min), stringResource(R.string.forge_br_tap), "", dense,
                   modifier.clickable(onClick = onOpen))
}

/**
 * The strap's battery and its last sync as a small tile, as iOS's `ForgeStrapWidget`, with "Off the wrist" from a
 * wrist event on this link. Opens the strap's battery page (`ForgeStrapBatteryPage`), as iOS's `TabRoute.battery`.
 */
@Composable
internal fun TodayStrapTile(viewModel: AppViewModel, onOpen: () -> Unit, dense: Boolean = false,
                            modifier: Modifier = Modifier.fillMaxWidth(), detailed: Boolean = false) {
    val live = rememberLive(viewModel) { it.steady() }
    val synced = live.lastSyncAt?.takeIf { it > 0 }
    // The wrist only from an event on this link, as iOS: the stored default says nothing. Over two columns the state
    // and the last sync together.
    val state = when {
        live.wristThisLink == false -> stringResource(R.string.forge_st_off_wrist)
        live.charging == true -> stringResource(R.string.forge_st_charging)
        else -> null
    }
    val sync = if (synced == null) stringResource(R.string.forge_st_not_synced)
               else stringResource(R.string.forge_st_synced, android.text.format.DateUtils.getRelativeTimeSpanString(
                   synced * 1000, System.currentTimeMillis(), android.text.format.DateUtils.MINUTE_IN_MILLIS).toString())
    val caption = if (state == null) sync else if (detailed) "$state · $sync" else state
    // iOS's `ForgeStrapWidget`: the battery as the figure, the wrist, charge or last sync as its line.
    ForgeTodayTile(if (live.charging == true) Icons.Rounded.BatteryChargingFull else Icons.Rounded.Battery5Bar,
                   if (live.connected) Forge.colors.charge else Forge.colors.textSecondary, stringResource(R.string.forge_w_strap),
                   live.batteryPct?.let { Math.round(it).toString() }, "%", caption, "", dense, modifier.clickable(onClick = onOpen))
}

/** One of the coming seven days and the first routine planned on it, if any. */
private data class NextDay(val day: LocalDate, val routine: com.noop.core.CoreTraining.Routine?)

/**
 * Fork (DX23876), Forge parity 2026-11: Today's "Next session" card, as iOS's `ForgeNextSessionWidget`: the next
 * planned routine of the coming seven days with its first exercises, Start when it is today, and a dot per day where
 * one is planned. Days of this training week come from the core's schedule (which knows a moved day); later days from
 * each routine's weekdays. Start opens a session in the core and goes to Training, where it waits to be resumed.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
internal fun TodayNextSessionForge(onOpenTraining: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val coreRevision = rememberDataKey("strength", "workouts", "profile")
    val today = com.noop.ui.logicalDayNow()
    // Opens on the week it held when Today was last shown, and reads again behind it.
    val loaded by produceCachedState<Pair<List<NextDay>, Map<String, String>>?>("today.w.nextSession.$today", null, coreRevision) {
        withContext(Dispatchers.IO) {
            CoreRead.open(context)
            val s = com.noop.core.CoreTraining.snapshot(days = 14) ?: return@withContext emptyList<NextDay>() to emptyMap()
            val byId = s.routines.associateBy { it.id }
            val planned = s.week.associate { it.day to it.routineIds }
            val week = (0L until 7L).map { offset ->
                val day = today.plusDays(offset)
                val ids = planned[day.toString()] ?: s.routines.filter { day.dayOfWeek.value in it.weekdays }.map { it.id }
                NextDay(day, ids.firstNotNullOfOrNull { byId[it] })
            }
            week to s.exercises.associate { it.id to it.title }
        }
    }
    val week = loaded?.first.orEmpty()
    val names = loaded?.second.orEmpty()
    val next = week.firstOrNull { it.routine != null }
    val locale = java.util.Locale.getDefault()
    val title = next?.let {
        val dayText = when (it.day) {
            today -> stringResource(R.string.forge_nx_today)
            today.plusDays(1) -> stringResource(R.string.forge_nx_tomorrow)
            else -> it.day.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, locale)
        }
        stringResource(R.string.forge_nx_next_up, dayText)
    } ?: stringResource(R.string.forge_w_next)
    val trainingAccent = ForgeTokens.StrandPalette.forgeTrainingAccent.resolve()
    val onTrainingAccent = ForgeTokens.StrandPalette.forgeOnTrainingAccent.resolve()
    ForgeCard(Modifier.fillMaxWidth().clickable(onClick = onOpenTraining)) {
        WidgetHead(title, Icons.Rounded.FitnessCenter, trainingAccent)
        val routine = next?.routine
        if (next != null && routine != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                ForgeCategoryMark(Icons.Rounded.FitnessCenter, trainingAccent, 40.dp)
                Column(Modifier.weight(1f).padding(start = 12.dp)) {
                    Text(routine.title, style = Forge.type.headline, color = colors.text, maxLines = 2)
                    Text(androidx.compose.ui.res.pluralStringResource(R.plurals.forge_nx_exercises, routine.exerciseCount, routine.exerciseCount),
                         style = Forge.type.caption, color = colors.textSecondary)
                }
                if (next.day == today) {
                    Row(Modifier.padding(start = 8.dp).heightIn(min = 40.dp).background(trainingAccent, CircleShape)
                            .clickable(role = androidx.compose.ui.semantics.Role.Button) {
                                scope.launch {
                                    withContext(Dispatchers.IO) { CoreRead.open(context); com.noop.core.CoreTraining.startDraft(listOf(routine.id), TrainingStepPrefs.roundArgs(context)) }
                                    onOpenTraining()
                                }
                            }.padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = onTrainingAccent, modifier = Modifier.size(16.dp))
                        Text(stringResource(R.string.forge_nx_start), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                             color = onTrainingAccent, modifier = Modifier.padding(start = 4.dp))
                    }
                }
            }
            val titles = routine.exerciseIds.mapNotNull { names[it] }
            if (titles.isNotEmpty()) {
                Spacer(Modifier.height(ForgeMetrics.space2))
                androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                           verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    (titles.take(3) + listOfNotNull(if (titles.size > 3) "+${titles.size - 3}" else null)).forEachIndexed { i, name ->
                        Text(name, style = Forge.type.caption.copy(fontWeight = FontWeight.Medium),
                             color = if (i < 3) colors.text else colors.textSecondary, maxLines = 1,
                             modifier = Modifier.background(colors.textSecondary.copy(alpha = 0.12f), CircleShape)
                                 .padding(horizontal = 10.dp, vertical = 5.dp))
                    }
                }
            }
        } else if (loaded == null) {
            // Before the first read: quiet bars where the routine will be, never "nothing planned" (W2-7).
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                ForgeLoadingBar(160.dp, 16.dp); ForgeLoadingBar(90.dp, 10.dp)
            }
        } else {
            ForgeTileEmpty(Icons.Rounded.CalendarMonth, stringResource(R.string.forge_nx_none), trainingAccent)
            Spacer(Modifier.height(ForgeMetrics.space3))
            Row(Modifier.heightIn(min = 40.dp).background(trainingAccent, CircleShape).clickable(onClick = onOpenTraining)
                    .padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Add, contentDescription = null, tint = onTrainingAccent, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.forge_nx_plan), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                     color = onTrainingAccent, modifier = Modifier.padding(start = 6.dp))
            }
        }
        // The coming seven days, ringed where a routine is planned; without any planned day seven empty columns say
        // nothing the line above does not.
        if (week.any { it.routine != null }) {
            Spacer(Modifier.height(ForgeMetrics.space3))
            ForgeWeekStrip(week.map { entry ->
                ForgeWeekDay(entry.day.toString(), entry.day.dayOfWeek.getDisplayName(java.time.format.TextStyle.NARROW, locale),
                             if (entry.routine == null) ForgeWeekDay.State.Open else ForgeWeekDay.State.Planned,
                             isToday = entry.day == today)
            }, trainingAccent)
        }
    }
}
