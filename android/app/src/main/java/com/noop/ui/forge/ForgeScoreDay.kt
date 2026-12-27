package com.noop.ui.forge

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.EventAvailable
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.analytics.ChargeDriver
import com.noop.analytics.ChargeDriverLabel
import com.noop.analytics.ChargeDriverUnit
import com.noop.analytics.ChargeDriverVerdict
import com.noop.analytics.ScoreConfidence
import com.noop.core.CoreRead
import com.noop.core.CoreScoreDay
import com.noop.core.CoreWorkoutRows
import com.noop.core.StudioText
import com.noop.core.SwiftCore
import com.noop.data.WorkoutRow
import com.noop.ui.AppViewModel
import com.noop.ui.EffortScale
import com.noop.ui.TodayScores
import com.noop.ui.UnitFormatter
import com.noop.ui.UnitPrefs
import com.noop.ui.logicalDayNow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.roundToInt

/*
 * Charge, Effort and Rest on any day (2026-12-22), as iOS's `ForgeScoreDay.swift`. Today keeps the pages it had; a past
 * day shows what was known then, read from the shared core (`CoreScoreDay`), without the parts that only make sense
 * live. `ForgeScoreDayHost` swaps the two in place, so the arrows never pile pages on each other.
 */

/** Which score page to open on which day ("yyyy-MM-dd"). */
internal data class ForgeScoreDayTarget(val kind: CoreScoreDay.Kind, val day: String)

/** What the day bar under a score page's title shows and does. */
internal data class ForgeScoreDayControl(val title: String, val day: LocalDate, val read: CoreScoreDay.Read?,
                                         val open: (String) -> Unit)

internal val LocalForgeScoreDay = compositionLocalOf<ForgeScoreDayControl?> { null }

private const val DAY_SKELETON = "EEEEdMMM"
private const val DAY_YEAR_SKELETON = "EEEEdMMMy"
private const val NO_VALUE = "–"

@Composable
internal fun scoreDayTitle(day: LocalDate): String {
    val locale = Locale.getDefault()
    val skeleton = if (day.year == LocalDate.now().year) DAY_SKELETON else DAY_YEAR_SKELETON
    return day.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, skeleton), locale))
}

/**
 * A score page that can be turned to another day; [today] is the page of the running day and [day] the past day it
 * opens on. It hosts its own overlays, so a day stays put while its history or a workout is open over it.
 */
@Composable
internal fun ForgeScoreDayHost(kind: CoreScoreDay.Kind, viewModel: AppViewModel, onBack: () -> Unit, day: String? = null,
                               today: @Composable () -> Unit) {
    val context = LocalContext.current
    var shown by rememberSaveable { mutableStateOf(day?.takeIf { it < logicalDayNow().toString() }) }
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val read by produceState<CoreScoreDay.Read?>(null, kind, shown, revision) {
        value = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            CoreScoreDay.read(context, kind, shown)
        } ?: value
    }
    val current = shown?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
    val title = if (current == null) stringResource(R.string.forge_sp_today) else scoreDayTitle(current)
    // Without the core there are no days to turn to, so no bar.
    val control = if (!SwiftCore.available) null else {
        val today = logicalDayNow()
        ForgeScoreDayControl(title, current ?: today, read) { picked -> shown = if (picked < today.toString()) picked else null }
    }
    CompositionLocalProvider(LocalForgeScoreDay provides control) {
        ForgeOverlayHost {
            val past = shown
            if (past == null) today() else key(past) {
                ForgeScoreDayPage(kind, past, read?.takeIf { it.day == past }, viewModel, onBack)
            }
        }
    }
}

/** [target]'s page over the screen, null while closed. */
@Composable
internal fun ForgeScoreDayOverlay(target: ForgeScoreDayTarget?, viewModel: AppViewModel, onDismiss: () -> Unit) {
    if (target == null) return
    ForgeOverlayPage(onDismiss = onDismiss) {
        ForgeSceneBackdrop(ForgeBackdrop.Sky) {
            ForgeScoreDayHost(target.kind, viewModel, onBack = onDismiss, day = target.day) {
                ForgeScoreToday(target.kind, viewModel, onDismiss)
            }
        }
    }
}

