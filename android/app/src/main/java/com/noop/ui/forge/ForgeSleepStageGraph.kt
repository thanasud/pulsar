package com.noop.ui.forge

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ShowChart
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.analytics.StagePercentages
import com.noop.core.CoreRead
import com.noop.core.SwiftCore
import com.noop.data.DailyMetric
import com.noop.data.HrBucket
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

/*
 * Fork (DX23876): the Mac's stages graph on the Android Sleep page, the twin of iOS `ForgeStageGraph` and
 * `ForgeNightChart` (StrandiOS/Forge/ForgeStageLanes.swift), and the chart choice in the card's header
 * (tester request 2026-12-15). Drawing and taps only: the stretches are smoothed in the core
 * (`StageRunSmoothing`), the shares are `StagePercentages`', and the usual range per stage with its verdict is
 * the core's (`StageTypicalRange` through `sleep.stageTypical`), the resolver the Mac and iPhone graphs read.
 */

/** Which chart the Sleep page draws for a night. The iOS twin keeps the same values under the same key. */
internal object ForgeNightChart {
    const val KEY = "forge.sleep.nightChart"
    const val LANES = "lanes"
    const val GRAPH = "graph"
    /** The Mac's stepped stage chart in the shape [ForgeSteppedStyle] picks (iOS `ForgeNightChart.hypnogram`). */
    const val HYPNOGRAM = "hypnogram"

    fun read(prefs: SharedPreferences): String = when (prefs.getString(KEY, LANES)) {
        GRAPH -> GRAPH
        HYPNOGRAM -> HYPNOGRAM
        else -> LANES
    }

    fun write(prefs: SharedPreferences, value: String) {
        prefs.edit().putString(KEY, value).apply()
    }
}

/**
 * The stepped chart's shape and colour ramp, the Mac's Sleep chart setting (StrandDesign `SleepChartStyle`): stored
 * under its key and values, so iOS and Android read one choice. Classic there means the rows the graph choice draws,
 * so Classic or nothing stored reads as Fill here, as on iOS (`ForgeStageLanes.macStyle`).
 */
internal object ForgeSteppedStyle {
    const val KEY = "sleep.chart.style"
    const val FILLED = "filled"
    const val GARMIN_FILLED = "garminFilled"
    const val RIBBON = "ribbon"
    val all = listOf(FILLED, GARMIN_FILLED, RIBBON)

    fun read(prefs: SharedPreferences): String = prefs.getString(KEY, null)?.takeIf { it in all } ?: FILLED

    fun write(prefs: SharedPreferences, value: String) {
        prefs.edit().putString(KEY, value).apply()
    }

    /** Fill and Garmin Fill draw each stage down to the baseline; Ribbon a slim band at its level. */
    fun isFilled(style: String): Boolean = style != RIBBON
}

/** The chart choice kept on this device: the lanes until the wearer picks the graph. */
@Composable
internal fun rememberNightChartPrefs(): SharedPreferences {
    val context = LocalContext.current
    return remember(context) { context.getSharedPreferences(com.noop.ui.NoopPrefs.NAME, Context.MODE_PRIVATE) }
}

/**
 * The section title with the chart choice beside it (iOS `ForgeStageLanes.header`): a quiet symbol that opens the
 * three charts, the one on screen ticked. The title names the chart that is showing. While the stepped chart shows,
 * the menu also offers its shapes (Fill, Garmin Fill, Ribbon), the one in use ticked.
 */
