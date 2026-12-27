package com.noop.ui.forge

import androidx.compose.material.icons.rounded.MonitorHeart
import android.content.Context
import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.noop.R
import com.noop.core.CoreForgeDisplay
import com.noop.core.CoreRead
import com.noop.core.CoreStress
import com.noop.data.DailyMetric
import com.noop.ui.AppViewModel
import com.noop.ui.FullDayChartScreen
import com.noop.ui.NoopPrefs
import com.noop.ui.ProfileStore
import com.noop.ui.StressBand
import com.noop.ui.TimelinePoint
import com.noop.ui.TimelineTimeAxisLabels
import com.noop.ui.TimelineWorkoutSpan
import com.noop.ui.chartTimeTicks
import com.noop.ui.mainSleepSpan
import com.noop.ui.sportIcon
import com.noop.ui.workoutSpansOverlapping
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Fork (DX23876): the Android twin of iOS `ForgeDayHeartWidget`, "Your day". The pulse from falling asleep last night
 * to now, coloured on the one pulse scale (blue at rest to red in zone 5), with last night's sleep as a band and a
 * moon, a sport glyph at each workout, the peak marked on the curve and a dashed line at the resting pulse. Under it
 * the resting pulse, the lowest pulse asleep and the peak with its time, then one line on today's stress that opens
 * Stress. Adopted from DX23876/noop#58 by @sondrealf.
 *
 * Every figure comes from ONE `CoreForgeDisplay.daySummary` call over the one clock the reload read, so the curve,
 * its figures and the stress line describe the same window. The colour levels come from the core as well
 * (`CoreForgeDisplay.pulseLevels`); this file only draws. The card opens the Deep Timeline. The header shows a pulse
 * only while a strap streams one, marked as now.
 */
@Composable
internal fun DayHeartWideCard(viewModel: AppViewModel, onOpenStress: () -> Unit = {}) {
    val context = LocalContext.current
    val colors = Forge.colors
    val zone = remember { ZoneId.systemDefault() }
    val coreRevision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val dayStart = LocalDate.now(zone).atStartOfDay(zone).toEpochSecond()
    val allWorkouts by viewModel.workouts.collectAsStateWithLifecycle()
    val recentDays by viewModel.recentDays.collectAsStateWithLifecycle()
    val scaleResting = remember(recentDays) { pulseScaleResting(recentDays) }
    val strapId = viewModel.activeStrapId

    var read by remember { mutableStateOf(false) }
    val data by produceState<DayHeartData?>(null, coreRevision, dayStart, scaleResting, strapId) {
        value = withContext(Dispatchers.IO) { runCatching { loadDayHeart(context, viewModel, strapId, dayStart, scaleResting, zone) }.getOrNull() }
        read = true
    }

    var open by remember { mutableStateOf(false) }
    if (open) {
        ForgeOverlayPage(onDismiss = { open = false }) {
            ForgeSceneBackdrop(ForgeBackdrop.Sky) { FullDayChartScreen(vm = viewModel, onBack = { open = false }) }
        }
    }

    val d = data
    val title = stringResource(R.string.forge_de_title)
    val summary = d?.summary
    val hasCurve = d != null && d.heart.size >= 2
    ForgeCard(Modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space3)) {
            Column(Modifier.fillMaxWidth().clickable(role = Role.Button) { open = true },
                   verticalArrangement = Arrangement.spacedBy(ForgeMetrics.space2)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Favorite, contentDescription = null, tint = colors.heart, modifier = Modifier.size(18.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(title, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                        if (d != null) {
                            Text(stringResource(R.string.forge_day_to_now, clockText(context, d.windowStart)),
                                 style = Forge.type.caption, color = colors.textSecondary)
                        }
                    }
                    DayHeartNow(viewModel)
                    Icon(androidx.compose.material.icons.Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null,
                         tint = colors.textTertiary)
                }
                if (hasCurve && d != null) {
                    val ticks = remember(d.windowStart, d.now) { chartTimeTicks(d.windowStart, d.now, zone) }
                    val dayWorkouts = remember(allWorkouts, d.windowStart, d.now) {
                        workoutSpansOverlapping(allWorkouts.map { TimelineWorkoutSpan(it.startTs, it.endTs, it.sport) },
                                                d.windowStart..d.now)
                    }
                    val chartLabel = stringResource(R.string.forge_day_since_last_night)
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        DayHeartChart(d, dayWorkouts, ticks,
                                      Modifier.fillMaxWidth().height(170.dp).clearAndSetSemantics { contentDescription = chartLabel })
                        TimelineTimeAxisLabels(ticks = ticks, windowStart = d.windowStart, windowEnd = d.now)
                    }
                    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top) {
                        val bpmUnit = stringResource(R.string.forge_unit_bpm)
                        DayHeartFigure(stringResource(R.string.forge_day_at_rest), summary?.restingBpm, bpmUnit, Modifier.weight(1f))
                        Box(Modifier.width(1.dp).height(34.dp).background(colors.divider))
                        DayHeartFigure(stringResource(R.string.forge_day_lowest_asleep), summary?.asleepLowBpm, bpmUnit, Modifier.weight(1f))
                        Box(Modifier.width(1.dp).height(34.dp).background(colors.divider))
                        DayHeartFigure(stringResource(R.string.forge_day_peak), summary?.peakBpm,
                                       summary?.peakTs?.let { clockText(context, it) } ?: "", Modifier.weight(1f))
                    }
                } else if (d == null && !read) {
                    ForgeLinesLoading()
                } else {
                    // When the curve comes, in one line under the title, as iOS (design critique 2026-11-28).
                    ForgeTileEmpty(Icons.Rounded.MonitorHeart, stringResource(R.string.forge_day_heart_empty), colors.heart)
                }
            }
            if (summary != null && (summary.stressNow != null || summary.highStressMinutes > 0)) {
                Box(Modifier.fillMaxWidth().height(1.dp).background(colors.divider))
                DayHeartStressLine(summary, onOpenStress)
            }
        }
    }
}

