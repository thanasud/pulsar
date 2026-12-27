package com.noop.ui.forge

import com.noop.core.ChartFigure
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.analytics.StagePercentages
import com.noop.core.CoreRead
import com.noop.data.DailyMetric
import com.noop.data.HrBucket
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.TextStyle as DayTextStyle
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/*
 * Fork (DX23876): the Sleep tab's week strip and its night in lanes, the Android twin of iOS `ForgeSleepWeekStrip`
 * and `ForgeStageLanes` (StrandiOS/Forge/ForgeStageLanes.swift). Drawing only: the pulse level of a bpm is the
 * view's own scaling of an already measured series (the night's lowest beat to its 99th percentile), as on iOS.
 */

/** "7:46": a length in hours as the head spells a night, short enough for seven columns. */
private fun clockHours(hours: Double): String {
    val minutes = (hours * 60).roundToInt()
    return "%d:%02d".format(minutes / 60, minutes % 60)
}

/** "1 h 12 min", "45 min", "2 h": a length said in words, as iOS `ForgeNightNeed.durationWords`. */
@Composable
internal fun durationWords(minutes: Int): String {
    val m = max(0, minutes)
    return when {
        m < 60 -> stringResource(R.string.notif_duration_minutes, m)
        m % 60 == 0 -> stringResource(R.string.notif_duration_hours, m / 60)
        else -> stringResource(R.string.notif_duration_hours_minutes, m / 60, m % 60)
    }
}

/**
 * The week under the night: the seven nights up to the shown wake day as bars of time asleep, the need as a line,
 * the shown night in full colour. Read from the same stored nightly totals the History chart draws.
 */
@Composable
internal fun ForgeSleepWeekStrip(wakeDay: String, days: List<DailyMetric>, needMin: Double) {
    val colors = Forge.colors
    val locale = Locale.getDefault()
    val end = runCatching { LocalDate.parse(wakeDay) }.getOrNull() ?: return
    val byDay = remember(days) { days.associate { it.day to it.totalSleepMin } }
    val rows = (6 downTo 0).map { back ->
        val date = end.minusDays(back.toLong())
        Triple(date.toString(), date, byDay[date.toString()]?.let { it / 60 })
    }
    val needH = needMin / 60
    val top = max(needH, rows.mapNotNull { it.third }.maxOrNull() ?: needH) * 1.1
    val spoken = rows.joinToString(", ") { (_, date, hours) ->
        date.dayOfWeek.getDisplayName(DayTextStyle.FULL, locale) + " " +
            (hours?.let { clockHours(it) } ?: "–")
    }
    ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken }, contentPadding = 14.dp) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
            rows.forEach { (key, date, hours) ->
                val shown = key == wakeDay
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                       verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(hours?.let { clockHours(it) } ?: "–",
                         style = Forge.type.footnote.copy(fontWeight = if (shown) FontWeight.Bold else FontWeight.Medium,
                                                          fontFeatureSettings = "tnum", textAlign = TextAlign.Center),
                         color = if (shown) colors.text else colors.textTertiary, maxLines = 1, softWrap = false,
                         modifier = Modifier.fillMaxWidth())
                    Canvas(Modifier.fillMaxWidth().height(72.dp)) {
                        val h = size.height
                        val r = CornerRadius(6.dp.toPx(), 6.dp.toPx())
                        drawRoundRect(colors.text.copy(alpha = 0.05f), Offset.Zero, size, r)
                        if (hours != null) {
                            val bar = max(4.dp.toPx(), (h * hours / top).toFloat())
                            drawRoundRect(colors.rest.copy(alpha = if (shown) 1f else 0.45f), Offset(0f, h - bar),
                                          Size(size.width, bar), r)
                        }
                        // The need, a line across every bar.
                        val y = (h - h * needH / top).toFloat()
                        drawRect(colors.text.copy(alpha = 0.55f), Offset(0f, y - 0.75.dp.toPx()), Size(size.width, 1.5.dp.toPx()))
                    }
                    Text(date.dayOfWeek.getDisplayName(DayTextStyle.NARROW, locale),
                         style = Forge.type.caption.copy(fontWeight = if (shown) FontWeight.Bold else FontWeight.Medium),
                         color = if (shown) colors.text else colors.textSecondary, maxLines = 1)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        // What the line across the bars is, once, in words.
        Text(stringResource(R.string.forge_sl_week_line, clockHours(needH)), style = Forge.type.caption,
             color = colors.textSecondary)
    }
}