/**
 * Today's page for a host opened on a past day: the figures Today's rings show, read where Today reads them
 * ([TodayScores]), since no ring was tapped to hand them over.
 */
@Composable
internal fun ForgeScoreToday(kind: CoreScoreDay.Kind, viewModel: AppViewModel, onBack: () -> Unit) {
    val context = LocalContext.current
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val scores by produceState<TodayScores.Scores?>(null, revision) {
        value = withContext(Dispatchers.IO) { TodayScores.current(context) }
    }
    var history by remember { mutableStateOf<CoreRead.Metric?>(null) }
    when (kind) {
        CoreScoreDay.Kind.Charge -> ForgeChargePage(viewModel, onBack) { history = CoreRead.Metric.Charge }
        CoreScoreDay.Kind.Effort -> ForgeEffortPage(viewModel, scores?.effort, scores?.ownCharge, onBack) {
            history = CoreRead.Metric.Effort
        }
        CoreScoreDay.Kind.Rest -> ForgeRestPage(viewModel, scores?.rest, onBack, { history = CoreRead.Metric.Rest },
                                                carriedCaption = scores?.restCaption)
    }
    ForgeMetricDetail(history) { history = null }
}

/** The arrows and the date under a score page's title. The date opens a calendar; there is no way past today. */
@Composable
internal fun ForgeScoreDayBar(control: ForgeScoreDayControl) {
    var picking by remember { mutableStateOf(false) }
    val pick = StudioText.t("Choose a day")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        DayArrow(back = true, StudioText.t("Previous day"), control.read?.previousDay, control.open)
        Row(Modifier.clip(CircleShape).background(Forge.colors.surfaceTop)
                .clickable(role = Role.Button, onClickLabel = pick) { picking = true }
                .heightIn(min = 40.dp).padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(control.title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = Forge.colors.text,
                 maxLines = 1)
            Spacer(Modifier.width(ForgeMetrics.space2))
            Icon(Icons.Rounded.EventAvailable, null, tint = Forge.colors.accent, modifier = Modifier.size(16.dp))
        }
        DayArrow(back = false, StudioText.t("Next day"), control.read?.nextDay, control.open)
    }
    if (picking) ForgeDayPicker(control.day, { control.open(it.toString()) },
                                control.read?.firstDay?.let { runCatching { LocalDate.parse(it) }.getOrNull() }) { picking = false }
}

@Composable
private fun DayArrow(back: Boolean, label: String, day: String?, open: (String) -> Unit) {
    IconButton(onClick = { day?.let(open) }, enabled = day != null) {
        Icon(if (back) Icons.Rounded.ChevronLeft else Icons.Rounded.ChevronRight, label,
             tint = if (day != null) Forge.sceneInk.text else Forge.sceneInk.tertiary)
    }
}

/** The seven columns of a week chart as the way to each day's page. A day still ahead opens nothing. */
@Composable
internal fun ForgeScoreDayColumns(days: List<String>, onOpen: (String) -> Unit, chart: @Composable () -> Unit) {
    val today = logicalDayNow().toString()
    Box {
        chart()
        Row(Modifier.matchParentSize()) {
            days.forEach { day ->
                val label = scoreDayTitle(LocalDate.parse(day))
                Box(Modifier.weight(1f).fillMaxHeight().then(
                    if (day > today) Modifier
                    else Modifier.clickable(role = Role.Button) { onOpen(day) }.semantics { contentDescription = label }))
            }
        }
    }
}

/**
 * The day tapped in the Charge calendar: its date and Charge, one tap from the page. A row between the two, because a
 * cell is much smaller than a finger.
 */
@Composable
internal fun ForgeCalendarDayRow(day: String, charge: Double?, onOpen: () -> Unit) {
    val colors = Forge.colors
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(scoreDayTitle(LocalDate.parse(day)), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
             color = colors.text, modifier = Modifier.weight(1f))
        Text(charge?.let { scorePercentText(it) } ?: NO_VALUE, style = Forge.type.headline, color = colors.text)
        Icon(Icons.Rounded.ChevronRight, null, tint = colors.textTertiary, modifier = Modifier.size(18.dp))
    }
}

