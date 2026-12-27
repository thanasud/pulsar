package com.noop.ui.forge

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noop.R
import com.noop.analytics.HydrationGoal
import com.noop.analytics.HydrationStore
import com.noop.data.DailyMetric
import com.noop.ui.AppViewModel
import com.noop.ui.BottomBarStyleStore
import com.noop.ui.DashboardCard
import com.noop.ui.DashboardCardPrefs
import com.noop.ui.HostedCardPrefs
import com.noop.ui.HostedPalette
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate

/**
 * Fork (DX23876), Android parity plan 2.3: the Today sections iOS can show that Forge Today did not draw (they went
 * with ryanbr's Today in E-3f): the latest workouts, the recovery vitals, Your Cards, the cycle card, the journal
 * card and the cards pulled in from Trends and Sleep. The cards are ryanbr's, taken from his current Today, in the Forge
 * colours. Training Load has its own file (`ForgeTrainingLoadCard.kt`).
 */
@Composable
private fun Classic(content: @Composable () -> Unit) {
    val colors = Forge.colors
    val tokens = remember(colors) { hostedTokens(colors) }
    HostedPalette(tokens, colors.dark) { content() }
}

/** The newest day carrying [pick], today first, as Today's per-field carry reads it. */
private fun latest(days: List<DailyMetric>, pick: (DailyMetric) -> Any?): DailyMetric? = days.lastOrNull { pick(it) != null }

/**
 * The night Today's Charge ring carries from, as the core resolves it (`TodayScores`, `TodaySnapshot`): none while
 * calibrating, never one from before a recalibration, so a tile cannot carry a Charge the ring above it refuses.
 * Today's own row when it scored; null without a core.
 */
@Composable
private fun carriedChargeDay(days: List<DailyMetric>): DailyMetric? {
    val context = androidx.compose.ui.platform.LocalContext.current
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val carried by androidx.compose.runtime.produceState<String?>(null, revision, days) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { com.noop.ui.TodayScores.current(context)?.chargeCarriedDay }.getOrNull()
        }
    }
    return carried?.let { day -> days.lastOrNull { it.day == day } }
}

/**
 * Opens a session on its own sheet, with the same actions the Workouts page offers (edit, copy, remove). The sheets
 * belong to the composable that asked.
 */
@Composable
internal fun rememberWorkoutOpener(viewModel: AppViewModel): (com.noop.data.WorkoutRow) -> Unit {
    var detail by remember { mutableStateOf<com.noop.data.WorkoutRow?>(null) }
    var editing by remember { mutableStateOf<Pair<com.noop.data.WorkoutRow, Boolean>?>(null) }
    detail?.let { row ->
        ForgeWorkoutDetail(vm = viewModel, row = row, onDismiss = { detail = null }, actions = {
            ForgeWorkoutActions(viewModel, row, onEdit = { r, copy -> detail = null; editing = r to copy },
                                onRemoved = { detail = null })
        })
    }
    editing?.let { (row, copy) ->
        ForgeWorkoutEditDialog(viewModel, row, copy, onClose = { editing = null })
    }
    return { detail = it }
}

@Composable
internal fun TodayWorkoutsForge(viewModel: AppViewModel, compact: TileSize? = null, onOpenAll: () -> Unit = {}) {
    val openWorkout = rememberWorkoutOpener(viewModel)
    // The session's own page, or the list before there is one, as iOS's `ForgeLastWorkoutWidget`.
    val open: (com.noop.data.WorkoutRow?) -> Unit = { row -> if (row != null) openWorkout(row) else onOpenAll() }
    val workouts by viewModel.workouts.collectAsState()
    val read by viewModel.workoutsRead.collectAsState()
    if (compact != null) { LatestWorkoutTile(workouts, compact, open); return }
    if (ForgeDesign.preview) { LatestWorkoutCard(workouts, read, open); return }
    Classic {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
            com.noop.ui.TodayWorkoutsSection(workouts) { }
        }
    }
}

@Composable
internal fun TodayRecoveryVitalsForge(viewModel: AppViewModel, onOpenMetric: (String) -> Unit) {
    val days by viewModel.recentDays.collectAsState()
    val today = com.noop.ui.logicalDayKeyNow()
    Classic {
        com.noop.ui.HeroMetricRows(day = days.lastOrNull { it.day == today }, carriedDay = carriedChargeDay(days),
                                   vitalsDay = latest(days) { it.avgHrv }, onOpenMetric = onOpenMetric)
    }
}