@Composable
internal fun StageChartHeader(chart: String, onChoose: (String) -> Unit, style: String, onStyle: (String) -> Unit) {
    val colors = Forge.colors
    var open by remember { mutableStateOf(false) }
    val lanes = stringResource(R.string.forge_sl_lanes_title)
    val graph = stringResource(R.string.forge_sl_graph_title)
    val breakdown = stringResource(R.string.forge_sl_hyp_title)
    val choose = stringResource(R.string.forge_sl_chart_choice)
    val title = when (chart) {
        ForgeNightChart.GRAPH -> graph
        ForgeNightChart.HYPNOGRAM -> stringResource(R.string.forge_sl_stages)
        else -> lanes
    }
    val styles = listOf(
        ForgeSteppedStyle.FILLED to stringResource(R.string.forge_sl_hyp_fill),
        ForgeSteppedStyle.GARMIN_FILLED to stringResource(R.string.forge_sl_hyp_garmin_fill),
        ForgeSteppedStyle.RIBBON to stringResource(R.string.forge_sl_hyp_ribbon),
    )
    val styleTitle = stringResource(R.string.forge_sl_hyp_style)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { SleepSectionTitle(title) }
        Box {
            IconButton(onClick = { open = true }) {
                Icon(Icons.Filled.ShowChart, contentDescription = choose, tint = colors.textSecondary,
                     modifier = Modifier.size(20.dp))
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                listOf(ForgeNightChart.LANES to lanes, ForgeNightChart.GRAPH to graph,
                       ForgeNightChart.HYPNOGRAM to breakdown).forEach { (value, label) ->
                    DropdownMenuItem(
                        text = { Text(label) },
                        onClick = { open = false; onChoose(value) },
                        trailingIcon = if (chart == value) {
                            { Icon(Icons.Rounded.Check, contentDescription = null) }
                        } else null,
                    )
                }
                if (chart == ForgeNightChart.HYPNOGRAM) {
                    // The Mac's stepped shapes and colour ramps, the choice its Appearance settings offer.
                    HorizontalDivider()
                    Text(styleTitle, style = Forge.type.footnote, color = colors.textSecondary,
                         modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp).semantics { heading() })
                    styles.forEach { (value, label) ->
                        DropdownMenuItem(
                            text = { Text(label) },
                            onClick = { open = false; onStyle(value) },
                            trailingIcon = if (style == value) {
                                { Icon(Icons.Rounded.Check, contentDescription = null) }
                            } else null,
                        )
                    }
                }
            }
        }
    }
}

/** The wearer's usual range for one stage and where this night falls against it, as the core states them. */
internal data class StageTypical(val lo: Double, val hi: Double, val mean: Double, val verdict: String) {
    companion object {
        /**
         * Blocking; call off the main thread. Keyed by the core's stage names ("wake", "light", "deep", "rem"); a
         * stage without five stored nights before the night ending at [endTs] is absent. Null without a core.
         */
        fun of(summary: SleepSummary, days: List<DailyMetric>, endTs: Long): Map<String, StageTypical>? {
            if (!SwiftCore.available) return null
            val nights = JSONArray()
            for (day in days) {
                val row = JSONObject().put("day", day.day)
                day.totalSleepMin?.let { row.put("asleepMin", it) }
                day.lightMin?.let { row.put("lightMin", it) }
                day.deepMin?.let { row.put("deepMin", it) }
                day.remMin?.let { row.put("remMin", it) }
                day.efficiency?.let { row.put("efficiency", it) }
                nights.put(row)
            }
            val minutes = JSONObject()
            SleepSummary.stages.forEach { minutes.put(it, (summary.minutesByStage[it] ?: 0).toDouble()) }
            // The night's end, so the core measures it against the nights filed before its wake day.
            val args = JSONObject().put("nights", nights).put("minutes", minutes).put("nightEndTs", endTs)
            val answer = SwiftCore.call("sleep.stageTypical", args.toString()) ?: return null
            return runCatching {
                val o = JSONObject(answer)
                if (o.has("error")) return null
                SleepSummary.stages.mapNotNull { stage ->
                    o.optJSONObject(stage)?.let { e ->
                        stage to StageTypical(e.getDouble("lo"), e.getDouble("hi"), e.getDouble("mean"),
                                              e.getString("verdict"))
                    }
                }.toMap()
            }.getOrNull()
        }
    }
}

@Composable
private fun stageColor(stage: String): Color {
    val colors = Forge.colors
    return when (stage) {
        "wake" -> colors.sleepAwake
        "light" -> colors.sleepLight
        "deep" -> colors.sleepDeep
        else -> colors.sleepRem
    }
}

@Composable
private fun stageLabel(stage: String): String = when (stage) {
    "wake" -> stringResource(R.string.forge_stage_awake)
    "light" -> stringResource(R.string.forge_stage_light)
    "deep" -> stringResource(R.string.forge_stage_deep)
    else -> stringResource(R.string.forge_stage_rem)
}

/**
 * The Mac's stages graph: the sleeping heart rate over the night (touch and hold to read a minute), one row per stage
 * (awake, REM, light, deep) with its share, length and stretches on the night's timeline, the clock at onset,
 * midpoint and wake, and a line that answers a tapped stage with tonight against the wearer's usual range.
 *
 * Tapping a row highlights that stage: the heart-rate line takes its colour inside it, its columns are washed, the
 * other rows grey out; tapping it again clears it.
 */