/** The pulse right now beside the title. Its own composable, so each beat redraws this figure and not the chart. */
@Composable
private fun DayHeartNow(viewModel: AppViewModel) {
    val colors = Forge.colors
    val bpm by viewModel.bpm.collectAsState()
    val now = bpm?.takeIf { it > 0 } ?: return
    Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(R.string.forge_lt_now), style = Forge.type.caption, color = colors.textSecondary)
        Text(now.toString(), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.heart)
        Text(stringResource(R.string.forge_unit_bpm), style = Forge.type.caption, color = colors.textSecondary)
    }
}

/** "Stress now Moderate · high for about 1 h 30 min": only what today's scored stress says; a tap opens Stress. */
@Composable
private fun DayHeartStressLine(summary: CoreForgeDisplay.DaySummary, onOpen: () -> Unit) {
    val colors = Forge.colors
    val hint = stringResource(R.string.forge_day_opens_stress)
    val ramp = listOf(colors.accent, ForgeTokens.StrandPalette.metricAmber.resolve(), ForgeTokens.StrandPalette.metricRose.resolve())
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = hint, onClick = onOpen)
            .padding(vertical = ForgeMetrics.space1),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.width(22.dp).height(7.dp).background(Brush.horizontalGradient(ramp), RoundedCornerShape(50)))
        Text(stringResource(R.string.forge_vt_stress), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
             color = colors.text)
        summary.stressNow?.let { level ->
            val band = StressBand.forScore(level)
            val word = stringResource(when (band) {
                StressBand.Low -> R.string.forge_day_calm
                StressBand.Medium -> R.string.forge_day_moderate
                StressBand.High -> R.string.forge_day_high
            })
            val tint = when (band) { StressBand.Low -> ramp[0]; StressBand.Medium -> ramp[1]; StressBand.High -> ramp[2] }
            Text(stringResource(R.string.forge_day_stress_now, word), style = Forge.type.subhead, color = tint)
        }
        if (summary.highStressMinutes > 0) {
            Text(stringResource(R.string.forge_day_stress_high_for, forgeDurationWords(summary.highStressMinutes)),
                 style = Forge.type.subhead, color = colors.textSecondary)
        }
        Box(Modifier.weight(1f))
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textTertiary, modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun DayHeartFigure(label: String, value: Double?, note: String, modifier: Modifier) {
    Column(modifier.padding(start = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label, style = Forge.type.caption, color = Forge.colors.textSecondary)
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(value?.roundToInt()?.toString() ?: "–", style = Forge.type.title2, color = Forge.colors.text)
            Text(note, style = Forge.type.caption, color = Forge.colors.textSecondary)
        }
    }
}