@Composable
internal fun TodayYourCardsForge(viewModel: AppViewModel, onOpenMetric: (String) -> Unit, onOpenSleep: () -> Unit,
                                 onOpenStress: () -> Unit, onOpenHydration: () -> Unit, onOpenCoach: () -> Unit,
                                 onCustomise: () -> Unit) {
    val context = LocalContext.current
    val days by viewModel.recentDays.collectAsState()
    val spo2Candidates by viewModel.spo2CandidateByDay.collectAsState()
    val hydrationEnabled = remember { NoopPrefs.hydrationTracking(context) }
    val cards = remember { DashboardCardPrefs.enabled(context) }.filter {
        (it != DashboardCard.HYDRATION || hydrationEnabled) && (it != DashboardCard.COACH || BottomBarStyleStore.coachEnabled)
    }
    if (cards.isEmpty()) return
    var hydrationMl by remember { mutableStateOf(0.0) }
    val hydrationSeq by HydrationStore.mutationSeq.collectAsState()
    LaunchedEffect(days, hydrationSeq) {
        hydrationMl = if (hydrationEnabled) runCatching { HydrationStore.total(viewModel.repo) }.getOrDefault(0.0) else 0.0
    }
    val today = com.noop.ui.logicalDayKeyNow()
    val day = days.lastOrNull { it.day == today } ?: days.lastOrNull()
    val steps = days.takeLast(30).mapNotNull { it.steps }.filter { it > 0 }
    val profile = remember { ProfileStore.from(context) }
    Classic {
        com.noop.ui.YourCardsSection(
            cards = cards,
            stepsAverage30 = (steps.takeIf { it.isNotEmpty() }?.average()) to steps.size,
            day = day, carriedDay = carriedChargeDay(days), vitalsDay = latest(days) { it.avgHrv },
            spo2Day = latest(days) { it.spo2Pct }, skinTempDay = latest(days) { it.skinTempC ?: it.skinTempDevC },
            hrvDay = latest(days) { it.avgHrv }, rhrDay = latest(days) { it.restingHr }, respDay = latest(days) { it.respRateBpm },
            stress = viewModel.todayStressCache, fitnessAge = viewModel.todayFitnessAgeCache,
            vo2max = viewModel.todayVo2maxCache, vitality = viewModel.todayVitalityCache,
            importedStepsForDay = null, estimatedStepsForDay = null, caloriesForDay = null,
            hydrationTotalMl = hydrationMl,
            hydrationGoalMl = if (hydrationEnabled) HydrationGoal.dailyGoalMl(profile.sex, day?.strain) else 0,
            onOpenHydration = onOpenHydration, onOpenStress = onOpenStress, onOpenMetric = onOpenMetric,
            onOpenSleep = onOpenSleep, onOpenCoupled = { }, onOpenCoach = { onOpenCoach() }, onCustomise = onCustomise,
            spo2CandidateByDay = spo2Candidates,
        )
    }
}

@Composable
internal fun TodayCycleForge(viewModel: AppViewModel) {
    val enabled by viewModel.cycleTrackingEnabled.collectAsState()
    val starts by viewModel.periodStarts.collectAsState()
    val v5 by viewModel.v5Signals.collectAsState()
    var tracker by remember { mutableStateOf(false) }
    if (ForgeDesign.preview) {
        // The new design's cycle card and page (iOS `ForgeCycleSummaryCard`, `ForgeCycleView`).
        var page by remember { mutableStateOf(false) }
        var logFirst by remember { mutableStateOf(false) }
        if (enabled) ForgeCycleSummaryCard(viewModel, onOpen = { logFirst = starts.isEmpty(); page = true },
                                           onLog = { logFirst = true; page = true }, keepsPlace = true)
        else Classic {
            com.noop.ui.MenstrualCycleHomeCard(enabled = enabled, result = v5?.cycle, starts = starts,
                onSetUp = { viewModel.setCycleTrackingEnabled(true); page = true },
                onOpen = { page = true }, onLogToday = { viewModel.logPeriodStart() })
        }
        if (page) ForgeCycleOverlay(viewModel, logFirst, onDismiss = { page = false; logFirst = false })
        return
    }
    Classic {
        com.noop.ui.MenstrualCycleHomeCard(enabled = enabled, result = v5?.cycle, starts = starts,
            onSetUp = { viewModel.setCycleTrackingEnabled(true); tracker = true },
            onOpen = { tracker = true }, onLogToday = { viewModel.logPeriodStart() })
    }
    val cycle = v5?.cycle
    if (tracker && cycle != null) Classic {
        com.noop.ui.CycleTrackerDialog(result = cycle, starts = starts, onLog = viewModel::logPeriodStart,
            onDelete = viewModel::deletePeriodStart, onDeleteAll = viewModel::deleteAllPeriodStarts,
            onDismiss = { tracker = false })
    }
}