@Composable
internal fun ForgeSleepStageGraph(night: CoreRead.Night, zone: ZoneId, viewModel: com.noop.ui.AppViewModel,
                                  days: List<DailyMetric>) {
    val clock = rememberClockFormatter()
    val revision by com.noop.core.CoreShadow.dataRevision.collectAsState()
    // One-minute pulse buckets for this night, as the Mac's graph reads them (`hrBuckets(bucketSeconds: 60)`).
    val buckets by produceState<List<HrBucket>>(emptyList(), night.startTs, night.endTs, revision) {
        value = withContext(Dispatchers.IO) {
            runCatching { viewModel.repo.hrBucketsUnion(viewModel.activeStrapId, night.startTs, night.endTs, 60L) }
                .getOrDefault(emptyList())
        }
    }
    val summary = SleepSummary.of(night)
    val shares = StagePercentages.wholePercentages(SleepSummary.stages.map { (summary.minutesByStage[it] ?: 0).toDouble() })
    // The runs smoothed for display in the core (`StageRunSmoothing`, 90 s), as the lanes and iOS draw them.
    val raw = remember(night) { night.stages.sortedBy { it.start } }
    val stretches by produceState(raw, raw) {
        value = withContext(Dispatchers.IO) {
            com.noop.core.CoreForgeDisplay.smoothStages(raw.map {
                com.noop.core.CoreForgeDisplay.StageRun(it.stage, it.start.toDouble(), it.end.toDouble())
            })?.map { CoreRead.Night.Stage(it.stage, it.start.toLong(), it.end.toLong()) } ?: raw
        }
    }
    val typical by produceState<Map<String, StageTypical>?>(null, night.startTs, night.endTs, days.size, revision) {
        value = withContext(Dispatchers.IO) { StageTypical.of(summary, days, night.endTs) }
    }
    // The tapped stage, local to this card; a different night starts with none.
    var selected by remember(night.startTs, night.endTs) { mutableStateOf<String?>(null) }
    val origin = night.startTs
    val span = max(1L, (stretches.maxOfOrNull { it.end } ?: (origin + 1)) - origin)
    ForgeCard(Modifier.fillMaxWidth(), contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SleepHeartChart(buckets.filter { it.avgBpm > 0 }, stretches, origin, span, selected, zone, clock)
            SleepSummary.laneOrder.forEach { stage ->
                val minutes = summary.minutesByStage[stage] ?: 0
                val pct = shares?.getOrNull(SleepSummary.stages.indexOf(stage)) ?: 0
                GraphRow(stage, minutes, pct, stretches.filter { it.stage == stage }, origin, span,
                         isSelected = selected == stage, dimmed = selected != null && selected != stage,
                         onTap = { selected = if (selected == stage) null else stage })
            }
            ClockAxis(origin, span, zone, clock)
            Insight(selected, summary, typical)
        }
    }
}

/**
 * The sleeping heart rate (iOS/Mac `SleepHRChart`): a thin line across the night with quiet bpm gridlines and
 * dashed onset and wake rules. With a stage selected, its columns get a faint wash and the line takes the stage's
 * colour inside it. Gaps of more than five minutes break the line rather than bridging it. Touch and hold, then
 * drag, shows the minute under the finger with its time and bpm.
 */
