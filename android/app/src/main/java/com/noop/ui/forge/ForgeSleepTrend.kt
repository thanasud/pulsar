package com.noop.ui.forge

import com.noop.core.ChartReference
import com.noop.core.ChartFigure
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material.icons.rounded.ZoomOut
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noop.R
import com.noop.data.DailyMetric
import com.noop.ui.AppViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import java.util.Locale
import kotlin.math.roundToInt

/**
 * The measure the Sleep history draws, as iOS's `SleepTrendMetric`: hours as bars against the need, every other
 * measure a line on a labelled scale against the wearer's usual, each with one colour of its own.
 */
internal enum class SleepTrendMetric(val label: Int, val higherIsBetter: Boolean) {
    HOURS(R.string.forge_tr_hours, true), EFFICIENCY(R.string.forge_tr_efficiency, true),
    CONSISTENCY(R.string.forge_tr_consistency, true), RESTORATIVE(R.string.forge_tr_restorative, true),
    RESTING_HR(R.string.forge_tr_resting_hr, false), HRV(R.string.forge_sl_hrv, true),
    BREATHING(R.string.forge_tr_breathing, false);

    fun tint(c: ForgeColors): Color = when (this) {
        HOURS -> c.rest; EFFICIENCY -> c.charge; CONSISTENCY -> c.cycleShift; RESTORATIVE -> c.trendIndigo
        RESTING_HR -> c.trendRose; HRV -> c.trendSea; BREATHING -> c.trendSky
    }

    @Composable
    fun unit(): String = when (this) {
        HOURS, RESTORATIVE -> "h"; EFFICIENCY, CONSISTENCY -> "%"; RESTING_HR -> "bpm"; HRV -> "ms"
        BREATHING -> stringResource(R.string.forge_tr_breaths_unit)
    }

    /** How the measure is said aloud. */
    fun figure(unit: String): ChartFigure = when (this) {
        HOURS, RESTORATIVE -> ChartFigure.Duration
        EFFICIENCY, CONSISTENCY -> ChartFigure.Percent
        RESTING_HR, HRV -> ChartFigure.Number(unit = unit)
        BREATHING -> ChartFigure.Number(1, unit)
    }

    fun spokenValue(v: Double): Double = if (this == HOURS || this == RESTORATIVE) v * 60 else v

    fun value(d: DailyMetric, consistency: Map<String, Double>): Double? = when (this) {
        HOURS -> d.totalSleepMin?.let { it / 60 }
        EFFICIENCY -> d.efficiency?.let { if (it <= 1.5) it * 100 else it }
        CONSISTENCY -> consistency[d.day]
        RESTORATIVE -> if (d.deepMin != null && d.remMin != null && d.deepMin + d.remMin > 0) (d.deepMin + d.remMin) / 60 else null
        RESTING_HR -> d.restingHr?.toDouble()
        HRV -> d.avgHrv
        BREATHING -> d.respRateBpm
    }

    fun format(v: Double): String = when (this) {
        HOURS, RESTORATIVE -> TodayTimeline.hoursMinutes(v * 60)
        BREATHING -> String.format(Locale.getDefault(), "%.1f", v)
        else -> v.roundToInt().toString()
    }
}

private data class TrendPoint(val date: LocalDate, val value: Double)

/**
 * The Sleep history as iOS's: the range, the row of measures and one chart that zooms (pinch, the zoom buttons or
 * the range), scrolls sideways, reads out one night with its date on a long press, and draws weekly means past four
 * months.
 */