@Composable
internal fun TodayJournalForge(viewModel: AppViewModel, onOpenJournal: () -> Unit) {
    val days by viewModel.recentDays.collectAsState()
    Classic { com.noop.ui.JournalReminderCard(viewModel = viewModel, days = days, onOpenJournal = onOpenJournal) }
}

@Composable
internal fun TodayAddedCardsForge(viewModel: AppViewModel, onOpenMetric: (String) -> Unit, onOpenSleep: () -> Unit,
                                  onOpenStress: () -> Unit) {
    val context = LocalContext.current
    val days by viewModel.recentDays.collectAsState()
    val cards = remember { HostedCardPrefs.enabled(context) }
    if (cards.isEmpty()) return
    Classic {
        com.noop.ui.HostedCardsSection(cards = cards, days = days, viewModel = viewModel,
            effortScale = com.noop.ui.UnitPrefs.effortScale(context), onOpenStress = onOpenStress,
            onOpenSleep = onOpenSleep, onOpenMetric = onOpenMetric)
    }
}

/**
 * The guided session (iOS `liveSessionCover`, opened from the quick actions): starts one when none runs, else shows
 * the running one again, never displacing a session or an unseen summary. ryanbr's session screen in Forge colours.
 */
@Composable
internal fun ForgeLiveSessionCover(viewModel: AppViewModel, onClose: () -> Unit) {
    val context = LocalContext.current
    LaunchedEffect(Unit) {
        if (com.noop.ui.LiveSessionRunner.active.value == null) com.noop.ui.startOrResumeLiveSession(viewModel, context)
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Classic { com.noop.ui.LiveSessionScreen(vm = viewModel, onClose = onClose) }
    }
}

/**
 * The latest session over two columns: how long it was, and what it was (owner's table, 2026-11-19).
 * iOS's twin is `ForgeLastWorkoutWidget(compact:)`. The same sixty-day window and the same newest-first
 * pick as the full card, so the two forms cannot name different sessions.
 */
@Composable
private fun LatestWorkoutTile(workouts: List<com.noop.data.WorkoutRow>, compact: TileSize,
                              onOpen: (com.noop.data.WorkoutRow?) -> Unit) {
    val now = System.currentTimeMillis() / 1000
    val row = workouts.filter { it.endTs >= now - 60 * 86_400 }.maxByOrNull { it.endTs }
    val minutes = row?.let { ((it.durationS ?: (it.endTs - it.startTs).coerceAtLeast(0).toDouble()) / 60) }
    val short = minutes != null && minutes < 60
    val effort = rememberEffortFormat()
    ForgeCardTile(Icons.Rounded.DirectionsRun, stringResource(R.string.forge_lw_title),
                  minutes?.let { if (short) it.toInt().toString() else TodayTimeline.hoursMinutes(it) },
                  when { minutes == null -> ""; short -> com.noop.core.StudioText.t("min"); else -> com.noop.core.StudioText.t("h") },
                  row?.let { rememberSessionName(it) + if (compact == TileSize.Medium) " · " + dayAndTime(it.startTs) else "" },
                  Forge.colors.effort,
                  foot = row?.let { com.noop.ui.parseZonePercents(it.zonesJSON) }?.let { ForgeTileFoot.Zones(it) },
                  trailing = if (compact == TileSize.Medium) row?.strain?.let { stringResource(R.string.forge_effort) + " " + effort(it) }
                             else null) { onOpen(row) }
}

/** "Today 17:20", "Yesterday 17:20", else the day and month, as iOS's `workoutDayText` with the time. */
@Composable
private fun dayAndTime(ts: Long): String {
    val at = java.time.Instant.ofEpochSecond(ts).atZone(java.time.ZoneId.systemDefault())
    val today = LocalDate.now()
    val locale = java.util.Locale.getDefault()
    val day = when (at.toLocalDate()) {
        today -> com.noop.core.StudioText.t("Today")
        today.minusDays(1) -> com.noop.core.StudioText.t("Yesterday")
        else -> at.format(java.time.format.DateTimeFormatter.ofPattern(
            android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMM"), locale))
    }
    return day + " " + clockText(ts)
}