@Composable
private fun SleepHeartChart(buckets: List<HrBucket>, stretches: List<CoreRead.Night.Stage>, origin: Long, span: Long,
                            selected: String?, zone: ZoneId, clock: DateTimeFormatter) {
    val colors = Forge.colors
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val measurer = rememberTextMeasurer()
    var hoverX by remember { mutableStateOf<Float?>(null) }
    val shown = remember(buckets, origin, span) {
        buckets.filter { it.bucket >= origin - 60 && it.bucket <= origin + span + 60 }.sortedBy { it.bucket }
    }
    val modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp).padding(bottom = 2.dp).height(124.dp)
    if (shown.size < 2) {
        Box(modifier, contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.forge_sl_graph_no_hr), style = Forge.type.footnote, color = colors.textTertiary)
        }
        return
    }
    val lo = shown.minOf { it.avgBpm } - 5
    val hi = shown.maxOf { it.avgBpm } + 5
    val description = stringResource(R.string.forge_sl_graph_hr_desc)
    val selColor = selected?.let { stageColor(it) }
    val baseColor = if (selected == null) colors.rest.copy(alpha = 0.9f) else colors.textTertiary.copy(alpha = 0.45f)
    val gridLabel = Forge.type.caption.copy(fontSize = 9.sp, color = colors.textTertiary)
    val tipValue = Forge.type.footnote.copy(fontWeight = FontWeight.SemiBold, color = colors.text)
    val tipLabel = Forge.type.caption.copy(color = colors.textSecondary)
    val ranges = remember(stretches, selected) { stretches.filter { it.stage == selected }.map { it.start to it.end } }
    Canvas(
        modifier
            .semantics { contentDescription = description }
            .pointerInput(shown, origin, span) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); hoverX = it.x },
                    onDrag = { change, _ -> hoverX = change.position.x },
                    onDragEnd = { hoverX = null },
                    onDragCancel = { hoverX = null },
                )
            }
    ) {
        val w = size.width
        val h = size.height
        fun xOf(ts: Long) = ((ts - origin).toDouble() / span * w).toFloat()
        fun yOf(bpm: Double) = (h * (1 - (bpm - lo) / max(1.0, hi - lo))).toFloat()
        val clip = Path().apply {
            addRoundRect(androidx.compose.ui.geometry.RoundRect(0f, 0f, w, h, CornerRadius(6.dp.toPx(), 6.dp.toPx())))
        }
        clipPath(clip) {
            // The selected stage's columns, under everything else.
            if (selColor != null) {
                ranges.forEach { (s, e) ->
                    val x0 = xOf(s)
                    drawRect(selColor.copy(alpha = 0.13f), Offset(x0, 0f), Size(max(1f, xOf(e) - x0), h))
                }
            }
            // Quiet bpm gridlines with their values at about three round steps.
            val step = max(10.0, (((hi - lo) / 3) / 10).roundToInt() * 10.0)
            var grid = ceil(lo / step) * step
            while (grid < hi) {
                val y = yOf(grid)
                drawLine(colors.divider.copy(alpha = 0.5f), Offset(0f, y), Offset(w, y), strokeWidth = 1f)
                val t = measurer.measure(grid.toInt().toString(), gridLabel)
                drawText(t, topLeft = Offset(10.dp.toPx() - t.size.width / 2f, y - 7.dp.toPx() - t.size.height / 2f))
                grid += step
            }
            // The line across the night, broken across gaps of more than five minutes.
            val line = Path()
            var prev: Long? = null
            for (b in shown) {
                val p = Offset(xOf(b.bucket), yOf(b.avgBpm))
                if (prev != null && b.bucket - prev <= 300) line.lineTo(p.x, p.y) else line.moveTo(p.x, p.y)
                prev = b.bucket
            }
            drawPath(line, baseColor, style = Stroke(1.2.dp.toPx(), join = StrokeJoin.Round))
            // The line again in the selected stage's colour, only inside that stage.
            if (selColor != null) {
                val overlay = Path()
                var lastIn: Long? = null
                for (b in shown) {
                    val inside = ranges.any { (s, e) -> b.bucket >= s && b.bucket <= e }
                    if (inside) {
                        val p = Offset(xOf(b.bucket), yOf(b.avgBpm))
                        if (lastIn != null && b.bucket - lastIn <= 300) overlay.lineTo(p.x, p.y) else overlay.moveTo(p.x, p.y)
                        lastIn = b.bucket
                    } else {
                        lastIn = null
                    }
                }
                drawPath(overlay, selColor, style = Stroke(1.6.dp.toPx(), join = StrokeJoin.Round))
            }
            // Dashed onset and wake rules.
            val dash = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))
            listOf(0.75f, w - 0.75f).forEach { x ->
                drawLine(colors.textTertiary.copy(alpha = 0.5f), Offset(x, 0f), Offset(x, h), strokeWidth = 1.dp.toPx(),
                         pathEffect = dash)
            }
        }
        // The minute under the finger: a rule, a dot on the line and its bpm and time.
        val hx = hoverX ?: return@Canvas
        val nearest = shown.minByOrNull { abs(xOf(it.bucket) - hx) } ?: return@Canvas
        val pt = Offset(xOf(nearest.bucket), yOf(nearest.avgBpm))
        drawLine(colors.textSecondary.copy(alpha = 0.6f), Offset(pt.x, 0f), Offset(pt.x, h), strokeWidth = 1.dp.toPx())
        drawCircle(colors.surface, 5.dp.toPx(), pt)
        drawCircle(colors.rest, 3.5.dp.toPx(), pt)
        val value = measurer.measure(context.getString(R.string.forge_ecg_bpm, nearest.avgBpm.roundToInt()), tipValue)
        val label = measurer.measure(Instant.ofEpochSecond(nearest.bucket).atZone(zone).format(clock), tipLabel)
        val pad = 6.dp.toPx()
        val boxW = max(value.size.width, label.size.width) + pad * 2
        val boxH = value.size.height + label.size.height + pad * 2
        val left = (pt.x - boxW / 2).coerceIn(0f, max(0f, w - boxW))
        val top = if (pt.y - boxH - 8.dp.toPx() >= 0f) pt.y - boxH - 8.dp.toPx() else (pt.y + 8.dp.toPx()).coerceAtMost(max(0f, h - boxH))
        drawRoundRect(colors.surfaceTop, Offset(left, top), Size(boxW, boxH), CornerRadius(8.dp.toPx(), 8.dp.toPx()))
        drawRoundRect(colors.border, Offset(left, top), Size(boxW, boxH), CornerRadius(8.dp.toPx(), 8.dp.toPx()),
                      style = Stroke(1f))
        drawText(value, topLeft = Offset(left + pad, top + pad))
        drawText(label, topLeft = Offset(left + pad, top + pad + value.size.height))
    }
}