/** "1 h 12 min", "45 min", "2 h": a length said in words rather than on a clock face (iOS `ForgeNightNeed.durationWords`). */
@Composable
internal fun forgeDurationWords(minutes: Int): String {
    val m = max(0, minutes)
    return when {
        m < 60 -> stringResource(R.string.forge_day_min, m)
        m % 60 == 0 -> stringResource(R.string.forge_day_h, m / 60)
        else -> stringResource(R.string.forge_day_h_min, m / 60, m % 60)
    }
}

private fun clockText(context: Context, epochSec: Long): String =
    DateFormat.getTimeFormat(context).format(Date(epochSec * 1000L))

// MARK: - Data

/** What the card draws, all read once over one clock ([now]). */
private class DayHeartData(
    val windowStart: Long,
    val now: Long,
    val heart: List<CoreRead.HeartPoint>,
    val sleep: LongRange?,
    val summary: CoreForgeDisplay.DaySummary?,
    val rangeLo: Double,
    val rangeHi: Double,
    /** Colour levels of evenly spaced bpm from [rangeLo] to [rangeHi], for the curve's vertical brush. */
    val brushLevels: List<Double>?,
)

/**
 * The same reads and selection as the Deep Timeline: every sleep of the last two days, the longest one overlapping
 * today as the night, never a nap. The night that ended today opens the window, so the card reads from falling
 * asleep to now.
 */
private suspend fun loadDayHeart(context: Context, vm: AppViewModel, strapId: String, dayStart: Long,
                                 scaleResting: Double?, zone: ZoneId): DayHeartData? {
    CoreRead.open(context)
    val now = System.currentTimeMillis() / 1000L
    val today = dayStart..max(now, dayStart + 1)
    val sleeps = runCatching { vm.repo.allSleepSessionsUnion(strapId, 2) }.getOrDefault(emptyList())
        .map { it.effectiveStartTs..it.endTs }
    val night = mainSleepSpan(sleeps, today)
    val start = min(night?.first ?: dayStart, dayStart)
    val heart = CoreRead.heartRate(start, now)
    val stress = CoreStress.day(NoopPrefs.stressPersonalBaseline(context))?.result?.timeline.orEmpty()
        .map { it.startTs to it.level }
    val resting = CoreRead.day(LocalDate.now(zone).toString())?.restingHr?.toDouble()
    val summary = CoreForgeDisplay.daySummary(heart.map { it.ts to it.bpm }, night?.first, night?.last, resting, stress, now)
    val (lo, hi) = valueRange(heart.map { it.bpm } + listOfNotNull(summary?.restingBpm))
    return DayHeartData(start, now, heart, night, summary, lo, hi, pulseBrushLevels(context, lo, hi, scaleResting))
}

/** Whole tens around the day's range, so a resting day and a race day both fill the card (iOS `valueRange`). */
private fun valueRange(values: List<Double>): Pair<Double, Double> {
    val lo = values.minOrNull() ?: return 40.0 to 120.0
    val hi = values.maxOrNull() ?: return 40.0 to 120.0
    val floorV = max(30.0, floor((lo - 5) / 10) * 10)
    val ceilV = max(floorV + 30, ceil((hi + 5) / 10) * 10)
    return floorV to ceilV
}

/** The latest stored resting pulse the pulse scale is anchored at (iOS `PulseColorScale.level`). */
internal fun pulseScaleResting(days: List<DailyMetric>): Double? =
    days.filter { (it.restingHr ?: 0) > 0 }.maxByOrNull { it.day }?.restingHr?.toDouble()

/**
 * The colour level of 24 evenly spaced bpm from [lo] to [hi], from the core, anchored at the wearer's own heart-rate
 * zones and resting pulse. Blocking work: call off the main thread.
 */