/** Four evenly spaced moments across the night: onset, two between, wake (iOS `ForgeStageLanes.ticks`). */
internal fun stageLaneTicks(start: Long, end: Long): List<Long> =
    (0 until 4).map { start + ((end - start) * it / 3.0).toLong() }

/**
 * The night in lanes: the sleeping pulse from blue to red with its lowest point, then one lane per stage (awake, REM,
 * light, deep) with its share and length, ruled at the pulse chart's time marks.
 *
 * A symbol in the header swaps the lanes for the Mac's stages graph ([ForgeSleepStageGraph]), which the wearer can
 * tap stage by stage, or for the Mac's stepped stage chart ([ForgeStageHypnogram]) in the shape picked there
 * ([ForgeSteppedStyle]); the choice is kept on the device ([ForgeNightChart]), as on iOS. [days] are the screen's own
 * day rows, which the graph's usual range per stage is worked out from in the core.
 */
@Composable
internal fun ForgeStageLanes(night: CoreRead.Night, zone: ZoneId, viewModel: com.noop.ui.AppViewModel,
                             days: List<DailyMetric> = emptyList()) {
    val colors = Forge.colors
    val clock = rememberClockFormatter()
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    val chartPrefs = rememberNightChartPrefs()
    var chart by remember(chartPrefs) { mutableStateOf(ForgeNightChart.read(chartPrefs)) }
    var steppedStyle by remember(chartPrefs) { mutableStateOf(ForgeSteppedStyle.read(chartPrefs)) }
    // Three-minute pulse buckets for this night, mean bpm per bucket as iOS `hrBuckets(bucketSeconds: 180)`; the
    // graph reads its own one-minute buckets, so none are read here while it shows.
    val buckets by produceState<List<HrBucket>>(emptyList(), night.startTs, night.endTs, revision, chart) {
        if (chart != ForgeNightChart.LANES) { value = emptyList(); return@produceState }
        value = withContext(Dispatchers.IO) {
            runCatching { viewModel.repo.hrBucketsUnion(viewModel.activeStrapId, night.startTs, night.endTs, 180L) }
                .getOrDefault(emptyList())
        }
    }
    val summary = SleepSummary.of(night)
    val shares = StagePercentages.wholePercentages(SleepSummary.stages.map { (summary.minutesByStage[it] ?: 0).toDouble() })
    // The runs smoothed for display in the core (`StageRunSmoothing`, 90 s), as the iOS lanes draw them.
    val raw = remember(night) { night.stages.sortedBy { it.start } }
    val stretches by produceState(raw, raw) {
        value = withContext(Dispatchers.IO) {
            com.noop.core.CoreForgeDisplay.smoothStages(raw.map {
                com.noop.core.CoreForgeDisplay.StageRun(it.stage, it.start.toDouble(), it.end.toDouble())
            })?.map { CoreRead.Night.Stage(it.stage, it.start.toLong(), it.end.toLong()) } ?: raw
        }
    }
    val origin = night.startTs
    val span = max(1L, (stretches.maxOfOrNull { it.end } ?: (origin + 1)) - origin)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        StageChartHeader(
            chart,
            onChoose = { chosen ->
                chart = chosen
                ForgeNightChart.write(chartPrefs, chosen)
            },
            style = steppedStyle,
            onStyle = { chosen ->
                steppedStyle = chosen
                ForgeSteppedStyle.write(chartPrefs, chosen)
            },
        )
        if (chart == ForgeNightChart.GRAPH) ForgeSleepStageGraph(night, zone, viewModel, days)
        else if (chart == ForgeNightChart.HYPNOGRAM) ForgeStageHypnogram(summary, shares, stretches, origin, span, zone, steppedStyle)
        else ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                PulseBlock(buckets.filter { it.avgBpm > 0 }, origin, origin + span, zone, clock)
                SleepSummary.laneOrder.forEach { stage ->
                    val minutes = summary.minutesByStage[stage] ?: 0
                    val pct = shares?.getOrNull(SleepSummary.stages.indexOf(stage)) ?: 0
                    LaneRow(stage, minutes, pct, stretches.filter { it.stage == stage }, origin, span)
                }
            }
        }
    }
}