/** One stage: its name, share and length over a hatched night-long track with its stretches (iOS `ForgeStageGraph.row`). */
@Composable
private fun GraphRow(stage: String, minutes: Int, percent: Int, stretches: List<CoreRead.Night.Stage>, origin: Long,
                     span: Long, isSelected: Boolean, dimmed: Boolean, onTap: () -> Unit) {
    val colors = Forge.colors
    val color = stageColor(stage)
    val label = stageLabel(stage)
    val percentText = stringResource(R.string.forge_percent, percent)
    val duration = durationWords(minutes)
    val spoken = stringResource(R.string.l10n_sleep_screen_label_durationtext_minutes_percent_percent_of_6ab7ae87,
                                label, duration, percent.toString())
    val tapLabel = stringResource(R.string.forge_sl_graph_tap_hint)
    val segment = if (dimmed) colors.textTertiary.copy(alpha = 0.55f) else color
    val shape = RoundedCornerShape(10.dp)
    Column(
        Modifier.fillMaxWidth()
            .clip(shape)
            .background(colors.text.copy(alpha = 0.045f))
            .then(if (isSelected) Modifier.border(1.5.dp, colors.border, shape) else Modifier)
            .clickable(role = Role.Button, onClickLabel = tapLabel, onClick = onTap)
            .clearAndSetSemantics { contentDescription = spoken; selected = isSelected }
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 1)
            Text(percentText, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                 color = if (dimmed) colors.textTertiary else color, maxLines = 1)
            Spacer(Modifier.weight(1f))
            Text(duration, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text, maxLines = 1)
        }
        Canvas(Modifier.fillMaxWidth().height(20.dp)) {
            val w = size.width
            val h = size.height
            val clip = Path().apply {
                addRoundRect(androidx.compose.ui.geometry.RoundRect(0f, 0f, w, h, CornerRadius(4.dp.toPx(), 4.dp.toPx())))
            }
            clipPath(clip) {
                // The empty track: a faint hatch, as the lanes draw it, so time outside the stage reads as night.
                drawRect(colors.text.copy(alpha = 0.04f), Offset.Zero, size)
                var x = -h
                while (x < w) {
                    drawLine(colors.text.copy(alpha = 0.07f), Offset(x, h), Offset(x + h, 0f), strokeWidth = 1.dp.toPx())
                    x += 6.dp.toPx()
                }
                stretches.forEach { s ->
                    val x0 = ((s.start - origin).toDouble() / span * w).toFloat()
                    val x1 = ((s.end - origin).toDouble() / span * w).toFloat()
                    drawRoundRect(segment, Offset(x0, 0f), Size(max(2.dp.toPx(), x1 - x0), h),
                                  CornerRadius(2.dp.toPx(), 2.dp.toPx()))
                }
            }
        }
    }
}