/** Under a chart or calendar whose days open. */
@Composable
internal fun ForgeScoreDayHint() {
    Text(StudioText.t("Tap a day to open it."), style = Forge.type.caption, color = Forge.colors.textSecondary,
         modifier = Modifier.padding(top = ForgeMetrics.space2))
}

/** A past day's Charge, Effort or Rest; [read] is null while the day is being read. */
@Composable
private fun ForgeScoreDayPage(kind: CoreScoreDay.Kind, day: String, read: CoreScoreDay.Read?, viewModel: AppViewModel,
                              onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = Forge.colors
    val scale = remember { UnitPrefs.effortScale(context) }
    val effortText = rememberEffortFormat()
    fun shown(v: Double) = if (kind == CoreScoreDay.Kind.Effort) UnitFormatter.effortValue(v, scale) else v
    fun whole(v: Double) = shown(v).roundToInt().toString()
    val page = read?.page
    val workouts by produceState<List<WorkoutRow>?>(null, day, read) {
        if (kind == CoreScoreDay.Kind.Effort) value = withContext(Dispatchers.IO) { workoutsOn(context, day) }
    }
    var openWorkout by remember { mutableStateOf<WorkoutRow?>(null) }
    openWorkout?.let { row -> ForgeWorkoutDetail(vm = viewModel, row = row, onDismiss = { openWorkout = null }) }
    var history by remember { mutableStateOf<CoreRead.Metric?>(null) }
    val score = page?.score
    val name = stringResource(when (kind) {
        CoreScoreDay.Kind.Charge -> R.string.forge_charge
        CoreScoreDay.Kind.Effort -> R.string.forge_effort
        CoreScoreDay.Kind.Rest -> R.string.forge_rest
    })
    val sentence = page?.missing ?: when (kind) {
        CoreScoreDay.Kind.Charge -> null
        CoreScoreDay.Kind.Effort -> page?.target?.let { t ->
            score?.let { page?.sentence(effortText(it), whole(t.start), whole(t.endInclusive)) }
        }
        CoreScoreDay.Kind.Rest -> page?.night?.let { n ->
            val clock = rememberClockFormatter()
            fun at(ts: Long) = Instant.ofEpochSecond(ts).atZone(ZoneId.systemDefault()).format(clock)
            stringResource(R.string.forge_sp_asleep_span, TodayTimeline.hoursMinutes(n.asleepMin), at(n.onsetTs), at(n.wakeTs))
        }
    }
    SettingsColumn {
        ScorePageHead(name, null, onBack)
        when (kind) {
            CoreScoreDay.Kind.Charge -> ScoreHero(score, score?.let { colors.chargeRing(it) } ?: colors.charge,
                OrganicMetric.Charge, score?.let { stringResource(chargeBandWord(it)) }, name, sentence)
            CoreScoreDay.Kind.Effort -> ScoreHero(score, colors.effort, OrganicMetric.Effort,
                page?.target?.let { stringResource(R.string.forge_sp_target, whole(it.start), whole(it.endInclusive)) },
                name, sentence, effortText)
            CoreScoreDay.Kind.Rest -> ScoreHero(score, colors.rest, OrganicMetric.Rest,
                score?.let { stringResource(RestWord.of(it)) }, name, sentence)
        }
        if (read == null || page == null) {
            ForgeLinesLoading(modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        } else {
            if (score != null || !workouts.isNullOrEmpty()) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.padding(horizontal = ForgeMetrics.space1), verticalAlignment = Alignment.CenterVertically) {
                    Text(score?.let {
                        stringResource(R.string.forge_sp_why, if (kind == CoreScoreDay.Kind.Effort) effortText(it) else scorePercentText(it))
                    } ?: read.words.whatAddedToIt, style = Forge.type.title2, color = Forge.sceneInk.text,
                         modifier = Modifier.weight(1f))
                    page.confidence?.let { tier ->
                        ForgeBadgePill(stringResource(when (tier) {
                            ScoreConfidence.CALIBRATING -> R.string.forge_ch_calibrating
                            ScoreConfidence.BUILDING -> R.string.forge_ch_building
                            ScoreConfidence.SOLID -> R.string.forge_ch_reliable
                        }), ForgeBadgeTone.Neutral)
                    }
                }
                when (kind) {
                    CoreScoreDay.Kind.Charge -> {
                        val drivers = page.drivers.mapNotNull(::driver)
                        if (drivers.isEmpty()) DayNote(read.words.noDrivers) else {
                            ChargeDriversCard(drivers, page.drivers.mapNotNull { d ->
                                val label = DRIVERS[d.label]?.first
                                val range = d.range
                                if (label == null || range == null) null else label to range
                            }.toMap())
                            DayNote(read.words.comparedThen)
                        }
                    }
                    CoreScoreDay.Kind.Effort -> workouts?.let { rows ->
                        if (rows.isEmpty()) DayNote(read.words.noWorkout)
                        else ForgeDayWorkouts(rows, effortText) { openWorkout = it }
                    }
                    CoreScoreDay.Kind.Rest -> if (page.factors.isNotEmpty()) {
                        ForgeCard(Modifier.fillMaxWidth()) {
                            page.factors.forEachIndexed { i, f ->
                                if (i > 0) Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
                                WhyRow(f.label, scorePercentText(f.value), f.direction,
                                       f.usual?.let { stringResource(R.string.forge_sp_usually, it.roundToInt()) }, f.value to f.usual)
                            }
                        }
                        DayNote(read.words.comparedThen)
                    }
                }
            }
            val effort = kind == CoreScoreDay.Kind.Effort
            ScoreDailyChart(page.chart.map { it.day to shown(it.value) }, if (effort && scale == EffortScale.WHOOP) 21.0 else 100.0,
                            when (kind) {
                                CoreScoreDay.Kind.Charge -> colors.charge
                                CoreScoreDay.Kind.Effort -> colors.effort
                                CoreScoreDay.Kind.Rest -> colors.rest
                            }, bars = effort,
                            bands = if (!effort) emptyList()
                                    else page.chart.map { p -> p.target?.let { shown(it.start)..shown(it.endInclusive) } },
                            caption = if (effort) stringResource(R.string.forge_sp_band) else null,
                            title = read.words.chartTitle,
                            onHistory = {
                                history = when (kind) {
                                    CoreScoreDay.Kind.Charge -> CoreRead.Metric.Charge
                                    CoreScoreDay.Kind.Effort -> CoreRead.Metric.Effort
                                    CoreScoreDay.Kind.Rest -> CoreRead.Metric.Rest
                                }
                            })
        }
        Spacer(Modifier.height(ForgeMetrics.space6))
    }
    ForgeMetricDetail(history) { history = null }
}