@Composable
private fun PulseBlock(buckets: List<HrBucket>, start: Long, end: Long, zone: ZoneId,
                       clock: java.time.format.DateTimeFormatter) {
    val colors = Forge.colors
    // Ties on the lowest value go to the later bucket, as iOS's `min` over (bpm, then later ts).
    val low = buckets.minWithOrNull(compareBy<HrBucket>({ it.avgBpm }, { -it.bucket }))
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            Text(stringResource(R.string.forge_heart_rate), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = colors.text)
            Spacer(Modifier.weight(1f).padding(start = 8.dp))
            if (low != null) {
                Text(stringResource(R.string.forge_sl_lowest, low.avgBpm.roundToInt(),
                                    Instant.ofEpochSecond(low.bucket).atZone(zone).format(clock)),
                     style = Forge.type.caption, color = colors.textSecondary, maxLines = 1)
            }
        }
        NightPulseChart(buckets, low, start, end, zone, clock)
    }
}

/**
 * The sleeping pulse as a curve whose colour climbs from blue to red with the beat, a dot on its lowest minute, on the
 * lanes' own time span so a spike sits right above the stage it happened in.
 */
@Composable
private fun NightPulseChart(buckets: List<HrBucket>, low: HrBucket?, start: Long, end: Long, zone: ZoneId,
                            clock: java.time.format.DateTimeFormatter) {
    val colors = Forge.colors
    val steps = ForgePulseColors.steps()
    val measurer = rememberTextMeasurer()
    val ticks = remember(start, end) { stageLaneTicks(start, end) }
    val labels = ticks.map { Instant.ofEpochSecond(it).atZone(zone).format(clock) }
    val labelStyle = Forge.type.caption.copy(fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum")
    val sorted = remember(buckets) { buckets.map { it.avgBpm }.sorted() }
    val lo = sorted.firstOrNull() ?: 0.0
    val hi = sorted.lastOrNull() ?: 1.0
    // The night's own range on the six pulse colours: lowest blue, red from the top of its usual minutes (the 99th
    // percentile), so one brief spike does not leave the rest of the night a single shade.
    val redFrom = if (sorted.isEmpty()) hi else sorted[min(sorted.size - 1, (sorted.size * 0.99).toInt())]
    fun level(bpm: Double): Double = if (redFrom > lo) min(1.0, (bpm - lo) / (redFrom - lo)) * 5.0 else 0.0
    val axis = colors.divider
    val tickColor = colors.textTertiary
    Column {
        Canvas(Modifier.fillMaxWidth().height(120.dp)
                   .spokenChart(stringResource(R.string.forge_heart_rate), buckets.map { it.avgBpm }, ChartFigure.Number(unit = "bpm"))) {
            val w = size.width
            val h = size.height
            val yMin = lo - 6
            val yMax = hi + 2
            fun xOf(ts: Long) = ((ts - start).toDouble() / (end - start).coerceAtLeast(1) * w).toFloat()
            fun yOf(bpm: Double) = (h - (bpm - yMin) / (yMax - yMin).coerceAtLeast(1.0) * h).toFloat()
            // The shared time marks, carried down through the lanes below.
            ticks.forEach { t -> drawLine(axis, Offset(xOf(t), 0f), Offset(xOf(t), h), strokeWidth = 1.dp.toPx()) }
            if (buckets.isEmpty()) return@Canvas
            val pts = buckets.sortedBy { it.bucket }.map { Offset(xOf(it.bucket), yOf(it.avgBpm)) }
            val line = Path().apply {
                moveTo(pts.first().x, pts.first().y)
                for (i in 1 until pts.size) {
                    val a = pts[i - 1]; val b = pts[i]
                    val mx = (a.x + b.x) / 2
                    cubicTo(mx, a.y, mx, b.y, b.x, b.y)
                }
            }
            val area = Path().apply {
                addPath(line)
                lineTo(pts.last().x, yOf(lo - 4))
                lineTo(pts.first().x, yOf(lo - 4))
                close()
            }
            val levels = (0..7).map { level(lo + (hi - lo) * it / 7.0) }
            val brush = ForgePulseColors.verticalBrush(levels, steps, yOf(lo), yOf(hi))
            drawPath(area, brush, alpha = 0.18f)
            drawPath(line, brush, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            if (low != null) {
                drawCircle(ForgePulseColors.color(0.0, steps), 4.dp.toPx(), Offset(xOf(low.bucket), yOf(low.avgBpm)))
            }
        }
        // The night's timeline under the curve: the same four marks the lanes below are ruled at. The first label
        // hangs right of its mark and the last left of it, so neither runs off the card.
        Canvas(Modifier.fillMaxWidth().height(22.dp)) {
            val w = size.width
            ticks.forEachIndexed { i, t ->
                val x = ((t - start).toDouble() / (end - start).coerceAtLeast(1) * w).toFloat()
                drawLine(tickColor, Offset(x, 0f), Offset(x, 4.dp.toPx()), strokeWidth = 1.dp.toPx())
                val layout = measurer.measure(labels[i], labelStyle.copy(color = colors.textSecondary), maxLines = 1)
                val left = when (i) {
                    0 -> x
                    ticks.lastIndex -> x - layout.size.width
                    else -> x - layout.size.width / 2f
                }
                drawText(layout, topLeft = Offset(left.coerceIn(0f, max(0f, w - layout.size.width)), 6.dp.toPx()))
            }
        }
    }
}

@Composable
private fun LaneRow(stage: String, minutes: Int, percent: Int, stretches: List<CoreRead.Night.Stage>, origin: Long, span: Long) {
    val colors = Forge.colors
    val (label, color) = when (stage) {
        "wake" -> stringResource(R.string.forge_stage_awake) to colors.sleepAwake
        "light" -> stringResource(R.string.forge_stage_light) to colors.sleepLight
        "deep" -> stringResource(R.string.forge_stage_deep) to colors.sleepDeep
        else -> stringResource(R.string.forge_stage_rem) to colors.sleepRem
    }
    val percentText = stringResource(R.string.forge_percent, percent)
    val duration = durationWords(minutes)
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { contentDescription = listOf(label, percentText, duration).joinToString(", ") },
           verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 1)
            Text(percentText, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = color, maxLines = 1)
            Spacer(Modifier.weight(1f))
            Text(duration, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 1)
        }
        Canvas(Modifier.fillMaxWidth().height(22.dp)) {
            val w = size.width
            val h = size.height
            val clip = Path().apply {
                addRoundRect(androidx.compose.ui.geometry.RoundRect(0f, 0f, w, h, CornerRadius(5.dp.toPx(), 5.dp.toPx())))
            }
            clipPath(clip) {
                // The empty lane: a faint hatch, so time outside the stage reads as part of the night.
                drawRect(colors.text.copy(alpha = 0.04f), Offset.Zero, size)
                var x = -h
                while (x < w) {
                    drawLine(colors.text.copy(alpha = 0.07f), Offset(x, h), Offset(x + h, 0f), strokeWidth = 1.dp.toPx())
                    x += 6.dp.toPx()
                }
                // The pulse chart's time marks, carried down through every lane.
                for (i in 1..2) {
                    drawRect(colors.text.copy(alpha = 0.12f), Offset(w * i / 3f, 0f), Size(1.dp.toPx(), h))
                }
                stretches.forEach { s ->
                    val x0 = ((s.start - origin).toDouble() / span * w).toFloat()
                    val x1 = ((s.end - origin).toDouble() / span * w).toFloat()
                    drawRoundRect(color, Offset(x0, 0f), Size(max(2.dp.toPx(), x1 - x0), h),
                                  CornerRadius(3.dp.toPx(), 3.dp.toPx()))
                }
            }
        }
    }
}