/** Onset, midpoint and wake under the rows, aligned with their tracks ([inset] is the tracks' own side padding). */
@Composable
private fun ClockAxis(origin: Long, span: Long, zone: ZoneId, clock: DateTimeFormatter, inset: Dp = 10.dp) {
    val colors = Forge.colors
    val style = Forge.type.caption.copy(fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum")
    fun at(ts: Long) = Instant.ofEpochSecond(ts).atZone(zone).format(clock)
    Row(Modifier.fillMaxWidth().padding(horizontal = inset).clearAndSetSemantics { }) {
        Text(at(origin), style = style, color = colors.textSecondary, maxLines = 1)
        Spacer(Modifier.weight(1f))
        Text(at(origin + span / 2), style = style, color = colors.textSecondary, maxLines = 1)
        Spacer(Modifier.weight(1f))
        Text(at(origin + span), style = style, color = colors.textSecondary, maxLines = 1)
    }
}

/**
 * With a stage tapped, tonight against the wearer's usual range for it ("REM 2 h 45 min · typically 1 h 50 min to
 * 2 h 20 min, above your usual."); otherwise the hint that the rows can be tapped.
 */
@Composable
private fun Insight(selected: String?, summary: SleepSummary, typical: Map<String, StageTypical>?) {
    val colors = Forge.colors
    val modifier = Modifier.fillMaxWidth().heightIn(min = 18.dp).padding(horizontal = 2.dp)
    if (selected == null) {
        Text(stringResource(R.string.forge_sl_graph_hint), style = Forge.type.footnote, color = colors.textTertiary,
             modifier = modifier)
        return
    }
    val label = stageLabel(selected)
    val minutes = summary.minutesByStage[selected] ?: 0
    val duration = durationWords(minutes)
    val range = typical?.get(selected)
    if (range == null) {
        Text(stringResource(R.string.forge_sl_graph_no_history, label, duration), style = Forge.type.footnote,
             color = colors.textSecondary, modifier = modifier)
        return
    }
    val phrase = when (range.verdict) {
        "above" -> stringResource(R.string.forge_sl_graph_above)
        "below" -> stringResource(R.string.forge_sl_graph_below)
        else -> stringResource(R.string.forge_sl_graph_about)
    }
    val rest = stringResource(R.string.forge_sl_graph_typical, duration, durationWords(range.lo.roundToInt()),
                              durationWords(range.hi.roundToInt()), phrase)
    val color = stageColor(selected)
    Text(
        buildAnnotatedString {
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold, color = color)) { append(label) }
            append(" ")
            append(rest)
        },
        style = Forge.type.footnote, color = colors.textSecondary, modifier = modifier,
    )
}

/**
 * A stage's colour in the stepped chart's ramp, as StrandDesign `StrandPalette.sleepStageColor(_:palette:)`: Fill
 * keeps the app's own sleep colours, Garmin Fill takes Garmin's ramp and Ribbon Oura's (`BrandSleepRamp`, read into
 * [ForgeTokens] by `Tools/design_tokens.py`).
 */
private fun steppedStageColor(stage: String, style: String, colors: ForgeColors): Color {
    fun ForgeColor.pick() = Color(if (colors.dark) dark else light)
    val ramp = ForgeTokens.StrandPalette
    return when (style) {
        ForgeSteppedStyle.GARMIN_FILLED -> when (stage) {
            "wake" -> ramp.garminAwake.pick()
            "light" -> ramp.garminLight.pick()
            "deep" -> ramp.garminDeep.pick()
            else -> ramp.garminREM.pick()
        }
        ForgeSteppedStyle.RIBBON -> when (stage) {
            "wake" -> ramp.ouraAwake.pick()
            "light" -> ramp.ouraLight.pick()
            "deep" -> ramp.ouraDeep.pick()
            else -> ramp.ouraREM.pick()
        }
        else -> when (stage) {
            "wake" -> colors.sleepAwake
            "light" -> colors.sleepLight
            "deep" -> colors.sleepDeep
            else -> colors.sleepRem
        }
    }
}

/**
 * The Mac's stepped stage chart (iOS `StageDetailView.steppedHypnogramCard` through `Hypnogram`): the night as one
 * staircase over four faint stage lanes, awake on top, then REM, light and deep, each stretch filled down to the
 * baseline (Fill, Garmin Fill) or drawn as a slim band at its level (Ribbon), the clock at onset, midpoint and wake
 * under it, then one row per stage with its share and length in the same ramp. [stretches] are the runs the lanes
 * already smoothed in the core; [shares] the night's whole percentages in [SleepSummary.stages] order.
 */