@Composable
private fun DayNote(text: String) {
    Text(text, style = Forge.type.body, color = Forge.sceneInk.secondary,
         modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
}

/** The core's driver names with the label and unit the shared row draws them by. */
private val DRIVERS = mapOf(
    "Heart rate variability" to (ChargeDriverLabel.HEART_RATE_VARIABILITY to ChargeDriverUnit.MILLISECONDS),
    "Resting heart rate" to (ChargeDriverLabel.RESTING_HEART_RATE to ChargeDriverUnit.BEATS_PER_MINUTE),
    "Sleep quality" to (ChargeDriverLabel.SLEEP_QUALITY to ChargeDriverUnit.PERCENT),
    "Respiratory rate" to (ChargeDriverLabel.RESPIRATORY_RATE to ChargeDriverUnit.BREATHS_PER_MINUTE),
    "Skin temperature" to (ChargeDriverLabel.SKIN_TEMPERATURE to ChargeDriverUnit.CELSIUS_DEVIATION),
)

/** The core's driver as the row draws it. The row shows no baseline or verdict, so those stay neutral. */
private fun driver(d: CoreScoreDay.Driver): ChargeDriver? = DRIVERS[d.label]?.let { (label, unit) ->
    ChargeDriver(label, d.deltaPoints, d.value, null, unit, ChargeDriverVerdict.entries.first())
}

/**
 * What was measured on a past day, under its rings on Today: the night, the heart figures, breathing, steps and the
 * workouts, as iOS's `ForgeTodayDayPage`. Nothing is worked out here; [row] is the day the rings stand on.
 */
@Composable
internal fun ForgePastDayFacts(day: String, row: CoreRead.Day?, viewModel: AppViewModel) {
    val context = LocalContext.current
    val colors = Forge.colors
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val read by produceState<Triple<String, CoreScoreDay.Night?, List<WorkoutRow>>?>(null, day, revision) {
        value = withContext(Dispatchers.IO) {
            CoreRead.open(context)
            Triple(day, CoreScoreDay.read(context, CoreScoreDay.Kind.Rest, day)?.page?.night, workoutsOn(context, day))
        }
    }
    // The last day's figures never stand under the new date.
    val facts = read?.takeIf { it.first == day && row?.day == day }
    if (facts == null || row == null) {
        ForgeLinesLoading(modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        return
    }
    val (_, night, workouts) = facts
    val clock = rememberClockFormatter()
    fun at(ts: Long) = Instant.ofEpochSecond(ts).atZone(ZoneId.systemDefault()).format(clock)
    fun number(v: Double, digits: Int) = String.format(java.util.Locale.getDefault(), "%,.${digits}f", v)
    val rows = listOfNotNull(
        night?.let {
            Triple(StudioText.t("Sleep"), "${TodayTimeline.hoursMinutes(it.asleepMin)} h",
                   StudioText.t("%@ to %@", at(it.onsetTs), at(it.wakeTs)))
        },
        row.hrv?.let { Triple(StudioText.t("Heart rate variability"), "${number(it, 0)} ms", null) },
        row.restingHr?.let { Triple(StudioText.t("Resting heart rate"), "$it bpm", null) },
        row.respRate?.let { Triple(StudioText.t("Breathing rate"), "${number(it, 1)} ${StudioText.t("breaths/min")}", null) },
        row.steps?.let { Triple(StudioText.t("Steps"), number(it.toDouble(), 0), null) },
    )
    if (rows.isNotEmpty()) ForgeCard(Modifier.fillMaxWidth()) {
        rows.forEachIndexed { i, (label, value, detail) ->
            if (i > 0) Box(Modifier.fillMaxWidth().height(ForgeMetrics.hairline).background(colors.divider))
            Row(Modifier.fillMaxWidth().padding(vertical = 10.dp).semantics(mergeDescendants = true) {},
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(label, style = Forge.type.body, color = colors.textSecondary, modifier = Modifier.weight(1f).alignByBaseline())
                Column(Modifier.alignByBaseline(), horizontalAlignment = Alignment.End) {
                    Text(value, style = Forge.type.headline, color = colors.text)
                    detail?.let { Text(it, style = Forge.type.footnote, color = colors.textSecondary) }
                }
            }
        }
    }
    var open by remember { mutableStateOf<WorkoutRow?>(null) }
    open?.let { ForgeWorkoutDetail(vm = viewModel, row = it, onDismiss = { open = null }) }
    if (workouts.isNotEmpty()) {
        Text(StudioText.t("Workouts"), style = Forge.type.title2, color = Forge.sceneInk.text,
             modifier = Modifier.padding(horizontal = ForgeMetrics.space1))
        ForgeDayWorkouts(workouts, rememberEffortFormat()) { open = it }
    }
    if (rows.isEmpty() && workouts.isEmpty() && row.charge == null && row.effort == null && row.rest == null) {
        DayNote(stringResource(R.string.forge_ed_nothing_day))
    }
}

/** The workouts that started on [day], newest first. */
private suspend fun workoutsOn(context: android.content.Context, day: String): List<WorkoutRow> {
    val date = LocalDate.parse(day)
    val zone = ZoneId.systemDefault()
    val back = ChronoUnit.DAYS.between(date, LocalDate.now(zone)).toInt() + 2
    return CoreWorkoutRows.rows(back, dismissedTrainingWorkouts(context)).orEmpty()
        .filter { Instant.ofEpochSecond(it.startTs).atZone(zone).toLocalDate() == date }
        .sortedByDescending { it.startTs }
}