@Composable
internal fun SleepHistory(viewModel: AppViewModel, days: List<DailyMetric>, need: Double,
                          storedConsistency: Map<String, Double> = emptyMap()) {
    val colors = Forge.colors
    var range by rememberSaveable { mutableStateOf(30) }
    var metric by rememberSaveable { mutableStateOf(SleepTrendMetric.HOURS) }
    // The steadiness series the core stores per day, read once. Until it lands the chart draws the regularity the
    // stored Rest traits already hold (`storedConsistency`), or what the read gave when the tab was last shown, so
    // Consistency is there on the first frame (as iOS seeds it from `repo.restTraits`).
    val read by produceCachedState<Map<String, Double>?>("sleep.consistency.${viewModel.activeStrapId}", null,
                                                         viewModel.activeStrapId) {
        withContext(Dispatchers.IO) {
            runCatching {
                viewModel.repo.resolvedSeries("sleep_consistency", "my-whoop", "0000-00-00", "9999-99-99",
                                              strapDeviceId = viewModel.activeStrapId).points
            }.getOrDefault(emptyList()).associate { it.day to it.value }
        }
    }
    val consistency = read?.let { storedConsistency + it } ?: storedConsistency
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SleepSectionTitle(stringResource(R.string.forge_sl_history))
        Row(Modifier.fillMaxWidth().background(colors.inset, RoundedCornerShape(9.dp)).padding(2.dp)) {
            listOf(7 to R.string.forge_sl_week, 30 to R.string.forge_sl_month, 365 to R.string.forge_sl_year).forEach { (n, label) ->
                val on = range == n
                Text(stringResource(label), style = Forge.type.footnote.copy(fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium),
                     color = colors.text, textAlign = TextAlign.Center, maxLines = 1,
                     modifier = Modifier.weight(1f).background(if (on) colors.surface else Color.Transparent, RoundedCornerShape(7.dp))
                         .selectable(selected = on, role = Role.Tab) { range = n }.padding(vertical = 6.dp))
            }
        }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SleepTrendMetric.entries.forEach { m ->
                val on = m == metric
                val tint = m.tint(colors)
                Row(Modifier.heightIn(min = 34.dp)
                        .background(if (on) tint.copy(alpha = 0.18f) else colors.inset, CircleShape)
                        .border(1.dp, if (on) tint.copy(alpha = 0.55f) else Color.Transparent, CircleShape)
                        .selectable(selected = on, role = Role.Tab) { metric = m }
                        .padding(horizontal = 14.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(7.dp).background(tint, CircleShape))
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(m.label), style = Forge.type.subhead.copy(fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium),
                         color = if (on) tint else colors.text, maxLines = 1)
                }
            }
        }
        if (days.size > 1) ForgeCard(Modifier.fillMaxWidth()) {
            SleepTrendChart(metric, days, consistency, need / 60, range)
        }
    }
}