@Composable
internal fun ForgeStageHypnogram(summary: SleepSummary, shares: List<Int>?, stretches: List<CoreRead.Night.Stage>,
                                 origin: Long, span: Long, zone: ZoneId, style: String) {
    val colors = Forge.colors
    val clock = rememberClockFormatter()
    val filled = ForgeSteppedStyle.isFilled(style)
    val rows = SleepSummary.laneOrder.map { stage ->
        Triple(stage, summary.minutesByStage[stage] ?: 0, shares?.getOrNull(SleepSummary.stages.indexOf(stage)) ?: 0)
    }
    val total = rows.sumOf { it.second }
    // One spoken summary for the card, every stage with its length and share, as the graph's rows say them.
    val title = stringResource(R.string.forge_sl_hyp_title)
    val spoken = (listOf(title) + rows.map { (stage, minutes, pct) ->
        stringResource(R.string.l10n_sleep_screen_label_durationtext_minutes_percent_percent_of_6ab7ae87,
                       stageLabel(stage), durationWords(minutes), pct.toString())
    }).joinToString(", ")
    val asleep = durationWords(summary.asleepMin)
    val riser = colors.textTertiary.copy(alpha = 0.35f)
    val laneColors = SleepSummary.laneOrder.map { steppedStageColor(it, style, colors) }
    ForgeCard(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken },
              contentPadding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(title.uppercase(), style = Forge.type.overline, color = colors.textSecondary, maxLines = 1)
                Spacer(Modifier.weight(1f))
                Text(asleep, style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                     maxLines = 1)
            }
            Canvas(Modifier.fillMaxWidth().height(ForgeMetrics.chartHeight)) {
                val w = size.width
                val h = size.height
                val step = h / 4f
                // Awake is the top row, deep the bottom one (StrandDesign `SleepStage.bandRank`).
                fun rowY(stage: String) = step * (SleepSummary.laneOrder.indexOf(stage).coerceAtLeast(0) + 0.5f)
                fun xOf(ts: Long) = ((ts - origin).toDouble() / span * w).toFloat()
                // The faint lane of each stage, so height reads as a stage even across gaps.
                SleepSummary.laneOrder.forEachIndexed { i, stage ->
                    val y = rowY(stage)
                    drawRoundRect(laneColors[i].copy(alpha = 0.07f), Offset(0f, y - step * 0.37f), Size(w, step * 0.74f),
                                  CornerRadius(7.dp.toPx(), 7.dp.toPx()))
                }
                // Quiet risers between consecutive stretches, tracing the staircase.
                for (i in 0 until stretches.size - 1) {
                    val x = xOf(stretches[i + 1].start)
                    drawLine(riser, Offset(x, rowY(stretches[i].stage)), Offset(x, rowY(stretches[i + 1].stage)),
                             strokeWidth = 1.5.dp.toPx(), cap = StrokeCap.Round)
                }
                // The stretches: their true length, floored at a hairline so a brief stage stays a tick.
                val thickness = 12.dp.toPx()
                stretches.forEach { s ->
                    val x0 = xOf(s.start)
                    val x1 = xOf(s.end)
                    val width = max(2.dp.toPx(), x1 - x0)
                    val left = (x0 + x1) / 2 - width / 2
                    val y = rowY(s.stage)
                    val color = laneColors[SleepSummary.laneOrder.indexOf(s.stage).coerceAtLeast(0)]
                    if (filled) {
                        drawRect(color, Offset(left, y), Size(width, max(0f, h - y)))
                    } else {
                        drawRoundRect(color, Offset(left, y - thickness / 2), Size(width, thickness),
                                      CornerRadius(2.5.dp.toPx(), 2.5.dp.toPx()))
                    }
                }
            }
            ClockAxis(origin, span, zone, clock, inset = 0.dp)
            rows.forEachIndexed { i, (stage, minutes, pct) ->
                val color = laneColors[i]
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(color))
                    Text(stageLabel(stage), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = colors.text, maxLines = 1, modifier = Modifier.width(64.dp))
                    Text(stringResource(R.string.forge_percent, pct),
                         style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"),
                         color = color, maxLines = 1, modifier = Modifier.width(44.dp))
                    com.noop.ui.PipBar(value = if (total > 0) minutes * 100f / total else 0f, segments = 20, tint = color,
                                       height = 8.dp, modifier = Modifier.weight(1f))
                    Text(durationWords(minutes), style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold),
                         color = colors.text, maxLines = 1)
                }
            }
        }
    }
}