internal fun pulseBrushLevels(context: Context, lo: Double, hi: Double, resting: Double?): List<Double>? {
    val zones = runCatching { ProfileStore.from(context.applicationContext).hrZoneSet.zones.map { it.lower } }
        .getOrNull() ?: return null
    val steps = 24
    val bpm = List(steps) { lo + (hi - lo) * it / (steps - 1) }
    return CoreForgeDisplay.pulseLevels(bpm, zones, resting)
}

// MARK: - Drawing

private const val DAY_CHART_PAD_PX = 8f

@Composable
private fun DayHeartChart(d: DayHeartData, workouts: List<TimelineWorkoutSpan>, ticks: List<Pair<Long, String>>,
                           modifier: Modifier) {
    val colors = Forge.colors
    val density = LocalDensity.current
    val steps = ForgePulseColors.steps()
    val span = (d.now - d.windowStart).coerceAtLeast(1L)
    val range = (d.rangeHi - d.rangeLo).coerceAtLeast(1.0)
    val summary = d.summary
    val resting = summary?.restingBpm
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val widthPx = with(density) { maxWidth.toPx() }
        val heightPx = with(density) { maxHeight.toPx() }
        fun px(ts: Long): Float = ((ts - d.windowStart).toFloat() / span).coerceIn(0f, 1f) * widthPx
        fun py(v: Double): Float {
            val usable = (heightPx - 2f * DAY_CHART_PAD_PX).coerceAtLeast(1f)
            return DAY_CHART_PAD_PX + ((d.rangeHi - v) / range).toFloat().coerceIn(0f, 1f) * usable
        }
        val gridColor = colors.divider
        val restColor = colors.textTertiary
        val bandColor = colors.sleepDeep.copy(alpha = 0.32f)
        val wakeColor = colors.sleepLight.copy(alpha = 0.5f)
        val fallback = colors.heart
        val brushLevels = d.brushLevels
        Canvas(Modifier.fillMaxSize()) {
            if (size.width <= 0f || size.height <= 0f) return@Canvas
            d.sleep?.let { s ->
                val x0 = px(s.first)
                val x1 = px(s.last)
                drawRect(bandColor, topLeft = Offset(x0, 0f),
                         size = androidx.compose.ui.geometry.Size((x1 - x0).coerceAtLeast(0f), size.height))
                if (s.last < d.now) {
                    drawLine(wakeColor, Offset(x1, 0f), Offset(x1, size.height), strokeWidth = 1f,
                             pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f, 3f), 0f))
                }
            }
            val dotted = PathEffect.dashPathEffect(floatArrayOf(4f, 6f), 0f)
            ticks.forEach { (ts, _) ->
                val x = px(ts)
                if (x in 0f..size.width) drawLine(gridColor, Offset(x, 0f), Offset(x, size.height), strokeWidth = 1f, pathEffect = dotted)
            }
            if (resting != null && resting in d.rangeLo..d.rangeHi) {
                val y = py(resting)
                drawLine(restColor, Offset(0f, y), Offset(size.width, y), strokeWidth = 1.5f,
                         pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 6f), 0f))
            }
            val pts = d.heart.filter { it.bpm.isFinite() }
            if (pts.size >= 2) {
                val path = Path().apply {
                    moveTo(px(pts.first().ts), py(pts.first().bpm))
                    for (i in 1 until pts.size) lineTo(px(pts[i].ts), py(pts[i].bpm))
                }
                val stroke = Stroke(width = 2.5f * density.density, cap = StrokeCap.Round, join = StrokeJoin.Round)
                if (brushLevels != null && steps.isNotEmpty()) {
                    drawPath(path, ForgePulseColors.verticalBrush(brushLevels, steps, py(d.rangeLo), py(d.rangeHi)), style = stroke)
                } else {
                    drawPath(path, fallback, style = stroke)
                }
            }
            val peakTs = summary?.peakTs
            val peakBpm = summary?.peakBpm
            if (peakTs != null && peakBpm != null) {
                val c = Offset(px(peakTs), py(peakBpm))
                drawCircle(colors.surface, radius = 7.dp.toPx(), center = c)
                drawCircle(if (brushLevels != null && steps.isNotEmpty()) ForgePulseColors.color(5.0, steps) else fallback,
                           radius = 4.dp.toPx(), center = c)
            }
        }
        // The moon at the start of the night's band.
        d.sleep?.let { s ->
            Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = colors.sleepLight,
                 modifier = Modifier.offset(x = with(density) { (px(s.first) + 4f).toDp() }, y = 4.dp).size(14.dp))
        }
        // A sport glyph above each workout's peak, on the same value scale as the curve.
        workouts.forEach { w ->
            val peak = d.heart.filter { it.ts in w.start..w.end }.maxByOrNull { it.bpm } ?: return@forEach
            val cx = px(peak.ts).coerceIn(14f, (widthPx - 14f).coerceAtLeast(14f))
            val cy = max(38f, py(peak.bpm) - 20f)
            Box(Modifier.offset(x = with(density) { (cx - 11f).toDp() }, y = with(density) { (cy - 11f).toDp() })
                    .size(22.dp).background(colors.effort, RoundedCornerShape(6.dp)),
                contentAlignment = Alignment.Center) {
                Icon(sportIcon(w.sport), contentDescription = null, tint = colors.onDark, modifier = Modifier.size(13.dp))
            }
        }
        // The peak's number over its dot.
        val peakTs = summary?.peakTs
        val peakBpm = summary?.peakBpm
        if (peakTs != null && peakBpm != null) {
            val cx = px(peakTs).coerceIn(20f, (widthPx - 20f).coerceAtLeast(20f))
            val cy = max(2f, py(peakBpm) - 26f * density.density)
            Text(peakBpm.roundToInt().toString(), style = Forge.type.captionNumber, color = colors.text,
                 textAlign = TextAlign.Center,
                 modifier = Modifier.offset(x = with(density) { (cx - 20f).toDp() }, y = with(density) { cy.toDp() }).width(40.dp))
        }
    }
}