@Composable
private fun SleepTrendChart(metric: SleepTrendMetric, days: List<DailyMetric>, consistency: Map<String, Double>,
                            needHours: Double, rangeDays: Int) {
    val colors = Forge.colors
    val tint = metric.tint(colors)
    val nightly = remember(metric, days, consistency) {
        days.mapNotNull { d -> metric.value(d, consistency)?.let { v -> runCatching { TrendPoint(LocalDate.parse(d.day), v) }.getOrNull() } }
    }
    if (nightly.size < 2) return
    val first = nightly.first().date
    val last = nightly.last().date
    val spanDays = (ChronoUnit.DAYS.between(first, last) + 1).toFloat().coerceAtLeast(7f)
    // The visible span in days and how far the window's right edge sits back from the newest night.
    var visible by remember(rangeDays) { mutableFloatStateOf(rangeDays.toFloat().coerceAtMost(spanDays)) }
    var back by remember(rangeDays) { mutableFloatStateOf(0f) }
    var selected by remember { mutableStateOf<TrendPoint?>(null) }
    fun zoomTo(days: Float) {
        visible = days.coerceIn(5f, spanDays)
        back = back.coerceIn(0f, (spanDays - visible).coerceAtLeast(0f))
    }
    val weekly = visible > 120f
    val points = remember(nightly, weekly) {
        if (!weekly) nightly else nightly.groupBy { it.date.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)) }
            .map { (start, pts) -> TrendPoint(start.plusDays(3), pts.sumOf { it.value } / pts.size) }.sortedBy { it.date }
    }
    // The usual: the median of the last 60 nights, so it holds still while scrolling.
    val usual = remember(nightly) { nightly.takeLast(60).map { it.value }.sorted().let { it[it.size / 2] } }
    val values = nightly.map { it.value }
    val lo: Double
    val hi: Double
    if (metric == SleepTrendMetric.HOURS) {
        lo = 0.0; hi = maxOf((values.max()) + 0.5, needHours + 0.5)
    } else {
        val mn = minOf(values.min(), usual); val mx = maxOf(values.max(), usual)
        val pad = maxOf((mx - mn) * 0.12, if (metric == SleepTrendMetric.BREATHING) 0.5 else 1.0)
        lo = mn - pad; hi = mx + pad
    }
    val ref = if (metric == SleepTrendMetric.HOURS) needHours else usual
    val unit = metric.unit()
    val locale = Locale.getDefault()
    val dayFmt = DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "EEEdMMM"), locale)
    val shortFmt = DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "dMMM"), locale)
    val monthFmt = DateTimeFormatter.ofPattern("LLL", locale)

    // Header: the newest night, or the night held under the finger, in the measure's colour.
    Row(verticalAlignment = Alignment.Bottom, modifier = Modifier.heightIn(min = 30.dp)) {
        val shown = selected ?: nightly.last()
        Text(metric.format(shown.value), style = Forge.type.title2.copy(fontWeight = FontWeight.Bold), color = tint)
        Spacer(Modifier.width(6.dp))
        Text(unit, style = Forge.type.caption, color = colors.textSecondary, modifier = Modifier.padding(bottom = 3.dp))
        Spacer(Modifier.weight(1f))
        val sel = selected
        if (sel != null) {
            Text(if (weekly) stringResource(R.string.forge_tr_week_of, sel.date.minusDays(3).format(shortFmt)) else sel.date.format(dayFmt),
                 style = Forge.type.subhead.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                 modifier = Modifier.padding(bottom = 3.dp))
        } else {
            Text(if (metric == SleepTrendMetric.HOURS) stringResource(R.string.forge_tr_need, TodayTimeline.hoursMinutes(needHours * 60))
                 else stringResource(R.string.forge_tr_usually, metric.format(usual), unit),
                 style = Forge.type.caption, color = colors.textSecondary, modifier = Modifier.padding(bottom = 3.dp))
        }
    }
    Spacer(Modifier.height(10.dp))

    val measurer = rememberTextMeasurer()
    val axisStyle = TextStyle(fontSize = 11.sp, color = colors.textTertiary)
    val description = stringResource(R.string.forge_tr_chart, stringResource(metric.label))
    val axisWidth = 40.dp
    Canvas(Modifier.fillMaxWidth().height(200.dp)
        // The nights on screen, as the iPhone says them; hours are said from minutes.
        .spokenChart(description, nightly.takeLast(visible.roundToInt()).map { metric.spokenValue(it.value) }, metric.figure(unit),
                     (if (metric == SleepTrendMetric.HOURS) ChartReference.NEED else ChartReference.USUAL) to metric.spokenValue(ref))
        .pointerInput(spanDays) {
            detectTransformGestures { _, pan, zoom, _ ->
                val plotW = size.width - axisWidth.toPx()
                if (zoom != 1f) zoomTo(visible / zoom)
                if (plotW > 0f && pan.x != 0f) {
                    back = (back + pan.x / plotW * visible).coerceIn(0f, (spanDays - visible).coerceAtLeast(0f))
                }
            }
        }
        .pointerInput(points, visible, back) {
            fun pick(x: Float) {
                val plotW = size.width - axisWidth.toPx()
                val startDay = spanDays - back - visible
                val day = startDay + ((x - axisWidth.toPx()) / plotW) * visible
                val target = first.plusDays(day.roundToInt().toLong())
                selected = points.minByOrNull { kotlin.math.abs(ChronoUnit.DAYS.between(it.date, target)) }
            }
            detectDragGesturesAfterLongPress(onDragStart = { pick(it.x) }, onDrag = { change, _ -> pick(change.position.x) })
        }
    ) {
        val left = axisWidth.toPx()
        val plotW = size.width - left
        val bottom = size.height - 18.dp.toPx()
        val top = 6.dp.toPx()
        fun y(v: Double) = (bottom - (v - lo) / (hi - lo) * (bottom - top)).toFloat()
        val startDay = spanDays - back - visible
        fun x(d: LocalDate) = left + ((ChronoUnit.DAYS.between(first, d) - startDay) / visible * plotW)

        // Y axis: four labelled lines.
        for (i in 0..3) {
            val v = lo + (hi - lo) * (i + 0.5) / 4
            val yy = y(v)
            drawLine(colors.divider.copy(alpha = 0.45f), Offset(left, yy), Offset(size.width, yy), 1f)
            val t = measurer.measure(metric.format(v), axisStyle)
            drawText(t, topLeft = Offset(0f, yy - t.size.height / 2f))
        }
        clipRect(left, 0f, size.width, size.height) {
            // X axis labels: days when near, weeks in a month, months past four.
            val step = when { visible <= 10f -> 1L; visible <= 120f -> 7L; else -> 30L }
            var d = if (step == 30L) first.withDayOfMonth(1) else first
            while (!d.isAfter(last.plusDays(1))) {
                val xx = x(d)
                if (xx >= left - 40 && xx <= size.width + 40) {
                    val label = when (step) { 1L -> d.format(DateTimeFormatter.ofPattern("EEEEE d", locale)); 7L -> d.format(shortFmt); else -> d.format(monthFmt) }
                    val t = measurer.measure(label, axisStyle)
                    drawText(t, topLeft = Offset(xx - t.size.width / 2f, bottom + 3.dp.toPx()))
                }
                d = if (step == 30L) d.plusMonths(1) else d.plusDays(step)
            }
            val dash = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 4.dp.toPx()))
            if (metric == SleepTrendMetric.HOURS) {
                val slot = plotW / visible * (if (weekly) 7f else 1f)
                val w = (slot * 0.62f).coerceAtLeast(1f)
                val r = if (w > 6.dp.toPx()) 4.dp.toPx() else 1.5.dp.toPx()
                points.forEach { p ->
                    val cx = x(p.date)
                    val alpha = if (selected == null || selected?.date == p.date) 0.85f else 0.35f
                    drawRoundRect(tint.copy(alpha = alpha), Offset(cx - w / 2, y(p.value)), Size(w, bottom - y(p.value)),
                                  CornerRadius(r.coerceAtMost(w / 2), r.coerceAtMost(w / 2)))
                }
            } else {
                val line = Path(); val area = Path()
                points.forEachIndexed { i, p ->
                    val px = x(p.date); val py = y(p.value)
                    if (i == 0) { line.moveTo(px, py); area.moveTo(px, bottom); area.lineTo(px, py) } else {
                        val prev = points[i - 1]; val mx = (x(prev.date) + px) / 2
                        line.cubicTo(mx, y(prev.value), mx, py, px, py); area.cubicTo(mx, y(prev.value), mx, py, px, py)
                    }
                }
                area.lineTo(x(points.last().date), bottom); area.close()
                drawPath(area, Brush.verticalGradient(listOf(tint.copy(alpha = 0.30f), tint.copy(alpha = 0f)), startY = top, endY = bottom))
                drawPath(line, tint, style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
                if (visible <= 14f) points.forEach { drawCircle(tint, 3.dp.toPx(), Offset(x(it.date), y(it.value))) }
            }
            drawLine(tint.copy(alpha = 0.7f), Offset(left, y(ref)), Offset(size.width, y(ref)), 1.2.dp.toPx(), pathEffect = dash)
            selected?.let { s ->
                val sx = x(s.date)
                drawLine(colors.text.copy(alpha = 0.35f), Offset(sx, top), Offset(sx, bottom), 1.dp.toPx())
                if (metric != SleepTrendMetric.HOURS) drawCircle(colors.text, 4.5.dp.toPx(), Offset(sx, y(s.value)))
            }
        }
    }

    Spacer(Modifier.height(10.dp))
    Row(verticalAlignment = Alignment.CenterVertically) {
        repeat(3) { Box(Modifier.padding(end = 2.dp).size(3.dp).background(tint, CircleShape)) }
        Spacer(Modifier.width(6.dp))
        Text(stringResource(when {
                 metric == SleepTrendMetric.HOURS -> R.string.forge_tr_your_need
                 metric.higherIsBetter -> R.string.forge_tr_usual_higher
                 else -> R.string.forge_tr_usual_lower
             }), style = Forge.type.caption, color = colors.textSecondary, modifier = Modifier.weight(1f))
        ZoomButton(Icons.Rounded.ZoomOut, stringResource(R.string.forge_tr_zoom_out)) { zoomTo(visible * 2) }
        Spacer(Modifier.width(8.dp))
        ZoomButton(Icons.Rounded.ZoomIn, stringResource(R.string.forge_tr_zoom_in)) { zoomTo(visible / 2) }
    }
}

@Composable
private fun ZoomButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    val colors = Forge.colors
    Box(Modifier.size(34.dp).background(colors.inset, CircleShape).clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = colors.text, modifier = Modifier.size(18.dp))
    }
}