/**
 * The Deep Timeline's heart-rate curve redrawn in pulse colours, laid over [TimelineChart][com.noop.ui.TimelineChart]
 * with the same geometry (window x-scale, visible min and max as the value scale, the same stroke padding) so it
 * covers the plain line exactly. The colour levels come from the core (`CoreForgeDisplay.pulseLevels`).
 */
@Composable
internal fun PulseLineOverlay(points: List<TimelinePoint>, windowStart: Long, windowEnd: Long, resting: Double?,
                              modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val vis = remember(points, windowStart, windowEnd) {
        points.filter { it.ts in windowStart..windowEnd && it.value.isFinite() }
    }
    if (vis.size < 2) return
    val mn = vis.minOf { it.value }
    val mx = vis.maxOf { it.value }
    val levels by produceState<List<Double>?>(null, mn, mx, resting) {
        value = withContext(Dispatchers.IO) { runCatching { pulseBrushLevels(context, mn, max(mx, mn + 1.0), resting) }.getOrNull() }
    }
    val steps = ForgePulseColors.steps()
    val lv = levels ?: return
    val span = (windowEnd - windowStart).coerceAtLeast(1L)
    val range = (mx - mn).takeIf { it > 0.0 } ?: 1.0
    Canvas(modifier) {
        if (size.width <= 0f || size.height <= 0f) return@Canvas
        val pad = 6.5f
        val usable = (size.height - 2f * pad).coerceAtLeast(1f)
        fun x(ts: Long) = ((ts - windowStart).toFloat() / span) * size.width
        fun y(v: Double) = pad + ((mx - v) / range).toFloat() * usable
        val path = Path().apply {
            moveTo(x(vis.first().ts), y(vis.first().value))
            for (i in 1 until vis.size) lineTo(x(vis[i].ts), y(vis[i].value))
        }
        // The brush spans the value range the levels were read for: mn at the bottom row, the top of the range above it.
        val top = max(mx, mn + 1.0)
        drawPath(path, ForgePulseColors.verticalBrush(lv, steps, y(mn), y(top)),
                 style = Stroke(width = 2.5f, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}
